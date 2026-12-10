// SPDX-License-Identifier: GPL-3.0-or-later
/// Kurze Engine ohne Fenster fuer den Notfall-Alarm (Android, Einstieg
/// `notfallHintergrund` in main.dart, gestartet von NotfallKanal.kt), wenn
/// weder die App noch der Vordergrund-Dienst laeuft:
///
///  1. FCM-Alarm: den Text der Notfall-Nachricht holen (FCM bringt nur
///     Kennungen) – derselbe Weg wie fuer Meldungen aus FCM (`pushAuswerten`).
///  0. Vor einer Wiederholung des Alarms: beim Server fragen, ob die Person
///     schon auf einem anderen Geraet bestaetigt hat (oder entwarnt ist) –
///     dann Alarm aus (`GET /api/notfall/stand`).
///  2. „Verstanden“: die Lesebestaetigungen aus der Warteschlange senden –
///     derselbe Weg wie die App (MQTT `receipt/<conv>/<uid>`, Stand `read`),
///     mit eigener Client-ID `ntf_<geraet>`, damit die App-Verbindung nicht
///     verdraengt wird. Was nicht hinausgeht, bleibt in der Warteschlange.
library;

import 'dart:math';

import 'package:rosenweg_basis/rosenweg_basis.dart' show Protokoll, RosenwegApp;

import '../messenger/aufbau.dart';
import '../messenger/mqtt/transport.dart';
import '../messenger/protokoll.dart';
import '../messenger/store_api.dart';
import 'notfall_android.dart';

Future<void> notfallImHintergrund(RosenwegApp app, {required bool geteilt}) async {
  final a = await NotfallAndroid.auftrag();
  final p = a.pruefen;
  if (p != null) {
    // Vor der Wiederholung: schon auf einem anderen Geraet bestaetigt oder entwarnt?
    try {
      await notfallStandPruefen(MessengerTeile(app, geteilt: geteilt).api, p).timeout(const Duration(seconds: 20));
    } catch (e) {
      Protokoll.schreiben('Notfall: Stand prüfen', e);
    }
  }
  final t = a.text;
  if (t != null) {
    try {
      final m = await pushAuswerten(app, t, geteilt: geteilt).timeout(const Duration(seconds: 20));
      if (m != null && m.notfall) {
        await NotfallAndroid.textSetzen(convId: m.convId, titel: m.titel.replaceFirst(RegExp(r'^🚨 NOTFALL( · )?'), ''), text: m.text);
      }
    } catch (e) {
      Protokoll.schreiben('Notfall: Text holen', e);
    }
  }
  if (a.quittungen.isNotEmpty) {
    await notfallQuittungenSenden(app, a.quittungen, geteilt: geteilt, erledigt: NotfallAndroid.erledigt)
        .timeout(const Duration(seconds: 60), onTimeout: () => Protokoll.schreiben('Notfall: Bestätigung – Zeit um'));
  }
}

/// Lesebestaetigungen ohne MessengerDienst senden (eigene kurze MQTT-Verbindung).
Future<void> notfallQuittungenSenden(
  RosenwegApp app,
  List<NotfallQuittung> liste, {
  required bool geteilt,
  required Future<void> Function(String schluessel) erledigt,
  MessengerTransport? transport,
}) async {
  final t = MessengerTeile(app, geteilt: geteilt);
  final k = await t.zugang.holen();
  final id = await geraeteId(t.geheim);
  final m = await t.api.mqttToken(id);
  final tr = transport ?? MqttClientTransport();
  await tr.verbinden(MqttVerbindungsDaten(
    kennung: 'ntf_$id',
    benutzer: m.benutzer,
    passwort: m.passwort,
    // wie die App (der Broker erlaubt nur eigene Topics); die App laeuft hier nicht
    willTopic: Topics.presence(k.userId),
    willText: presenceNutzlast(false),
  ));
  try {
    for (final q in liste) {
      final cmid = q.clientMsgId ?? await _clientMsgId(t.api, q.convId, q.serverId);
      if (cmid == null) {
        await erledigt(q.schluessel); // Nachricht nicht (mehr) zu finden: nichts zu bestaetigen
        continue;
      }
      if (tr.senden(Topics.quittung(q.convId, k.userId), quittungsNutzlast(cmid, gelesen: true))) {
        await erledigt(q.schluessel);
      }
    }
    // QoS 1: kurz warten, damit der Broker die Bestaetigungen hat
    await Future<void>.delayed(const Duration(seconds: 2));
  } finally {
    await tr.trennen();
  }
}

Future<String?> _clientMsgId(StoreApi api, String convId, int? serverId) async {
  if (serverId == null) return null;
  final s = await api.verlauf(convId, seit: max(0, serverId - 1), limit: 5);
  for (final n in s.nachrichten) {
    if (n.serverId == serverId) return n.clientMsgId;
  }
  return null;
}
