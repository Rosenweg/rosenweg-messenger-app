// SPDX-License-Identifier: GPL-3.0-or-later
// Geraete und Zustellung (#15, Punkt 5): „Meine Geräte“ mit „Verlauf
// übertragen“, Web-Push-Abo (ohne Browser, hinter BrowserPush) und die
// Warnung, wenn der Browser den Speicher nicht dauerhaft haelt.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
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
import 'package:rosenweg_messenger_app/plattform/speicher_dauer.dart';
import 'package:rosenweg_messenger_app/plattform/web_push.dart';
import 'package:rosenweg_messenger_app/seiten/einstellungen.dart';
import 'package:rosenweg_messenger_app/seiten/geraete.dart';

Future<void> warten([int ms = 50]) => Future<void>.delayed(Duration(milliseconds: ms));

const dmId = 'dm-0123456789abcdef0123';

/// Browser ohne Browser: Erlaubnis und Abo von Hand.
class TestBrowser implements BrowserPush {
  @override
  bool moeglich = true;
  @override
  PushErlaubnis erlaubnis = PushErlaubnis.offen;

  /// Was die Person beim Fragen antwortet.
  PushErlaubnis antwort = PushErlaubnis.erlaubt;
  var gefragt = 0;
  Map<String, dynamic>? bestehend;
  final schluessel = <String>[];
  var abbestellt = 0;
  final getippt = StreamController<String>.broadcast();

  @override
  Future<PushErlaubnis> erlaubnisFragen() async {
    gefragt++;
    return erlaubnis = antwort;
  }

  @override
  Future<Map<String, dynamic>?> abo({String? vapidSchluessel}) async {
    if (bestehend == null && vapidSchluessel != null) {
      schluessel.add(vapidSchluessel);
      bestehend = {
        'endpoint': 'https://push.example.org/abo-1',
        'keys': {'p256dh': 'BKey', 'auth': 'Auth'},
      };
    }
    return bestehend;
  }

  @override
  Future<bool> abbestellen() async {
    abbestellt++;
    final war = bestehend != null;
    bestehend = null;
    return war;
  }

  @override
  Stream<String> get chatGetippt => getippt.stream;
  @override
  String? startChat;
}

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  late AttrappeServer server;
  late AttrappeStore store;
  late AttrappeBroker broker;
  late E2eDm e2e;
  late MessengerDienst d;
  final laptop = P256Paar.neu();

  Future<void> starten() async {
    server = AttrappeServer(antwortVerzoegerung: null);
    // zweites eigenes Geraet, lange nicht aktiv: der automatische Abgleich laesst es aus
    final alt = DateTime.now().subtract(const Duration(days: 100)).toUtc().toIso8601String();
    server.geraete['7'] = [
      {'device_id': 'dev_laptop', 'pubkey': laptop.oeffentlichB64, 'revoked_at': null, 'last_seen': alt, 'added_at': alt, 'label': 'Rosenweg Messenger (Linux-PC)'},
      {'device_id': 'hist-7', 'pubkey': P256Paar.neu().oeffentlichB64, 'revoked_at': null, 'last_seen': null, 'label': 'Verlauf'},
    ];
    store = AttrappeStore(server);
    broker = AttrappeBroker(server);
    final ablage = SpeicherAblage();
    e2e = E2eDm(geheim: GeheimAblage.imSpeicher(), ablage: ablage, syncAbstand: const Duration(hours: 1));
    d = MessengerDienst(
      zugang: AttrappeZugang(),
      api: store,
      transport: broker,
      speicher: NachrichtenSpeicher(ablage),
      geraetId: () async => 'dev_test',
      dm: e2e,
    );
    await d.starten();
    await warten(300);
  }

  group('Meine Geräte', () {
    tearDown(() => d.dispose());

    test('Liste: dieses Geraet zuerst und markiert, Postfach hist- fehlt, Plattform aus dem Namen', () async {
      await starten();
      final l = await e2e.eigeneGeraete();
      expect(l.map((g) => g.deviceId), ['dev_test', 'dev_laptop']);
      expect(l.first.diesesGeraet, isTrue);
      expect(l.last.diesesGeraet, isFalse);
      expect(l.last.plattform, GeraetePlattform.linux);
      expect(l.last.zuletzt, isNotNull);
      expect(store.aufrufe, contains('GET /api/link/devices'));
    });

    test('Verlauf übertragen: lesbarer DM-Verlauf neu verschluesselt an das gewaehlte Geraet', () async {
      await starten();
      await d.senden(dmId, 'Erste');
      broker.antworten(dmId, 'Zweite');
      await warten(200);
      final ziel = (await e2e.eigeneGeraete()).firstWhere((g) => g.deviceId == 'dev_laptop');
      store.aufrufe.clear();
      final n = await e2e.verlaufUebertragen(ziel);
      expect(store.aufrufe, contains('POST /api/link/backfill'));
      final e = server.backfill['dev_laptop']!;
      expect(n, e.length);
      final klar = e.map((x) => dmEntschluesseln(x['ciphertext'], laptop, 'dev_laptop')).toList();
      expect(klar, containsAll(['Erste', 'Zweite']));
      expect(klar, isNot(contains(null)));
      expect(e.every((x) => x['convId'] == dmId), isTrue);
      // nochmals: der Server hat schon alles, nichts Neues
      expect(await e2e.verlaufUebertragen(ziel), 0);
      // andere Geraete bekommen nichts
      expect(server.backfill.keys, ['dev_laptop']);
    });

    test('Verlauf übertragen: neuer Schluessel oder nicht bestaetigt → verstaendlicher Fehler', () async {
      await starten();
      await d.senden(dmId, 'Erste');
      final ziel = (await e2e.eigeneGeraete()).firstWhere((g) => g.deviceId == 'dev_laptop');
      server.unbestaetigt.add('dev_laptop');
      await expectLater(e2e.verlaufUebertragen(ziel), throwsA(isA<UebertragungAbgelehnt>().having((e) => e.text, 'text', contains('nicht bestätigt'))));
      server.unbestaetigt.clear();
      server.geraete['7']!.firstWhere((x) => x['device_id'] == 'dev_laptop')['pubkey'] = P256Paar.neu().oeffentlichB64;
      await expectLater(e2e.verlaufUebertragen(ziel), throwsA(isA<UebertragungAbgelehnt>()));
      expect(server.backfill['dev_laptop'], isNull);
    });

    testWidgets('Seite zeigt die Geraete und uebertraegt per Knopf', (t) async {
      await t.runAsync(() async {
        await starten();
        await d.senden(dmId, 'Erste');
      });
      await t.pumpWidget(MaterialApp(home: GeraeteSeite(dienst: d)));
      await t.runAsync(() => warten(200));
      await t.pumpAndSettle();
      expect(find.text('Rosenweg Messenger (Linux-PC)'), findsOneWidget);
      expect(find.text('dieses Gerät'), findsOneWidget);
      expect(find.byKey(const Key('uebertragen-dev_test')), findsNothing);
      await t.tap(find.byKey(const Key('uebertragen-dev_laptop')));
      await t.runAsync(() => warten(300));
      await t.pumpAndSettle();
      expect(find.text('✓ 1 Nachrichten übertragen'), findsOneWidget);
      expect(server.backfill['dev_laptop'], hasLength(1));
      await t.pumpWidget(const SizedBox());
    });

    test('Gerät entfernen: DELETE, Liste ohne das Geraet, keys/<uid> gemeldet, dieses Geraet nicht', () async {
      await starten();
      final keys = <String>[];
      final sub = broker.eingang.where((e) => e.topic == 'keys/7').listen((e) => keys.add(e.text));
      final l = await e2e.eigeneGeraete();
      server.pushAbos.add({'deviceId': 'dev_laptop', 'subscription': {'endpoint': 'https://push.example.org/laptop'}});
      await e2e.geraetEntfernen(l.last);
      await warten();
      expect(store.aufrufe, contains('DELETE /api/devices/dev_laptop'));
      expect(server.pushAbos, isEmpty);
      expect((await e2e.eigeneGeraete()).map((g) => g.deviceId), ['dev_test']);
      expect(keys.single, contains('"revoked":true'));
      await expectLater(e2e.geraetEntfernen(l.first), throwsA(isA<UebertragungAbgelehnt>()));
      // ein entferntes Geraet bleibt entfernt und erfaehrt es beim Anmelden
      final r = await store.json('POST', '/api/devices', {'deviceId': 'dev_laptop', 'pubkey': laptop.oeffentlichB64});
      expect((r as Map)['revoked'], isTrue);
      await expectLater(store.json('DELETE', '/api/devices/dev_fremd'), throwsA(isA<ApiFehler>().having((e) => e.status, 'status', 404)));
      await sub.cancel();
    });

    test('Vertrauensstand je Geraet aus trusted/canConfirm; alter Server: unbekannt', () async {
      await starten();
      expect((await e2e.eigeneGeraete()).map((g) => g.vertraut), [null, null]);
      server.geraete['7']!.firstWhere((g) => g['device_id'] == 'dev_laptop').addAll({'trusted': true, 'canConfirm': true});
      server.geraete['7']!.firstWhere((g) => g['device_id'] == 'dev_test').addAll({'trusted': false, 'canConfirm': false});
      final l = await e2e.eigeneGeraete();
      expect(l.first.vertraut, isFalse);
      expect(l.last.vertraut, isTrue);
      expect(l.last.kannBestaetigen, isTrue);
    });

    test('Hinweis fuer dieses Geraet: wartet mit Geraeteliste / niemand kann bestaetigen / bestaetigt', () async {
      await starten();
      final jetzt = DateTime(2026, 12, 22, 14);
      EigenesGeraet g(String id, {bool ich = false, bool? v, bool? k, String? name}) =>
          EigenesGeraet(deviceId: id, pubkey: laptop.oeffentlichB64, label: name, diesesGeraet: ich, vertraut: v, kannBestaetigen: k);
      // bestaetigt oder unbekannt: kein Hinweis
      expect(vertrauensHinweis([g('a', ich: true, v: true, k: true)], e2e, jetzt: jetzt), isNull);
      expect(vertrauensHinweis([g('a', ich: true)], e2e, jetzt: jetzt), isNull);
      // niemand kann bestaetigen, aber ein altes bestaetigtes Geraet steht in der Liste
      final ohne = vertrauensHinweis([g('a', ich: true, v: false, k: false), g('b', v: true, k: true, name: 'Altes Handy')], e2e, jetzt: jetzt)!;
      expect(ohne, contains('noch nicht bestätigt'));
      expect(ohne, contains('Im Moment kann niemand bestätigen'));
      expect(ohne, contains('«Altes Handy»'));
      expect(vertrauensHinweis([g('a', ich: true, v: false, k: false)], e2e, jetzt: jetzt), contains('kein anderes bestätigtes Gerät'));
      // Anfrage wartet
      e2e
        ..eigeneAnfrage = EigeneAnfrage.wartet
        ..eigeneAnfrageBis = DateTime(2026, 12, 22, 14, 15)
        ..bestaetiger = [Bestaetiger(deviceId: 'b', label: 'Altes Handy', zuletzt: DateTime(2026, 12, 9, 14, 15))];
      final wartet = vertrauensHinweis([g('a', ich: true, v: false, k: false)], e2e, jetzt: jetzt)!;
      expect(wartet, contains('Die Anfrage wartet (bis heute 14:15'));
      expect(wartet, contains('Öffne den Messenger auf «Altes Handy» (zuletzt aktiv 9.12.2026 14:15) und bestätige dort.'));
      e2e.eigeneAnfrageBis = DateTime(2026, 12, 22, 13);
      expect(vertrauensHinweis([g('a', ich: true, v: false, k: false)], e2e, jetzt: jetzt), contains('Die letzte Anfrage ist abgelaufen'));
      // bestaetigt ohne Signaturschluessel
      expect(vertrauensHinweis([g('a', ich: true, v: true, k: false)], e2e, jetzt: jetzt), contains('darf aber keine anderen Geräte bestätigen'));
    });

    testWidgets('Seite: bestätigt / nicht bestätigt je Gerät und Hinweis oben', (t) async {
      await t.runAsync(starten);
      server.geraete['7']!.firstWhere((g) => g['device_id'] == 'dev_laptop').addAll({'trusted': true, 'canConfirm': true});
      server.geraete['7']!.firstWhere((g) => g['device_id'] == 'dev_test').addAll({'trusted': false, 'canConfirm': false});
      await t.pumpWidget(MaterialApp(home: GeraeteSeite(dienst: d)));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('vertrauen-hinweis')), findsOneWidget);
      expect(find.textContaining('Dieses Gerät ist noch nicht bestätigt'), findsOneWidget);
      expect(find.textContaining(' · nicht bestätigt · '), findsOneWidget);
      expect(find.textContaining(' · bestätigt · '), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('Seite: Knopf „Gerät entfernen“ mit Rueckfrage', (t) async {
      await t.runAsync(starten);
      await t.pumpWidget(MaterialApp(home: GeraeteSeite(dienst: d)));
      await t.runAsync(() => warten(200));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('entfernen-dev_test')), findsNothing);
      await t.tap(find.byKey(const Key('entfernen-dev_laptop')));
      await t.pumpAndSettle();
      expect(find.text('Gerät entfernen?'), findsOneWidget);
      await t.tap(find.text('Entfernen'));
      await t.runAsync(() => warten(200));
      await t.pumpAndSettle();
      expect(find.text('Rosenweg Messenger (Linux-PC)'), findsNothing);
      expect(server.geraete['7']!.firstWhere((g) => g['device_id'] == 'dev_laptop')['revoked_at'], isNotNull);
      await t.pumpWidget(const SizedBox());
    });
  });

  test('Namen: roher User-Agent der alten PWA → Geraetetyp', () {
    final g = EigenesGeraet.aus({'deviceId': 'dev_x', 'pubkey': 'p', 'label': 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)'})!;
    expect(g.name, 'iPhone');
    expect(g.plattform, GeraetePlattform.browser);
    expect(EigenesGeraet.aus({'deviceId': 'dev_y', 'pubkey': 'p'})!.name, 'Gerät');
    expect(EigenesGeraet.aus({'deviceId': 'dev_z'}), isNull);
    expect(plattformAus('Rosenweg Messenger (Android)'), GeraetePlattform.android);
    expect(plattformAus('Rosenweg Messenger (Browser)'), GeraetePlattform.browser);
  });

  group('Web-Push', () {
    late AttrappeServer s;
    late AttrappeStore api;
    late TestBrowser b;
    var gewuenscht = false;

    WebPushZustellung neu() {
      s = AttrappeServer(antwortVerzoegerung: null);
      api = AttrappeStore(s);
      b = TestBrowser();
      gewuenscht = false;
      return WebPushZustellung(gewuenscht: () async => gewuenscht, browser: b);
    }

    test('ohne Einstellung: verbinden fragt nichts und meldet nichts an', () async {
      final w = neu();
      await w.verbunden(api, 'dev_web');
      expect(b.gefragt, 0);
      expect(s.pushAbos, isEmpty);
      expect(api.aufrufe, isEmpty);
    });

    test('Einschalten: Erlaubnis nach Klick, VAPID-Schluessel holen, Abo mit Geraet melden', () async {
      final w = neu();
      await w.verbunden(api, 'dev_web');
      expect(await w.einschalten(), isNull);
      expect(b.gefragt, 1);
      expect(b.schluessel, ['BAttrappeVapidSchluessel']);
      expect(api.aufrufe, ['GET /api/push/vapid', 'POST /api/push/subscribe']);
      final a = s.pushAbos.single;
      expect(a['deviceId'], 'dev_web');
      expect((a['subscription'] as Map)['endpoint'], 'https://push.example.org/abo-1');
      expect(w.angemeldet.value, isTrue);
      expect(WebPushZustellung.aktuell, same(w));
    });

    test('Erlaubnis verweigert oder gesperrt: kein Abo, Text fuer die Person', () async {
      final w = neu();
      await w.verbunden(api, 'dev_web');
      b.antwort = PushErlaubnis.gesperrt;
      expect(await w.einschalten(), contains('gesperrt'));
      expect(s.pushAbos, isEmpty);
      // gesperrt: nicht nochmals fragen
      expect(await w.einschalten(), contains('gesperrt'));
      expect(b.gefragt, 1);
    });

    test('Server ohne VAPID (503): Fehler beim Einschalten, beim Verbinden still', () async {
      final w = neu();
      s.vapid = null;
      await w.verbunden(api, 'dev_web');
      expect(await w.einschalten(), isNotNull);
      expect(s.pushAbos, isEmpty);
      gewuenscht = true;
      await w.verbunden(api, 'dev_web');
      expect(w.angemeldet.value, isFalse);
    });

    test('nach jeder Verbindung: bestehendes Abo erneut melden, ohne neu zu fragen', () async {
      final w = neu();
      gewuenscht = true;
      b.erlaubnis = PushErlaubnis.erlaubt;
      b.bestehend = {'endpoint': 'https://push.example.org/alt', 'keys': {'p256dh': 'x', 'auth': 'y'}};
      await w.verbunden(api, 'dev_web');
      expect(api.aufrufe, ['POST /api/push/subscribe']);
      expect(b.gefragt, 0);
      expect(b.schluessel, isEmpty);
    });

    test('Ausschalten und Abmelden kuendigen das Abo beim Server und im Browser', () async {
      final w = neu();
      await w.verbunden(api, 'dev_web');
      await w.einschalten();
      expect(s.pushAbos, hasLength(1));
      await w.ausschalten();
      expect(api.aufrufe.last, 'DELETE /api/push/subscribe');
      expect(s.pushAbos, isEmpty);
      expect(b.abbestellt, 1);
      expect(w.angemeldet.value, isFalse);
      await w.einschalten();
      expect(s.pushAbos, hasLength(1));
      await w.abmelden(api);
      expect(s.pushAbos, isEmpty, reason: 'Abmelden meldet beim Server ab');
      expect(b.abbestellt, 2);
    });

    test('Abmelden beim Server scheitert (aelterer Server): Browser kuendigt trotzdem', () async {
      final w = neu();
      await w.verbunden(api, 'dev_web');
      await w.einschalten();
      final fehler = _FehlerStore(s);
      await w.abmelden(fehler);
      expect(b.abbestellt, 1);
    });

    testWidgets('Einstellung „Meldungen im Browser“ schaltet ein und merkt es', (t) async {
      final w = neu();
      await t.runAsync(() => w.verbunden(api, 'dev_web'));
      final e = MessengerEinstellungen(AppSpeicher.imSpeicher());
      await t.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [BrowserMeldungen(e: e, push: w)]))));
      await t.tap(find.byType(Switch));
      await t.runAsync(() => warten(100));
      await t.pumpAndSettle();
      expect(e.browserMeldungen, isTrue);
      expect(s.pushAbos, hasLength(1));
      expect(find.textContaining('nie den Text'), findsOneWidget);
    });

    testWidgets('Einstellung: verweigert → Schalter bleibt aus', (t) async {
      final w = neu();
      b.antwort = PushErlaubnis.gesperrt;
      final e = MessengerEinstellungen(AppSpeicher.imSpeicher());
      await t.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [BrowserMeldungen(e: e, push: w)]))));
      await t.tap(find.byType(Switch));
      await t.runAsync(() => warten(100));
      await t.pumpAndSettle();
      expect(e.browserMeldungen, isFalse);
      expect(t.widget<Switch>(find.byType(Switch)).value, isFalse);
    });
  });

  group('Speicher im Browser', () {
    setUp(() {
      SpeicherDauer.testMoeglich = true;
      SpeicherDauer.zuruecksetzen();
    });
    tearDown(() {
      SpeicherDauer.testMoeglich = null;
      SpeicherDauer.zuruecksetzen();
    });

    testWidgets('nicht dauerhaft: Band mit Warnung, „Später“ blendet aus', (t) async {
      var erbeten = false;
      SpeicherDauer.browser = ({required bool erbitten}) async {
        erbeten = erbitten;
        return false;
      };
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SpeicherBand())));
      await t.runAsync(() => warten(50));
      await t.pumpAndSettle();
      expect(erbeten, isTrue);
      expect(find.byKey(const Key('speicher-band')), findsOneWidget);
      expect(find.textContaining('nicht dauerhaft'), findsOneWidget);
      await t.tap(find.text('Später'));
      await t.runAsync(() => warten(50));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('speicher-band')), findsNothing);
    });

    testWidgets('dauerhaft: kein Band, Einstellung sagt Ja', (t) async {
      SpeicherDauer.browser = ({required bool erbitten}) async => true;
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: Column(children: [SpeicherBand(), SpeicherEinstellung()]))));
      await t.runAsync(() => warten(50));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('speicher-band')), findsNothing);
      expect(find.textContaining('Ja – der Browser'), findsOneWidget);
    });

    testWidgets('Einstellung warnt und kann erneut erbitten', (t) async {
      var gefragt = 0;
      var antwort = false;
      SpeicherDauer.browser = ({required bool erbitten}) async {
        if (erbitten) gefragt++;
        return antwort;
      };
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SpeicherEinstellung()))));
      await t.runAsync(() => warten(50));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('speicher-warnung')), findsOneWidget);
      antwort = true;
      await t.tap(find.byKey(const Key('speicher-erbitten')));
      await t.runAsync(() => warten(50));
      await t.pumpAndSettle();
      expect(gefragt, 1);
      expect(find.byKey(const Key('speicher-warnung')), findsNothing);
    });

    test('ausserhalb des Browsers: nichts', () async {
      SpeicherDauer.testMoeglich = false;
      expect(await SpeicherDauer.pruefen(), isNull);
    });
  });
}

/// Store wie ein aelterer Server: DELETE /api/push/subscribe gibt es nicht.
class _FehlerStore extends AttrappeStore {
  _FehlerStore(super.s);
  @override
  Future<Object?> json(String methode, String pfad, [Object? koerper]) async {
    if (methode == 'DELETE') throw ApiFehler(404, 'Messenger-Server: Fehler 404');
    return super.json(methode, pfad, koerper);
  }
}
