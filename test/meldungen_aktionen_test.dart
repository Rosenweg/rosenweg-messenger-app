// SPDX-License-Identifier: GPL-3.0-or-later
// Meldungen mit Knoepfen (Android: Antworten, Als gelesen markieren,
// Verlaufsanfrage bestaetigen/ablehnen) und eigene Toene der offenen App.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/app.dart';
import 'package:rosenweg_messenger_app/messenger/ablage/ablage.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/dienst.dart';
import 'package:rosenweg_messenger_app/messenger/e2e/dm.dart';
import 'package:rosenweg_messenger_app/messenger/e2e/krypto.dart';
import 'package:rosenweg_messenger_app/messenger/protokoll.dart';
import 'package:rosenweg_messenger_app/messenger/push_inhalt.dart';
import 'package:rosenweg_messenger_app/messenger/speicher.dart';
import 'package:rosenweg_messenger_app/messenger/store_api.dart';
import 'package:rosenweg_messenger_app/messenger/zugang.dart';
import 'package:rosenweg_messenger_app/plattform/meldung_android.dart';
import 'package:rosenweg_messenger_app/plattform/meldung_system.dart';
import 'package:rosenweg_messenger_app/plattform/toene.dart';
import 'package:rosenweg_messenger_app/seiten/einstellungen.dart';

Future<void> warten([int ms = 50]) => Future<void>.delayed(Duration(milliseconds: ms));

class _Store implements StoreApi {
  _Store(this.liste);
  final List<Nachricht> liste;

  @override
  Future<VerlaufSeite> verlauf(String convId, {int? seit, int? vor, int limit = 100}) async =>
      (nachrichten: liste.where((n) => n.convId == convId).toList(), mehr: false);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Protokoll.nurKonsole = true);

  late AttrappeServer server;
  late AttrappeStore store;
  late AttrappeBroker broker;
  late E2eDm e2e;
  MessengerDienst? dienst;

  Future<MessengerDienst> starten({bool verbinden = true}) async {
    server = AttrappeServer(antwortVerzoegerung: null);
    store = AttrappeStore(server);
    broker = AttrappeBroker(server);
    final ablage = SpeicherAblage();
    e2e = E2eDm(geheim: GeheimAblage.imSpeicher(), ablage: ablage, syncAbstand: const Duration(hours: 1));
    final d = dienst = MessengerDienst(
      zugang: AttrappeZugang(),
      api: store,
      transport: broker,
      speicher: NachrichtenSpeicher(ablage),
      geraetId: () async => 'dev_test',
      dm: e2e,
    );
    d.sichtbar(false); // wie Vordergrund-Dienst und kurze Engine
    if (verbinden) {
      await d.starten();
      await warten(300);
    }
    return d;
  }

  tearDown(() {
    dienst?.dispose();
    dienst = null;
  });

  group('Knopf ausfuehren', () {
    test('Antworten: sendet mit fester clientMsgId genau einmal und meldet den Chat gelesen', () async {
      final d = await starten();
      const a = MeldungAuftrag(schluessel: 's1', art: MeldungAuftrag.antworten, convId: 'bewohner', text: ' Bin dabei ', clientMsgId: 'c_1700000000000_abcdef', konto: '7');
      expect((await auftragAusfuehren(d, a)).stand, AuftragsStand.erledigt);
      // nochmals (z. B. Engine abgestuerzt, bevor „erledigt“ ankam): keine zweite Nachricht
      expect((await auftragAusfuehren(d, a)).stand, AuftragsStand.erledigt);
      final eigene = d.nachrichten('bewohner').where((n) => n.clientMsgId == 'c_1700000000000_abcdef').toList();
      expect(eigene.single.text, 'Bin dabei');
      final raus = broker.gesendet.where((s) => s.topic == 'group/bewohner/msg/7').toList();
      expect(raus, hasLength(1));
      expect(jsonDecode(raus.single.text), containsPair('clientMsgId', 'c_1700000000000_abcdef'));
      expect(store.aufrufe, contains('gelesen bewohner'));
    });

    test('Als gelesen markieren: Lesebestaetigungen, Zaehler 0, Stand fuer andere Geraete', () async {
      final d = await starten();
      expect(d.speicher.gespraech('grp-velokeller')!.ungelesen, 1);
      const a = MeldungAuftrag(schluessel: 's2', art: MeldungAuftrag.gelesen, convId: 'grp-velokeller', konto: '7');
      expect((await auftragAusfuehren(d, a)).stand, AuftragsStand.erledigt);
      expect(d.speicher.gespraech('grp-velokeller')!.ungelesen, 0);
      final q = broker.gesendet.where((s) => s.topic == 'receipt/grp-velokeller/7').map((s) => jsonDecode(s.text) as Map).toList();
      expect(q.any((m) => m['state'] == 'read'), isTrue);
      expect(store.aufrufe, contains('gelesen grp-velokeller'));
    });

    test('ohne Verbindung: spaeter; Kanal ohne Schreibrecht: Fehler mit Grund', () async {
      final ohne = await starten(verbinden: false);
      const a = MeldungAuftrag(schluessel: 's3', art: MeldungAuftrag.antworten, convId: 'bewohner', text: 'x', konto: '7');
      expect((await auftragAusfuehren(ohne, a)).stand, AuftragsStand.spaeter);
      ohne.dispose();
      final d = await starten();
      const k = MeldungAuftrag(schluessel: 's4', art: MeldungAuftrag.antworten, convId: 'allgemein', text: 'x', konto: '7');
      final r = await auftragAusfuehren(d, k);
      expect(r.stand, AuftragsStand.fehler);
      expect(r.text, contains('bestimmte Personen'));
    });

    test('Auftrag einer anderen (oder keiner) Person: verworfen, nichts gesendet', () async {
      final d = await starten();
      final vorher = broker.gesendet.length;
      for (final konto in ['8', '']) {
        final a = MeldungAuftrag(schluessel: 'x$konto', art: MeldungAuftrag.antworten, convId: 'bewohner', text: 'Fremd', konto: konto);
        expect((await auftragAusfuehren(d, a)).stand, AuftragsStand.verworfen);
      }
      expect(broker.gesendet.length, vorher);
      expect(d.nachrichten('bewohner').any((n) => n.text == 'Fremd'), isFalse);
    });

    test('Verlaufsanfrage: Entscheid mit Besitzbeweis nur bei passendem Schluessel', () async {
      final d = await starten();
      final neu = P256Paar.neu();
      Map<String, dynamic> anfrage() =>
          {'id': 5, 'deviceId': 'dev_neu', 'pubkey': neu.oeffentlichB64, 'label': 'Pixel 9', 'createdAt': DateTime.now().toIso8601String()};
      // Schluessel geaendert seit der Meldung: nichts entscheiden
      server.anfragen.add(anfrage());
      final falsch = await auftragAusfuehren(d, const MeldungAuftrag(schluessel: 'v0', art: MeldungAuftrag.verlauf, anfrage: '5', ok: true, fingerabdruck: 'AAAA', konto: '7'));
      expect(falsch.stand, AuftragsStand.fehler);
      expect(server.entscheide, isEmpty);
      // passt: bestaetigt, signiert
      server.anfragen.add(anfrage());
      final ok = await auftragAusfuehren(
          d, MeldungAuftrag(schluessel: 'v1', art: MeldungAuftrag.verlauf, anfrage: '5', ok: true, fingerabdruck: fingerabdruck(neu.oeffentlichB64), konto: '7'));
      expect(ok.stand, AuftragsStand.erledigt);
      expect(server.entscheide.single['decision'], 'confirm');
      expect(unb64(server.entscheide.single['signature'] as String).length, 64);
      // nicht mehr offen
      final weg = await auftragAusfuehren(d, const MeldungAuftrag(schluessel: 'v2', art: MeldungAuftrag.verlauf, anfrage: '5', ok: false, konto: '7'));
      expect(weg.stand, AuftragsStand.fehler);
      expect(weg.text, contains('nicht mehr offen'));
    });
  });

  group('Android-Kanal', () {
    final rufe = <MethodCall>[];
    var auftraege = <Map<String, Object?>>[];
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      rufe.clear();
      auftraege = [];
      Benachrichtigung.attrappe = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MeldungAndroid.kanal, (c) async {
        rufe.add(c);
        return switch (c.method) {
          'nehmen' => auftraege,
          _ => true,
        };
      });
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      Benachrichtigung.attrappe = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MeldungAndroid.kanal, null);
    });

    test('Meldung geht mit Ziel, Chat-ID, Absender und Antwort-Knopf nach Kotlin, nicht an die Basis', () async {
      await meldungZeigen(
        appAngaben,
        PushMeldung(
          convId: 'bewohner',
          titel: 'Hans · Bewohner',
          text: 'Hallo',
          absender: 'Hans',
          chat: 'Bewohner',
          nachricht: 'c_1',
          zeit: DateTime.fromMillisecondsSinceEpoch(1700000000000),
          antworten: true,
          konto: '7',
        ),
      );
      final c = rufe.single;
      expect(c.method, 'zeigen');
      expect(c.arguments, {
        'id': meldungsId('bewohner'),
        'convId': 'bewohner',
        'titel': 'Hans · Bewohner',
        'absender': 'Hans',
        'chat': 'Bewohner',
        'text': 'Hallo',
        'nachricht': 'c_1',
        'zeit': 1700000000000,
        'antworten': true,
        'konto': '7',
      });
      expect(Benachrichtigung.attrappe, isEmpty);
      await meldungWeg('bewohner');
      expect(rufe.last.method, 'weg');
      expect(rufe.last.arguments, {'id': meldungsId('bewohner')});
    });

    test('Verlaufsanfrage: Anfrage-ID, Gerät, Zeit und Fingerabdruck fuer die Knoepfe', () async {
      final neu = P256Paar.neu();
      final a = Verlaufsanfrage(id: '5', deviceId: 'dev_neu', pubkey: neu.oeffentlichB64, label: 'Pixel 9', zeit: DateTime.fromMillisecondsSinceEpoch(1700000000000));
      await meldungZeigen(appAngaben, anfrageMeldung(a, konto: '7'));
      expect(rufe.single.method, 'anfrage');
      expect(rufe.single.arguments, {'anfrage': '5', 'name': 'Pixel 9', 'zeit': 1700000000000, 'fingerabdruck': a.fingerabdruck, 'konto': '7'});
    });

    test('Bruecke: Kotlin bittet, die Engine nimmt, fuehrt aus und meldet erledigt', () async {
      final d = await starten();
      final b = MeldungBruecke(d)..anmelden();
      expect(rufe.map((c) => c.method), contains('bereit'));
      auftraege = [
        {'schluessel': 'k1', 'art': 'antworten', 'convId': 'bewohner', 'text': 'Komme gleich', 'clientMsgId': 'c_1700000000001_zzzzzz', 'konto': '7'},
        {'schluessel': 'k2', 'art': 'antworten', 'convId': 'allgemein', 'text': 'Darf ich nicht', 'konto': '7'},
        // andere Person: still weg, keine Fehlermeldung mit ihrem Text
        {'schluessel': 'k3', 'art': 'antworten', 'convId': 'bewohner', 'text': 'Geheim', 'konto': '8'},
      ];
      await b.behandeln(const MethodCall('auftraege'));
      await warten(100);
      // nur Auftraege der angemeldeten Person verlangt
      expect(rufe.where((c) => c.method == 'nehmen').last.arguments, {'konto': '7'});
      expect(rufe.where((c) => c.method == 'erledigt').map((c) => c.arguments), [
        {'schluessel': 'k1'},
        {'schluessel': 'k3'},
      ]);
      final f = rufe.where((c) => c.method == 'fehlgeschlagen').single.arguments as Map;
      expect(f['schluessel'], 'k2');
      expect(d.nachrichten('bewohner').any((n) => n.clientMsgId == 'c_1700000000001_zzzzzz'), isTrue);
      b.abmelden();
      expect(rufe.last.method, 'nichtBereit');
    });

    test('Verlaufsanfrage im Hintergrund melden, entschiedene wieder weg', () async {
      final e = E2eDm(geheim: GeheimAblage.imSpeicher(), ablage: SpeicherAblage());
      final gezeigt = <PushMeldung>[];
      final weg = <String>[];
      var vorn = true;
      final m = VerlaufsMelder(e, vordergrund: () => vorn, zeigen: (p) async => gezeigt.add(p), weg: (id) async => weg.add(id));
      final neu = P256Paar.neu();
      e.anfragen.add(Verlaufsanfrage(id: '9', deviceId: 'dev_x', pubkey: neu.oeffentlichB64, label: 'Laptop'));
      m.pruefen();
      expect(gezeigt, isEmpty); // App offen: das Fenster fragt
      vorn = false;
      m.pruefen();
      m.pruefen();
      expect(gezeigt.single.anfrage!.id, '9');
      e.anfragen.clear();
      m.pruefen();
      expect(weg, ['9']);
    });
  });

  group('FCM-Inhalt fuer die Knoepfe', () {
    late NachrichtenSpeicher speicher;
    setUp(() async {
      speicher = NachrichtenSpeicher(SpeicherAblage());
      await speicher.laden('7');
      speicher.gespraecheSetzen([
        Gespraech.ausJson({'id': 'bewohner', 'kind': 'group', 'title': 'Bewohner', 'topic_prefix': 'group/bewohner'}),
        Gespraech.ausJson({'id': 'allgemein', 'kind': 'bcast', 'title': 'Ankündigungen', 'topic_prefix': 'bcast/allgemein'}),
      ]);
      speicher.personenSetzen([const Person(id: '11', name: 'Hans')]);
    });

    Nachricht n(String conv, int id) => Nachricht(
        convId: conv, art: 'group', senderId: '11', clientMsgId: 'c$id', zeit: DateTime.fromMillisecondsSinceEpoch(1700000000000), serverId: id, text: 'Hallo');

    test('Gruppe: Absender, Chat, Nachricht, Antworten; Kanal ohne Antworten', () async {
      final s = _Store([n('bewohner', 4), n('allgemein', 5)]);
      final g = await meldungAusPush({'typ': 'nachricht', 'convId': 'bewohner', 'msgId': '4'}, api: s, speicher: speicher, entschluesseln: (_, _) async => null, eigeneId: '7');
      expect(g!.absender, 'Hans');
      expect(g.chat, 'Bewohner');
      expect(g.nachricht, 'c4');
      expect(g.antworten, isTrue);
      expect(g.konto, '7');
      final k = await meldungAusPush({'typ': 'nachricht', 'convId': 'allgemein', 'msgId': '5'}, api: s, speicher: speicher, entschluesseln: (_, _) async => null, eigeneId: '7');
      expect(k!.antworten, isFalse);
    });

    test('Verlaufsanfrage: offene Anfrage fuer die Knoepfe, ohne Netz der alte Hinweis', () async {
      final neu = P256Paar.neu();
      final a = Verlaufsanfrage(id: '5', deviceId: 'dev_neu', pubkey: neu.oeffentlichB64, label: 'Pixel 9');
      final m = await meldungAusPush({'typ': 'verlaufsanfrage'},
          api: _Store(const []), speicher: speicher, entschluesseln: (_, _) async => null, eigeneId: '7', offeneAnfrage: () async => a);
      expect(m!.anfrage, same(a));
      expect(m.konto, '7');
      expect(m.text, contains(a.fingerabdruck));
      final ohne = await meldungAusPush({'typ': 'verlaufsanfrage'},
          api: _Store(const []), speicher: speicher, entschluesseln: (_, _) async => null, eigeneId: '7', offeneAnfrage: () async => throw StateError('offline'));
      expect(ohne!.anfrage, isNull);
      expect(ohne.convId, '');
      // Server erreichbar, aber nichts zu entscheiden (dieses Geraet ist nicht bestaetigt oder schon erledigt):
      // keine Meldung, die ins Leere fuehrt
      final nichts = await meldungAusPush({'typ': 'verlaufsanfrage'},
          api: _Store(const []), speicher: speicher, entschluesseln: (_, _) async => null, eigeneId: '7', offeneAnfrage: () async => null);
      expect(nichts, isNull);
    });
  });

  group('Eigene Toene', () {
    late List<Ton> gespielt;
    late MessengerEinstellungen e;
    final g = Gespraech.ausJson({'id': 'bewohner', 'kind': 'group', 'title': 'Bewohner', 'topic_prefix': 'group/bewohner'});
    final kanal = Gespraech.ausJson({'id': notfallKanal, 'kind': 'bcast', 'title': 'Notfall', 'topic_prefix': 'bcast/notfall'});
    final x = Nachricht(convId: 'bewohner', art: 'group', senderId: '11', clientMsgId: 'c1', zeit: DateTime(2026), text: 'Hallo');
    setUp(() {
      gespielt = Toene.attrappe = [];
      e = MessengerEinstellungen(AppSpeicher.imSpeicher());
    });
    tearDown(() => Toene.attrappe = null);

    test('anderer Chat: neu; offener Chat: leise; Notfall: Alarm; Entwarnung und Verstanden: ok', () {
      final h = AppHinweise(e, sireneNativ: false);
      h.neueNachricht(g, x, 'Hans', imOffenenChat: false);
      h.neueNachricht(g, x, 'Hans', imOffenenChat: true);
      h.notfall(kanal, x, 'Hans');
      h.entwarnung();
      h.notfallBestaetigt(notfallKanal);
      expect(gespielt, [Ton.neu, Ton.leise, Ton.alarm, Ton.ok, Ton.ok]);
    });

    test('Einstellungen schalten aus (Notfall und Entwarnung klingen immer); Android: Sirene aus Kotlin', () async {
      await e.setzen('toene', false);
      await e.setzen('ton_offener_chat', false);
      final h = AppHinweise(e, sireneNativ: true);
      h.neueNachricht(g, x, 'Hans', imOffenenChat: false);
      h.neueNachricht(g, x, 'Hans', imOffenenChat: true);
      h.notfall(kanal, x, 'Hans');
      h.notfallBestaetigt(notfallKanal);
      h.entwarnung();
      expect(gespielt, [Ton.ok]);
      expect(AppHinweise(e, sireneNativ: false)..notfall(kanal, x, 'Hans'), isNotNull);
      expect(gespielt.last, Ton.alarm);
    });

    test('Einstellung „Ton im offenen Chat“ bleibt gespeichert', () async {
      final s = AppSpeicher.imSpeicher();
      await MessengerEinstellungen(s).setzen('ton_offener_chat', false);
      final neu = MessengerEinstellungen(s);
      await neu.laden();
      expect(neu.tonOffenerChat, isFalse);
      expect(neu.toene, isTrue);
    });

    test('alle Toene liegen als Asset bereit', () async {
      for (final t in Ton.values) {
        final b = await rootBundle.load(t.asset);
        expect(String.fromCharCodes(b.buffer.asUint8List(0, 4)), 'RIFF');
      }
    });
  });
}
