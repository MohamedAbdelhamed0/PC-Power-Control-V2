package com.mohamedabdelhamed.pc_power_mobile

import android.Manifest
import android.os.Build
import android.os.Bundle
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var documents: TransferDocuments? = null

    override fun provideFlutterEngine(context: Context): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        return cache.get("pc-power") ?: FlutterEngine(context.applicationContext).also { engine ->
            val scanner = PcDiscovery(context.applicationContext)
            BackgroundConnection.scanner = scanner
            val messenger = engine.dartExecutor.binaryMessenger
            EventChannel(messenger, "pc_power/discovery").setStreamHandler(scanner)
            EventChannel(messenger, "pc_power/shares").setStreamHandler(SharedIntents)
            val preferences = context.applicationContext.getSharedPreferences("pc_power", Context.MODE_PRIVATE)
            MethodChannel(messenger, "pc_power/android").setMethodCallHandler { call, result ->
                when (call.method) {
                    "refresh" -> { scanner.refresh(); result.success(null) }
                    "phoneName" -> result.success(Build.MODEL)
                    "activeHost" -> result.success(preferences.getString("activeHost", null))
                    "saveActiveHost" -> {
                        preferences.edit().putString("activeHost", call.arguments as? String).apply()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
            BackgroundConnection.install(engine, context)
            TransferDocuments.install(engine, context.applicationContext)
            RemoteAudioPlayback.install(engine)
            cache.put("pc-power", engine)
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        }
    }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        documents = TransferDocuments(this)
        TransferDocuments.activity = documents
        BackgroundConnection.requestNotifications = {
            if (Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                val state = getSharedPreferences("pc_power", Context.MODE_PRIVATE)
                if (!state.getBoolean("notificationPrompted", false)) {
                    state.edit().putBoolean("notificationPrompted", true).apply()
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 915)
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) SharedIntents.accept(this, intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        SharedIntents.accept(this, intent)
    }

    override fun onStart() {
        super.onStart()
        BackgroundConnection.visible = true
        BackgroundConnection.scanner?.setForeground(true)
    }

    override fun onStop() {
        RemoteAudioPlayback.stop()
        BackgroundConnection.visible = false
        BackgroundConnection.scanner?.setForeground(BackgroundConnection.active)
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (TransferDocuments.activity === documents) TransferDocuments.activity = null
        BackgroundConnection.requestNotifications = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    @Deprecated("Activity results are forwarded from FlutterActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (documents?.result(requestCode, resultCode, data) != true) super.onActivityResult(requestCode, resultCode, data)
    }
}
