// SPDX-License-Identifier: GPL-3.0-or-later
// #15, Punkt 8 «Notfall/Server»: Abfrage „habe ich bestätigt“ vor jeder
// Wiederholung des Alarms, 503 „am Server nicht eingerichtet“ von einem
// Ausfall des Webservers unterscheiden.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/notfall_stand.dart';
import 'package:rosenweg_messenger_app/messenger/protokoll.dart';
import 'package:rosenweg_messenger_app/messenger/store_api.dart';
import 'package:rosenweg_messenger_app/plattform/notfall_android.dart';

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  group('Notfall: Stand beim Server', () {
    late AttrappeServer s;
    late AttrappeStore api;

    void ablegen(int id, String von, String text, String cmid) => s.verlauf.add({
          'id': id,
          'conv_id': notfallKanal,
          'sender_id': von,
          'kind': 'bcast',
          'body': text,
          'client_msg_id': cmid,
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'deleted_at': null,
        });

    setUp(() {
      s = AttrappeServer(antwortVerzoegerung: null);
      api = AttrappeStore(s);
      ablegen(9001, '11', 'Brand im Keller', 'nf1');
    });

    test('offen → weiter klingeln; auf anderem Geraet bestaetigt → erledigt', () async {
      expect(await notfallErledigt(api, convId: notfallKanal, clientMsgId: 'nf1'), isFalse);
      expect(api.aufrufe.last, 'GET /api/notfall/stand');
      s.quittungen['$notfallKanal|nf1'] = {s.ich: true};
      expect(await notfallErledigt(api, convId: notfallKanal, clientMsgId: 'nf1'), isTrue);
      expect(await notfallErledigt(api, convId: notfallKanal, serverId: 9001), isTrue, reason: 'nur Server-ID (Alarm aus FCM)');
    });

    test('Entwarnung danach → erledigt; unbekannt oder ohne Kennung → weiter klingeln', () async {
      ablegen(9002, '11', 'Entwarnung', 'nf2');
      expect(await notfallErledigt(api, convId: notfallKanal, clientMsgId: 'nf1'), isTrue);
      expect(await notfallErledigt(api, convId: notfallKanal, clientMsgId: 'gibtsnicht'), isFalse);
      api.aufrufe.clear();
      expect(await notfallErledigt(api, convId: notfallKanal), isFalse);
      expect(api.aufrufe, isEmpty);
    });

    test('Fehler (aelterer Server, Netz) → weiter klingeln', () async {
      final alt = HttpStoreApi(AttrappeZugang(server: 'https://chat.example'),
          client: MockClient((r) async => http.Response('Cannot GET', 404)));
      expect(await notfallErledigt(alt, convId: notfallKanal, clientMsgId: 'nf1'), isFalse);
      final weg = HttpStoreApi(AttrappeZugang(server: 'https://chat.example'), client: MockClient((r) async => throw http.ClientException('weg')));
      expect(await notfallErledigt(weg, convId: notfallKanal, clientMsgId: 'nf1'), isFalse);
    });

    group('notfallStandPruefen', () {
      final gemeldet = <(NotfallPruefung, List<String>)>[];
      Future<bool> melden(NotfallPruefung p, List<String> b) async {
        gemeldet.add((p, b));
        return true;
      }

      setUp(gemeldet.clear);

      test('meldet nur, wenn alle Schluessel erledigt sind, mit start und voller Menge', () async {
        final p = (convId: notfallKanal, start: 1234, schluessel: ['c:nf1', 's:9001']);
        expect(await notfallStandPruefen(api, p, melden: melden), isFalse);
        expect(gemeldet, isEmpty);
        s.quittungen['$notfallKanal|nf1'] = {s.ich: true};
        expect(await notfallStandPruefen(api, p, melden: melden), isTrue);
        expect(gemeldet.single.$1, same(p));
        expect(gemeldet.single.$2, ['c:nf1', 's:9001']);
      });

      test('weiterer offener Schluessel → nichts melden', () async {
        s.quittungen['$notfallKanal|nf1'] = {s.ich: true};
        ablegen(9003, '12', 'Wasser im Keller', 'nf3');
        final p = (convId: notfallKanal, start: 1, schluessel: ['c:nf1', 'c:nf3']);
        expect(await notfallStandPruefen(api, p, melden: melden), isFalse);
        expect(gemeldet, isEmpty);
      });

      test('null oder unbrauchbare Schluessel sind nie ein Treffer', () async {
        s.quittungen['$notfallKanal|nf1'] = {s.ich: true};
        for (final k in [<String>[], ['c:null'], ['c:'], ['s:abc'], ['x:nf1'], ['c:nf1', 'c:null']]) {
          expect(await notfallStandPruefen(api, (convId: notfallKanal, start: 1, schluessel: k), melden: melden), isFalse, reason: '$k');
        }
        expect(gemeldet, isEmpty);
      });

      test('Kotlin lehnt ab (neuer Alarm, Frist um) → false', () async {
        s.quittungen['$notfallKanal|nf1'] = {s.ich: true};
        final p = (convId: notfallKanal, start: 1, schluessel: ['c:nf1']);
        expect(await notfallStandPruefen(api, p, melden: (_, _) async => false), isFalse);
      });
    });

    test('Auftrag aus Kotlin lesen: start und Schluessel noetig', () {
      final p = NotfallAndroid.pruefungAus({'convId': 'notfall', 'start': 5, 'schluessel': ['c:nf1', 's:9']})!;
      expect([p.convId, p.start, p.schluessel], ['notfall', 5, ['c:nf1', 's:9']]);
      expect(NotfallAndroid.pruefungAus({'convId': 'notfall', 'schluessel': ['c:nf1']}), isNull, reason: 'ohne start');
      expect(NotfallAndroid.pruefungAus({'convId': 'notfall', 'start': 5, 'schluessel': []}), isNull);
      expect(NotfallAndroid.pruefungAus({'convId': 'notfall', 'start': 5, 'schluessel': [null]}), isNull);
      expect(NotfallAndroid.pruefungAus({'convId': 'notfall', 'clientMsgId': 'nf1', 'serverId': 5}), isNull, reason: 'altes Format');
      expect(NotfallAndroid.pruefungAus(null), isNull);
    });
  });

  group('503: am Server nicht eingerichtet oder Server weg', () {
    HttpStoreApi mit(int status, String body, {String typ = 'application/json'}) => HttpStoreApi(
        AttrappeZugang(server: 'https://chat.example'),
        client: MockClient((r) async => http.Response(body, status, headers: {'content-type': typ})));

    test('message-store ohne FCM-Schluessel (mit code) → ApiFehler 503 (App schaltet um)', () async {
      final api = mit(503, jsonEncode({'error': 'fcm not configured', 'code': 'fcm_not_configured'}));
      await expectLater(api.json('POST', '/api/push/fcm', {}), throwsA(isA<ApiFehler>().having((e) => e.status, 'status', 503)));
    });

    test('aelterer message-store (nur Text) → ebenso', () async {
      final api = mit(503, jsonEncode({'error': 'fcm not configured'}));
      await expectLater(api.json('POST', '/api/push/fcm', {}), throwsA(isA<ApiFehler>()));
      final vapid = mit(503, jsonEncode({'error': 'web-push not configured'}));
      await expectLater(vapid.json('GET', '/api/push/vapid'), throwsA(isA<ApiFehler>()));
    });

    test('503 des Webservers (HTML oder anderer Fehler) → Server nicht erreichbar (Stand bleibt)', () async {
      await expectLater(mit(503, '<html>Service Unavailable</html>', typ: 'text/html').json('POST', '/api/push/fcm', {}),
          throwsA(isA<ServerNichtErreichbar>()));
      await expectLater(mit(503, jsonEncode({'error': 'upstream down'})).json('POST', '/api/push/fcm', {}),
          throwsA(isA<ServerNichtErreichbar>()));
    });

    test('nichtEingerichtet', () {
      expect(nichtEingerichtet({'code': 'webpush_not_configured'}), isTrue);
      expect(nichtEingerichtet({'error': 'web-push not configured'}), isTrue);
      expect(nichtEingerichtet({'error': 'db error'}), isFalse);
      expect(nichtEingerichtet(null), isFalse);
    });
  });
}
