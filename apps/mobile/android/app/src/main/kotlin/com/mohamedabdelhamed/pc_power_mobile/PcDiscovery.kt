package com.mohamedabdelhamed.pc_power_mobile

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ext.SdkExtensions
import io.flutter.plugin.common.EventChannel
import java.net.Inet4Address
import java.util.concurrent.Executor

@Suppress("DEPRECATION")
internal class PcDiscovery(context: Context) : EventChannel.StreamHandler {
    private val nsd = context.getSystemService(NsdManager::class.java)
    private val network = context.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val executor = Executor { command -> main.post(command) }
    private val multicast = context.getSystemService(WifiManager::class.java)
        .createMulticastLock("pc-power-discovery").apply { setReferenceCounted(false) }

    private var events: EventChannel.EventSink? = null
    private var foreground = false
    private var watchingNetwork = false
    private var networkSnapshot: Pair<Network?, List<String>>? = null
    private var listener: Browse? = null
    private val services = mutableMapOf<String, NsdServiceInfo>()
    private val monitors = mutableMapOf<String, Any>()
    private val resolveQueue = ArrayDeque<String>()
    private var resolving = false

    private val networkChanged = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = scheduleRefresh()
        override fun onLost(network: Network) = scheduleRefresh()
        override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) =
            scheduleRefresh()
    }

    private val checkNetwork = Runnable {
        if (events != null && foreground && snapshot() != networkSnapshot) refresh()
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        events = sink
        refresh()
    }

    override fun onCancel(arguments: Any?) {
        events = null
        stop()
    }

    fun setForeground(value: Boolean) {
        if (foreground == value) return
        foreground = value
        if (value) refresh() else stop()
    }

    fun refresh() {
        stop()
        val sink = events ?: return
        sink.success(mapOf("type" to "reset"))
        if (!foreground) return
        networkSnapshot = snapshot()
        val browse = Browse()
        listener = browse
        try {
            network.registerDefaultNetworkCallback(networkChanged)
            watchingNetwork = true
            val platformManagesMulticast = Build.VERSION.SDK_INT >= 33 &&
                SdkExtensions.getExtensionVersion(Build.VERSION_CODES.TIRAMISU) >= 7
            if (!platformManagesMulticast) multicast.acquire()
            nsd.discoverServices("_pcpower._tcp.", NsdManager.PROTOCOL_DNS_SD, browse)
        } catch (_: RuntimeException) {
            failure(browse)
        }
    }

    private fun scheduleRefresh() {
        main.removeCallbacks(checkNetwork)
        main.postDelayed(checkNetwork, 250)
    }

    private fun snapshot(): Pair<Network?, List<String>> {
        val active = network.activeNetwork
        val addresses = network.getLinkProperties(active)?.linkAddresses.orEmpty()
        return active to addresses.map { it.toString() }.sorted()
    }

    private fun stop() {
        val browse = listener
        listener = null
        if (browse != null) stopBrowse(browse)
        services.clear()
        resolveQueue.clear()
        if (Build.VERSION.SDK_INT >= 34) monitors.keys.toList().forEach(::unmonitor)
        if (watchingNetwork) {
            network.unregisterNetworkCallback(networkChanged)
            watchingNetwork = false
        }
        if (multicast.isHeld) multicast.release()
        main.removeCallbacks(checkNetwork)
    }

    private fun stopBrowse(browse: Browse) {
        try {
            nsd.stopServiceDiscovery(browse)
        } catch (_: IllegalArgumentException) {
            // Android may have already removed this listener.
        }
    }

    private fun failure(browse: Browse) {
        if (listener !== browse) return
        stop()
        events?.success(mapOf("type" to "error"))
    }

    private inner class Browse : NsdManager.DiscoveryListener {
        override fun onDiscoveryStarted(type: String) { main.post {
            if (listener !== this) stopBrowse(this)
        } }
        override fun onDiscoveryStopped(type: String) = Unit
        override fun onStartDiscoveryFailed(type: String, errorCode: Int) {
            main.post { failure(this) }
        }
        override fun onStopDiscoveryFailed(type: String, errorCode: Int) {
            main.post { failure(this) }
        }
        override fun onServiceFound(info: NsdServiceInfo) { main.post {
            if (listener !== this) return@post
            val key = serviceKey(info)
            if (key in services) return@post
            services[key] = info
            if (Build.VERSION.SDK_INT >= 34) {
                monitor(key, info)
            } else {
                resolveQueue.addLast(key)
                resolveNext()
            }
        } }
        override fun onServiceLost(info: NsdServiceInfo) { main.post {
            if (listener !== this) return@post
            val key = serviceKey(info)
            services.remove(key)
            resolveQueue.remove(key)
            if (Build.VERSION.SDK_INT >= 34) unmonitor(key)
            lost(key)
        } }
    }

    private fun serviceKey(info: NsdServiceInfo): String {
        val handle = if (Build.VERSION.SDK_INT >= 33) info.network?.networkHandle else null
        return "$handle/" + info.serviceName
    }

    @android.annotation.TargetApi(34)
    private fun monitor(key: String, info: NsdServiceInfo) {
        val callback = object : NsdManager.ServiceInfoCallback {
            override fun onServiceUpdated(serviceInfo: NsdServiceInfo) {
                if (monitors[key] === this) publish(key, serviceInfo)
            }
            override fun onServiceLost() {
                if (monitors[key] === this) lost(key)
            }
            override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {
                if (monitors[key] !== this) return
                monitors.remove(key)
                resolveQueue.addLast(key)
                resolveNext()
            }
            override fun onServiceInfoCallbackUnregistered() = Unit
        }
        monitors[key] = callback
        try {
            nsd.registerServiceInfoCallback(info, executor, callback)
        } catch (_: IllegalArgumentException) {
            monitors.remove(key)
            resolveQueue.addLast(key)
            resolveNext()
        }
    }

    @android.annotation.TargetApi(34)
    private fun unmonitor(key: String) {
        val callback = monitors.remove(key) as? NsdManager.ServiceInfoCallback ?: return
        try {
            nsd.unregisterServiceInfoCallback(callback)
        } catch (_: IllegalArgumentException) {
            // Registration might have failed as discovery was stopping.
        }
    }

    private fun resolveNext() {
        if (resolving || listener == null) return
        val key = resolveQueue.removeFirstOrNull() ?: return
        val info = services[key] ?: return resolveNext()
        resolving = true
        val callback = object : NsdManager.ResolveListener {
            override fun onServiceResolved(result: NsdServiceInfo) { main.post {
                resolving = false
                if (services[key] === info) publish(key, result)
                resolveNext()
            } }
            override fun onResolveFailed(result: NsdServiceInfo, code: Int) { main.post {
                resolving = false
                resolveNext()
            } }
        }
        try {
            nsd.resolveService(info, callback)
        } catch (_: IllegalArgumentException) {
            resolving = false
            resolveNext()
        }
    }

    private fun lost(key: String) {
        events?.success(mapOf("type" to "lost", "key" to key))
    }

    private fun publish(key: String, info: NsdServiceInfo) {
        fun txt(key: String) = info.attributes[key]?.toString(Charsets.UTF_8)
        val addresses = if (Build.VERSION.SDK_INT >= 34) info.hostAddresses
            else listOfNotNull(info.host)
        val ipv4 = addresses.filterIsInstance<Inet4Address>()
            .filterNot { it.isLoopbackAddress || it.isAnyLocalAddress || it.isMulticastAddress }
            .mapNotNull { it.hostAddress }
        if (ipv4.isEmpty()) return lost(key)
        events?.success(mapOf(
            "type" to "found", "key" to key, "name" to txt("name"),
            "version" to txt("v"), "id" to txt("id"),
            "port" to info.port, "addresses" to ipv4,
        ))
    }
}
