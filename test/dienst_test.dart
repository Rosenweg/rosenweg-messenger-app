// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/messenger/ablage/ablage.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/dienst.dart';
import 'package:rosenweg_messenger_app/messenger/erweiterungen.dart';
import 'package:rosenweg_messenger_app/messenger/mqtt/transport.dart';
import 'package:rosenweg_messenger_app/messenger/protokoll.dart';
import 'package:rosenweg_messenger_app/messenger/speicher.dart';
import 'package:rosenweg_messenger_app/messenger/zugang.dart';

class ZaehlHinweise extends StilleHinweise {
  final ereignisse = <String>[];
  @override
  void neueNachricht(Gespraech g, Nachricht n, String absender, {required bool imOffenenChat}) =>
      ereignisse.add('neu ${g.id} $absender');
  @override
  void notfall(Gespraech g, Nachricht n, String absender) => ereignisse.add('notfall');
  @override
  void ankuendigung(Gespraech g, Nachricht n, String absender) => ereignisse.add('ankuendigung');
  @override
  void entwarnung() => ereignisse.add('entwarnung');
  @override
  void krise(bool aktiv) => ereignisse.add('krise $aktiv');
}

Future<void> warten([int ms = 20]) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  late AttrappeServer server;
  late AttrappeZugang zugang;
  late AttrappeStore store;
  late AttrappeBroker broker;
  late ZaehlHinweise hinweise;
  late MessengerDienst d;
  var widerrufen = 0;

  MessengerDienst bauen({Duration? antwort, bool selbst = true, Future<bool> Function(Gespraech g, Nachricht n)? bekannt}) {
    server = AttrappeServer(antwortVerzoegerung: antwort);
    zugang = AttrappeZugang();
    store = AttrappeStore(server);
    broker = AttrappeBroker(server);
    hinweise = ZaehlHinweise();
    return d = MessengerDienst(
      zugang: zugang,
      api: store,
      transport: broker,
      speicher: NachrichtenSpeicher(SpeicherAblage()),
      geraetId: () async => 'dev_test',
      hinweise: hinweise,
      notfallWiederholung: const Duration(milliseconds: 30),
      notfallSelbstWiederholen: selbst,
      notfallBekannt: bekannt,
      onWiderrufen: () async => widerrufen++,
    );
  }

  tearDown(() => d.dispose());

  test('Start: Gespraeche, MQTT mit Will und Presence, Abos, Verlauf, Zustellbestaetigungen', () async {
    bauen();
    await d.starten();
    await warten();
    expect(d.stand, DienstStand.live);
    expect(broker.zuletzt!.benutzer, 'msg-7');
    expect(broker.zuletzt!.kennung, 'app_dev_test');
    expect(broker.zuletzt!.willTopic, 'presence/7');
    expect(jsonDecode(broker.zuletzt!.willText), containsPair('online', false));
    final presence = broker.gesendet.firstWhere((s) => s.topic == 'presence/7');
    expect(presence.behalten, isTrue);
    expect(broker.abos, containsAll(['sys/crisis', 'presence/#', 'inbox/7', 'group/bewohner/msg/#', 'receipt/bewohner/#']));
    expect(d.gespraeche.map((g) => g.id), containsAll(['notfall', 'allgemein', 'bewohner', 'grp-velokeller']));
    expect(d.nachrichten('bewohner'), hasLength(3));
    // fremde Nachrichten: einmal "zugestellt"
    final rc = broker.gesendet.where((s) => s.topic.startsWith('receipt/bewohner/7')).toList();
    expect(rc, hasLength(2));
    expect(rc.every((s) => (jsonDecode(s.text) as Map)['state'] == 'delivered'), isTrue);
    expect(d.name('11'), 'Hans Beispiel');
    expect(d.name('7'), 'Erika Muster');
    expect(d.name('system'), 'Rosenweg');
    expect(d.titel(d.speicher.gespraech('dm-0123456789abcdef0123')!), 'Lena Probst');
  });

  test('Oeffnen meldet gelesen (Bestaetigung und Gelesen-Stand)', () async {
    bauen();
    await d.starten();
    await warten();
    broker.gesendet.clear();
    await d.oeffnen('bewohner');
    final rc = broker.gesendet.where((s) => s.topic == 'receipt/bewohner/7').toList();
    expect(rc.map((s) => (jsonDecode(s.text) as Map)['state']).toSet(), {'read'});
    await warten(1700);
    expect(store.aufrufe, contains('gelesen bewohner'));
  });

  test('Senden: eigenes Topic, Echo = gesendet, Bestaetigungen = gelesen', () async {
    bauen(antwort: const Duration(milliseconds: 20));
    await d.starten();
    await warten();
    final n = await d.senden('bewohner', '  Hallo zusammen ');
    final s = broker.gesendet.lastWhere((s) => s.topic.contains('/msg/'));
    expect(s.topic, 'group/bewohner/msg/7');
    final p = jsonDecode(s.text) as Map;
    expect(p['body'], 'Hallo zusammen');
    expect(p['clientMsgId'], n.clientMsgId);
    await warten();
    expect(n.quittung!.stufe, isNot(Haekchen.unterwegs));
    await warten(120);
    expect(n.quittung!.stufe, Haekchen.gelesen);
  });

  test('Antwort: Vorschau mit, im Kanal ohne Schreibrecht kein Senden', () async {
    bauen();
    await d.starten();
    await warten();
    await d.senden('bewohner', 'Ja', antwort: const Antwort(clientMsgId: 'c0', senderId: '11', vorschau: 'Frage?'));
    final p = jsonDecode(broker.gesendet.lastWhere((s) => s.topic.contains('/msg/')).text) as Map;
    expect(p['replyTo'], {'clientMsgId': 'c0', 'senderId': '11', 'preview': 'Frage?'});
    expect(d.senden('allgemein', 'darf nicht'), throwsStateError);
  });

  test('Ohne Verbindung: Ausgang, beim Verbinden gesendet', () async {
    bauen();
    await d.starten();
    await warten();
    broker.abreissen();
    await warten();
    expect(d.stand, DienstStand.getrennt);
    final n = await d.senden('bewohner', 'offline geschrieben');
    expect(n.ausstehend, isTrue);
    await d.neuVerbinden(erzwingen: true);
    await warten();
    expect(d.stand, DienstStand.live);
    expect(n.ausstehend, isFalse);
    expect(broker.gesendet.any((s) => s.text.contains('offline geschrieben')), isTrue);
  });

  test('Live: fremde Nachricht zaehlt ungelesen und meldet zugestellt', () async {
    bauen();
    await d.starten();
    await warten();
    broker.vonAussen('group/grp-velokeller/msg/13', jsonEncode({'clientMsgId': 'c_9_x', 'ts': DateTime.now().millisecondsSinceEpoch, 'body': 'Kommst du?'}));
    await warten();
    final g = d.speicher.gespraech('grp-velokeller')!;
    expect(g.ungelesen, 2);
    expect(hinweise.ereignisse, contains('neu grp-velokeller Rolf Muster'));
    expect(broker.gesendet.any((s) => s.topic == 'receipt/grp-velokeller/7' && s.text.contains('c_9_x')), isTrue);
    expect(d.gespraeche.first.id, 'grp-velokeller');
    // anderes eigenes Geraet hat gelesen
    broker.vonAussen('inbox/7', jsonEncode({'type': 'read', 'convId': 'grp-velokeller', 'lastReadMsgId': 9}));
    await warten();
    expect(g.ungelesen, 0);
  });

  test('Notfall: Fenster, Wiederholung, Verstanden = Lesebestaetigung; Entwarnung', () async {
    bauen();
    await d.starten();
    await warten();
    broker.vonAussen('bcast/notfall/msg/11', jsonEncode({'clientMsgId': 'c_n_1', 'ts': DateTime.now().millisecondsSinceEpoch, 'body': 'Wasser im Keller!'}));
    await warten(100);
    expect(d.notfall?.nachricht.text, 'Wasser im Keller!');
    expect(hinweise.ereignisse.where((e) => e == 'notfall').length, greaterThan(1));
    // nicht still als gelesen gemeldet
    expect(broker.gesendet.any((s) => s.topic == 'receipt/notfall/7' && s.text.contains('"read"')), isFalse);
    d.notfallBestaetigen();
    expect(d.notfall, isNull);
    expect(broker.gesendet.any((s) => s.topic == 'receipt/notfall/7' && s.text.contains('"read"')), isTrue);

    broker.vonAussen('bcast/notfall/msg/11', jsonEncode({'clientMsgId': 'c_n_2', 'ts': DateTime.now().millisecondsSinceEpoch, 'body': 'Wieder'}));
    await warten();
    expect(d.notfall, isNotNull);
    broker.vonAussen('bcast/notfall/msg/11', jsonEncode({'clientMsgId': 'c_n_3', 'ts': DateTime.now().millisecondsSinceEpoch, 'body': 'Entwarnung'}));
    await warten();
    expect(d.notfall, isNull);
    expect(hinweise.ereignisse, contains('entwarnung'));
  });

  test('Notfall Android: Wiederholung in Kotlin, eigene Lesebestaetigung beendet, Verstanden aus Kotlin', () async {
    bauen(selbst: false);
    await d.starten();
    await warten();
    String jetzt() => '${DateTime.now().millisecondsSinceEpoch}';
    broker.vonAussen('bcast/notfall/msg/11', '{"clientMsgId":"c_n_9","ts":${jetzt()},"body":"Rauch im Treppenhaus"}');
    await warten(100);
    expect(d.notfall?.nachricht.text, 'Rauch im Treppenhaus');
    // kein Dart-Timer: nur einmal gemeldet (Kotlin wiederholt)
    expect(hinweise.ereignisse.where((e) => e == 'notfall').length, 1);
    // ein anderes eigenes Geraet hat „Verstanden“ getippt
    broker.vonAussen('receipt/notfall/7', '{"msgId":"c_n_9","state":"read","ts":${jetzt()}}');
    await warten();
    expect(d.notfall, isNull);

    broker.vonAussen('bcast/notfall/msg/11', '{"clientMsgId":"c_n_10","ts":${jetzt()},"body":"Wasser"}');
    await warten();
    expect(d.notfall, isNotNull);
    // „Verstanden“ auf dem Android-Vollbild: Bestaetigung aus der Warteschlange
    expect(await d.notfallQuittieren('notfall', clientMsgId: 'c_n_10'), isTrue);
    expect(d.notfall, isNull);
    expect(broker.gesendet.any((s) => s.topic == 'receipt/notfall/7' && s.text.contains('c_n_10') && s.text.contains('"read"')), isTrue);
    // unbekannte Nachricht: nichts zu tun, aus der Warteschlange
    expect(await d.notfallQuittieren('notfall', clientMsgId: 'gibt_es_nicht'), isTrue);
  });

  test('Notfall schon in Kotlin bestaetigt: kein Fenster', () async {
    bauen(selbst: false, bekannt: (g, n) async => n.clientMsgId == 'c_n_alt');
    await d.starten();
    await warten();
    broker.vonAussen('bcast/notfall/msg/11', '{"clientMsgId":"c_n_alt","ts":${DateTime.now().millisecondsSinceEpoch},"body":"Feuer"}');
    await warten();
    expect(d.notfall, isNull);
    expect(hinweise.ereignisse, isNot(contains('notfall')));
  });

  test('Ankuendigung und Krisenmodus', () async {
    bauen();
    await d.starten();
    await warten();
    broker.vonAussen('bcast/allgemein/msg/11', jsonEncode({'clientMsgId': 'c_a', 'ts': DateTime.now().millisecondsSinceEpoch, 'body': 'Versammlung'}));
    await warten();
    expect(d.ankuendigung?.nachricht.text, 'Versammlung');
    expect(d.notfall, isNull);
    broker.vonAussen('sys/crisis', '{"active":true}', retain: true);
    await warten();
    expect(d.krise, isTrue);
    expect(hinweise.ereignisse, contains('krise true'));
  });

  test('Control: Reaktion, Bearbeiten, Loeschen', () async {
    bauen();
    await d.starten();
    await warten();
    final cmid = d.nachrichten('bewohner').first.clientMsgId;
    broker.vonAussen('control/bewohner', jsonEncode({'type': 'reaction', 'clientMsgId': cmid, 'userId': '12', 'emoji': '👍', 'op': 'add'}));
    broker.vonAussen('control/bewohner', jsonEncode({'type': 'edit', 'clientMsgId': cmid, 'body': 'geaendert', 'editedAt': 1}));
    await warten();
    var n = d.nachrichten('bewohner').first;
    expect(n.reaktionen['👍'], {'12'});
    expect(n.text, 'geaendert');
    expect(n.bearbeitet, isNotNull);
    broker.vonAussen('control/bewohner', jsonEncode({'type': 'delete', 'clientMsgId': cmid}));
    await warten();
    n = d.nachrichten('bewohner').first;
    expect(n.geloescht, isTrue);
    expect(n.text, isNull);
  });

  test('Eigene Aktionen gehen an die REST-API', () async {
    bauen();
    await d.starten();
    await warten();
    final mein = d.nachrichten('bewohner').firstWhere((n) => n.senderId == '7');
    final g = d.speicher.gespraech('bewohner')!;
    expect(d.darfBearbeiten(g, mein), isTrue);
    await d.reagieren('bewohner', mein.clientMsgId, '❤️');
    expect(mein.reaktionen['❤️'], {'7'});
    await d.reagieren('bewohner', mein.clientMsgId, '❤️');
    expect(mein.reaktionen['❤️'], isNull);
    await d.bearbeiten('bewohner', mein.clientMsgId, 'neu');
    await d.loeschen('bewohner', mein.clientMsgId);
    expect(store.aufrufe.where((a) => a.startsWith('reagieren')), hasLength(2));
    expect(store.aufrufe, contains('bearbeiten ${mein.clientMsgId}'));
    expect(store.aufrufe, contains('loeschen ${mein.clientMsgId}'));
    final fremd = d.nachrichten('bewohner').firstWhere((n) => n.senderId == '11');
    expect(d.darfLoeschen(g, fremd), isFalse);
    expect(d.darfBearbeiten(g, fremd), isFalse);
  });

  test('Inbox "Gespraeche geaendert": neu verbinden mit neuem Token', () async {
    bauen();
    await d.starten();
    await warten();
    final vorher = store.aufrufe.where((a) => a == 'token').length;
    broker.vonAussen('inbox/7', jsonEncode({'type': 'conversations', 'action': 'added', 'convId': 'grp-neu'}));
    await warten(1700);
    expect(store.aufrufe.where((a) => a == 'token').length, vorher + 1);
  });

  test('Widerrufen (401): Daten weg, App meldet ab', () async {
    bauen();
    await d.starten();
    await warten();
    widerrufen = 0;
    zugang.fehler = ZugangWiderrufen();
    await d.neuVerbinden(erzwingen: true);
    expect(d.stand, DienstStand.widerrufen);
    expect(d.speicher.gespraeche, isEmpty);
    expect(widerrufen, 1);
  });

  test('Broker lehnt zweimal ab: angehalten bis Neu verbinden', () async {
    bauen();
    broker.fehler = MqttAbgelehnt('5');
    await d.starten();
    expect(d.stand, DienstStand.getrennt);
    broker.fehler = MqttAbgelehnt('5');
    await d.neuVerbinden();
    expect(d.stand, DienstStand.abgelehnt);
    await d.neuVerbinden();
    expect(d.stand, DienstStand.live);
  });

  test('Kein Zugang am geteilten Telefon', () async {
    bauen();
    zugang.fehler = KeinZugang('Am Telefon ist niemand angemeldet.');
    await d.starten();
    expect(d.stand, DienstStand.keinZugang);
    expect(d.grund, 'Am Telefon ist niemand angemeldet.');
  });

  test('Abmelden: offline melden, Zugang weg, Daten weg', () async {
    bauen();
    await d.starten();
    await warten();
    await d.abmelden();
    expect(broker.gesendet.last.topic, 'presence/7');
    expect(jsonDecode(broker.gesendet.last.text), containsPair('online', false));
    expect(zugang.abgemeldet, isTrue);
    expect(d.speicher.gespraeche, isEmpty);
  });

  test('Abmelden am geteilten Telefon (Selbst-Loeschen): zu, nichts mehr geschrieben, auch nicht beim Schliessen', () async {
    bauen();
    final ablage = d.speicher.ablage as SpeicherAblage;
    await d.starten();
    await warten();
    expect(ablage.inhalt, isNotEmpty);
    await d.lokalBeenden();
    expect(d.stand, DienstStand.keinZugang);
    expect(d.eigeneId, isNull);
    expect(d.speicher.gespraeche, isEmpty);
    expect(zugang.abgemeldet, isTrue);
    // Kotlin loescht jetzt die Dateien; danach darf der Dienst nichts zurueckschreiben
    ablage.inhalt.clear();
    broker.vonAussen('group/bewohner/msg/x', jsonEncode({'id': 999, 'conversationId': 'bewohner', 'senderId': '12', 'text': 'spaet'}));
    await d.neuVerbinden();
    d.dispose();
    await warten();
    expect(ablage.inhalt, isEmpty);
    bauen(); // fuer tearDown
  });

  test('Tippen wird angezeigt und verschwindet', () async {
    bauen();
    await d.starten();
    await warten();
    broker.vonAussen('typing/bewohner', jsonEncode({'userId': '12', 'typing': true}));
    await warten();
    expect(d.tippen['bewohner'], {'12'});
    broker.vonAussen('typing/bewohner', jsonEncode({'userId': '12', 'typing': false}));
    await warten();
    expect(d.tippen['bewohner'], isEmpty);
  });

  test('Aeltere laden mit before', () async {
    bauen();
    for (var i = 0; i < 120; i++) {
      server.verlauf.add({
        'id': 1000 + i,
        'conv_id': 'allgemein',
        'sender_id': '11',
        'kind': 'bcast',
        'body': 'Nr $i',
        'client_msg_id': 'c_old_$i',
        'created_at': DateTime(2026, 1, 1).add(Duration(minutes: i)).toIso8601String(),
        'reactions': <Object>[],
      });
    }
    await d.starten();
    await warten();
    unawaited(d.oeffnen('allgemein'));
    await warten();
    final vorher = d.nachrichten('allgemein').length;
    expect(d.hatAeltere('allgemein'), isTrue);
    await d.aeltereLaden('allgemein');
    expect(d.nachrichten('allgemein').length, greaterThan(vorher));
    expect(store.aufrufe.any((a) => a.startsWith('verlauf allgemein  ')), isTrue);
  });
}
