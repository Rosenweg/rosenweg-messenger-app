// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Vordergrund-Dienst "Auch ohne Internet erreichbar" (lib/plattform/android_dienst.dart)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MessengerDienst.KANAL).setMethodCallHandler { call, result ->
            val e = MessengerDienst.einstellungen(this)
            when (call.method) {
                "starten" -> {
                    e.edit().putBoolean("an", true).putBoolean("geteilt", call.argument<Boolean>("geteilt") ?: false).apply()
                    try {
                        MessengerDienst.starten(this)
                        result.success(true)
                    } catch (x: Exception) {
                        result.error("start", x.message, null)
                    }
                }
                "stoppen" -> {
                    e.edit().putBoolean("an", false).apply()
                    MessengerDienst.stoppen(this)
                    result.success(true)
                }
                "laeuft" -> result.success(MessengerDienst.laeuft)
                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        MessengerDienst.sichtbarSetzen(true)
    }

    override fun onPause() {
        MessengerDienst.sichtbarSetzen(false)
        super.onPause()
    }
}
