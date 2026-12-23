package it.hamburgeria.app

import android.app.NotificationManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine) // registra i plugin
        // Sola lettura per la schermata «Stato notifiche» (lib/push/notification_device.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "it.hamburgeria.app/notifications")
            .setMethodCallHandler { call, result ->
                if (call.method == "status") result.success(notificationStatus()) else result.notImplemented()
            }
    }

    /** Versione di Android e canali presenti (true = acceso). Prima di Android 8 i canali non esistono. */
    private fun notificationStatus(): Map<String, Any> {
        val channels = HashMap<String, Boolean>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java)?.notificationChannels?.forEach {
                channels[it.id] = it.importance != NotificationManager.IMPORTANCE_NONE
            }
        }
        return mapOf("sdk" to Build.VERSION.SDK_INT, "channels" to channels)
    }
}
