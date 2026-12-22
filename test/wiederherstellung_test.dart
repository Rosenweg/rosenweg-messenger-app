// Wiederherstellungscode: Darstellung und Ableitung (wie Rosenweg Passwort),
// hinterlegen und Geraet bestaetigen gegen die Attrappe (Signaturen mit
// libsodium geprueft), Pflicht nur wo sie niemanden aussperrt, Seiten.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/messenger/ablage/ablage.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/dienst.dart';
import 'package:rosenweg_messenger_app/messenger/e2e/dm.dart';
import 'package:rosenweg_messenger_app/messenger/e2e/krypto.dart' show fingerabdruck;
import 'package:rosenweg_messenger_app/messenger/e2e/wiederherstellung.dart';
import 'package:rosenweg_messenger_app/messenger/speicher.dart';
import 'package:rosenweg_messenger_app/messenger/protokoll.dart' show InboxArt, inboxEreignis;
import 'package:rosenweg_messenger_app/messenger/zugang.dart';
import 'package:rosenweg_messenger_app/seiten/geraete.dart';
import 'package:rosenweg_messenger_app/seiten/wiederherstellung.dart';

Future<void> warten(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late Krypto k;
  setUpAll(() async {
    Protokoll.nurKonsole = true;
    k = await kryptoLaden();
  });

  late AttrappeServer server;
  late E2eDm e2e;
  late MessengerDienst d;

  Future<void> starten({bool pflicht = true}) async {
    server = AttrappeServer(antwortVerzoegerung: null);
    final ablage = SpeicherAblage();
    e2e = E2eDm(geheim: GeheimAblage.imSpeicher(), ablage: ablage, syncAbstand: const Duration(hours: 1), codePflicht: pflicht);
    d = MessengerDienst(
      zugang: AttrappeZugang(),
      api: AttrappeStore(server),
      transport: AttrappeBroker(server),
      speicher: NachrichtenSpeicher(ablage),
      geraetId: () async => 'dev_test',
      dm: e2e,
    );
    await d.starten();
    await warten(300);
  }

  String eigenerSchluessel() => server.geraete['7']!.firstWhere((g) => g['device_id'] == 'dev_test')['pubkey'] as String;

  bool edOk(String pubB64, String text, String sigB64) => k.sodium.crypto.sign.verifyDetached(
      message: Uint8List.fromList(utf8.encode(text)), signature: base64.decode(sigB64), publicKey: base64.decode(pubB64));

  group('Code und Schluessel', () {
    test('Darstellung wie Rosenweg Passwort: 7 Vierergruppen, Lesen verzeiht Schreibweise, Tippfehler faellt auf', () {
      final c = neuerCode(k);
      expect(RegExp(r'^([0-9A-HJKMNP-TV-Z]{4}-){6}[0-9A-HJKMNP-TV-Z]{4}$').hasMatch(c.text), isTrue, reason: c.text);
      expect(c.gruppen, hasLength(7));
      final bytes = codeLesen(k, c.text);
      expect(bytes, hasLength(16));
      expect(codeLesen(k, c.text.toLowerCase().replaceAll('-', ' ')), bytes);
      expect(codeLesen(k, c.text.replaceAll('0', 'O').replaceAll('1', 'l')), bytes);
      // ein Zeichen falsch
      final z = c.text[0] == 'A' ? 'B' : 'A';
      expect(() => codeLesen(k, z + c.text.substring(1)), throwsA(isA<CodeFehler>().having((f) => f.text, 'text', contains('Tippfehler'))));
      expect(() => codeLesen(k, 'ABCD-EFGH'), throwsA(isA<CodeFehler>().having((f) => f.text, 'text', contains('28 Zeichen'))));
      expect(neuerCode(k).text, isNot(c.text));
    });

    test('Ableitung: gleicher Code + gleiches Salz = gleicher Schluessel; anderes Salz oder anderer Code nicht', () {
      final c = neuerCode(k);
      final salz = neuesSalz(k);
      final a = schluesselFuerNeuenCode(k, c, salz);
      final b = codeSchluessel(k, codeLesen(k, c.text), salz, ops: standardOps, mem: standardMem);
      expect(base64.decode(a.oeffentlichB64), hasLength(32));
      expect(b.oeffentlichB64, a.oeffentlichB64);
      expect(schluesselFuerNeuenCode(k, c, neuesSalz(k)).oeffentlichB64, isNot(a.oeffentlichB64));
      expect(schluesselFuerNeuenCode(k, neuerCode(k), salz).oeffentlichB64, isNot(a.oeffentlichB64));
      final sig = b.signieren('hallo');
      expect(edOk(a.oeffentlichB64, 'hallo', sig), isTrue);
      expect(edOk(a.oeffentlichB64, 'hallo!', sig), isFalse);
    });

    test('signierte Texte wie der Server (recovery.js)', () {
      expect(bestaetigenText(userId: '7', deviceId: 'dev_x', keyHash: 'ab12', nonce: 'n1'), 'rw-recovery-trust-v1|7|dev_x|ab12|n1');
      // SHA-256 ueber den Text des Schluessels (nicht ueber dekodierte Bytes), hex klein
      expect(schluesselHash('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(hinterlegenText(userId: '7', deviceId: 'd', nonce: 'n', salt: 's', ops: 3, mem: 67108864, sigPubkey: 'p'),
          'rw-recovery-set-v1|7|d|n|s|3|67108864|p');
    });
  });

  group('Dienst', () {
    tearDown(() => d.dispose());

    test('alter Server: Stand unbekannt, keine Pflicht', () async {
      await starten();
      await e2e.abgleichen();
      expect(e2e.codeStand, isNull);
      expect(e2e.codeFehlt, isFalse);
      expect(e2e.codeEingebbar, isFalse);
    });

    test('Pflicht nur auf bestaetigtem persoenlichem Geraet ohne Code – nie aussperren', () async {
      await starten();
      server.codeGeraet = (kannErzeugen: true, vertraut: true);
      await e2e.abgleichen();
      expect(e2e.codeFehlt, isTrue);
      // nicht bestaetigtes Geraet: koennte gar keinen hinterlegen
      server.codeGeraet = (kannErzeugen: false, vertraut: false);
      await e2e.abgleichen();
      expect(e2e.codeFehlt, isFalse);
      expect(e2e.codeEingebbar, isFalse, reason: 'kein Code vorhanden');
      d.dispose();
      // geteiltes Telefon: keine Pflicht, auch wenn es duerfte
      await starten(pflicht: false);
      server.codeGeraet = (kannErzeugen: true, vertraut: true);
      await e2e.abgleichen();
      expect(e2e.codeFehlt, isFalse);
    });

    test('gerade bestaetigt: Pflicht meldet sich sofort, ohne Neustart und ohne auf den Abgleich zu warten', () async {
      await starten();
      server.codeGeraet = (kannErzeugen: false, vertraut: false);
      await e2e.abgleichen();
      expect(e2e.codeFehlt, isFalse);
      var gemeldet = 0;
      e2e.addListener(() => gemeldet++);
      // ein anderes Geraet bestaetigt dieses: der Server fuehrt es jetzt als bestaetigt
      server.codeGeraet = (kannErzeugen: true, vertraut: true);
      e2e.inbox(InboxArt.verlaufsEntscheid, {'type': 'history-decision', 'deviceId': 'dev_test', 'decision': 'confirmed', 'label': 'Test'});
      await warten(200);
      expect(e2e.codeFehlt, isTrue, reason: 'weniger als die 3 s bis zum Abgleich');
      expect(gemeldet, greaterThan(0), reason: 'die Meldungs-Seite hoert darauf und oeffnet die Pflicht-Seite');
    });

    test('hinterlegen: Code bleibt auf dem Geraet, Server bekommt Salz, Parameter, Schluessel und beide Signaturen', () async {
      await starten();
      server.codeGeraet = (kannErzeugen: true, vertraut: true);
      final c = neuerCode(k);
      await e2e.codeHinterlegen(k, c);
      final b = server.codeAufrufe.single;
      expect(jsonEncode(b), isNot(contains(c.text.replaceAll('-', '').substring(0, 12))));
      expect([b['ops'], b['mem']], [3, 64 * 1024 * 1024]);
      expect(base64.decode(b['salt'] as String), hasLength(16));
      // derselbe Schluessel wie aus dem abgetippten Code
      final s = codeSchluessel(k, codeLesen(k, c.text), base64.decode(b['salt'] as String), ops: 3, mem: 64 * 1024 * 1024);
      expect(b['sigPubkey'], s.oeffentlichB64);
      final text = hinterlegenText(
          userId: '7', deviceId: 'dev_test', nonce: 'nonce-set', salt: b['salt'] as String, ops: 3, mem: 64 * 1024 * 1024, sigPubkey: s.oeffentlichB64);
      expect(edOk(s.oeffentlichB64, text, b['codeSignature'] as String), isTrue);
      expect(base64.decode(b['deviceSignature'] as String), hasLength(64));
      expect(b['sigFormat'], 'p1363');
      expect(e2e.codeStand!.vorhanden, isTrue);
      expect(e2e.codeFehlt, isFalse);
    });

    test('nicht bestaetigtes Geraet darf nicht hinterlegen: verstaendlicher Fehler', () async {
      await starten();
      server.codeGeraet = (kannErzeugen: false, vertraut: false);
      await expectLater(e2e.codeHinterlegen(k, neuerCode(k)),
          throwsA(isA<CodeFehler>().having((f) => f.text, 'text', contains('weil es selbst noch nicht bestätigt ist'))));
      expect(server.code, isNull);
    });

    test('mit Code bestaetigen: richtiger Code geht, falscher und vertippter nicht', () async {
      await starten();
      server.codeGeraet = (kannErzeugen: true, vertraut: true);
      final c = neuerCode(k);
      await e2e.codeHinterlegen(k, c);
      // jetzt ein neues, nicht bestaetigtes Geraet derselben Person
      server.codeGeraet = (kannErzeugen: false, vertraut: false);
      server.codePruefer = (code, nonce, sig) => edOk(
          code['sigPubkey'] as String,
          bestaetigenText(userId: '7', deviceId: 'dev_test', keyHash: schluesselHash(eigenerSchluessel()), nonce: nonce),
          sig);
      await e2e.abgleichen();
      expect(e2e.codeEingebbar, isTrue);
      expect(e2e.eigenerFingerabdruck, fingerabdruck(server.geraete['7']!.firstWhere((g) => g['device_id'] == 'dev_test')['pubkey'] as String));
      await expectLater(e2e.mitCodeBestaetigen(k, neuerCode(k).text),
          throwsA(isA<CodeFehler>().having((f) => f.text, 'text', contains('passt nicht zu deinem Konto'))));
      await expectLater(e2e.mitCodeBestaetigen(k, 'R80M-2T4J'), throwsA(isA<CodeFehler>().having((f) => f.text, 'text', contains('28 Zeichen'))));
      expect(server.codeGeraet!.vertraut, isFalse);
      await e2e.mitCodeBestaetigen(k, c.text.toLowerCase());
      expect(server.codeGeraet!.vertraut, isTrue);
      expect(e2e.vertraut, isTrue);
      expect(e2e.hinweis, contains('jetzt bestätigt'));
    });

    test('Server führt einen anderen Schlüssel für dieses Gerät: nichts unterschrieben', () async {
      await starten();
      server.codeGeraet = (kannErzeugen: true, vertraut: true);
      final c = neuerCode(k);
      await e2e.codeHinterlegen(k, c);
      server
        ..codeGeraet = (kannErzeugen: false, vertraut: false)
        ..codeSchluesselHash = (() => schluesselHash('fremder Schluessel'))
        ..codePruefer = (_, _, _) => fail('darf nicht gesendet werden');
      await expectLater(e2e.mitCodeBestaetigen(k, c.text),
          throwsA(isA<CodeFehler>().having((f) => f.text, 'text', contains('einen anderen Schlüssel'))));
      expect(server.codeGeraet!.vertraut, isFalse);
    });

    test('Meldungen des Servers zum Code: Stand neu, Hinweis nur auf den anderen Geräten', () async {
      await starten();
      server.codeGeraet = (kannErzeugen: true, vertraut: true);
      await e2e.abgleichen();
      expect(inboxEreignis({'type': 'recovery-failed'})!.art, InboxArt.code);
      e2e.inbox(InboxArt.code, {'type': 'recovery-set', 'deviceId': 'dev_test', 'label': 'Mein Handy'});
      expect(e2e.hinweis, isNot(contains('neu erzeugt')), reason: 'selbst ausgelöst');
      e2e.inbox(InboxArt.code, {'type': 'recovery-set', 'deviceId': 'dev_anderes', 'label': 'Altes Handy'});
      expect(e2e.hinweis, allOf(contains('neu erzeugt'), contains('Altes Handy')));
      e2e.inbox(InboxArt.code, {'type': 'recovery-failed', 'deviceId': 'dev_test', 'label': 'Mein Handy'});
      expect(e2e.hinweis, contains('Falscher Wiederherstellungscode'));
      for (final art in ['set', 'trusted', 'failed', 'removed', 'kept']) {
        expect(codeMeldung(art), isNotNull, reason: art);
        expect(codeMeldung(art, 'Handy'), isNotNull, reason: art);
      }
      expect(codeMeldung('x'), isNull);
      await warten(50);
    });

    test('Gerät entfernen, das den Code erzeugt hat: bestätigtes Gerät unterschreibt, sonst bleibt der Code', () async {
      await starten();
      server.codeGeraet = (kannErzeugen: true, vertraut: true);
      await e2e.codeHinterlegen(k, neuerCode(k));
      // der Code stammt vom (verlorenen) alten Handy
      server.geraete['7']!.add({'device_id': 'dev_alt', 'pubkey': eigenerSchluessel(), 'label': 'Altes Handy', 'revoked_at': null});
      server.code!['deviceId'] = 'dev_alt';
      final alt = (await e2e.eigeneGeraete()).firstWhere((g) => g.deviceId == 'dev_alt');
      await e2e.geraetEntfernen(alt);
      final b = server.entfernBelege.single;
      expect([b['byDeviceId'], b['nonce'], b['sigFormat']], ['dev_test', 'nonce-remove', 'p1363']);
      expect(base64.decode(b['signature'] as String), hasLength(64));
      expect(entfernenText(userId: '7', byDeviceId: 'dev_test', deviceId: 'dev_alt', nonce: 'n'), 'rw-recovery-remove-v1|7|dev_test|dev_alt|n');
      expect(server.code, isNull);
      expect(e2e.hinweis, contains('Wiederherstellungscode gelöscht'));
      expect(e2e.codeFehlt, isTrue, reason: 'Pflicht: gleich einen neuen erzeugen');
      // nicht bestätigtes Gerät: entfernt trotzdem, ohne Beleg – der Code bleibt, mit Warnung
      await e2e.codeHinterlegen(k, neuerCode(k));
      server.geraete['7']!.add({'device_id': 'dev_alt2', 'pubkey': eigenerSchluessel(), 'label': 'Tablet', 'revoked_at': null});
      server.code!['deviceId'] = 'dev_alt2';
      server.codeGeraet = (kannErzeugen: false, vertraut: false);
      await e2e.abgleichen();
      await e2e.geraetEntfernen((await e2e.eigeneGeraete()).firstWhere((g) => g.deviceId == 'dev_alt2'));
      expect(server.entfernBelege.last, isEmpty);
      expect(server.code, isNotNull);
      expect(e2e.hinweis, contains('Wiederherstellungscode prüfen'));
    });

    test('Server nennt zu schwache Parameter: abgelehnt, nichts gesendet', () async {
      await starten();
      server
        ..codeGeraet = (kannErzeugen: false, vertraut: false)
        ..code = {'salt': base64.encode(neuesSalz(k)), 'ops': 1, 'mem': 8 * 1024, 'sigPubkey': ''}
        ..codePruefer = (_, _, _) => fail('darf nicht gesendet werden');
      await expectLater(e2e.mitCodeBestaetigen(k, neuerCode(k).text),
          throwsA(isA<CodeFehler>().having((f) => f.text, 'text', contains('unerwartete Parameter'))));
    });
  });

  group('Seiten', () {
    tearDown(() => d.dispose());

    Future<void> echt(WidgetTester t, [int ms = 300]) async {
      await t.runAsync(() => warten(ms));
      await t.pumpAndSettle();
    }

    testWidgets('Code erzeugen: zeigen, zwei Gruppen abtippen, erst dann hinterlegt; Pflicht laesst sich nicht verlassen', (t) async {
      await t.runAsync(starten);
      server.codeGeraet = (kannErzeugen: true, vertraut: true);
      await t.runAsync(e2e.abgleichen);
      await t.pumpWidget(MaterialApp(home: CodeErzeugenSeite(dienst: d, e2e: e2e, pflicht: true, krypto: () async => k)));
      expect(find.textContaining('braucht jetzt einen Wiederherstellungscode'), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
      await t.tap(find.byKey(const Key('code-erzeugen')));
      await echt(t);
      final code = t.widget<SelectableText>(find.byKey(const Key('neuer-code'))).data!;
      expect(server.code, isNull, reason: 'noch nicht hinterlegt');
      await t.tap(find.byKey(const Key('code-weiter')));
      await t.pumpAndSettle();
      final g = code.split('-');
      await t.enterText(find.byKey(const Key('code-gruppe-a')), 'XXXX');
      await t.enterText(find.byKey(const Key('code-gruppe-b')), g[kontrollGruppen[1]]);
      await t.tap(find.byKey(const Key('code-hinterlegen')));
      await echt(t);
      expect(find.textContaining('stimmt nicht mit dem Code überein'), findsOneWidget);
      expect(server.code, isNull);
      expect(find.byKey(const Key('code-spaeter')), findsNothing, reason: 'Vertippen ist kein Ausfall');
      await t.enterText(find.byKey(const Key('code-gruppe-a')), g[kontrollGruppen[0]].toLowerCase());
      await t.tap(find.byKey(const Key('code-hinterlegen')));
      await echt(t);
      expect(find.byKey(const Key('code-fertig')), findsOneWidget);
      expect(server.code, isNotNull);
      expect(e2e.codeFehlt, isFalse);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('Pflicht sperrt nicht aus: scheitert der Server, gibt es «Später»', (t) async {
      await t.runAsync(starten);
      server.codeGeraet = (kannErzeugen: true, vertraut: true);
      await t.runAsync(e2e.abgleichen);
      await t.pumpWidget(MaterialApp(home: CodeErzeugenSeite(dienst: d, e2e: e2e, pflicht: true, krypto: () async => k)));
      await t.tap(find.byKey(const Key('code-erzeugen')));
      await echt(t);
      final g = t.widget<SelectableText>(find.byKey(const Key('neuer-code'))).data!.split('-');
      await t.tap(find.byKey(const Key('code-weiter')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('code-gruppe-a')), g[kontrollGruppen[0]]);
      await t.enterText(find.byKey(const Key('code-gruppe-b')), g[kontrollGruppen[1]]);
      server.codeGeraet = (kannErzeugen: false, vertraut: false); // Server lehnt ab
      await t.tap(find.byKey(const Key('code-hinterlegen')));
      await echt(t);
      expect(find.byKey(const Key('code-fehler')), findsOneWidget);
      expect(find.byKey(const Key('code-spaeter')), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('Meine Geräte: Abschnitt Wiederherstellungscode, eingeben bestätigt dieses Gerät', (t) async {
      await t.runAsync(starten);
      server.codeGeraet = (kannErzeugen: true, vertraut: true);
      final c = neuerCode(k);
      await t.runAsync(() => e2e.codeHinterlegen(k, c));
      server.codeGeraet = (kannErzeugen: false, vertraut: false);
      await t.pumpWidget(MaterialApp(home: GeraeteSeite(dienst: d)));
      await echt(t);
      expect(find.textContaining('Eingerichtet'), findsOneWidget);
      expect(find.byKey(const Key('code-neu')), findsNothing, reason: 'nicht bestätigtes Gerät darf keinen neuen Code setzen');
      await t.ensureVisible(find.byKey(const Key('code-eingeben')));
      await t.tap(find.byKey(const Key('code-eingeben')));
      await t.pumpAndSettle();
      // die Seite laedt libsodium selbst (hier schon geladen)
      await t.enterText(find.byKey(const Key('code-eingabe')), c.text);
      await t.tap(find.byKey(const Key('code-bestaetigen')));
      await echt(t);
      expect(find.byKey(const Key('code-bestaetigt')), findsOneWidget);
      expect(server.codeGeraet!.vertraut, isTrue);
      // nach dem Bestaetigen plant der Dienst einen Abgleich (1 s): ablaufen lassen
      await t.pump(const Duration(seconds: 2));
      await echt(t);
      await t.pumpWidget(const SizedBox());
    });

    test('Blatt zum Ausdrucken ist ein PDF', () async {
      await starten();
      final pdf = await codeBlatt(code: neuerCode(k).text, name: 'Hans Beispiel', datum: DateTime(2026, 12, 22, 15));
      expect(utf8.decode(pdf.sublist(0, 5)), '%PDF-');
    });
  });

  // Bildschirmfotos der Code-Seiten mit der Attrappe (nur auf Wunsch, wie bildschirmfoto_test.dart):
  //   RW_FOTO=$HOME/Downloads flutter test test/wiederherstellung_test.dart --plain-name Fotos
  group('Fotos', () {
    final ziel = Platform.environment['RW_FOTO'];
    tearDown(() => d.dispose());

    Future<void> schriften() async {
      final ordner = Directory('${Platform.environment['FLUTTER_ROOT'] ?? File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path}/bin/cache/artifacts/material_fonts');
      Future<void> laden(String familie, List<String> dateien) async {
        final l = FontLoader(familie);
        for (final x in dateien) {
          l.addFont(Future.value(ByteData.sublistView(File('${ordner.path}/$x').readAsBytesSync())));
        }
        await l.load();
      }

      await laden('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']);
      await laden('MaterialIcons', ['MaterialIcons-Regular.otf']);
      await laden('monospace', ['Roboto-Bold.ttf']);   // nur fuers Foto: im Test gibt es keine Festbreitenschrift
    }

    Future<void> foto(WidgetTester t, String datei) async {
      final rb = t.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
      final bild = await t.runAsync(() => rb.toImage(pixelRatio: 2));
      final png = await t.runAsync(() => bild!.toByteData(format: ui.ImageByteFormat.png));
      File('$ziel/$datei').writeAsBytesSync(png!.buffer.asUint8List());
    }

    Future<void> echt(WidgetTester t, [int ms = 300]) async {
      await t.runAsync(() => warten(ms));
      await t.pumpAndSettle();
    }

    Widget rahmen(Widget seite) => RepaintBoundary(child: MaterialApp(debugShowCheckedModeBanner: false, theme: rosenwegThema(Brightness.light), home: seite));

    testWidgets('Fotos', (t) async {
      await t.runAsync(schriften);
      t.view.physicalSize = const Size(412, 860) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.runAsync(starten);
      server.codeGeraet = (kannErzeugen: true, vertraut: true);
      await t.runAsync(e2e.abgleichen);
      // 1–4: Pflichtseite, Code, Kontrolle, fertig
      await t.pumpWidget(rahmen(CodeErzeugenSeite(dienst: d, e2e: e2e, pflicht: true, krypto: () async => k)));
      await t.pumpAndSettle();
      await foto(t, 'code-1-pflicht.png');
      await t.tap(find.byKey(const Key('code-erzeugen')));
      await echt(t);
      final code = t.widget<SelectableText>(find.byKey(const Key('neuer-code'))).data!;
      await foto(t, 'code-2-anzeigen.png');
      File('$ziel/code-blatt.pdf').writeAsBytesSync((await t.runAsync(() => codeBlatt(code: code, name: 'Hans Beispiel', datum: DateTime(2026, 12, 22, 18))))!);
      await t.tap(find.byKey(const Key('code-weiter')));
      await t.pumpAndSettle();
      final g = code.split('-');
      await t.enterText(find.byKey(const Key('code-gruppe-a')), g[kontrollGruppen[0]]);
      await t.enterText(find.byKey(const Key('code-gruppe-b')), 'XXXX');
      await t.tap(find.byKey(const Key('code-hinterlegen')));
      await echt(t);
      await foto(t, 'code-3-kontrolle-falsch.png');
      await t.enterText(find.byKey(const Key('code-gruppe-b')), g[kontrollGruppen[1]]);
      await t.tap(find.byKey(const Key('code-hinterlegen')));
      await echt(t);
      await foto(t, 'code-4-fertig.png');
      // 5: Meine Geraete auf dem bestaetigten Geraet
      // ein zweites Geraet: die Zeile mit Knoepfen muss auf Handybreite lesbar bleiben
      server.geraete['7']!.add({'device_id': 'dev_zwei', 'pubkey': eigenerSchluessel(), 'label': 'Rosenweg Messenger (Android)', 'revoked_at': null});
      await t.pumpWidget(rahmen(GeraeteSeite(dienst: d)));
      await echt(t);
      await t.ensureVisible(find.byKey(const Key('code-stand')));
      await t.pumpAndSettle();
      await foto(t, 'code-5-meine-geraete-bestaetigt.png');
      // 6–8: neues, nicht bestaetigtes Geraet: Abschnitt, Eingabe (falsch), bestaetigt
      server.codeGeraet = (kannErzeugen: false, vertraut: false);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(rahmen(GeraeteSeite(dienst: d)));
      await echt(t);
      await t.ensureVisible(find.byKey(const Key('code-eingeben')));
      await t.pumpAndSettle();
      await foto(t, 'code-6-meine-geraete-neues-geraet.png');
      server.codePruefer = (c, nonce, sig) =>
          edOk(c['sigPubkey'] as String, bestaetigenText(userId: '7', deviceId: 'dev_test', keyHash: schluesselHash(eigenerSchluessel()), nonce: nonce), sig);
      await t.tap(find.byKey(const Key('code-eingeben')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('code-eingabe')), neuerCode(k).text);
      await t.tap(find.byKey(const Key('code-bestaetigen')));
      await echt(t, 800);
      await foto(t, 'code-7-eingeben-falscher-code.png');
      await t.enterText(find.byKey(const Key('code-eingabe')), code);
      await t.tap(find.byKey(const Key('code-bestaetigen')));
      await echt(t, 800);
      await foto(t, 'code-8-bestaetigt.png');
      await t.pump(const Duration(seconds: 2));
      await echt(t);
      await t.pumpWidget(const SizedBox());
    }, skip: ziel == null);
  });
}
