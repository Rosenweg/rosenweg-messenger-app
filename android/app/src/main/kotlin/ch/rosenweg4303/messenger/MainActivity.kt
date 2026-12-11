// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger

import android.content.Intent
import android.os.Bundle
import ch.rosenweg4303.messenger.abmeldung.SelbstLoeschen
import ch.rosenweg4303.messenger.meldung.MeldungKanal
import ch.rosenweg4303.messenger.meldung.Toene
import ch.rosenweg4303.messenger.notfall.NotfallKanal
import ch.rosenweg4303.messenger.sms.SmsKanal
import ch.rosenweg4303.messenger.sms.SmsModus
import ch.rosenweg4303.messenger.sperre.GeraeteSperre
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var sms: SmsKanal? = null
    private var notfall: MethodChannel? = null
    private var meldung: MethodChannel? = null
    private var loeschen: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // SMS-Bausteine an den Modus anpassen (geteilt: an, privat: aus), wie im Fork beim Start
        Thread { SmsModus.abgleichen(applicationContext) }.start()
        if (savedInstanceState == null) sms?.intentAuswerten(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        sms?.intentAuswerten(intent)
    }

    @Deprecated("Rolle als Standard-SMS-App (RoleManager) kommt hier zurueck")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // App-Sperre (Android 8/9: Abfrage der Bildschirmsperre)
        if (GeraeteSperre.ergebnis(requestCode, resultCode)) return
        if (sms?.ergebnis(requestCode) != true) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (sms?.rechte(requestCode) != true) super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // App-Sperre mit Fingerabdruck, Gesicht oder Geraete-PIN (sperre/GeraeteSperre.kt)
        GeraeteSperre.anmelden(this, flutterEngine.dartExecutor.binaryMessenger)
        // SMS/MMS (lib/sms/sms_plattform.dart)
        sms = SmsKanal(this, flutterEngine.dartExecutor.binaryMessenger)
        // Vordergrund-Dienst "eigene Verbindung" (lib/plattform/android_dienst.dart). Starten und
        // Stoppen macht der Zustellweg der Basis; hier nur, was der Dienst wissen muss.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MessengerDienst.KANAL).setMethodCallHandler { call, result ->
            when (call.method) {
                "geteilt" -> {
                    MessengerDienst.einstellungen(this).edit().putBoolean("geteilt", call.argument<Boolean>("geteilt") ?: false).apply()
                    result.success(true)
                }
                "laeuft" -> result.success(MessengerDienst.laeuft)
                else -> result.notImplemented()
            }
        }
        // Notfall-Alarm (notfall/NotfallKanal.kt); senden kann sie nach "bereit" aus Dart
        notfall = NotfallKanal.anmelden(this, flutterEngine.dartExecutor.binaryMessenger)
        // Rosenweg-Meldungen mit Knoepfen (meldung/MeldungKanal.kt), eigene Toene der offenen App
        meldung = MeldungKanal.anmelden(this, flutterEngine.dartExecutor.binaryMessenger)
        Toene.anmelden(this, flutterEngine.dartExecutor.binaryMessenger)
        // Abmelden am geteilten Telefon: vor und nach dem Selbst-Loeschen (abmeldung/SelbstLoeschen.kt)
        loeschen = SelbstLoeschen.Kanal.anmelden(flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        NotfallKanal.abmelden(notfall)
        notfall = null
        MeldungKanal.abmelden(meldung)
        meldung = null
        SelbstLoeschen.Kanal.abmelden(loeschen)
        loeschen = null
        super.cleanUpFlutterEngine(flutterEngine)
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
