// SPDX-License-Identifier: GPL-3.0-or-later
// SMS-Rest (Issue #15, Punkt 7): Mehrfachauswahl, gesperrte Nummern
// importieren/exportieren, XML-Import, Sprachnachricht, vCard, Video,
// Kontaktfotos, Sprung zur Nachricht, Fehlertexte, Gruppenabfrage, ungueltige Nummer.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/messenger/protokoll.dart';
import 'package:rosenweg_messenger_app/seiten/sms_gespraech.dart';
import 'package:rosenweg_messenger_app/seiten/sms_verwaltung.dart';
import 'package:rosenweg_messenger_app/sms/sms_dienst.dart';
import 'package:rosenweg_messenger_app/sms/sms_modell.dart';

import 'sms_test.dart' show FakeSms;

/// Fake mit den neuen Methoden des Kanals.
class FakeSmsRest extends FakeSms {
  Uint8List? foto = Uint8List.fromList([1, 2, 3]);
  Uint8List? aufnahme = Uint8List.fromList(List.filled(10, 7));
  Uint8List? video;
  bool mikrofon = true;

  /// Aeltere Seite: Nachrichten vor einem Zeitpunkt (Thread 1).
  List<Map<String, Object?>> aeltere = [];

  @override
  Future<Object?> rufen(String methode, [Map<String, Object?>? a]) async {
    switch (methode) {
      case 'kontaktFoto':
        aufrufe.add((methode, a));
        return foto;
      case 'aufnahmeStarten':
        aufrufe.add((methode, a));
        return mikrofon;
      case 'aufnahmeBeenden':
        aufrufe.add((methode, a));
        return aufnahme;
      case 'videoVerkleinern':
        aufrufe.add((methode, a));
        return video;
      case 'nachrichten':
        if ((a!['vor'] as int? ?? 0) > 0 && a['thread'] == 1) {
          aufrufe.add((methode, a));
          final l = aeltere;
          aeltere = [];
          return l;
        }
    }
    return super.rufen(methode, a);
  }
}

Map<String, Object?> _sms(int id, String text, DateTime z) =>
    {'id': id, 'mms': false, 'threadId': 1, 'adresse': '+41791112233', 'text': text, 'datum': z.millisecondsSinceEpoch, 'typ': 1, 'status': -1, 'gelesen': true, 'sim': 1, 'anhaenge': <Object?>[]};

Future<SmsDienst> _dienst(WidgetTester? t, FakeSmsRest f) async {
  final s = SmsDienst(f, jetzt: () => DateTime(2026, 12, 10, 14, 5, 9));
  if (t == null) {
    await s.starten();
  } else {
    await t.runAsync(s.starten);
  }
  return s;
}

Future<void> _gespraech(WidgetTester t, SmsDienst s, int thread, {String? ziel}) async {
  t.view.physicalSize = const Size(900, 1200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(home: Scaffold(body: SmsGespraechsAnsicht(sms: s, threadId: thread, ziel: ziel))));
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await t.pumpAndSettle();
}

Future<void> _zu(WidgetTester t, SmsDienst s) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 2));
  s.dispose();
}

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  group('Regeln', () {
    test('ungueltige Nummer wie InvalidNumberDialog', () {
      expect(ungueltigeNummer('+41 79 111 22 33'), isNull);
      expect(ungueltigeNummer('anna@rosenweg.ch'), isNull, reason: 'MMS an E-Mail');
      expect(ungueltigeNummer('AB-CD0'), kurznummerHinweis);
      expect(ungueltigeNummer('12'), contains('keine gültige Telefonnummer'));
      expect(ungueltigeNummer('503501'), isNull);
    });

    test('gesperrte Nummern aus einer Datei: Komma (Fork), Zeilen, ohne Doppelte', () {
      expect(nummernAus('+41 79 111 22 33,0791112233\n+41780000000;; +41 78 000 00 00\r\n'), ['+41791112233', '0791112233', '+41780000000']);
    });

    test('vCard schreiben und wieder lesen', () {
      const k = SmsKontakt(name: 'Anna Maria Muster', nummern: ['+41791112233', '0611234567']);
      final t = vcardSchreiben(k);
      expect(t, startsWith('BEGIN:VCARD\r\nVERSION:3.0\r\n'));
      expect(t, contains('N:Muster;Anna Maria;;;'));
      final l = vcardLesen(t);
      expect(l.single.name, 'Anna Maria Muster');
      expect(l.single.telefon, ['+41791112233', '0611234567']);
      expect(vcardSchreiben(const SmsKontakt(name: 'Meier, Hans', nummern: [])), contains('FN:Meier\\, Hans'));
      expect(vcardName(const SmsKontakt(name: 'A/B: C', nummern: [])), 'AB C.vcf');
      expect(vcardName(const SmsKontakt(name: ' ', nummern: [])), 'kontakt.vcf');
    });

    test('Gruppen-MMS erst nach Wahl entschieden', () {
      expect(SmsEinstellungen().gruppenMmsEntschieden, isFalse);
      expect(SmsEinstellungen().mit('gruppenMms', false).gruppenMmsEntschieden, isTrue);
    });

    test('Video wird fuer die MMS verkleinert (als MP4), sonst abgelehnt', () async {
      final d = DateiDaten(name: 'ferien.mov', bytes: Uint8List(1000), typ: 'video/quicktime');
      final a = await mmsTauglich(d, 500, video: (b, g) async => Uint8List(400));
      expect(a!.name, 'ferien.mp4');
      expect(a.typ, 'video/mp4');
      expect(a.bytes.length, 400);
      expect(await mmsTauglich(d, 500, video: (b, g) async => null), isNull);
      expect(await mmsTauglich(d, 500, video: (b, g) async => Uint8List(600)), isNull, reason: 'immer noch zu gross');
      expect(await mmsTauglich(d, 500), isNull, reason: 'ohne Android');
      expect((await mmsTauglich(d, 2000))!.typ, 'video/quicktime', reason: 'passt schon');
    });
  });

  group('SmsDienst', () {
    late FakeSmsRest f;
    late SmsDienst s;

    setUp(() async {
      f = FakeSmsRest();
      s = await _dienst(null, f);
    });

    tearDown(() => s.dispose());

    test('Sendefehler aus dem Zusatz und als Ereignis', () async {
      f.zusatz['sendefehler'] = jsonEncode({'s10': 'Nicht gesendet: kein Mobilfunknetz (S4)'});
      f.nachrichten[1]!.first['typ'] = SmsTyp.fehler;
      await s.modusLaden();
      final n = (await s.nachrichten(1)).first;
      expect(s.fehlerText(n), 'Nicht gesendet: kein Mobilfunknetz (S4)');
      final fehler = <String>[];
      s.fehler.listen(fehler.add);
      f.strom.add({'art': 'fehler', 'text': 'Nicht gesendet: keine Datenverbindung (M8)', 'schluessel': 'm4'});
      await Future<void>.delayed(Duration.zero);
      expect(s.sendefehler['m4'], 'Nicht gesendet: keine Datenverbindung (M8)');
      expect(fehler, ['Nicht gesendet: keine Datenverbindung (M8)']);
      f.nachrichten[1]!.first['typ'] = SmsTyp.gesendet;
      expect(s.fehlerText((await s.nachrichten(1)).first), isNull, reason: 'nur bei nicht gesendeten');
    });

    test('gesperrte Nummern importieren und exportieren', () async {
      await s.nummerSperren('+41790000000');
      expect(await s.nummernImport('079 000 00 00,+41 78 111 22 33\n+41781112233'), 1, reason: 'gleiche Nummer zaehlt nicht doppelt');
      expect(f.gesperrt, ['+41790000000', '+41781112233']);
      expect(await s.nummernExport(), '+41790000000,+41781112233');
    });

    test('Kontaktfoto wird gemerkt, kein Foto = null', () async {
      expect(await s.kontaktFoto('+41791112233'), [1, 2, 3]);
      await s.kontaktFoto('+41791112233');
      expect(f.methoden.where((m) => m == 'kontaktFoto').length, 1);
      f.foto = null;
      expect(await s.kontaktFoto('+41790000000'), isNull);
    });

    test('Sprachnachricht: Grenze mitgeben, Anhang als audio/3gpp', () async {
      expect(await s.aufnahmeStarten(), isTrue);
      expect(f.aufrufe.where((a) => a.$1 == 'aufnahmeStarten').single.$2, {'grenze': 204800});
      final a = await s.aufnahmeBeenden();
      expect(a!.typ, 'audio/3gpp');
      expect(a.name, 'sprachnachricht-20261210-140509.3gp');
      f.aufnahme = null;
      expect(await s.aufnahmeBeenden(), isNull);
    });

    test('Video verkleinern nur, wenn es danach passt', () async {
      f.video = Uint8List(100);
      expect(await s.videoVerkleinern(Uint8List(1000), 200), hasLength(100));
      f.video = Uint8List(300);
      expect(await s.videoVerkleinern(Uint8List(1000), 200), isNull);
    });

    test('nachrichtenBis laedt aeltere, bis die Nachricht da ist', () async {
      f.aeltere = [_sms(3, 'Ganz alt', DateTime(2026, 11, 1))];
      final l = await s.nachrichtenBis(1, 's3');
      expect(l!.map((n) => n.schluessel), ['s3', 's10', 'm4']);
      expect(await s.nachrichtenBis(1, 's999'), isNull);
    });

    test('Import gibt XML wie JSON an Android (Kotlin erkennt die Art)', () async {
      const xml = '<?xml version="1.0"?><smses count="0"></smses>';
      await s.importieren(xml);
      expect(f.aufrufe.where((a) => a.$1 == 'importieren').single.$2!['json'], xml);
    });
  });

  group('Oberflaeche', () {
    testWidgets('Mehrfachauswahl im Gespraech: Auswählen, Alle, Kopieren', (t) async {
      final f = FakeSmsRest();
      final s = await _dienst(t, f);
      String? kopiert;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') kopiert = (c.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await _gespraech(t, s, 1);

      await t.longPress(find.text('Hallo Anna').last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('sms-menue-mehrere')));
      await t.pumpAndSettle();
      expect(find.text('1 ausgewählt'), findsOneWidget);
      await t.tap(find.byTooltip('Alle auswählen'));
      await t.pumpAndSettle();
      expect(find.text('2 ausgewählt'), findsOneWidget);
      // Tipp nimmt eine wieder heraus
      await t.tap(find.text('Foto'));
      await t.pumpAndSettle();
      expect(find.text('1 ausgewählt'), findsOneWidget);
      await t.tap(find.byTooltip('Kopieren'));
      await t.pumpAndSettle();
      expect(kopiert, '[8.12.2026 09:00] Anna Muster: Hallo Anna');
      expect(find.byKey(const Key('sms-auswahl-zahl')), findsNothing);
      await _zu(t, s);
    });

    testWidgets('erster Gruppenversand fragt Gruppen-MMS oder einzeln', (t) async {
      final f = FakeSmsRest();
      final s = await _dienst(t, f);
      await _gespraech(t, s, 2);
      await t.enterText(find.byKey(const Key('sms-eingabe')), 'An alle');
      await t.tap(find.byKey(const Key('sms-senden')));
      await t.pumpAndSettle();
      expect(find.text('Nachricht an mehrere'), findsOneWidget);
      await t.tap(find.byKey(const Key('gruppe-einzeln')));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pumpAndSettle();
      expect(jsonDecode(f.zusatz['einstellungen']!), {'gruppenMms': false});
      expect(f.methoden, contains('senden'));

      // zweites Mal: keine Frage mehr
      await t.enterText(find.byKey(const Key('sms-eingabe')), 'Nochmals');
      await t.tap(find.byKey(const Key('sms-senden')));
      await t.pumpAndSettle();
      expect(find.text('Nachricht an mehrere'), findsNothing);
      await _zu(t, s);
    });

    testWidgets('Absender mit Buchstaben: Hinweis wie InvalidNumberDialog', (t) async {
      final f = FakeSmsRest();
      f.threads.add({'id': 3, 'adressen': ['Swisscom'], 'namen': [null], 'snippet': 'Rechnung', 'datum': 1, 'ungelesen': 0, 'anzahl': 0});
      final s = await _dienst(t, f);
      await _gespraech(t, s, 3);
      await t.tap(find.byKey(const Key('sms-nicht-antwortbar')));
      await t.pumpAndSettle();
      expect(find.text('Ungültige Nummer'), findsOneWidget);
      expect(find.text(kurznummerHinweis), findsOneWidget);
      await _zu(t, s);
    });

    testWidgets('Sendefehler in der Blase, Kontaktfoto im Kopf', (t) async {
      final f = FakeSmsRest();
      f.nachrichten[1]!.first['typ'] = SmsTyp.fehler;
      f.zusatz['sendefehler'] = jsonEncode({'s10': 'Nicht gesendet: Sendegrenze erreicht (S5)'});
      final s = await _dienst(t, f);
      await _gespraech(t, s, 1);
      expect(find.text('Nicht gesendet: Sendegrenze erreicht (S5)'), findsOneWidget);
      expect(find.byKey(const Key('sms-kontaktfoto')), findsOneWidget);
      await _zu(t, s);
    });

    testWidgets('Sprung zur Nachricht aus der Suche', (t) async {
      final f = FakeSmsRest();
      f.aeltere = [_sms(3, 'Ganz alt', DateTime(2026, 11, 1))];
      final s = await _dienst(t, f);
      await _gespraech(t, s, 1, ziel: 's3');
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
      expect(find.text('Ganz alt'), findsOneWidget, reason: 'aeltere nachgeladen');
      expect(f.aufrufe.any((a) => a.$1 == 'nachrichten' && (a.$2!['vor'] as int) > 0), isTrue);
      await t.pumpAndSettle(const Duration(seconds: 2));
      await _zu(t, s);
    });

    testWidgets('neue SMS: ungueltige Nummer wird nicht genommen', (t) async {
      final f = FakeSmsRest();
      final s = await _dienst(t, f);
      await t.pumpWidget(MaterialApp(home: NeueSmsSeite(sms: s)));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('sms-neu-nummer')), '12');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.text('Ungültige Nummer'), findsOneWidget);
      await _zu(t, s);
    });

    testWidgets('gesperrte Nummern: Menue mit Import und Export', (t) async {
      final f = FakeSmsRest();
      final s = await _dienst(t, f);
      await t.pumpWidget(MaterialApp(home: SmsGesperrtSeite(sms: s)));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('sms-nummern-menue')));
      await t.pumpAndSettle();
      expect(find.text('Importieren …'), findsOneWidget);
      expect(find.text('Exportieren …'), findsOneWidget);
      expect(find.text('Nummer sperren'), findsWidgets);
      await _zu(t, s);
    });

    testWidgets('Mehrfachauswahl in der Liste: anheften fuer alle', (t) async {
      final f = FakeSmsRest();
      final s = await _dienst(t, f);
      final auswahl = <int>{1};
      var fertig = false;
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (c, setze) => SmsListenAuswahlLeiste(
              sms: s,
              auswahl: auswahl,
              alle: const [1, 2],
              fertig: () => fertig = true,
              geaendert: () => setze(() {}),
            ),
          ),
        ),
      ));
      expect(find.text('1 ausgewählt'), findsOneWidget);
      await t.tap(find.byTooltip('Alle auswählen'));
      await t.pump();
      expect(find.text('2 ausgewählt'), findsOneWidget);
      await t.tap(find.byTooltip('Anheften'));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
      expect(s.angeheftet, {1, 2});
      expect(fertig, isTrue);
      await _zu(t, s);
    });
  });
}
