// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/app.dart';
import 'package:rosenweg_messenger_app/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/ablage/ablage.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/dienst.dart';
import 'package:rosenweg_messenger_app/messenger/speicher.dart';
import 'package:rosenweg_messenger_app/seiten/einstellungen.dart';
import 'package:rosenweg_messenger_app/seiten/haupt.dart';
import 'package:rosenweg_messenger_app/seiten/sms_gespraech.dart';
import 'package:rosenweg_messenger_app/sms/sms_dienst.dart';
import 'package:rosenweg_messenger_app/sms/sms_modell.dart';
import 'package:rosenweg_messenger_app/sms/sms_plattform.dart';

/// Fake-Kanal: spielt den Kotlin-Teil (SmsKanal.kt) mit einem kleinen SMS-Speicher nach.
class FakeSms implements SmsPlattform {
  FakeSms({this.geteilt = true, this.standard = true});
  bool geteilt;
  bool standard;
  final aufrufe = <(String, Map<String, Object?>?)>[];
  final zusatz = <String, String?>{};
  final strom = StreamController<Map<Object?, Object?>>.broadcast();
  Map<String, Object?>? eingang;
  final gesperrt = <String>[];

  final threads = <Map<String, Object?>>[
    {'id': 1, 'adressen': ['+41791112233'], 'namen': ['Anna Muster'], 'snippet': 'Hallo Anna', 'datum': DateTime(2026, 12, 8, 10).millisecondsSinceEpoch, 'ungelesen': 2, 'anzahl': 2},
    {'id': 2, 'adressen': ['+41794445566', '+41797778899'], 'namen': [null, 'Beat'], 'snippet': 'Gruppe', 'datum': DateTime(2026, 12, 7, 9).millisecondsSinceEpoch, 'ungelesen': 0, 'anzahl': 1},
  ];
  final nachrichten = <int, List<Map<String, Object?>>>{
    1: [
      {'id': 10, 'mms': false, 'threadId': 1, 'adresse': '+41791112233', 'text': 'Hallo Anna', 'datum': DateTime(2026, 12, 8, 9).millisecondsSinceEpoch, 'typ': 1, 'status': -1, 'gelesen': false, 'sim': 1, 'anhaenge': <Object?>[]},
      {'id': 4, 'mms': true, 'threadId': 1, 'adresse': '+41791112233', 'text': 'Foto', 'datum': DateTime(2026, 12, 8, 10).millisecondsSinceEpoch, 'typ': 1, 'status': 0, 'gelesen': false, 'sim': 1, 'anhaenge': [
        {'teil': 99, 'typ': 'text/x-vcard', 'name': 'anna.vcf'},
      ]},
    ],
    2: [
      {'id': 11, 'mms': false, 'threadId': 2, 'adresse': '+41794445566|+41797778899', 'text': 'Gruppe', 'datum': DateTime(2026, 12, 7, 9).millisecondsSinceEpoch, 'typ': 2, 'status': 0, 'gelesen': true, 'sim': 1, 'anhaenge': <Object?>[]},
    ],
  };

  @override
  Stream<Map<Object?, Object?>> get ereignisse => strom.stream;

  @override
  Future<Object?> rufen(String methode, [Map<String, Object?>? a]) async {
    aufrufe.add((methode, a));
    switch (methode) {
      case 'modus':
        return {'telefonie': true, 'geteilt': geteilt, 'standard': standard, 'smsRecht': standard, 'kontakte': true, 'telefon': true};
      case 'zusatz':
        return zusatz;
      case 'zusatzSetzen':
        zusatz[a!['schluessel']! as String] = a['json'] as String?;
        return true;
      case 'gespraeche':
        return threads;
      case 'nachrichten':
        return nachrichten[a!['thread']] ?? const [];
      case 'sims':
        return [
          {'id': 1, 'platz': 1, 'name': 'Swisscom'},
          {'id': 2, 'platz': 2, 'name': 'Salt'},
        ];
      case 'senden':
        return 1;
      case 'threadId':
        return (a!['adressen']! as List).length == 1 ? 1 : 2;
      case 'teilLesen':
        return Uint8List.fromList(utf8.encode('BEGIN:VCARD\nFN:Anna Muster\nTEL:+41791112233\nEND:VCARD'));
      case 'startEingang':
        final e = eingang;
        eingang = null;
        return e;
      case 'gesperrteNummern':
        return gesperrt;
      case 'sperren':
        a!['ja'] == true ? gesperrt.add(a['nummer']! as String) : gesperrt.remove(a['nummer']);
        return true;
      case 'planen':
        final l = (jsonDecode(zusatz['geplant'] ?? '[]') as List)..add({...a!, 'anhaenge': <Object?>[]});
        zusatz['geplant'] = jsonEncode(l);
        return a['id'] ?? 5;
      default:
        return true;
    }
  }

  List<String> get methoden => [for (final a in aufrufe) a.$1];
}

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  group('Regeln', () {
    test('SMS-Laenge wie SmsMessage.calculateLength', () {
      expect(smsLaenge('Hallo'), (teile: 1, uebrig: 155, unicode: false));
      expect(smsLaenge('a' * 160).teile, 1);
      expect(smsLaenge('a' * 161), (teile: 2, uebrig: 145, unicode: false));
      expect(smsLaenge('€').uebrig, 158, reason: 'Erweiterung zaehlt doppelt');
      expect(smsLaenge('Grüezi 👋').unicode, isTrue);
      expect(smsLaenge('ü' * 70).unicode, isFalse, reason: 'ü ist GSM-7');
      expect(smsLaenge('ô' * 71), (teile: 2, uebrig: 63, unicode: true));
    });

    test('einfache Zeichen', () {
      expect(einfacheZeichen('Crème brûlée à Zürich'), 'Creme brulee a Zurich');
    });

    test('Nummern', () {
      expect(nummerNormal('+41 79 111-22 33'), '+41791112233');
      expect(gleicheNummer('079 111 22 33', '+41791112233'), isTrue);
      expect(gleicheNummer('+41791112233', '+41791112234'), isFalse);
      expect(empfaengerAus('079 111 22 33; +41 78 000 00 00\n'), ['0791112233', '+41780000000']);
      expect(istKurznummerMitBuchstaben('Swisscom'), isTrue);
      expect(istKurznummerMitBuchstaben('a@b.ch'), isFalse);
      expect(istKurznummerMitBuchstaben('+41791112233'), isFalse);
    });

    test('vCard', () {
      final k = vcardLesen('BEGIN:VCARD\r\nVERSION:3.0\r\nN:Muster;Anna;;;\r\nTEL;TYPE=CELL:+41 79 111\r\n 22 33\r\nEMAIL:anna@x.ch\r\nORG:Rosenweg\r\nEND:VCARD\r\n');
      expect(k, hasLength(1));
      expect(k.first.name, 'Anna Muster');
      expect(k.first.telefon, ['+41 79 11122 33']);
      expect(k.first.mail, ['anna@x.ch']);
      expect(k.first.firma, 'Rosenweg');
    });

    test('Stichwoerter', () {
      expect(stichwoerterAus('a\r\n\nb\na\n'), ['a', 'b']);
      expect(stichwortGesperrt('GRATIS Gewinnspiel', ['gewinn']), isTrue);
      expect(stichwortGesperrt('Hallo', ['gewinn', ' ']), isFalse);
    });

    test('Modus: SMS nur geteilt und als Standard-SMS-App', () {
      expect(const SmsModus(geteilt: true, standard: true).smsAn, isTrue);
      expect(const SmsModus(geteilt: false, standard: true).smsAn, isFalse);
      expect(const SmsModus(geteilt: false, standard: true).rolleAbgeben, isTrue);
      expect(const SmsModus(geteilt: true, telefonie: true).einrichten, isTrue);
      expect(const SmsModus(geteilt: false, telefonie: true).einrichten, isFalse);
    });

    test('Einstellungen mit Standardwerten wie der Fork', () {
      final e = SmsEinstellungen();
      expect(e.gruppenMms, isTrue);
      expect(e.zustellberichte, isFalse);
      expect(e.mmsGrenze, 204800);
      expect(e.sperrbildschirm, 1);
      expect(e.mit('mmsGrenze', -1).mmsGrenze, -1);
    });

    test('Eingang aus dem Kanal', () {
      expect(SmsDienst.eingangAus({'art': 'ziel', 'ziel': 'sms:3'}), isA<EingangZiel>());
      final s = SmsDienst.eingangAus({'art': 'sms', 'adressen': ['079'], 'text': 'Hi'}) as EingangSms;
      expect(s.adressen, ['079']);
      expect(s.text, 'Hi');
      final t = SmsDienst.eingangAus({
        'art': 'teilen',
        'text': 'x',
        'dateien': [
          {'name': 'a.jpg', 'typ': 'image/jpeg', 'bytes': Uint8List(3)},
          {'name': 'kaputt'},
        ],
      }) as EingangTeilen;
      expect(t.dateien, hasLength(1));
      expect(SmsDienst.eingangAus({'art': '?'}), isNull);
    });
  });

  group('SmsDienst', () {
    late FakeSms f;
    late SmsDienst s;
    var jetzt = DateTime(2026, 12, 9, 12);

    setUp(() async {
      f = FakeSms();
      jetzt = DateTime(2026, 12, 9, 12);
      s = SmsDienst(f, jetzt: () => jetzt);
      await s.starten();
    });

    tearDown(() => s.dispose());

    test('privat: keine SMS, nichts geladen', () async {
      final p = FakeSms(geteilt: false);
      final d = SmsDienst(p);
      await d.starten();
      expect(d.an, isFalse);
      expect(p.methoden, isNot(contains('gespraeche')));
      expect(d.modus.rolleAbgeben, isTrue);
      d.dispose();
    });

    test('nicht moeglich (Web, Desktop, iOS): ruft nie', () async {
      final p = FakeSms();
      final d = SmsDienst(p, moeglich: false);
      await d.starten();
      expect(p.aufrufe, isEmpty);
      d.dispose();
    });

    test('laedt Gespraeche, SIMs; Titel, Ungelesen', () async {
      expect(s.an, isTrue);
      expect(s.gespraeche.map((g) => g.id), [1, 2]);
      expect(s.titel(s.gespraech(2)!), '+41794445566, Beat');
      expect(s.ungelesen, 2);
      await Future<void>.delayed(Duration.zero);
      expect(s.sims, hasLength(2));
    });

    test('anheften sortiert nach oben und wird gespeichert', () async {
      await s.anheften([2], true);
      expect(s.gespraeche.first.id, 2);
      expect(jsonDecode(f.zusatz['angeheftet']!), [2]);
    });

    test('Entwurf zaehlt fuer die Sortierung, leer = weg', () async {
      await s.entwurfSetzen(2, 'Noch offen');
      expect(s.gespraeche.first.id, 2);
      expect(jsonDecode(f.zusatz['entwuerfe']!)['2']['text'], 'Noch offen');
      await s.entwurfSetzen(2, '  ');
      expect(s.entwuerfe, isEmpty);
    });

    test('archivieren und Archiv', () async {
      await s.archivieren([1], true);
      expect(s.gespraeche.map((g) => g.id), [2]);
      expect(s.archiviert.map((g) => g.id), [1]);
      await s.archivieren([1], false);
      expect(s.archiviert, isEmpty);
    });

    test('umbenennen', () async {
      await s.umbenennen(1, 'Anna (Haus 3)');
      expect(s.titel(s.gespraech(1)!), 'Anna (Haus 3)');
      await s.umbenennen(1, '');
      expect(s.titel(s.gespraech(1)!), 'Anna Muster');
    });

    test('ohne Papierkorb: loeschen ruft Android', () async {
      final l = await s.nachrichten(1);
      await s.nachrichtenLoeschen(1, [l.first]);
      expect(f.aufrufe.where((a) => a.$1 == 'loeschen').single.$2, {'id': 10, 'mms': false});
    });

    test('Papierkorb: verstecken, wiederherstellen, nach 30 Tagen weg', () async {
      await s.einstellungSetzen('papierkorb', true);
      final l = await s.nachrichten(1);
      await s.nachrichtenLoeschen(1, l);
      expect(await s.nachrichten(1), isEmpty);
      expect(s.gespraeche.map((g) => g.id), [2], reason: 'ganz im Papierkorb = nicht in der Liste');
      expect(s.imPapierkorb.map((g) => g.id), [1]);
      expect((await s.papierkorbNachrichten(1)).map((n) => n.schluessel), ['s10', 'm4']);
      await s.wiederherstellen(1, [l.first]);
      expect((await s.nachrichten(1)).map((n) => n.schluessel), ['s10']);
      expect(f.methoden, isNot(contains('loeschen')));

      // 31 Tage spaeter: beim Start endgueltig geloescht
      jetzt = jetzt.add(const Duration(days: 31));
      await s.modusLaden();
      expect(f.aufrufe.where((a) => a.$1 == 'loeschen').single.$2, {'id': 4, 'mms': true});
      expect(s.papierkorb, isEmpty);
    });

    test('Gespraech loeschen ohne Papierkorb', () async {
      await s.anheften([1], true);
      await s.gespraecheLoeschen([1]);
      expect(f.aufrufe.where((a) => a.$1 == 'gespraechLoeschen').single.$2, {'thread': 1});
      expect(s.angeheftet, isEmpty);
    });

    test('senden mit SIM und Anhang, Entwurf weg', () async {
      await s.entwurfSetzen(1, 'x');
      final tid = await s.senden(['+41791112233'], 'Hoi', sim: 2, anhaenge: [(name: 'a.jpg', typ: 'image/jpeg', bytes: Uint8List(4))]);
      expect(tid, 1);
      final a = f.aufrufe.where((a) => a.$1 == 'senden').single.$2!;
      expect(a['adressen'], ['+41791112233']);
      expect(a['sim'], 2);
      expect((a['anhaenge']! as List).single, containsPair('name', 'a.jpg'));
      expect(s.entwuerfe, isEmpty);
    });

    test('erneut senden gibt die alte Nachricht mit', () async {
      final n = (await s.nachrichten(1)).first;
      await s.senden(['+41791112233'], n.text, alt: n);
      final a = f.aufrufe.where((a) => a.$1 == 'senden').single.$2!;
      expect(a['alteId'], 10);
      expect(a['alteMms'], false);
    });

    test('Stichwoerter: setzen, Import ohne Doppelte, Export', () async {
      await s.stichwoerterSetzen(['Werbung', ' ', 'Gewinn']);
      expect(s.stichwoerter, ['Gewinn', 'Werbung']);
      expect(await s.stichwoerterImport('Werbung\nKredit\n'), 1);
      expect(s.stichwoerterExport(), 'Gewinn\nKredit\nWerbung');
      expect(jsonDecode(f.zusatz['stichwoerter']!), ['Gewinn', 'Kredit', 'Werbung']);
    });

    test('Nummern sperren', () async {
      await s.nummerSperren('+41790000000');
      expect(await s.gesperrteNummern(), ['+41790000000']);
      await s.nummerSperren('+41790000000', ja: false);
      expect(await s.gesperrteNummern(), isEmpty);
    });

    test('planen landet in geplant', () async {
      await s.planen(threadId: 1, adressen: ['+41791112233'], text: 'Später', zeit: DateTime(2026, 12, 24, 18));
      expect(s.geplantFuer(1).single.text, 'Später');
      expect(s.geplantFuer(1).single.zeit, DateTime(2026, 12, 24, 18));
      expect(s.geplantFuer(2), isEmpty);
    });

    test('Ereignisse: neu laedt, Fehler und Eingang weitergeben', () async {
      final fehler = <String>[];
      final eingaenge = <SmsEingang>[];
      s.fehler.listen(fehler.add);
      s.eingaenge.listen(eingaenge.add);
      final vorher = s.aenderung.value;
      f.strom.add({'art': 'neu', 'thread': 1});
      f.strom.add({'art': 'fehler', 'text': 'kaputt'});
      f.eingang = {'art': 'ziel', 'ziel': 'sms:1'};
      f.strom.add({'art': 'eingang'});
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(s.aenderung.value, greaterThan(vorher));
      expect(fehler, ['kaputt']);
      expect((eingaenge.single as EingangZiel).ziel, 'sms:1');
      expect(f.methoden.where((m) => m == 'gespraeche').length, greaterThanOrEqualTo(2));
    });

    test('Einstellung wird gespeichert', () async {
      await s.einstellungSetzen('zeichenzaehler', true);
      expect(s.einstellungen.zeichenzaehler, isTrue);
      expect(jsonDecode(f.zusatz['einstellungen']!), {'zeichenzaehler': true});
    });
  });

  group('Oberflaeche', () {
    testWidgets('SMS und Rosenweg-Chats in einer Liste, SMS-Gespraech oeffnen und senden', (t) async {
      t.view.physicalSize = const Size(1280, 860);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final server = AttrappeServer(antwortVerzoegerung: null);
      final d = MessengerDienst(
        zugang: AttrappeZugang(),
        api: AttrappeStore(server),
        transport: AttrappeBroker(server),
        speicher: NachrichtenSpeicher(SpeicherAblage()),
        geraetId: () async => 'dev_test',
        notfallWiederholung: const Duration(hours: 1),
      );
      final f = FakeSms();
      final sms = SmsDienst(f);
      final sitzung = RosenwegSitzung(appAngaben, transport: Attrappe());
      await sitzung.starten();
      await t.pumpWidget(RosenwegRahmen(
        sitzung: sitzung,
        inhalt: (_) => Haupt(sitzung: sitzung, dienst: d, sms: sms, einstellungen: MessengerEinstellungen(AppSpeicher.imSpeicher())),
      ));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await t.pumpAndSettle();

      expect(find.text('Anna Muster'), findsOneWidget);
      expect(find.text('+41794445566, Beat'), findsOneWidget);
      expect(find.text('Notfall'), findsOneWidget, reason: 'Rosenweg-Chats daneben');
      expect(find.text('SMS · Hallo Anna'), findsOneWidget);

      await t.tap(find.text('Anna Muster'));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      expect(find.text('Hallo Anna'), findsWidgets);
      expect(find.text('Kontakt ansehen'), findsOneWidget, reason: 'vCard in der MMS');
      expect(f.methoden, contains('gelesen'));

      await t.enterText(find.byKey(const Key('sms-eingabe')), 'Grüezi');
      await t.tap(find.byKey(const Key('sms-senden')));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      final a = f.aufrufe.where((a) => a.$1 == 'senden').single.$2!;
      expect(a['text'], 'Grüezi');
      expect(a['adressen'], ['+41791112233']);

      await t.pumpWidget(const SizedBox());
      d.dispose();
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets('privat und noch SMS-App: Hinweis mit Weg zu den Standard-Apps', (t) async {
      t.view.physicalSize = const Size(412, 860);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final server = AttrappeServer(antwortVerzoegerung: null);
      final d = MessengerDienst(
        zugang: AttrappeZugang(),
        api: AttrappeStore(server),
        transport: AttrappeBroker(server),
        speicher: NachrichtenSpeicher(SpeicherAblage()),
        geraetId: () async => 'dev_test',
        notfallWiederholung: const Duration(hours: 1),
      );
      final f = FakeSms(geteilt: false);
      final sms = SmsDienst(f);
      final sitzung = RosenwegSitzung(appAngaben, transport: Attrappe());
      await sitzung.starten();
      await t.pumpWidget(RosenwegRahmen(
        sitzung: sitzung,
        inhalt: (_) => Haupt(sitzung: sitzung, dienst: d, sms: sms, einstellungen: MessengerEinstellungen(AppSpeicher.imSpeicher())),
      ));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await t.pumpAndSettle();
      expect(find.text('Standard-Apps öffnen'), findsOneWidget);
      expect(find.text('Anna Muster'), findsNothing, reason: 'privat keine SMS');
      await t.tap(find.text('Standard-Apps öffnen'));
      await t.pump();
      expect(f.methoden, contains('standardApps'));

      await t.pumpWidget(const SizedBox());
      d.dispose();
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets('Eigenschaften einer Nachricht', (t) async {
      final f = FakeSms();
      final sms = SmsDienst(f);
      await t.runAsync(sms.starten);
      final g = sms.gespraech(1)!;
      final n = SmsNachricht.aus(f.nachrichten[1]!.first);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: NachrichtDetails(sms: sms, gespraech: g, nachricht: n))));
      expect(find.text('SMS'), findsOneWidget);
      expect(find.text('+41791112233'), findsOneWidget);
      expect(find.text('SIM 1 – Swisscom'), findsOneWidget);
      sms.dispose();
    });
  });
}
