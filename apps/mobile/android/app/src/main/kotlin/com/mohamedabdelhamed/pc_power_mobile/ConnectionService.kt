package com.mohamedabdelhamed.pc_power_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

internal object BackgroundConnection {
    var channel: MethodChannel? = null
    var active = false
        private set
    var visible = false
    var scanner: PcDiscovery? = null
    var requestNotifications: (() -> Unit)? = null

    fun install(engine: FlutterEngine, context: Context) {
        val app = context.applicationContext
        val service = Intent(app, ConnectionService::class.java)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "pc_power/background").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "show" -> {
                        val requested = service.setAction("show")
                            .putExtra("text", call.argument<String>("text"))
                            .putExtra("progress", call.argument<Int>("progress") ?: -1)
                        try {
                            if (active || Build.VERSION.SDK_INT < 26) app.startService(requested)
                            else app.startForegroundService(requested)
                            result.success(null)
                            if (visible && !active) requestNotifications?.invoke()
                        } catch (error: RuntimeException) { result.error("background_unavailable", error.message, null) }
                    }
                    "stop" -> { app.stopService(service); result.success(null) }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun state(value: Boolean) {
        active = value
        scanner?.setForeground(visible || value)
    }
}

class ConnectionService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            "disconnect" -> {
                getSharedPreferences("pc_power", MODE_PRIVATE).edit().remove("activeHost").commit()
                BackgroundConnection.channel?.invokeMethod("disconnect", null)
                stopSelf()
                return START_NOT_STICKY
            }
            "cancel" -> BackgroundConnection.channel?.invokeMethod("cancelTransfer", null)
            "show" -> {
                val notification = notification(intent.getStringExtra("text") ?: "Connected",
                    intent.getIntExtra("progress", -1))
                if (Build.VERSION.SDK_INT >= 29) {
                    startForeground(41, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
                } else startForeground(41, notification)
                BackgroundConnection.state(true)
            }
            else -> stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        BackgroundConnection.state(false)
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    private fun notification(text: String, progress: Int): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel("pc-power-connection", "PC connection", NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(this, "pc-power-connection")
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val open = PendingIntent.getActivity(this, 41, Intent(this, MainActivity::class.java), flags)
        fun action(name: String, label: String, code: Int, icon: Int) {
            val intent = Intent(this, ConnectionService::class.java).setAction(name)
            builder.addAction(Notification.Action.Builder(icon, label, PendingIntent.getService(this, code, intent, flags)).build())
        }
        builder.setSmallIcon(android.R.drawable.stat_sys_data_bluetooth).setContentTitle("PC Power Control")
            .setContentText(text).setOnlyAlertOnce(true).setOngoing(true).setContentIntent(open)
        if (progress in 0..100) {
            builder.setProgress(100, progress, false)
            action("cancel", "Cancel transfer", 43, android.R.drawable.ic_menu_close_clear_cancel)
        }
        action("disconnect", "Disconnect", 42, android.R.drawable.ic_menu_close_clear_cancel)
        return builder.build()
    }
}
