// SPDX-License-Identifier: GPL-3.0-or-later
/// Notfall-Alarm auf Android in Kotlin (android/.../notfall/): Sirene, Vollbild
/// ueber dem Sperrbildschirm, Vibration, Wiederholung alle 2 min ueber den
/// AlarmManager (hoechstens 60 min), auch bei geschlossener App. FCM loest ihn
/// direkt in Kotlin aus; Dart (offene App, Vordergrund-Dienst) meldet Notfaelle
/// aus MQTT, Entwarnungen und Bestaetigungen. Doppelte Ausloesungen (FCM und
/// MQTT) fasst Kotlin zusammen.
///
/// „Verstanden“ auf dem Vollbild legt die Lesebestaetigung in eine
/// Warteschlange; [NotfallBruecke] sendet sie ueber den MessengerDienst, sonst
/// die Hintergrund-Engine (`notfallHintergrund` in main.dart).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart' show Protokoll;

import '../messenger/dienst.dart';
import '../messenger/notfall_stand.dart';
import '../messenger/protokoll.dart';
import '../messenger/store_api.dart';

/// Was die Hinweise vom Alarm in Kotlin brauchen (Tests: Attrappe).
abstract class NotfallNativ {
  /// true = alarmiert oder zum offenen Alarm gelegt.
  Future<bool> ausloesen(Gespraech g, Nachricht n, String absender);
  /// Entwarnung im Kanal `notfall` ([zeit] der Nachricht, wenn bekannt).
  Future<void> entwarnung({DateTime? zeit});

  /// Bestaetigt (Fenster in der App, eigene Lesebestaetigung von einem anderen Geraet).
  Future<void> quittiert(String convId, {String? clientMsgId});

  /// Schon bestaetigt oder entwarnt (dann nicht nochmals alarmieren)?
  Future<bool> istBekannt(Gespraech g, Nachricht n);
}

/// Offener Alarm, dessen Stand beim Server zu pruefen ist (vor einer Wiederholung):
/// [start] des Alarms und alle seine Schluessel (`c:<clientMsgId>`, `s:<serverId>`).
typedef NotfallPruefung = ({String convId, int start, List<String> schluessel});

/// Rueckweg nach Kotlin (`standErledigt`): dieselben Werte plus die bestaetigten Schluessel.
typedef NotfallStandMelden = Future<bool> Function(NotfallPruefung p, List<String> bestaetigt);

/// Beim Server nachfragen, je Schluessel. Nur wenn ALLE erledigt sind (bestaetigt auf einem
/// anderen Geraet, entwarnt, geloescht, abgelaufen), geht die Antwort an Kotlin; Kotlin prueft
/// sie nochmals gegen den offenen Alarm (start, Schluessel, Frist) und stillt nur dann.
/// Unbrauchbare Schluessel (leer, `c:null`) zaehlen nie als bestaetigt.
/// -> true = Kotlin hat den Alarm gestillt.
Future<bool> notfallStandPruefen(StoreApi api, NotfallPruefung p, {NotfallStandMelden? melden}) async {
  if (p.schluessel.isEmpty) return false;
  final bestaetigt = <String>[];
  for (final k in p.schluessel) {
    final cmid = k.startsWith('c:') && k.length > 2 && k != 'c:null' ? k.substring(2) : null;
    final sid = k.startsWith('s:') ? int.tryParse(k.substring(2)) : null;
    if (cmid == null && sid == null) return false;
    if (!await notfallErledigt(api, convId: p.convId, clientMsgId: cmid, serverId: sid)) return false;
    bestaetigt.add(k);
  }
  return (melden ?? NotfallAndroid.standErledigt)(p, bestaetigt);
}

/// Eine Lesebestaetigung aus der Warteschlange.
typedef NotfallQuittung = ({String schluessel, String convId, String? clientMsgId, int? serverId});

class NotfallAndroid implements NotfallNativ {
  const NotfallAndroid();

  static const kanal = MethodChannel('ch.rosenweg4303.messenger/notfall');

  static bool get moeglich => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<T?> _rufen<T>(String m, [Object? a]) async {
    if (!moeglich) return null;
    try {
      return await kanal.invokeMethod<T>(m, a);
    } on MissingPluginException {
      return null;
    } catch (e) {
      Protokoll.schreiben('Notfall: $m', e);
      return null;
    }
  }

  @override
  Future<bool> ausloesen(Gespraech g, Nachricht n, String absender) async =>
      await _rufen<bool>('ausloesen', {
        'convId': g.id,
        'clientMsgId': n.clientMsgId.startsWith('l_') ? null : n.clientMsgId,
        'serverId': n.serverId,
        'titel': g.istDm ? '' : (g.titel ?? ''),
        'absender': absender,
        'text': n.vorschau,
        'zeit': n.zeit.millisecondsSinceEpoch,
      }) ??
      false;

  @override
  Future<void> entwarnung({DateTime? zeit}) =>
      _rufen<bool>('entwarnung', {'convId': notfallKanal, 'zeit': zeit?.millisecondsSinceEpoch ?? 0});

  @override
  Future<void> quittiert(String convId, {String? clientMsgId}) =>
      _rufen<bool>('quittiert', {'convId': convId, 'clientMsgId': clientMsgId});

  @override
  Future<bool> istBekannt(Gespraech g, Nachricht n) async =>
      await _rufen<bool>('istBekannt', {
        'convId': g.id,
        'clientMsgId': n.clientMsgId.startsWith('l_') ? null : n.clientMsgId,
        'serverId': n.serverId,
      }) ??
      false;

  /// Diese Engine kann Bestaetigungen senden (MessengerDienst laeuft) bzw. nicht mehr.
  static Future<void> bereit(bool ja) => _rufen<bool>(ja ? 'bereit' : 'weg');

  static Future<List<NotfallQuittung>> ausstehend() async => _quittungen(await _rufen<List<Object?>>('ausstehend'));

  static List<NotfallQuittung> _quittungen(List<Object?>? l) => [
        for (final m in l ?? const <Object?>[])
          if (m is Map)
            (
              schluessel: '${m['schluessel']}',
              convId: '${m['convId']}',
              clientMsgId: m['clientMsgId'] as String?,
              serverId: (m['serverId'] as num?)?.toInt(),
            ),
      ];

  static Future<void> erledigt(String schluessel) => _rufen<bool>('erledigt', {'schluessel': schluessel});

  /// Hintergrund-Engine: was zu tun ist (Stand pruefen, Text holen, Bestaetigungen senden).
  static Future<({Map<String, dynamic>? text, List<NotfallQuittung> quittungen, NotfallPruefung? pruefen})> auftrag() async {
    final m = await _rufen<Map<Object?, Object?>>('auftrag');
    final t = m?['text'];
    return (
      text: t is Map ? {for (final e in t.entries) '${e.key}': e.value} : null,
      quittungen: _quittungen(m?['quittungen'] as List<Object?>?),
      pruefen: pruefungAus(m?['pruefen']),
    );
  }

  /// Auftrag „Stand pruefen“ aus Kotlin (`{convId, start, schluessel}`); unvollstaendig → null.
  static NotfallPruefung? pruefungAus(Object? p) {
    if (p is! Map || p['convId'] is! String || (p['convId'] as String).isEmpty) return null;
    final start = p['start'];
    final s = p['schluessel'];
    if (start is! num || s is! List || s.isEmpty || s.any((k) => k is! String)) return null;
    return (convId: p['convId'] as String, start: start.toInt(), schluessel: s.cast<String>().toList());
  }

  /// Antwort an Kotlin; Kotlin entscheidet (NotfallStand.darfStillen). -> gestillt?
  static Future<bool> standErledigt(NotfallPruefung p, List<String> bestaetigt) async =>
      await _rufen<bool>('standErledigt', {
        'convId': p.convId,
        'start': p.start,
        'schluessel': p.schluessel,
        'bestaetigt': bestaetigt,
      }) ??
      false;

  static Future<void> textSetzen({required String convId, required String titel, required String text}) =>
      _rufen<bool>('text', {'convId': convId, 'titel': titel, 'absender': '', 'text': text});

  static Future<void> fertig() => _rufen<bool>('fertig');

  /// Abmelden: Alarm aus, Warteschlange leer.
  static Future<void> abmelden() => _rufen<bool>('abmelden');

  // ── Freigaben (Einstellungen) ──

  /// meldungen, nichtStoeren, vollbild, wecker, akku → erteilt?
  static Future<Map<String, bool>> rechte() async {
    final m = await _rufen<Map<Object?, Object?>>('rechte');
    return {for (final e in (m ?? const {}).entries) '${e.key}': e.value == true};
  }

  static Future<bool> rechtOeffnen(String recht) async => await _rufen<bool>('rechtOeffnen', {'recht': recht}) ?? false;
}

/// Verbindet einen [MessengerDienst] (App oder Vordergrund-Dienst) mit dem
/// Alarm in Kotlin: sendet die Warteschlange der Lesebestaetigungen, sobald
/// Kotlin darum bittet oder der Dienst (wieder) verbunden ist.
class NotfallBruecke {
  NotfallBruecke(this.dienst);
  final MessengerDienst dienst;
  var _live = false;
  var _sendet = false;

  void anmelden() {
    if (!NotfallAndroid.moeglich) return;
    NotfallAndroid.kanal.setMethodCallHandler((c) async {
      if (c.method == 'quittungenSenden') unawaited(senden());
      if (c.method == 'standPruefen') {
        final p = NotfallAndroid.pruefungAus(c.arguments);
        if (p != null) unawaited(notfallStandPruefen(dienst.api, p));
      }
      return null;
    });
    dienst.addListener(_stand);
    unawaited(NotfallAndroid.bereit(true));
    _stand();
  }

  void abmelden() {
    if (!NotfallAndroid.moeglich) return;
    dienst.removeListener(_stand);
    NotfallAndroid.kanal.setMethodCallHandler(null);
    unawaited(NotfallAndroid.bereit(false));
  }

  void _stand() {
    final live = dienst.stand == DienstStand.live;
    if (live && !_live) unawaited(senden());
    _live = live;
  }

  Future<void> senden() async {
    if (_sendet || dienst.stand != DienstStand.live) return;
    _sendet = true;
    try {
      for (final q in await NotfallAndroid.ausstehend()) {
        final ok = await dienst.notfallQuittieren(q.convId, clientMsgId: q.clientMsgId, serverId: q.serverId);
        if (ok) await NotfallAndroid.erledigt(q.schluessel);
      }
    } catch (e) {
      Protokoll.schreiben('Notfall: Bestätigung senden', e);
    } finally {
      _sendet = false;
    }
  }
}
