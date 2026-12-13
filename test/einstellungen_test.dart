// SPDX-License-Identifier: GPL-3.0-or-later
// Issue #15, Punkt 6: Darstellung (Thema, Schrift, Datum/Zeit, Sprache) und App-Sperre.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/app.dart';
import 'package:rosenweg_messenger_app/attrappe.dart';
import 'package:rosenweg_messenger_app/plattform/geraete_sperre.dart';
import 'package:rosenweg_messenger_app/seiten/chats.dart';
import 'package:rosenweg_messenger_app/seiten/darstellung.dart';
import 'package:rosenweg_messenger_app/seiten/einstellungen_darstellung.dart';
import 'package:rosenweg_messenger_app/seiten/rahmen.dart';

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);
  setUp(() {
    Darstellung.aktuell = Darstellung(AppSpeicher.imSpeicher());
    GeraeteSperre.testMoeglich = null;
    GeraeteSperre.testPruefen = null;
  });

  final z = DateTime(2026, 3, 7, 9, 5);

  group('Formate', () {
    test('alle Datumsformate wie Fossify, Standard wie bisher', () {
      expect([for (final f in datumsFormate) formatieren(f, z)], [
        '7.3.2026',
        '07.03.2026',
        '07/03/2026',
        '03/07/2026',
        '2026-03-07',
        '7 März 2026',
        'März 7 2026',
        '03-07-2026',
        '07-03-2026',
      ]);
      expect(formatieren('d MMMM yyyy', z, englisch: true), '7 March 2026');
    });

    test('ohne Jahr fuer die Chatliste', () {
      expect([for (final f in datumsFormate) formatieren(ohneJahr(f), z)],
          ['7.3.', '07.03.', '07/03', '03/07', '03-07', '7 März', 'März 7', '03-07', '07-03']);
    });

    test('Zeit 24 h und 12 h', () async {
      final d = Darstellung.aktuell;
      expect(d.uhr(DateTime(2026, 1, 1, 14, 5)), '14:05');
      await d.uhr24Setzen(false);
      expect(d.uhr(DateTime(2026, 1, 1, 14, 5)), '2:05 PM');
      expect(d.uhr(DateTime(2026, 1, 1, 0, 30)), '12:30 AM');
      expect(d.uhr(DateTime(2026, 1, 1, 12, 0)), '12:00 PM');
    });

    test('zeitKurz der Chatliste folgt den Einstellungen', () async {
      final jetzt = DateTime(2026, 12, 10, 18);
      expect(zeitKurz(DateTime(2026, 12, 10, 8, 3), jetzt: jetzt), '08:03');
      expect(zeitKurz(DateTime(2026, 12, 9, 8), jetzt: jetzt), 'gestern');
      expect(zeitKurz(DateTime(2026, 12, 7, 8), jetzt: jetzt), 'Mo');
      expect(zeitKurz(DateTime(2026, 11, 3, 8), jetzt: jetzt), '3.11.', reason: 'Standard wie bisher');
      final d = Darstellung.aktuell;
      await d.datumsformatSetzen('yyyy-MM-dd');
      await d.spracheSetzen(Sprache.englisch);
      await d.uhr24Setzen(false);
      expect(zeitKurz(DateTime(2026, 11, 3, 8), jetzt: jetzt), '11-03');
      expect(zeitKurz(DateTime(2026, 12, 9, 8), jetzt: jetzt), 'yesterday');
      expect(zeitKurz(DateTime(2026, 12, 7, 8), jetzt: jetzt), 'Mon');
      expect(zeitKurz(DateTime(2026, 12, 10, 8, 3), jetzt: jetzt), '8:03 AM');
      expect(d.datumZeit(DateTime(2026, 11, 3, 20, 1)), '2026-11-03 8:01 PM');
    });
  });

  group('Darstellung speichern', () {
    test('Werte bleiben im App-Speicher', () async {
      final s = AppSpeicher.imSpeicher();
      final a = Darstellung(s);
      await a.laden();
      expect(a.thema, Thema.system);
      expect(a.sprache, Sprache.deutsch, reason: 'wie bisher Deutsch, auch auf englischen Geraeten');
      expect(a.sperre, SperrArt.aus);
      await a.themaSetzen(Thema.schwarz);
      await a.schriftSetzen(Schrift.sehrGross);
      await a.datumsformatSetzen('dd/MM/yyyy');
      await a.uhr24Setzen(false);
      await a.spracheSetzen(Sprache.englisch);
      await a.sperrZeitSetzen(300);
      await a.sperreSetzen(SperrArt.pin, pin: SperrPin.ableiten('1234'));
      final b = Darstellung(s);
      await b.laden();
      expect(b.thema, Thema.schwarz);
      expect(b.themaModus, ThemeMode.dark);
      expect(b.schrift, Schrift.sehrGross);
      expect(b.datumsformat, 'dd/MM/yyyy');
      expect(b.uhr24, isFalse);
      expect(b.sprache, Sprache.englisch);
      expect(b.locale, const Locale('en'));
      expect(b.sperrZeit, 300);
      expect(b.sperre, SperrArt.pin);
      expect(SperrPin.stimmt('1234', (await b.gespeichertePin())!), isTrue);
    });

    test('PIN-Sperre ohne gespeicherte PIN faellt weg (nie ausgesperrt)', () async {
      final s = AppSpeicher.imSpeicher();
      await s.schreiben('sperre', 'pin');
      final d = Darstellung(s);
      await d.laden();
      expect(d.sperre, SperrArt.aus);
    });

    test('unbekannte Werte: Standard', () async {
      final s = AppSpeicher.imSpeicher();
      await s.schreiben('thema', 'lila');
      await s.schreiben('datumsformat', 'kaputt');
      final d = Darstellung(s);
      await d.laden();
      expect(d.thema, Thema.system);
      expect(d.datumsformat, datumsFormate.first);
    });
  });

  test('PIN: nur Salz und Ableitung, falsche PIN geht nicht', () {
    final g = SperrPin.ableiten('2468');
    expect(g.values.join(), isNot(contains('2468')));
    expect(SperrPin.stimmt('2468', g), isTrue);
    expect(SperrPin.stimmt('2469', g), isFalse);
    expect(SperrPin.stimmt('', g), isFalse);
    expect(SperrPin.ableiten('2468')['wert'], isNot(g['wert']), reason: 'neues Salz je PIN');
  });

  group('Rahmen', () {
    Future<RosenwegSitzung> zeigen(WidgetTester t, Darstellung d, {DateTime Function()? jetzt}) async {
      t.view.physicalSize = const Size(600, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final s = RosenwegSitzung(appAngaben, transport: Attrappe());
      await s.starten();
      await t.pumpWidget(MessengerRahmen(
        sitzung: s,
        darstellung: d,
        jetzt: jetzt,
        inhalt: (c) => Scaffold(
          body: Builder(
            builder: (c) => Column(children: [
              Text('Inhalt ${Theme.of(c).brightness.name}', key: const Key('inhalt')),
              Text('sprache ${Localizations.localeOf(c)} ${MaterialLocalizations.of(c).runtimeType}'),
              Text('schrift ${MediaQuery.textScalerOf(c).scale(10).toStringAsFixed(1)}'),
              const TextField(key: Key('feld')),
            ]),
          ),
        ),
      ));
      await t.pumpAndSettle();
      return s;
    }

    testWidgets('Thema, Schrift und Sprache wirken auf die ganze App', (t) async {
      final d = Darstellung(AppSpeicher.imSpeicher());
      await zeigen(t, d);
      expect(find.text('Inhalt light'), findsOneWidget);
      expect(find.textContaining('sprache de_CH MaterialLocalizationDe'), findsOneWidget);
      expect(find.text('schrift 10.0'), findsOneWidget);
      await d.themaSetzen(Thema.schwarz);
      await d.schriftSetzen(Schrift.gross);
      await d.spracheSetzen(Sprache.englisch);
      await t.pumpAndSettle();
      expect(find.text('Inhalt dark'), findsOneWidget);
      expect(find.textContaining('sprache en MaterialLocalizationEn'), findsOneWidget);
      expect(find.text('schrift 11.5'), findsOneWidget);
      final grund = Theme.of(t.element(find.byKey(const Key('inhalt')))).colorScheme.surface;
      expect(grund, Colors.black);
      await d.themaSetzen(Thema.hell);
      await t.pumpAndSettle();
      expect(find.text('Inhalt light'), findsOneWidget);
    });

    testWidgets('PIN-Sperre: beim Start gesperrt, falsche PIN, richtige PIN, nach Hintergrund wieder', (t) async {
      final d = Darstellung(AppSpeicher.imSpeicher());
      await d.sperreSetzen(SperrArt.pin, pin: SperrPin.ableiten('1357'));
      var uhr = DateTime(2026, 12, 10, 12);
      await zeigen(t, d, jetzt: () => uhr);
      expect(find.byKey(const Key('app-sperre')), findsOneWidget);
      expect(find.byKey(const Key('inhalt')), findsNothing, reason: 'Inhalt verborgen');

      Future<void> eingeben(String pin) async {
        for (final z in pin.split('')) {
          await t.tap(find.byKey(Key('pin-$z')));
        }
        await t.tap(find.byKey(const Key('pin-ok')));
        await t.pumpAndSettle();
      }

      await eingeben('1111');
      expect(find.byKey(const Key('pin-fehler')), findsOneWidget);
      expect(find.byKey(const Key('app-sperre')), findsOneWidget);
      await eingeben('1357');
      expect(find.byKey(const Key('app-sperre')), findsNothing);
      expect(find.byKey(const Key('inhalt')), findsOneWidget);

      // kurz weg (unter 30 s): bleibt offen
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      uhr = uhr.add(const Duration(seconds: 10));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('app-sperre')), findsNothing);

      // laenger weg: wieder gesperrt
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      uhr = uhr.add(const Duration(seconds: 31));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('app-sperre')), findsOneWidget);
    });

    testWidgets('PIN-Sperre: nach 5 Fehlversuchen 30 Sekunden warten', (t) async {
      final d = Darstellung(AppSpeicher.imSpeicher());
      await d.sperreSetzen(SperrArt.pin, pin: SperrPin.ableiten('1357'));
      await zeigen(t, d);
      for (var i = 0; i < 5; i++) {
        await t.tap(find.byKey(const Key('pin-2')));
        await t.tap(find.byKey(const Key('pin-ok')));
        await t.pumpAndSettle();
      }
      expect(find.textContaining('Zu viele Versuche'), findsOneWidget);
      await t.pump(const Duration(seconds: 31));
    });

    testWidgets('Geraetesperre (Android): Abfrage beim Start, bestaetigt = offen', (t) async {
      var gefragt = 0;
      GeraeteSperre.testMoeglich = () async => true;
      GeraeteSperre.testPruefen = () async {
        gefragt++;
        return gefragt > 1; // erst abgebrochen, dann bestaetigt
      };
      final d = Darstellung(AppSpeicher.imSpeicher());
      await d.sperreSetzen(SperrArt.geraet);
      await zeigen(t, d);
      expect(gefragt, 1);
      expect(find.byKey(const Key('app-sperre')), findsOneWidget);
      await t.tap(find.byKey(const Key('sperre-geraet')));
      await t.pumpAndSettle();
      expect(gefragt, 2);
      expect(find.byKey(const Key('app-sperre')), findsNothing);
    });

    testWidgets('Geraetesperre ohne Bildschirmsperre am Geraet: Sperre faellt weg', (t) async {
      GeraeteSperre.testMoeglich = () async => false;
      GeraeteSperre.testPruefen = () async => false;
      final d = Darstellung(AppSpeicher.imSpeicher());
      await d.sperreSetzen(SperrArt.geraet);
      await zeigen(t, d);
      expect(find.byKey(const Key('app-sperre')), findsNothing);
      expect(d.sperre, SperrArt.aus);
    });

    testWidgets('PIN vergessen: Abmelden hebt die Sperre auf', (t) async {
      final d = Darstellung(AppSpeicher.imSpeicher());
      await d.sperreSetzen(SperrArt.pin, pin: SperrPin.ableiten('1357'));
      // Abmelden der Basis auf Android (Testumgebung = Android)
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(RosenwegPlattform.kanal, (_) async => null);
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(RosenwegPlattform.kanal, null));
      final s = await zeigen(t, d);
      await t.tap(find.byKey(const Key('pin-vergessen')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('pin-abmelden')));
      for (var i = 0; i < 20 && d.sperre != SperrArt.aus; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await t.pump();
      }
      expect(s.phase, isNot(Phase.bereit));
      expect(d.sperre, SperrArt.aus);
    });
  });

  group('Einstellungsseite', () {
    Future<void> seite(WidgetTester t, Darstellung d) async {
      t.view.physicalSize = const Size(600, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: RosenwegEinstellungenSeite(app: appAngaben, abschnitte: darstellungsEinstellungen(d)),
      ));
      await t.pumpAndSettle();
    }

    testWidgets('Rosenweg oben, darunter Darstellung und App-Sperre', (t) async {
      final d = Darstellung(AppSpeicher.imSpeicher());
      await seite(t, d);
      final oben = t.getTopLeft(find.byKey(const Key('einstellungen-rosenweg'))).dy;
      final darstellung = t.getTopLeft(find.byKey(const Key('einstellungen-darstellung'))).dy;
      final sperre = t.getTopLeft(find.byKey(const Key('einstellungen-sperre'))).dy;
      expect(oben, lessThan(darstellung));
      expect(darstellung, lessThan(sperre));
      expect(find.text('Wie das System (hell oder dunkel)'), findsOneWidget);
      expect(find.text('15.2.2023 (Standard)'), findsOneWidget);
    });

    testWidgets('Thema und Datumsformat waehlen', (t) async {
      final d = Darstellung(AppSpeicher.imSpeicher());
      await seite(t, d);
      await t.tap(find.byKey(const Key('thema')));
      await t.pumpAndSettle();
      await t.tap(find.text('Dunkel').last);
      await t.pumpAndSettle();
      expect(d.thema, Thema.dunkel);
      await t.tap(find.byKey(const Key('datumsformat')));
      await t.pumpAndSettle();
      await t.tap(find.text('2023-02-15').last);
      await t.pumpAndSettle();
      expect(d.datumsformat, 'yyyy-MM-dd');
      await t.tap(find.byKey(const Key('uhr24')));
      await t.pumpAndSettle();
      expect(d.uhr24, isFalse);
    });

    testWidgets('App-Sperre mit PIN einrichten, aendern nur mit alter PIN, ausschalten', (t) async {
      final d = Darstellung(AppSpeicher.imSpeicher());
      await seite(t, d);
      expect(find.byKey(const Key('sperre-geraet')), findsNothing);
      await t.tap(find.byKey(const Key('sperre')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('sperre-geraet')), findsNothing, reason: 'ohne Bildschirmsperre (Computer, Browser) nur PIN');
      await t.tap(find.byKey(const Key('sperre-pin')));
      await t.pumpAndSettle();

      Future<void> pin(String p) async {
        await t.enterText(find.byKey(const Key('pin-feld')), p);
        await t.pump();
        await t.tap(find.byKey(const Key('pin-weiter')));
        await t.pumpAndSettle();
      }

      // zu kurz: OK bleibt aus
      await t.enterText(find.byKey(const Key('pin-feld')), '12');
      await t.pump();
      expect(t.widget<FilledButton>(find.byKey(const Key('pin-weiter'))).onPressed, isNull);
      await pin('2580');
      await pin('2580');
      expect(d.sperre, SperrArt.pin);
      expect(find.byKey(const Key('pin-aendern')), findsOneWidget);
      expect(find.byKey(const Key('sperre-zeit')), findsOneWidget);

      // ausschalten mit falscher PIN: bleibt
      await t.tap(find.byKey(const Key('sperre')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('sperre-aus')));
      await t.pumpAndSettle();
      await pin('0000');
      expect(d.sperre, SperrArt.pin);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();

      // mit richtiger PIN: aus
      await t.tap(find.byKey(const Key('sperre')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('sperre-aus')));
      await t.pumpAndSettle();
      await pin('2580');
      expect(d.sperre, SperrArt.aus);
      expect(await d.gespeichertePin(), isNull);
    });

    testWidgets('Android mit Bildschirmsperre: Fingerabdruck/Geraete-PIN waehlbar', (t) async {
      GeraeteSperre.testMoeglich = () async => true;
      var gefragt = 0;
      GeraeteSperre.testPruefen = () async {
        gefragt++;
        return true;
      };
      final d = Darstellung(AppSpeicher.imSpeicher());
      await seite(t, d);
      await t.tap(find.byKey(const Key('sperre')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('sperre-geraet')));
      await t.pumpAndSettle();
      expect(gefragt, 1, reason: 'einmal pruefen, ob es geht');
      expect(d.sperre, SperrArt.geraet);
      await t.pump(const Duration(seconds: 5));
    });
  });
}
