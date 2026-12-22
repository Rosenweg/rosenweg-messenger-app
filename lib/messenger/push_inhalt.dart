// SPDX-License-Identifier: GPL-3.0-or-later
/// Aus einer FCM-Datennachricht (nur Kennungen, siehe message-store/fcm.js)
/// eine Meldung machen: die Nachricht beim message-store holen, DMs auf diesem
/// Geraet entschluesseln, Titel und Text wie die Desktop-Hinweise der PWA
/// (Absender · Gruppe, kurzer Ausschnitt). Ohne Netz oder Zugang: neutraler
/// Text (Notfall immer als Notfall).
library;

import 'dart:math';

import 'e2e/dm.dart' show Verlaufsanfrage;
import 'e2e/krypto.dart' show medienAusKlartext;
import 'e2e/wiederherstellung.dart' show codeMeldung;
import 'protokoll.dart';
import 'speicher.dart';
import 'store_api.dart';

class PushMeldung {
  const PushMeldung({
    required this.convId,
    required this.titel,
    required this.text,
    this.notfall = false,
    this.entwarnung = false,
    this.absender = '',
    this.chat,
    this.nachricht,
    this.zeit,
    this.antworten = false,
    this.anfrage,
    this.konto,
  });
  final String convId;
  final String titel;
  final String text;
  final bool notfall;
  final bool entwarnung;

  // Fuer die Meldung im Nachrichtenstil (Android, lib/plattform/meldung_android.dart):

  /// Wer schrieb ('' = unbekannt, neutrale Meldung).
  final String absender;

  /// Name der Gruppe bzw. des Kanals; null = Direktnachricht.
  final String? chat;

  /// clientMsgId: dieselbe Nachricht aus FCM und MQTT nur einmal.
  final String? nachricht;
  final DateTime? zeit;

  /// Knopf „Antworten“ (nicht in Kanaelen, in denen nur bestimmte Personen schreiben).
  final bool antworten;

  /// Verlaufsanfrage eines neuen eigenen Geraets (Knoepfe „Bestätigen“/„Ablehnen“).
  final Verlaufsanfrage? anfrage;

  /// Person (userId), fuer die die Meldung gilt: Knoepfe wirken nur fuer sie
  /// (nach Abmelden oder Personenwechsel verworfen). null = keine Knoepfe.
  final String? konto;
}

/// Titel und Text der Meldung zu einer Verlaufsanfrage (wie das Fenster in der App).
PushMeldung anfrageMeldung(Verlaufsanfrage? a, {String? konto}) => PushMeldung(
      convId: '',
      titel: 'Neues Gerät will deinen Verlauf',
      text: a == null
          ? 'Nur bestätigen, wenn du dich gerade selbst angemeldet hast. Zum Prüfen den Messenger öffnen.'
          : 'Gerät: ${a.name} · Schlüssel: ${a.fingerabdruck}',
      anfrage: a,
      konto: konto,
    );

/// Kennung der Meldung: je Chat eine (neue ersetzt die alte).
int meldungsId(String convId) => convId.isEmpty ? 1 : (convId.hashCode & 0x3fffffff) | 2;

String _kurz(String s, int n) => s.length <= n ? s : '${s.substring(0, n - 1)}…';

/// null = keine Meldung (eigene Nachricht, geloescht, unbekannte Art).
Future<PushMeldung?> meldungAusPush(
  Map<String, dynamic> daten, {
  required StoreApi api,
  required NachrichtenSpeicher speicher,
  required Future<String?> Function(Gespraech g, Nachricht n) entschluesseln,
  required String? eigeneId,
  Future<Verlaufsanfrage?> Function()? offeneAnfrage,
}) async {
  final typ = '${daten['typ'] ?? ''}';
  if (typ == 'verlaufsanfrage') {
    // FCM bringt keine Kennung: die neueste offene Anfrage holen (fuer die Knoepfe)
    Verlaufsanfrage? a;
    try {
      a = await offeneAnfrage?.call();
      // Der Server hat geantwortet und nichts zum Entscheiden: dieses Geraet darf
      // nicht bestaetigen (selbst nicht bestaetigt) oder die Anfrage ist schon
      // erledigt – keine Meldung, die ins Leere fuehrt. Die offene App erklaert es.
      if (a == null && offeneAnfrage != null) return null;
    } catch (_) {}
    return anfrageMeldung(a, konto: eigeneId);
  }
  if (typ == 'wiederherstellungscode') {
    // nur die Art kommt ueber FCM (kein Text, kein Geraetename): fester Wortlaut
    final m = codeMeldung('${daten['art'] ?? ''}');
    return m == null ? null : PushMeldung(convId: '', titel: m.titel, text: m.text);
  }
  if (typ != 'nachricht' && typ != 'notfall-erinnerung') return null;
  final convId = '${daten['convId'] ?? ''}';
  if (convId.isEmpty) return null;
  final msgId = int.tryParse('${daten['msgId'] ?? ''}');
  final notfall = daten['notfall'] == '1' || typ == 'notfall-erinnerung';
  final g = speicher.gespraech(convId);
  final gTitel = g == null ? null : (g.istDm ? null : g.titel);
  final neutral = PushMeldung(
    convId: convId,
    titel: notfall ? '🚨 NOTFALL' : (gTitel ?? 'Rosenweg Messenger'),
    text: notfall ? 'Notfall – bitte den Messenger öffnen und bestätigen.' : 'Neue Nachricht',
    notfall: notfall,
    chat: gTitel,
    antworten: g != null && !g.istKanal,
    konto: eigeneId,
  );
  try {
    final s = await api.verlauf(convId, seit: msgId == null ? null : max(0, msgId - 1), limit: 5);
    if (s.nachrichten.isEmpty) return neutral;
    final n = s.nachrichten.firstWhere((x) => x.serverId == msgId, orElse: () => s.nachrichten.last);
    if (n.geloescht) return null;
    if (n.senderId == eigeneId && typ == 'nachricht') return null;
    var text = n.text;
    Map<String, dynamic>? medien = n.medien;
    if (n.chiffrat != null && text == null && g != null) {
      final k = await entschluesseln(g, n);
      final m = medienAusKlartext(k);
      if (m != null) {
        text = m.text;
        medien = m.medien;
      } else {
        text = k;
      }
      if (k == null) text = 'Neue verschlüsselte Nachricht';
    }
    if (medien != null) {
      final art = medien['mtype'] == 'image' ? '📷 Foto' : '📄 ${medien['filename'] ?? 'Datei'}';
      text = (text == null || text.isEmpty) ? art : '$art $text';
    }
    final p = speicher.personen[n.senderId]?.anzeige ?? (n.senderId == 'system' ? 'Rosenweg' : 'Jemand');
    if (n.istEntwarnungImNotfall) {
      return PushMeldung(convId: convId, titel: 'Entwarnung · $p', text: _kurz(text ?? 'Entwarnung', 140), entwarnung: true);
    }
    final titel = notfall ? '🚨 NOTFALL · $p' : (gTitel == null ? p : '$p · $gTitel');
    return PushMeldung(
      convId: convId,
      titel: _kurz(titel, 80),
      text: _kurz(text ?? 'Neue Nachricht', 140),
      notfall: notfall || n.alarmiert,
      absender: p,
      chat: gTitel,
      nachricht: n.clientMsgId,
      zeit: n.zeit,
      // Kanaele: nur bestimmte Personen schreiben – dort kein „Antworten“
      antworten: g != null && !g.istKanal,
      konto: eigeneId,
    );
  } catch (_) {
    return neutral;
  }
}
