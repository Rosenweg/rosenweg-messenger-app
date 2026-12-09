// SPDX-License-Identifier: GPL-3.0-or-later
/// MQTT ueber WSS (`wss://mqtt.rosenweg4303.ch/mqtt`), wie die Kotlin-App
/// (RwMqttClient) und die PWA (mqtt.js): Benutzername `msg-<uid>[-z<mz>]`,
/// Passwort = MQTT-JWT, saubere Sitzung, Will `presence/<uid>` offline
/// (retained). Wiederverbinden und Token-Erneuerung macht der
/// [MessengerDienst], nicht dieser Transport (eine Stelle fuer Backoff).
///
/// Die Schnittstelle [MessengerTransport] erlaubt in Stufe 1c einen
/// Transport im Android-Vordergrund-Dienst und in Tests die Attrappe.
library;

import 'dart:async';
import 'dart:convert';

import 'package:mqtt_client/mqtt_client.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart' show Protokoll;

import 'fabrik.dart';

/// Eine empfangene Nachricht.
class MqttEingang {
  const MqttEingang(this.topic, this.text, {this.behalten = false});
  final String topic;
  final String text;

  /// retained (kam beim Abonnieren, z. B. `sys/crisis`, `presence/…`).
  final bool behalten;
}

/// Alles fuer eine Verbindung.
class MqttVerbindungsDaten {
  const MqttVerbindungsDaten({
    required this.kennung,
    required this.benutzer,
    required this.passwort,
    required this.willTopic,
    required this.willText,
    this.adresse = standardAdresse,
    this.port = 443,
    this.lebenszeichen = const Duration(seconds: 30),
  });

  static const standardAdresse = 'wss://mqtt.rosenweg4303.ch/mqtt';
  final String adresse;
  final int port;

  /// Client-ID, z. B. `app_<deviceId>`.
  final String kennung;
  final String benutzer;
  final String passwort;
  final String willTopic;
  final String willText;
  final Duration lebenszeichen;
}

/// Broker lehnt die Anmeldung ab (CONNACK 4/5): neues Token holen.
class MqttAbgelehnt implements Exception {
  MqttAbgelehnt(this.grund);
  final String grund;
  @override
  String toString() => 'Broker lehnt ab: $grund';
}

abstract class MessengerTransport {
  Stream<MqttEingang> get eingang;

  /// Meldet eine verlorene Verbindung (nicht nach [trennen]).
  Stream<void> get verloren;
  bool get verbunden;

  /// Verbinden; wirft [MqttAbgelehnt] oder andere Fehler (nicht erreichbar).
  Future<void> verbinden(MqttVerbindungsDaten d);

  /// Topic → QoS.
  void abonnieren(Map<String, int> topics);
  void abbestellen(Iterable<String> topics);

  /// false = nicht verbunden, nichts gesendet.
  bool senden(String topic, String text, {int qos = 1, bool behalten = false});
  Future<void> trennen();
}

/// Echter Transport mit mqtt_client.
class MqttClientTransport implements MessengerTransport {
  MqttClient? _c;
  StreamSubscription<List<MqttReceivedMessage<MqttMessage>>>? _abo;
  final _eingang = StreamController<MqttEingang>.broadcast();
  final _verloren = StreamController<void>.broadcast();
  var _absichtlich = false;

  @override
  Stream<MqttEingang> get eingang => _eingang.stream;
  @override
  Stream<void> get verloren => _verloren.stream;

  @override
  bool get verbunden => _c?.connectionStatus?.state == MqttConnectionState.connected;

  @override
  Future<void> verbinden(MqttVerbindungsDaten d) async {
    await trennen();
    _absichtlich = false;
    final c = mqttClientErzeugen(d.adresse, d.kennung, d.port);
    c.setProtocolV311();
    c.logging(on: false);
    c.keepAlivePeriod = d.lebenszeichen.inSeconds;
    c.connectTimeoutPeriod = 15000;
    c.autoReconnect = false;
    c.connectionMessage = MqttConnectMessage()
        .withClientIdentifier(d.kennung)
        .startClean()
        .withWillTopic(d.willTopic)
        .withWillMessage(d.willText)
        .withWillQos(MqttQos.atLeastOnce)
        .withWillRetain()
        .authenticateAs(d.benutzer, d.passwort);
    c.onDisconnected = () {
      if (!_absichtlich && identical(_c, c)) _verloren.add(null);
    };
    c.onSubscribeFail = (t) => Protokoll.schreiben('MQTT: Abo abgelehnt: $t');
    _c = c;
    try {
      final s = await c.connect();
      if (s?.state != MqttConnectionState.connected) throw MqttAbgelehnt('${s?.returnCode}');
    } on NoConnectionException catch (e) {
      _c = null;
      final t = '$e';
      if (t.contains('notAuthorized') || t.contains('badUsernameOrPassword')) throw MqttAbgelehnt('Zugang abgelehnt');
      rethrow;
    } catch (_) {
      _c = null;
      rethrow;
    }
    _abo = c.updates?.listen((liste) {
      for (final m in liste) {
        final p = m.payload;
        if (p is! MqttPublishMessage) continue;
        final text = utf8.decode(p.payload.message.toList(), allowMalformed: true);
        _eingang.add(MqttEingang(m.topic, text, behalten: p.header?.retain ?? false));
      }
    });
  }

  @override
  void abonnieren(Map<String, int> topics) {
    final c = _c;
    if (c == null || !verbunden) return;
    topics.forEach((t, q) => c.subscribe(t, q >= 1 ? MqttQos.atLeastOnce : MqttQos.atMostOnce));
  }

  @override
  void abbestellen(Iterable<String> topics) {
    final c = _c;
    if (c == null || !verbunden) return;
    for (final t in topics) {
      c.unsubscribe(t);
    }
  }

  @override
  bool senden(String topic, String text, {int qos = 1, bool behalten = false}) {
    final c = _c;
    if (c == null || !verbunden) return false;
    final b = MqttClientPayloadBuilder()..addUTF8String(text);
    try {
      c.publishMessage(topic, qos >= 1 ? MqttQos.atLeastOnce : MqttQos.atMostOnce, b.payload!, retain: behalten);
      return true;
    } catch (e) {
      Protokoll.schreiben('MQTT: senden ging nicht', e);
      return false;
    }
  }

  @override
  Future<void> trennen() async {
    _absichtlich = true;
    await _abo?.cancel();
    _abo = null;
    final c = _c;
    _c = null;
    if (c != null) {
      try {
        c.disconnect();
      } catch (_) {}
    }
  }
}
