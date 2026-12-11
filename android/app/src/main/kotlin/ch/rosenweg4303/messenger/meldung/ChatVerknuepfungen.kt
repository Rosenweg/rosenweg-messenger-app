// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.meldung

import android.content.Context
import android.content.Intent
import androidx.core.app.Person
import androidx.core.content.LocusIdCompat
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import ch.rosenweg4303.messenger.MainActivity
import ch.rosenweg4303.messenger.R

/**
 * Verknuepfungen je Rosenweg-Chat, wie sms/SmsVerknuepfungen.kt fuer SMS (und
 * NotificationHelper.kt:174 der Kotlin-App): lange auf das App-Symbol druecken, Teilen-Ziele,
 * Gespraeche im Bereich "Unterhaltungen" der Meldungen (ab Android 11 nur mit Verknuepfung).
 */
object ChatVerknuepfungen {
    private const val VORSILBE = "chat_"

    fun id(convId: String) = VORSILBE + convId

    fun benutzt(c: Context, convId: String, titel: String, personen: List<String> = emptyList()) {
        if (convId.isEmpty()) return
        try {
            val intent = Intent(c, MainActivity::class.java)
                .setAction(Intent.ACTION_VIEW)
                .putExtra("ziel", "chat:$convId")
            val name = titel.ifBlank { "Rosenweg Messenger" }
            val s = ShortcutInfoCompat.Builder(c, id(convId))
                .setShortLabel(name.take(25))
                .setLongLabel(name)
                .setIcon(IconCompat.createWithResource(c, R.mipmap.ic_launcher))
                .setIntent(intent)
                .setPersons(personen.map { Person.Builder().setName(it).build() }.toTypedArray())
                .setLocusId(LocusIdCompat(id(convId)))
                .setLongLived(true)
                .setCategories(setOf("android.shortcut.conversation"))
                .build()
            ShortcutManagerCompat.pushDynamicShortcut(c, s)
        } catch (_: Exception) {
        }
    }

    fun entfernen(c: Context, convId: String) {
        try {
            ShortcutManagerCompat.removeLongLivedShortcuts(c, listOf(id(convId)))
            ShortcutManagerCompat.removeDynamicShortcuts(c, listOf(id(convId)))
        } catch (_: Exception) {
        }
    }

    /** Abmelden: alle Rosenweg-Chats weg (SMS-Verknuepfungen bleiben). */
    fun alleEntfernen(c: Context) {
        try {
            val ids = ShortcutManagerCompat.getDynamicShortcuts(c).map { it.id }.filter { it.startsWith(VORSILBE) }
            if (ids.isEmpty()) return
            ShortcutManagerCompat.removeLongLivedShortcuts(c, ids)
            ShortcutManagerCompat.removeDynamicShortcuts(c, ids)
        } catch (_: Exception) {
        }
    }
}
