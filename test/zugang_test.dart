// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/zugang.dart';

String token({int sek = 3600}) => attrappenJwt({
      'sub': '7',
      'name': 'Erika Muster',
      'groups': ['bewohner'],
      'exp': DateTime.now().add(Duration(seconds: sek)).millisecondsSinceEpoch ~/ 1000,
    });

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  late List<http.Request> anfragen;
  late Map<String, http.Response Function(http.Request)> antworten;
  late GeheimAblage ablage;

  PrivatZugang zugang({String? konto = 'konto-token'}) => PrivatZugang(
        website: 'https://web.example',
        kontoToken: () async => konto,
        ablage: ablage,
        geraetName: 'Test',
        client: MockClient((r) async {
          anfragen.add(r);
          final f = antworten[r.url.path];
          if (f == null) return http.Response('{"error":"404"}', 404);
          return f(r);
        }),
      );

  http.Response json(Object o, [int status = 200]) =>
      http.Response(jsonEncode(o), status, headers: {'content-type': 'application/json; charset=utf-8'});

  setUp(() {
    anfragen = [];
    ablage = GeheimAblage.imSpeicher();
    antworten = {
      '/api/messenger/zugang': (_) => json({
            'zugang': '5',
            'geheimnis': 'g' * 32,
            'name': 'Erika Muster',
            'user_id': '7',
            'token': token(),
            'server': 'https://chat.example/',
            'gueltig_bis': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
          }),
      '/api/messenger/zugang/token': (_) => json({'zugang': '5', 'token': token(), 'server': 'https://chat.example'}),
      '/api/messenger/zugang/abmelden': (_) => json({'ok': true}),
    };
  });

  test('erstes Holen richtet den Zugang mit dem Konto-Token ein', () async {
    final z = zugang();
    final k = await z.holen();
    expect(k.userId, '7');
    expect(k.server, 'https://chat.example');
    expect(k.name, 'Erika Muster');
    expect(anfragen.single.url.path, '/api/messenger/zugang');
    expect(anfragen.single.headers['Authorization'], 'Bearer konto-token');
    final body = jsonDecode(anfragen.single.body) as Map;
    expect(body['geraet'], 'Test');
    expect(body['geraet_kennung'], matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(await z.eingerichtet, isTrue);
    // zwischengespeichert
    await z.holen();
    expect(anfragen, hasLength(1));
    // erzwungen: mit {zugang, geheimnis}, ohne Konto-Token
    await z.holen(erzwingen: true);
    expect(anfragen.last.url.path, '/api/messenger/zugang/token');
    expect(anfragen.last.headers['Authorization'], isNull);
    expect(jsonDecode(anfragen.last.body), containsPair('zugang', '5'));
  });

  test('ohne Anmeldung der App: KeinZugang', () async {
    expect(zugang(konto: null).holen(), throwsA(isA<KeinZugang>()));
  });

  test('Website-Fehler beim Einrichten (z. B. schon 20 Handys)', () async {
    antworten['/api/messenger/zugang'] = (_) => json({'error': 'Schon 20 Handys'}, 409);
    await expectLater(zugang().holen(), throwsA(isA<ApiFehler>().having((e) => e.text, 'text', 'Schon 20 Handys')));
  });

  test('401 = widerrufen: Zugang vergessen', () async {
    final z = zugang();
    await z.holen();
    antworten['/api/messenger/zugang/token'] = (_) => json({'error': 'Unbekannter Zugang'}, 401);
    await expectLater(z.holen(erzwingen: true), throwsA(isA<ZugangWiderrufen>()));
    expect(await z.eingerichtet, isFalse);
    expect(z.bekannt, isNull);
  });

  test('403 = abgelehnt, Zugang bleibt', () async {
    final z = zugang();
    await z.holen();
    antworten['/api/messenger/zugang/token'] = (_) => json({'error': 'gesperrt'}, 403);
    await expectLater(z.holen(erzwingen: true), throwsA(isA<ZugangAbgelehnt>()));
    expect(await z.eingerichtet, isTrue);
  });

  test('Netz weg: mit dem bisherigen, noch gueltigen Token weiter', () async {
    final z = zugang();
    final alt = await z.holen();
    antworten['/api/messenger/zugang/token'] = (_) => throw const SocketException('weg');
    expect(await z.holen(erzwingen: true), same(alt));
  });

  test('Abmelden meldet an der Website ab und vergisst', () async {
    final z = zugang();
    await z.holen();
    await z.abmelden();
    expect(anfragen.last.url.path, '/api/messenger/zugang/abmelden');
    expect(await z.eingerichtet, isFalse);
  });

  group('geteiltes Telefon', () {
    test('Zugang von Rosenweg Geraet', () async {
      String? arg;
      final z = GeraetZugang(paket: 'ch.rosenweg4303.messenger', rufen: (m, a) async {
        expect(m, 'messenger_konto');
        arg = a;
        return {'server': 'https://chat.example/', 'token': token(), 'gueltig_bis': '${DateTime.now().millisecondsSinceEpoch ~/ 1000 + 7200}'};
      });
      final k = await z.holen();
      expect(arg, 'ch.rosenweg4303.messenger');
      expect(k.geteilt, isTrue);
      expect(k.userId, '7');
      expect(z.geteilt, isTrue);
    });

    test('niemand angemeldet / Signatur', () async {
      expect(GeraetZugang(paket: 'p', rufen: (_, _) async => {}).holen(), throwsA(isA<KeinZugang>()));
      expect(GeraetZugang(paket: 'p', rufen: (_, _) async => {'fehler_art': 'signatur'}).holen(),
          throwsA(isA<KeinZugang>().having((e) => e.text, 'text', contains('Signatur'))));
    });
  });
}
