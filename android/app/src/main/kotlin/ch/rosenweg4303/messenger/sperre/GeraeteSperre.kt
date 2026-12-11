// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sperre

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * App-Sperre mit der Bildschirmsperre des Geraets (lib/plattform/geraete_sperre.dart):
 * Fingerabdruck, Gesicht oder Geraete-PIN/-Muster/-Passwort – was eingerichtet ist.
 * Ohne Zusatzpaket (kein androidx.biometric, keine FragmentActivity):
 *  - Android 11+: BiometricPrompt des Systems, biometrisch oder Geraete-PIN,
 *  - Android 10: BiometricPrompt mit Geraete-PIN als Ausweg,
 *  - Android 8/9: Abfrage der Bildschirmsperre (KeyguardManager), Ergebnis ueber [ergebnis].
 */
object GeraeteSperre {
    const val KANAL = "ch.rosenweg4303.messenger/sperre"
    const val ANFRAGE = 4303

    private var offen: MethodChannel.Result? = null

    fun anmelden(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, KANAL).setMethodCallHandler { call, result ->
            when (call.method) {
                "moeglich" -> result.success(keyguard(activity).isDeviceSecure)
                "pruefen" -> pruefen(
                    activity,
                    call.argument<String>("titel") ?: "",
                    call.argument<String>("text") ?: "",
                    result,
                )
                else -> result.notImplemented()
            }
        }
    }

    private fun keyguard(c: Context) = c.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager

    private fun pruefen(activity: Activity, titel: String, text: String, result: MethodChannel.Result) {
        if (offen != null) {
            result.error("laeuft", "Abfrage laeuft schon", null)
            return
        }
        if (!keyguard(activity).isDeviceSecure) {
            result.success(false)
            return
        }
        offen = result
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                biometrisch(activity, titel, text)
            } else {
                @Suppress("DEPRECATION")
                val intent = keyguard(activity).createConfirmDeviceCredentialIntent(titel, text.ifEmpty { null })
                if (intent == null) {
                    antworten(false)
                } else {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, ANFRAGE)
                }
            }
        } catch (e: Exception) {
            offen = null
            result.error("fehler", e.message, null)
        }
    }

    private fun biometrisch(activity: Activity, titel: String, text: String) {
        val b = BiometricPrompt.Builder(activity).setTitle(titel)
        if (text.isNotEmpty()) b.setSubtitle(text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            b.setAllowedAuthenticators(
                BiometricManager.Authenticators.BIOMETRIC_WEAK or BiometricManager.Authenticators.DEVICE_CREDENTIAL,
            )
        } else {
            @Suppress("DEPRECATION")
            b.setDeviceCredentialAllowed(true)
        }
        b.build().authenticate(
            CancellationSignal(),
            activity.mainExecutor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult?) = antworten(true)

                // abgebrochen, zu viele Versuche usw.; ein einzelner Fehlversuch bleibt im Dialog
                override fun onAuthenticationError(code: Int, meldung: CharSequence?) = antworten(false)
            },
        )
    }

    private fun antworten(ok: Boolean) {
        val r = offen ?: return
        offen = null
        r.success(ok)
    }

    /** Aus MainActivity.onActivityResult (Android 8/9); true = war unsere Anfrage. */
    fun ergebnis(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != ANFRAGE) return false
        antworten(resultCode == Activity.RESULT_OK)
        return true
    }
}
