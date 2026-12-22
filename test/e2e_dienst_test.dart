// SPDX-License-Identifier: GPL-3.0-or-later
// Stufe 1b: Direktnachrichten Ende-zu-Ende und Medien gegen die Attrappe.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/messenger/ablage/ablage.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/dienst.dart';
import 'package:rosenweg_messenger_app/messenger/e2e/dm.dart';
import 'package:rosenweg_messenger_app/messenger/e2e/geraete.dart';
import 'package:rosenweg_messenger_app/messenger/e2e/krypto.dart';
import 'package:rosenweg_messenger_app/messenger/speicher.dart';
import 'package:rosenweg_messenger_app/messenger/zugang.dart';

Future<void> warten([int ms = 50]) => Future<void>.delayed(Duration(milliseconds: ms));

const dmId = 'dm-0123456789abcdef0123';

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  late AttrappeServer server;
  late AttrappeStore store;
  late AttrappeBroker broker;
  late E2eDm e2e;
  late MessengerDienst d;

  Future<MessengerDienst> starten({AttrappeServer? s, String geraet = 'dev_test'}) async {
    server = s ?? AttrappeServer(antwortVerzoegerung: null);
    store = AttrappeStore(server);
    broker = AttrappeBroker(server);
    final ablage = SpeicherAblage();
    e2e = E2eDm(geheim: GeheimAblage.imSpeicher(), ablage: ablage, syncAbstand: const Duration(hours: 1));
    d = MessengerDienst(
      zugang: AttrappeZugang(),
      api: store,
      transport: broker,
      speicher: NachrichtenSpeicher(ablage),
      geraetId: () async => geraet,
      dm: e2e,
    );
    await d.starten();
    await warten(300);
    return d;
  }

  tearDown(() => d.dispose());

  test('Geraet meldet sich mit Schluessel und Signaturschluessel an', () async {
    await starten();
    final l = server.geraete['7']!;
    expect(l.single['device_id'], 'dev_test');
    expect(unb64(l.single['pubkey'] as String).length, 65);
    expect(e2e.eigenerFingerabdruck, fingerabdruck(l.single['pubkey'] as String));
  });

  test('DM: nur Chiffrat geht raus, Lena und eigene Geraete koennen lesen', () async {
    await starten();
    final n = await d.senden(dmId, 'Geheim 🌹');
    expect(n.text, 'Geheim 🌹');
    final p = jsonDecode(broker.gesendet.lastWhere((x) => x.topic.startsWith('dm/')).text) as Map;
    expect(p.containsKey('body'), isFalse);
    final ct = p['ciphertext'] as Map;
    expect((ct['perDevice'] as Map).keys, unorderedEquals(['dev_lena', 'dev_test']));
    expect(dmEntschluesseln(ct, server.lena, 'dev_lena'), 'Geheim 🌹');
  });

  test('DM von Lena wird entschluesselt, Antwort-Vorschau bleibt neutral', () async {
    await starten();
    broker.antworten(dmId, 'Hallo Erika');
    await warten(200);
    final l = await d.speicher.nachrichten(dmId);
    expect(l.last.text, 'Hallo Erika');
    expect(d.unlesbar(l.last), isFalse);
  });

  test('Gegenueber ohne Geraet: Senden wirft verstaendlich', () async {
    await starten();
    server.geraete.remove('12');
    await expectLater(d.senden(dmId, 'x'), throwsA(isA<KeinGegenueberGeraet>()));
  });

  test('Medien in Gruppen: Klartext hoch, Beschreibung lesbar', () async {
    await starten();
    final bytes = Uint8List.fromList(utf8.encode('PNG…'));
    final n = await d.medienSenden('bewohner', name: 'foto.png', bytes: bytes, typ: 'image/png', text: 'Schau');
    final p = jsonDecode(broker.gesendet.last.text) as Map;
    expect(p['body'], 'Schau');
    expect((p['media'] as Map)['mtype'], 'image');
    expect(server.medien.values.single.verschluesselt, isFalse);
    expect(await d.medienLaden(n.medien!), bytes);
  });

  test('Medien in DMs: Chiffrat hoch, Schluessel nur im E2E-Text', () async {
    await starten();
    final bytes = Uint8List.fromList(List.generate(5000, (i) => i % 256));
    await d.medienSenden(dmId, name: 'plan.pdf', bytes: bytes, typ: 'application/pdf');
    final p = jsonDecode(broker.gesendet.lastWhere((x) => x.topic.startsWith('dm/')).text) as Map;
    expect(p.containsKey('media'), isFalse);
    final hoch = server.medien.values.single;
    expect(hoch.verschluesselt, isTrue);
    expect(hoch.bytes, isNot(bytes));
    final klar = dmEntschluesseln(p['ciphertext'], server.lena, 'dev_lena');
    final m = medienAusKlartext(klar)!;
    expect(m.medien['filename'], 'plan.pdf');
    expect(bytesEntschluesseln(hoch.bytes, m.medien['key'] as String, m.medien['iv'] as String), bytes);
    // zweites Geraet laedt und entschluesselt selbst
    final d1 = d;
    await starten(s: server, geraet: 'dev_zwei');
    expect(await d.medienLaden(m.medien), bytes);
    d1.dispose();
  });

  test('Verlauf von einem anderen Geraet (Backfill) macht Alte lesbar', () async {
    final s = AttrappeServer(antwortVerzoegerung: null);
    final alt = P256Paar.neu();
    s.geraete['7'] = [
      {'device_id': 'dev_alt', 'pubkey': alt.oeffentlichB64, 'revoked_at': null, 'last_seen': null},
    ];
    // Nachricht nur fuer das alte Geraet
    final b = dmVerschluesseln('Von früher', [(deviceId: 'dev_alt', pubkey: alt.oeffentlichB64)]);
    s.verlauf.add({
      'id': 99, 'conv_id': dmId, 'sender_id': '12', 'kind': 'dm', 'body': null, 'ciphertext': b,
      'client_msg_id': 'c_alt', 'created_at': DateTime.now().toUtc().toIso8601String(), 'reactions': <Map<String, dynamic>>[],
    });
    await starten(s: s);
    var n = (await d.speicher.nachrichten(dmId)).firstWhere((n) => n.clientMsgId == 'c_alt');
    expect(d.unlesbar(n), isTrue);
    // das alte Geraet schiebt nach
    final neu = server.geraete['7']!.firstWhere((x) => x['device_id'] == 'dev_test');
    server.backfill['dev_test'] = [
      {'convId': dmId, 'origMsgId': 99, 'ciphertext': dmVerschluesseln('Von früher', [(deviceId: 'dev_test', pubkey: neu['pubkey'] as String)])},
    ];
    await e2e.abgleichen();
    await warten(100);
    n = (await d.speicher.nachrichten(dmId)).firstWhere((n) => n.clientMsgId == 'c_alt');
    expect(n.text, 'Von früher');
  });

  test('Dieses Geraet schiebt seinen Verlauf an ein neues eigenes Geraet nach', () async {
    await starten();
    await d.senden(dmId, 'Erste');
    final neu = P256Paar.neu();
    server.geraete['7']!.add({'device_id': 'dev_neu', 'pubkey': neu.oeffentlichB64, 'revoked_at': null, 'last_seen': null});
    await e2e.abgleichen();
    final e = server.backfill['dev_neu']!;
    expect(dmEntschluesseln(e.single['ciphertext'], neu, 'dev_neu'), 'Erste');
  });

  test('Verlaufsanfrage bestaetigen: signierter Entscheid', () async {
    await starten();
    final neu = P256Paar.neu();
    server.anfragen.add({'id': 5, 'deviceId': 'dev_neu', 'pubkey': neu.oeffentlichB64, 'label': 'Pixel​ 9', 'createdAt': DateTime.now().toIso8601String()});
    await e2e.abgleichen();
    expect(e2e.anfragen.single.name, 'Pixel 9');
    await e2e.entscheiden(e2e.anfragen.single, true);
    final x = server.entscheide.single;
    expect(x['decision'], 'confirm');
    expect(x['sigFormat'], 'p1363');
    expect(unb64(x['signature'] as String).length, 64);
  });
  group('Nicht bestätigtes Gerät', () {
    final zuletzt = DateTime.now().subtract(const Duration(days: 3)).toUtc().toIso8601String();
    Map<String, dynamic> lage() => {
          'canConfirm': false,
          'trusted': false,
          'waiting': [
            {'id': '71', 'deviceId': 'dev_pc', 'label': 'Rosenweg Messenger (Linux-PC)', 'createdAt': DateTime.now().toIso8601String(), 'expiresAt': DateTime.now().add(const Duration(minutes: 15)).toIso8601String()},
          ],
          'confirmers': [
            {'deviceId': 'dev_alt', 'label': 'Rosenweg Messenger (SM-A376B)', 'lastSeen': zuletzt},
          ],
        };

    test('darf nicht bestaetigen: keine Anfrage zum Entscheiden, aber Erklaerung mit Geraeteliste – je Geraet einmal', () async {
      final s = AttrappeServer(antwortVerzoegerung: null)..anfrageZusatz.addAll(lage());
      await starten(s: s);
      await e2e.abgleichen();
      expect(e2e.anfragen, isEmpty);
      expect(e2e.kannBestaetigen, isFalse);
      expect(e2e.vertraut, isFalse);
      final w = e2e.unerklaert!;
      expect(w.name, 'Rosenweg Messenger (Linux-PC)');
      expect(e2e.nichtBestaetigenHinweis, contains('weil es selbst noch nicht bestätigt ist'));
      expect(e2e.nichtBestaetigenHinweis, contains('«Rosenweg Messenger (SM-A376B)» (zuletzt aktiv'));
      e2e.erklaert(w);
      // die Anfrage laeuft ab und kommt mit neuer Nummer wieder: nicht nochmals erklaeren
      (s.anfrageZusatz['waiting'] as List).single['id'] = '72';
      await e2e.abgleichen();
      expect(e2e.unerklaert, isNull);
      expect(e2e.wartende.single.id, '72');
    });

    test('niemand kann bestaetigen: Text sagt das', () async {
      await starten();
      expect(nichtBestaetigenText(vertraut: false, bestaetiger: const []), contains('Im Moment kann keines deiner Geräte bestätigen'));
      expect(nichtBestaetigenText(vertraut: true, bestaetiger: const []), contains('keinen Signaturschlüssel'));
    });

    test('alter Server ohne canConfirm: unbekannt, nichts zu erklaeren', () async {
      await starten();
      await e2e.abgleichen();
      expect(e2e.kannBestaetigen, isNull);
      expect(e2e.unerklaert, isNull);
    });

    test('eigene Anfrage: wartet mit Geraeteliste, Hinweis einmal; 429 bricht den Abgleich nicht ab', () async {
      final s = AttrappeServer(antwortVerzoegerung: null)
        ..eigeneAnfrage = {
          'status': 'open',
          'otherDevices': 1,
          'confirmers': [
            {'deviceId': 'dev_alt', 'label': 'Rosenweg Messenger (SM-A376B)', 'lastSeen': zuletzt},
          ],
          'request': {'id': '5', 'expiresAt': DateTime.now().add(const Duration(minutes: 15)).toIso8601String()},
        };
      await starten(s: s);
      await e2e.abgleichen();
      expect(e2e.eigeneAnfrage, EigeneAnfrage.wartet);
      expect(e2e.vertraut, isFalse);
      expect(e2e.eigeneAnfrageBis, isNotNull);
      expect(e2e.hinweis, contains('Öffne den Messenger auf «Rosenweg Messenger (SM-A376B)»'));
      e2e.hinweisWeg();
      (s.eigeneAnfrage['request'] as Map)['id'] = '6';
      await e2e.abgleichen();
      expect(e2e.hinweis, isNull, reason: 'neue Anfrage-Nummer: kein neuer Hinweis');
      s.eigeneAnfrage = {'status': 'none', 'otherDevices': 0, 'confirmers': const []};
      await e2e.abgleichen();
      expect(e2e.eigeneAnfrage, EigeneAnfrage.keinBestaetiger);
    });

    test('Entscheid abgelehnt (403 not a trusted device): verstaendlicher Fehler', () async {
      await starten();
      final neu = P256Paar.neu();
      server.anfragen.add({'id': 5, 'deviceId': 'dev_neu', 'pubkey': neu.oeffentlichB64, 'label': 'Pixel 9', 'createdAt': DateTime.now().toIso8601String()});
      await e2e.abgleichen();
      server.entscheidFehler = ApiFehler(403, 'not a trusted device', {'error': 'not a trusted device'});
      await expectLater(
        e2e.entscheiden(e2e.anfragen.single, true),
        throwsA(isA<EntscheidFehler>()
            .having((f) => f.nichtVertraut, 'nichtVertraut', isTrue)
            .having((f) => f.text, 'text', contains('weil es selbst noch nicht bestätigt ist'))),
      );
      expect(server.entscheide, isEmpty);
    });

    test('Fehlertexte: 403/409/429 auf Deutsch, ohne Server-Rohtext', () async {
      await starten();
      expect(entscheidFehlerAus(403, 'bad signature').text, contains('erkennt den Schlüssel dieses Geräts nicht'));
      expect(entscheidFehlerAus(403, 'invalid or used challenge').text, contains('Sicherheitsabfrage ist abgelaufen'));
      expect(entscheidFehlerAus(409, 'request not open').text, contains('nicht mehr offen'));
      expect(entscheidFehlerAus(429, 'too many challenges').text, contains('Zu viele Versuche'));
      for (final f in [entscheidFehlerAus(403, 'bad signature'), entscheidFehlerAus(409, 'request not open'), entscheidFehlerAus(500, 'db error')]) {
        expect(f.text, isNot(contains('signature')));
        expect(f.text, isNot(contains('request not open')));
        expect(f.text, isNot(contains('db error')));
      }
    });
  });
}
