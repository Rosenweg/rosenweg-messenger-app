// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.Manifest
import android.app.Activity
import android.app.role.RoleManager
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.ContactsContract
import android.provider.OpenableColumns
import android.provider.Telephony
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Kanal zwischen Dart (lib/sms/sms_plattform.dart) und dem SMS-Teil:
 * Methoden "ch.rosenweg4303.messenger/sms", Ereignisse
 * "ch.rosenweg4303.messenger/sms_ereignisse" (neu, geaendert, fehler, modus,
 * eingang, abgespielt, aufnahmeVoll). Lange Arbeit laeuft im Hintergrund, die Antwort auf dem
 * Haupt-Thread.
 */
class SmsKanal(private val activity: Activity, boten: BinaryMessenger) : MethodChannel.MethodCallHandler {
    companion object {
        const val METHODEN = "ch.rosenweg4303.messenger/sms"
        const val EREIGNISSE = "ch.rosenweg4303.messenger/sms_ereignisse"
        const val ROLLE = 4320
        const val RECHTE = 4321
        const val MIKROFON = 4322

        private val haupt = Handler(Looper.getMainLooper())
        @Volatile private var senke: EventChannel.EventSink? = null
        @Volatile var aktiverThread: Long = -1

        fun melden(m: Map<String, Any?>) {
            haupt.post { senke?.success(m) }
        }
    }

    private val ctx: Context = activity.applicationContext
    private val arbeit = Executors.newFixedThreadPool(2)
    private var rolleErgebnis: MethodChannel.Result? = null
    private var rechteErgebnis: MethodChannel.Result? = null
    private var mikrofonErgebnis: (() -> Unit)? = null
    private val aufnahme = Aufnahme(activity.applicationContext)
    private var spieler: MediaPlayer? = null
    private var eingang: Map<String, Any?>? = null

    init {
        MethodChannel(boten, METHODEN).setMethodCallHandler(this)
        EventChannel(boten, EREIGNISSE).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                senke = events
            }

            override fun onCancel(arguments: Any?) {
                senke = null
            }
        })
    }

    private fun darf(r: String) = ctx.checkSelfPermission(r) == PackageManager.PERMISSION_GRANTED

    private fun modus(): Map<String, Any?> = mapOf(
        "telefonie" to SmsModus.telefonie(ctx),
        "geteilt" to SmsModus.geteilt(ctx),
        "standard" to SmsModus.istStandardSmsApp(ctx),
        "smsRecht" to (darf(Manifest.permission.READ_SMS) && darf(Manifest.permission.SEND_SMS)),
        "kontakte" to darf(Manifest.permission.READ_CONTACTS),
        "telefon" to darf(Manifest.permission.READ_PHONE_STATE),
    )

    private fun hinten(r: MethodChannel.Result, f: () -> Any?) {
        arbeit.execute {
            try {
                val x = f()
                haupt.post { r.success(x) }
            } catch (e: Exception) {
                haupt.post { r.error("sms", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun MethodCall.l(n: String): Long = (argument<Any>(n) as? Number)?.toLong() ?: 0L

    @Suppress("UNCHECKED_CAST")
    private fun anhaenge(call: MethodCall): List<Anhang> =
        (call.argument<List<Map<String, Any?>>>("anhaenge") ?: emptyList()).mapNotNull { a ->
            val b = a["bytes"] as? ByteArray ?: return@mapNotNull null
            Anhang(b, a["typ"] as? String ?: "application/octet-stream", a["name"] as? String ?: "anhang")
        }

    override fun onMethodCall(call: MethodCall, r: MethodChannel.Result) {
        val leser = SmsLeser(ctx)
        when (call.method) {
            "modus" -> hinten(r) { SmsModus.abgleichen(ctx); modus() }
            "rolleAnfragen" -> rolleAnfragen(r)
            "rechteAnfragen" -> rechteAnfragen(r)
            "standardApps" -> {
                activity.startActivity(SmsModus.standardAppsEinstellung)
                r.success(true)
            }
            "gespraeche" -> hinten(r) { leser.gespraeche() }
            "gespraech" -> hinten(r) { leser.gespraeche(call.l("thread")).firstOrNull() }
            "nachrichten" -> hinten(r) { leser.nachrichten(call.l("thread"), call.l("vor"), (call.argument<Int>("grenze") ?: 300)) }
            "teilLesen" -> hinten(r) { leser.teilLesen(call.l("teil")) }
            "senden" -> {
                val adressen = call.argument<List<String>>("adressen") ?: emptyList()
                val alt = call.argument<Any>("alteId") as? Number
                SmsSenden.senden(
                    ctx, adressen, call.argument<String>("text") ?: "", (call.argument<Any>("sim") as? Number)?.toInt(),
                    anhaenge(call), alt?.toLong(), call.argument<Boolean>("alteMms") ?: false,
                )
                hinten(r) { leser.threadId(adressen) }
            }
            "gelesen" -> hinten(r) {
                val t = call.l("thread")
                leser.gelesen(t, call.argument<Boolean>("ja") ?: true)
                if (call.argument<Boolean>("ja") != false) SmsMeldungen.weg(ctx, t)
                true
            }
            "loeschen" -> hinten(r) { leser.loeschen(call.l("id"), call.argument<Boolean>("mms") ?: false); true }
            "gespraechLoeschen" -> hinten(r) {
                val t = call.l("thread")
                leser.gespraechLoeschen(t)
                SmsMeldungen.weg(ctx, t)
                SmsMeldungen.eigenerKanalWeg(ctx, t)
                SmsVerknuepfungen.entfernen(ctx, t)
                true
            }
            "threadId" -> hinten(r) { leser.threadId(call.argument<List<String>>("adressen") ?: emptyList()) }
            "suchen" -> hinten(r) { leser.suchen(call.argument<String>("q") ?: "") }
            "sims" -> hinten(r) { leser.sims() }
            "kontakte" -> hinten(r) { leser.kontakte() }
            "name" -> hinten(r) { leser.name(call.argument<String>("nummer") ?: "") }
            "kontaktFoto" -> hinten(r) { leser.foto(call.argument<String>("nummer") ?: "") }
            "aufnahmeStarten" -> mitMikrofon(r) {
                try {
                    aufnahme.starten(call.argument<Int>("grenze") ?: -1) { melden(mapOf("art" to "aufnahmeVoll")) }
                    r.success(true)
                } catch (e: Exception) {
                    r.error("aufnahme", e.message ?: "Mikrofon nicht verfügbar", null)
                }
            }
            "aufnahmeBeenden" -> r.success(aufnahme.beenden())
            "aufnahmeVerwerfen" -> {
                aufnahme.verwerfen()
                r.success(true)
            }
            "videoVerkleinern" -> {
                val b = call.argument<ByteArray>("bytes")
                val grenze = call.argument<Int>("grenze") ?: -1
                if (b == null || grenze <= 0) {
                    r.success(null)
                } else {
                    arbeit.execute { VideoVerkleinern.verkleinern(ctx, b, grenze) { x -> haupt.post { r.success(x) } } }
                }
            }
            "gesperrteNummern" -> hinten(r) { leser.gesperrteNummern() }
            "sperren" -> hinten(r) { leser.nummerSperren(call.argument<String>("nummer") ?: "", call.argument<Boolean>("ja") ?: true) }
            "zusatz" -> r.success(SmsZusatz.alle(ctx))
            "zusatzSetzen" -> {
                SmsZusatz.setzen(ctx, call.argument<String>("schluessel") ?: "", call.argument<String>("json"))
                r.success(true)
            }
            "planen" -> hinten(r) {
                @Suppress("UNCHECKED_CAST")
                SmsGeplant.planen(ctx, call.arguments as Map<String, Any?>)
            }
            "planLoeschen" -> hinten(r) { SmsGeplant.loeschen(ctx, call.l("id")); true }
            "planJetzt" -> hinten(r) { SmsGeplant.senden(ctx, call.l("id")); true }
            "aktiv" -> {
                aktiverThread = call.l("thread")
                if (aktiverThread > 0) SmsMeldungen.weg(ctx, aktiverThread)
                r.success(true)
            }
            "exportieren" -> hinten(r) { leser.exportieren(call.argument<Boolean>("sms") ?: true, call.argument<Boolean>("mms") ?: true) }
            "importieren" -> hinten(r) {
                val n = leser.importieren(call.argument<String>("json") ?: "[]", call.argument<Boolean>("sms") ?: true, call.argument<Boolean>("mms") ?: true)
                melden(mapOf("art" to "geaendert"))
                n
            }
            "waehlen" -> starten(r, Intent(Intent.ACTION_DIAL, Uri.parse("tel:${Uri.encode(call.argument<String>("nummer") ?: "")}")))
            "kontaktHinzufuegen" -> starten(
                r,
                Intent(Intent.ACTION_INSERT_OR_EDIT).setType(ContactsContract.Contacts.CONTENT_ITEM_TYPE)
                    .putExtra(ContactsContract.Intents.Insert.PHONE, call.argument<String>("nummer") ?: ""),
            )
            "teilenText" -> starten(
                r,
                Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, call.argument<String>("text") ?: ""), null),
            )
            "vcardOeffnen" -> hinten(r) {
                val b = leser.teilLesen(call.l("teil")) ?: throw IllegalStateException("Anhang fehlt")
                val f = File(ctx.cacheDir, "kontakt.vcf").apply { writeBytes(b) }
                f.absolutePath
            }
            "eigeneMeldung" -> {
                val t = call.l("thread")
                starten(r, SmsMeldungen.eigenerKanal(ctx, t, call.argument<String>("titel") ?: "SMS"))
            }
            "eigeneMeldungWeg" -> {
                SmsMeldungen.eigenerKanalWeg(ctx, call.l("thread"))
                r.success(true)
            }
            "abspielen" -> hinten(r) { abspielen(leser, call.l("teil")) }
            "anhalten" -> {
                spieler?.release()
                spieler = null
                r.success(true)
            }
            "verknuepfung" -> hinten(r) { SmsVerknuepfungen.benutzt(ctx, call.l("thread")); true }
            "startEingang" -> {
                r.success(eingang)
                eingang = null
            }
            else -> r.notImplemented()
        }
    }

    private fun starten(r: MethodChannel.Result, i: Intent) {
        try {
            activity.startActivity(i)
            r.success(true)
        } catch (e: Exception) {
            r.error("start", e.message, null)
        }
    }

    private fun abspielen(leser: SmsLeser, teil: Long): Boolean {
        val b = leser.teilLesen(teil) ?: return false
        val f = File(ctx.cacheDir, "sprachnachricht").apply { writeBytes(b) }
        haupt.post {
            spieler?.release()
            spieler = MediaPlayer().apply {
                setDataSource(f.absolutePath)
                setOnCompletionListener { melden(mapOf("art" to "abgespielt", "teil" to teil)) }
                prepare()
                start()
            }
        }
        return true
    }

    // --- Rolle und Rechte ---

    private fun rolleAnfragen(r: MethodChannel.Result) {
        if (SmsModus.istStandardSmsApp(ctx)) {
            r.success(true)
            return
        }
        rolleErgebnis = r
        try {
            val i = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ctx.getSystemService(RoleManager::class.java).createRequestRoleIntent(RoleManager.ROLE_SMS)
            } else {
                Intent(Telephony.Sms.Intents.ACTION_CHANGE_DEFAULT).putExtra(Telephony.Sms.Intents.EXTRA_PACKAGE_NAME, ctx.packageName)
            }
            activity.startActivityForResult(i, ROLLE)
        } catch (e: Exception) {
            rolleErgebnis = null
            r.error("rolle", e.message, null)
        }
    }

    private fun rechteAnfragen(r: MethodChannel.Result) {
        // Google Play (SMS-Richtlinie): SMS-Rechte nur fragen, solange die App Standard-SMS-App ist
        val sms = if (SmsModus.istStandardSmsApp(ctx)) listOf(
            Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS, Manifest.permission.RECEIVE_SMS,
            Manifest.permission.RECEIVE_MMS, Manifest.permission.READ_PHONE_STATE,
        ) else emptyList()
        val fehlt = (sms + Manifest.permission.READ_CONTACTS).filter { !darf(it) }
        if (fehlt.isEmpty()) {
            r.success(modus())
            return
        }
        rechteErgebnis = r
        activity.requestPermissions(fehlt.toTypedArray(), RECHTE)
    }

    /** Mikrofon fuer die Sprachnachricht: fragen, falls noetig; ohne Erlaubnis false. */
    private fun mitMikrofon(r: MethodChannel.Result, f: () -> Unit) {
        if (darf(Manifest.permission.RECORD_AUDIO)) {
            f()
            return
        }
        mikrofonErgebnis = { if (darf(Manifest.permission.RECORD_AUDIO)) f() else r.success(false) }
        activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), MIKROFON)
    }

    /** Aus MainActivity.onActivityResult; true = behandelt. */
    fun ergebnis(code: Int): Boolean {
        if (code != ROLLE) return false
        val r = rolleErgebnis ?: return true
        rolleErgebnis = null
        val ja = SmsModus.istStandardSmsApp(ctx)
        r.success(ja)
        melden(mapOf("art" to "modus"))
        return true
    }

    fun rechte(code: Int): Boolean {
        if (code == MIKROFON) {
            val f = mikrofonErgebnis
            mikrofonErgebnis = null
            f?.invoke()
            return true
        }
        if (code != RECHTE) return false
        val r = rechteErgebnis ?: return true
        rechteErgebnis = null
        r.success(modus())
        return true
    }

    // --- Eingang: sms:/smsto:/mms:, Teilen, Ziel aus Meldung/Verknuepfung ---

    fun intentAuswerten(i: Intent?) {
        i ?: return
        val ziel = i.getStringExtra("ziel")
        if (ziel != null) {
            weiter(mapOf("art" to "ziel", "ziel" to ziel))
            i.removeExtra("ziel")
            return
        }
        when (i.action) {
            Intent.ACTION_SENDTO, Intent.ACTION_VIEW -> {
                val d = i.data ?: return
                if (d.scheme !in listOf("sms", "smsto", "mms", "mmsto")) return
                val roh = Uri.decode(d.schemeSpecificPart ?: "").substringBefore('?')
                val adressen = roh.split(',', ';').map { it.trim() }.filter { it.isNotEmpty() }
                val text = i.getStringExtra("sms_body") ?: i.getStringExtra(Intent.EXTRA_TEXT)
                    ?: d.getQueryParameterSafe("body")
                weiter(mapOf("art" to "sms", "adressen" to adressen, "text" to (text ?: "")))
            }
            Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> {
                val text = i.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString() ?: ""
                val uris = ArrayList<Uri>()
                if (i.action == Intent.ACTION_SEND) {
                    @Suppress("DEPRECATION")
                    (i.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))?.let { uris.add(it) }
                } else {
                    @Suppress("DEPRECATION")
                    i.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let { uris.addAll(it) }
                }
                i.clipData?.let { cd: ClipData -> for (k in 0 until cd.itemCount) cd.getItemAt(k).uri?.let { if (it !in uris) uris.add(it) } }
                val typ = i.type
                val freigegeben = i.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0
                arbeit.execute {
                    val dateien = uris.take(10).filter { u -> erlaubt(u, freigegeben) }.mapNotNull { u -> datei(u, typ) }
                    weiter(mapOf("art" to "teilen", "text" to text, "dateien" to dateien))
                }
            }
        }
    }

    private fun Uri.getQueryParameterSafe(n: String): String? = try {
        Uri.parse("x://y?${query ?: ""}").getQueryParameter(n)
    } catch (_: Exception) {
        null
    }

    /**
     * Nur fremde content://-URIs, die der Absender per Intent freigegeben hat (siehe [TeilenPruefung]).
     * Die eigene Leseberechtigung zaehlt bewusst nicht: sonst koennte eine fremde App uns Daten
     * versenden lassen, die nur wir lesen duerfen (confused deputy).
     */
    private fun erlaubt(u: Uri, mitFreigabe: Boolean): Boolean =
        TeilenPruefung.erlaubt(u.scheme, u.authority, ctx.packageName, mitFreigabe)

    private fun datei(u: Uri, typ: String?): Map<String, Any?>? = try {
        var name = u.lastPathSegment ?: "datei"
        ctx.contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) name = it.getString(0) ?: name
        }
        val bytes = ctx.contentResolver.openInputStream(u)?.use { it.readBytes() }
        if (bytes == null || bytes.size > 25 * 1024 * 1024) null
        else mapOf("name" to name, "typ" to (ctx.contentResolver.getType(u) ?: typ ?: "application/octet-stream"), "bytes" to bytes)
    } catch (_: Exception) {
        null
    }

    private fun weiter(m: Map<String, Any?>) {
        // liegen lassen, bis die App ihn abholt (vor der Anmeldung hoert noch niemand zu)
        haupt.post {
            eingang = m
            senke?.success(mapOf("art" to "eingang"))
        }
    }
}
