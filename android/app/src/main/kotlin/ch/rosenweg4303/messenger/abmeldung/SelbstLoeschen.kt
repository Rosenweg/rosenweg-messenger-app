// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.abmeldung

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.PermissionInfo
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import ch.rosenweg4303.basis.Zustellweg
import ch.rosenweg4303.messenger.BuildConfig
import ch.rosenweg4303.messenger.MessengerDienst
import ch.rosenweg4303.messenger.meldung.AuftragsSpeicher
import ch.rosenweg4303.messenger.meldung.ChatMeldungen
import ch.rosenweg4303.messenger.meldung.ChatVerknuepfungen
import ch.rosenweg4303.messenger.notfall.NotfallAlarm
import ch.rosenweg4303.messenger.sms.SmsModus
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Abmelden am geteilten Telefon: der Messenger loescht die Daten der Person SELBST, statt dass
 * Rosenweg Geraet clearApplicationUserData ruft. So bleiben die per adb erteilten
 * Notfall-Sonderrechte (Vollbild ueber der Sperre, exakte Wecker, "Nicht stoeren",
 * Akku-Ausnahme) erhalten. Wie in der alten App (RosenwegAbmeldung.kt), die diese App unter
 * derselben applicationId ch.rosenweg4303.messages ersetzt.
 *
 * Vertrag mit Rosenweg Geraet (android-sip-rosenweg, Katalog.selbstLoeschenLassen):
 *  - Broadcast [AKTION] an dieses Paket, nur mit [ANLAGE] (Signatur-Recht von Rosenweg Geraet).
 *  - Bestaetigung: call(content://[AUTHORITY], "gewischt") -> Bundle {ok: Boolean, zeit: Long};
 *    ok erst nach einem fertigen Loeschen in diesem Prozess. Kommt sie nicht innert 10 s,
 *    loescht Rosenweg Geraet wie bisher alles (clearApplicationUserData).
 *
 * Ablauf ([allesLoeschen]), ohne Flutter-Engine:
 *  1. Offene App (Dart, [Kanal]): "vorLoeschen" - Verbindung zu, Nachrichten/Schluessel/
 *     Einstellungen im Speicher vergessen, damit nichts davon wieder geschrieben wird.
 *  2. Vordergrund-Dienst (eigene Engine) stoppen, Notfall aus, Meldungen und Verknuepfungen weg.
 *  3. Datenbanken, SharedPreferences, Dateien, Caches loeschen (Ausnahmen: [prefsBehalten],
 *     [dateiBehalten]).
 *  4. Offene App: "nachLoeschen" - sie baut sich neu auf und zeigt "abgemeldet".
 */
object SelbstLoeschen {
    private const val TAG = "RosenwegAbmeldung"
    const val AKTION = "ch.rosenweg4303.ABGEMELDET"
    /** ch.rosenweg4303.messages.rosenweg.loeschen: applicationId (die alte App ersetzt), nicht der namespace. */
    const val AUTHORITY = BuildConfig.APPLICATION_ID + ".rosenweg.loeschen"
    const val ANLAGE = "ch.rosenweg4303.permission.ANLAGE"
    const val METHODE = "gewischt"
    private const val GERAET_PROVIDER = "ch.rosenweg4303.telefon.anlage"

    /** Paket von Rosenweg Geraet (android-sip-rosenweg, applicationId). */
    const val GERAET_PAKET = "ch.rosenweg4303.telefon"
    private const val DART_FRIST_MS = 4_000L
    private const val DIENST_FRIST_MS = 3_000L

    /** Zeitpunkt des letzten fertigen Loeschens in diesem Prozess (nur im Speicher). */
    @Volatile
    var gewischtZeit = 0L
        private set

    /** Fehler im laufenden Loeschen (dann keine Bestaetigung: Rosenweg Geraet loescht alles). */
    @Volatile
    private var fehler = false

    /** Antwort auf call("gewischt"): ok erst nach einem fertigen, fehlerfreien Loeschen. */
    fun bestaetigung(zeit: Long): Map<String, Any> =
        if (zeit > 0) mapOf("ok" to true, "zeit" to zeit) else mapOf("ok" to false)

    /**
     * Technische Zustaende ohne Personenbezug, die bleiben (Prefs-Name ohne .xml):
     *  - FlutterSecureKeyStorage*: verpackter Schluessel des Schluesselbunds. Die Geheimnisse
     *    selbst (Anmeldung, Geraete- und DM-Schluessel) liegen in "FlutterSecureStorage" und
     *    werden geleert; ohne den Schluessel koennte das laufende Plugin danach Neues nicht
     *    mehr lesbar ablegen.
     *  - com.google.*: Firebase-Installation und FCM-Token des Geraets (der laufende Prozess
     *    haelt sie im Speicher; geloescht ginge Push bis zum naechsten Start nicht).
     * Gerätebezogene Einstellungen trennt die alte App nicht - sie werden wie dort geloescht
     * und beim naechsten Start neu gesetzt (geteilt, Zustellweg).
     */
    fun prefsBehalten(name: String): Boolean =
        name.startsWith("FlutterSecureKeyStorage") || name.startsWith("com.google.")

    /**
     * Bleiben: Dateien der Firebase-Installation (siehe [prefsBehalten]) und die Shader-Caches
     * des Grafiktreibers in code_cache (schreibt das System bei offener App sofort neu).
     */
    fun dateiBehalten(name: String): Boolean =
        name.startsWith("PersistedInstallation") || name == "generatefid.lock" ||
            name == "com.android.opengl.shaders_cache" || name == "com.android.skia.shaders_cache"

    /**
     * Ist Rosenweg Geraet echt installiert? Das Recht [ANLAGE] und der Anlage-Provider muessen
     * vom Paket [GERAET_PAKET] stammen, das Recht Signatur-Schutz haben, und Geraet muss mit
     * demselben Rosenweg-Schluessel signiert sein wie der Messenger (beide signiert die CI mit
     * den Org-Secrets ANDROID_KEYSTORE_*). Sonst koennte auf einem Telefon ohne Rosenweg Geraet
     * eine fremde App das Recht selbst anlegen (auch unter dem Paketnamen von Geraet) und den
     * Messenger leeren lassen.
     */
    fun vonGeraet(c: Context): Boolean = try {
        val pm = c.packageManager
        val provider = pm.resolveContentProvider(GERAET_PROVIDER, 0)
        val recht = pm.getPermissionInfo(ANLAGE, 0)
        rechtPasst(
            provider?.packageName, recht.packageName, schutzStufe(recht),
            pm.checkSignatures(c.packageName, GERAET_PAKET) == PackageManager.SIGNATURE_MATCH,
        )
    } catch (_: Exception) {
        false
    }

    fun rechtPasst(providerPaket: String?, rechtPaket: String?, stufe: Int, gleicheSignatur: Boolean): Boolean =
        providerPaket == GERAET_PAKET && rechtPaket == GERAET_PAKET &&
            stufe == PermissionInfo.PROTECTION_SIGNATURE && gleicheSignatur

    private fun schutzStufe(p: PermissionInfo): Int =
        if (Build.VERSION.SDK_INT >= 28) p.protection
        else @Suppress("DEPRECATION") (p.protectionLevel and PermissionInfo.PROTECTION_MASK_BASE)

    /**
     * Alles der Person loeschen (blockierend, nicht im UI-Faden; idempotent). Bestaetigt wird
     * nur, wenn jeder Schritt geklappt hat; im Zweifel bleibt [gewischtZeit] 0, und Rosenweg
     * Geraet loescht nach 10 s komplett (Datenschutz vor Komfort). Rueckgabe: fehlerfrei.
     */
    @Synchronized
    fun allesLoeschen(context: Context): Boolean {
        val app = context.applicationContext
        val start = System.currentTimeMillis()
        // ein frueheres Loeschen gilt nie als Bestaetigung fuer dieses
        gewischtZeit = 0L
        fehler = false

        // 1. offene App: Verbindung zu, Speicher vergessen (sonst schreibt Dart Altes zurueck)
        if (!Kanal.rufen("vorLoeschen", DART_FRIST_MS)) fehler("vorLoeschen: keine Antwort der App")

        // 2. eigene Verbindung (Vordergrund-Dienst mit eigener Engine), Notfall, Meldungen
        schritt("Zustellweg") { Zustellweg.abmelden(app) }
        schritt("Dienst") { MessengerDienst.stoppen(app) }
        val bis = System.currentTimeMillis() + DIENST_FRIST_MS
        while (MessengerDienst.laeuft && System.currentTimeMillis() < bis) Thread.sleep(50)
        if (MessengerDienst.laeuft) fehler("Vordergrund-Dienst laeuft noch")
        schritt("Notfall") { NotfallAlarm.abmelden(app) }
        schritt("Auftraege") { AuftragsSpeicher.leeren(app) }
        schritt("Meldungen") { ChatMeldungen.alleWeg(app) }
        schritt("Verknuepfungen") { ChatVerknuepfungen.alleEntfernen(app) }
        schritt("SMS-Modus") { SmsModus.abgleichen(app) }

        // 3. Datenbanken
        app.databaseList().forEach { name -> schritt("DB $name") { if (!app.deleteDatabase(name)) fehler("DB $name") } }

        // 4. SharedPreferences: leeren und sofort schreiben. Die Datei bleibt (leer): ein
        // Plugin, das die Instanz noch haelt, schreibt sonst in eine zweite, verwaiste Kopie.
        File(app.applicationInfo.dataDir, "shared_prefs").listFiles()?.forEach { f ->
            val name = f.name.removeSuffix(".xml")
            if (f.name.endsWith(".xml") && !prefsBehalten(name)) {
                schritt("Prefs $name") {
                    if (!app.getSharedPreferences(name, Context.MODE_PRIVATE).edit().clear().commit()) fehler("Prefs $name")
                }
            }
        }

        // 5. Dateien: Nachrichten, Bilder, Entwuerfe, Einstellungen (JSON), Protokoll, Caches
        val ordner = mutableListOf(app.filesDir, app.cacheDir, app.noBackupFilesDir, app.codeCacheDir)
        schritt("app_flutter") { ordner.add(File(app.applicationInfo.dataDir, "app_flutter")) }
        app.getExternalFilesDirs(null)?.filterNotNull()?.let { ordner.addAll(it) }
        app.externalCacheDirs?.filterNotNull()?.let { ordner.addAll(it) }
        ordner.forEach { if (!leeren(it)) fehler("Dateien in ${it.name}") }

        // 6. Meldungen
        schritt("Benachrichtigungen") { app.getSystemService(NotificationManager::class.java)?.cancelAll() }

        val ok = !fehler
        if (ok) {
            gewischtZeit = System.currentTimeMillis()
            Log.i(TAG, "abgemeldet: alle Messenger-Daten geloescht (${gewischtZeit - start} ms)")
        } else {
            Log.w(TAG, "abgemeldet: Loeschen unvollstaendig - keine Bestaetigung, Rosenweg Geraet loescht alles")
        }

        // 7. offene App: neu aufbauen, "abgemeldet" zeigen
        Kanal.rufen("nachLoeschen", DART_FRIST_MS)
        return ok
    }

    /**
     * Inhalt von [dir] loeschen, ohne [dateiBehalten]. true = danach ist nichts anderes mehr
     * da (fehlt der Ordner, ist er auch leer).
     */
    fun leeren(dir: File?): Boolean {
        dir ?: return true
        dir.listFiles()?.forEach { f ->
            if (!dateiBehalten(f.name)) {
                try {
                    f.deleteRecursively()
                } catch (e: Exception) {
                    Log.w(TAG, "loeschen ${f.name}", e)
                }
            }
        }
        return dir.listFiles()?.none { !dateiBehalten(it.name) } ?: true
    }

    private fun fehler(was: String) {
        fehler = true
        Log.w(TAG, "Loeschen unvollstaendig: $was")
    }

    private inline fun schritt(name: String, f: () -> Unit) {
        try {
            f()
        } catch (e: Exception) {
            fehler = true
            Log.w(TAG, name, e)
        }
    }

    /**
     * Kanal "ch.rosenweg4303.messenger/loeschen" zur Engine der offenen App
     * (lib/plattform/selbst_loeschen.dart). Kotlin -> Dart: vorLoeschen, nachLoeschen.
     */
    object Kanal {
        const val NAME = "ch.rosenweg4303.messenger/loeschen"
        private val haupt = Handler(Looper.getMainLooper())

        @Volatile
        private var kanal: MethodChannel? = null

        fun anmelden(messenger: BinaryMessenger): MethodChannel = MethodChannel(messenger, NAME).also { kanal = it }

        fun abmelden(k: MethodChannel?) {
            if (k != null && kanal === k) kanal = null
        }

        /**
         * Dart rufen und auf die Antwort warten (hoechstens [frist] ms). Nicht im UI-Faden.
         * false = die App lief, hat aber nicht rechtzeitig oder nicht mit true geantwortet
         * (ein Schritt in Dart ging schief); ohne laufende App true.
         */
        fun rufen(methode: String, frist: Long): Boolean {
            val k = kanal ?: return true
            val fertig = CountDownLatch(1)
            var antwort = false
            haupt.post {
                try {
                    k.invokeMethod(methode, null, object : MethodChannel.Result {
                        override fun success(result: Any?) {
                            antwort = result == true
                            fertig.countDown()
                        }

                        override fun error(code: String, msg: String?, details: Any?) {
                            Log.w(TAG, "$methode: $code $msg")
                            fertig.countDown()
                        }

                        override fun notImplemented() = fertig.countDown()
                    })
                } catch (e: Exception) {
                    Log.w(TAG, methode, e)
                    fertig.countDown()
                }
            }
            if (!fertig.await(frist, TimeUnit.MILLISECONDS)) {
                Log.w(TAG, "$methode: keine Antwort der App")
                return false
            }
            return antwort
        }
    }
}

/** ch.rosenweg4303.ABGEMELDET (nur Rosenweg Geraet: Recht ANLAGE, siehe SelbstLoeschen.vonGeraet). */
class AbmeldungEmpfang : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != SelbstLoeschen.AKTION) return
        val app = context.applicationContext
        if (!SelbstLoeschen.vonGeraet(app)) {
            Log.w("RosenwegAbmeldung", "Abmelden nicht von Rosenweg Geraet - nichts geloescht")
            return
        }
        val ende = goAsync()
        Thread({
            try {
                SelbstLoeschen.allesLoeschen(app)
            } catch (e: Exception) {
                Log.w("RosenwegAbmeldung", "Abmelden", e)
            } finally {
                ende.finish()
            }
        }, "SelbstLoeschen").start()
    }
}

/** Bestaetigung fuer Rosenweg Geraet: call("gewischt") -> {ok, zeit}. */
class LoeschBestaetigung : ContentProvider() {
    override fun onCreate() = true

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        if (method != SelbstLoeschen.METHODE) return null
        // android:permission gilt nur fuer query/insert/...; call() prueft hier selbst
        val ctx = context ?: return null
        if (ctx.checkCallingPermission(SelbstLoeschen.ANLAGE) != PackageManager.PERMISSION_GRANTED ||
            callingPackage != SelbstLoeschen.GERAET_PAKET || !SelbstLoeschen.vonGeraet(ctx)
        ) {
            throw SecurityException("nur Rosenweg Geraet")
        }
        return Bundle().apply {
            for ((k, v) in SelbstLoeschen.bestaetigung(SelbstLoeschen.gewischtZeit)) {
                when (v) {
                    is Boolean -> putBoolean(k, v)
                    is Long -> putLong(k, v)
                }
            }
        }
    }

    override fun query(uri: Uri, p: Array<out String>?, s: String?, a: Array<out String>?, o: String?): Cursor? = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, s: String?, a: Array<out String>?) = 0
    override fun update(uri: Uri, v: ContentValues?, s: String?, a: Array<out String>?) = 0
}
