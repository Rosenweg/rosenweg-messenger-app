// SPDX-License-Identifier: GPL-3.0-or-later
package ch.rosenweg4303.messenger.sms

import android.content.Context
import android.content.Intent
import androidx.core.app.Person
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import ch.rosenweg4303.messenger.MainActivity
import ch.rosenweg4303.messenger.R

/**
 * Verknuepfungen je Gespraech (wie ShortcutHelper.kt des Forks): lange auf das
 * App-Symbol druecken, Teilen-Ziele, Gespraeche in den Meldungen.
 */
object SmsVerknuepfungen {
    fun id(threadId: Long) = "sms_$threadId"

    fun benutzt(c: Context, threadId: Long) {
        if (threadId <= 0) return
        try {
            val leser = SmsLeser(c)
            val g = leser.gespraeche(threadId).firstOrNull() ?: return
            val adressen = (g["adressen"] as List<*>).map { it.toString() }
            val namen = (g["namen"] as List<*>)
            val titel = SmsZusatz.eigenerName(c, threadId)
                ?: adressen.mapIndexed { i, a -> namen.getOrNull(i)?.toString() ?: a }.joinToString(", ")
            val intent = Intent(c, MainActivity::class.java)
                .setAction(Intent.ACTION_VIEW)
                .putExtra("ziel", "sms:$threadId")
            val personen = adressen.mapIndexed { i, a -> Person.Builder().setName(namen.getOrNull(i)?.toString() ?: a).setKey(a).build() }
            val s = ShortcutInfoCompat.Builder(c, id(threadId))
                .setShortLabel(titel.take(25))
                .setLongLabel(titel)
                .setIcon(IconCompat.createWithResource(c, R.mipmap.ic_launcher))
                .setIntent(intent)
                .setPersons(personen.toTypedArray())
                .setLongLived(true)
                .setCategories(setOf("android.shortcut.conversation"))
                .build()
            ShortcutManagerCompat.pushDynamicShortcut(c, s)
        } catch (_: Exception) {
        }
    }

    fun entfernen(c: Context, threadId: Long) {
        try {
            ShortcutManagerCompat.removeLongLivedShortcuts(c, listOf(id(threadId)))
            ShortcutManagerCompat.removeDynamicShortcuts(c, listOf(id(threadId)))
        } catch (_: Exception) {
        }
    }
}
