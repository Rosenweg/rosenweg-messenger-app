// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/app.dart';
import 'package:rosenweg_messenger_app/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/ablage/ablage.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/dienst.dart';
import 'package:rosenweg_messenger_app/messenger/protokoll.dart';
import 'package:rosenweg_messenger_app/messenger/speicher.dart';
import 'package:rosenweg_messenger_app/seiten/einstellungen.dart';
import 'package:rosenweg_messenger_app/seiten/gespraech.dart';
import 'package:rosenweg_messenger_app/seiten/haupt.dart';
import 'package:rosenweg_messenger_app/seiten/nachricht_aktionen.dart';

/// 1×1 PNG aus der „Zwischenablage“.
final _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, //
  0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41,
  0x54, 0x78, 0xDA, 0x63, 0x64, 0xF8, 0xCF, 0x50, 0x0F, 0x00, 0x03, 0x86, 0x01, 0x80, 0x5A, 0x34, 0x7D, 0x6B, 0x00, 0x00,
  0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

/// Chats und Nachrichten (#15, Punkt 4): Suche, Zitat-Sprung, Verwaltung der
/// Chatliste, Entwuerfe, Nachrichtenmenue, Zwischenablage, WLAN-Hinweis.
void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  late AttrappeServer server;
  late AttrappeBroker broker;
  late MessengerDienst d;

  Future<void> fertig(WidgetTester t) async {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pumpAndSettle();
  }

  Future<void> zeigen(WidgetTester t, {Size groesse = const Size(1280, 860)}) async {
    t.view.physicalSize = groesse;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    server = AttrappeServer(antwortVerzoegerung: null);
    broker = AttrappeBroker(server);
    d = MessengerDienst(
      zugang: AttrappeZugang(),
      api: AttrappeStore(server),
      transport: broker,
      speicher: NachrichtenSpeicher(SpeicherAblage()),
      geraetId: () async => 'dev_test',
      notfallWiederholung: const Duration(hours: 1),
    );
    final s = RosenwegSitzung(appAngaben, transport: Attrappe());
    await s.starten();
    await t.pumpWidget(RosenwegRahmen(
      sitzung: s,
      inhalt: (_) => Haupt(sitzung: s, dienst: d, einstellungen: MessengerEinstellungen(AppSpeicher.imSpeicher())),
    ));
    await fertig(t);
  }

  Future<void> ende(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    d.dispose();
    await t.pump(const Duration(seconds: 2));
  }

  Future<void> chat(WidgetTester t, String titel) async {
    await t.tap(find.descendant(of: find.byType(ListTile), matching: find.text(titel)).first);
    await fertig(t);
  }

  Future<void> chatMenue(WidgetTester t, String convId) async {
    await t.longPress(find.byKey(ValueKey('chat-$convId')));
    await t.pumpAndSettle();
  }

  /// Reihenfolge der Rosenweg-Chats in der Liste.
  List<String> reihe(WidgetTester t) => [
        for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('chat-')).evaluate())
          (e.widget.key! as ValueKey<String>).value.substring(5),
      ];

  group('Speicher: nur auf diesem Geraet', () {
    Nachricht nachricht(String conv, String cmid, String text, DateTime zeit, {int? id}) =>
        Nachricht(convId: conv, art: 'group', senderId: '11', clientMsgId: cmid, zeit: zeit, text: text, serverId: id);

    test('Anheften, Archiv, ungelesen und Entwurf ueberstehen den Neustart', () async {
      final ablage = SpeicherAblage();
      final s = NachrichtenSpeicher(ablage);
      await s.laden('7');
      s.gespraecheSetzen([Gespraech(id: 'a', art: 'group', topicPrefix: 'group/a'), Gespraech(id: 'b', art: 'group', topicPrefix: 'group/b')]);
      s.anheften('a', true);
      s.archivieren('b', true);
      s.ungelesenMarkieren('a', true);
      expect(s.entwurfSetzen('a', 'Hallo, ich'), isTrue);
      expect(s.entwurfSetzen('a', 'Hallo, ich'), isFalse, reason: 'unveraendert');
      await s.sichern();

      final neu = NachrichtenSpeicher(ablage);
      await neu.laden('7');
      expect(neu.angeheftet, {'a'});
      expect(neu.archiv, {'b'});
      expect(neu.alsUngelesen, {'a'});
      expect(neu.entwurf('a'), 'Hallo, ich');
      neu.entwurfSetzen('a', '   ');
      expect(neu.entwurf('a'), isNull, reason: 'leer = kein Entwurf');
    });

    test('Lokal geloescht: Verlauf kommt nicht wieder, neue Nachricht schon', () async {
      final s = NachrichtenSpeicher(SpeicherAblage());
      await s.laden('7');
      s.gespraecheSetzen([Gespraech(id: 'a', art: 'group', topicPrefix: 'group/a')]);
      final alt = DateTime.now().subtract(const Duration(hours: 1));
      await s.aufnehmen(nachricht('a', 'c1', 'alt', alt, id: 1));
      s.entwurfSetzen('a', 'weg damit');
      s.verlaufLokalLoeschen('a');
      expect(s.geladen('a'), isEmpty);
      expect(s.ausgeblendet('a'), isTrue);
      expect(s.entwurf('a'), isNull);
      expect(s.hatMehr('a'), isFalse);
      // derselbe Verlauf vom Server: bleibt draussen
      final r = await s.aufnehmen(nachricht('a', 'c1', 'alt', alt, id: 1), ausVerlauf: true);
      expect(r.neu, isFalse);
      expect(s.geladen('a'), isEmpty);
      // neue Nachricht: Chat wieder da
      await s.aufnehmen(nachricht('a', 'c2', 'neu', DateTime.now().add(const Duration(seconds: 1)), id: 2));
      expect(s.geladen('a').map((n) => n.text), ['neu']);
      expect(s.ausgeblendet('a'), isFalse);
    });

    test('Fuer mich geloescht bleibt weg; Volltextsuche neueste zuerst', () async {
      final s = NachrichtenSpeicher(SpeicherAblage());
      await s.laden('7');
      s.gespraecheSetzen([Gespraech(id: 'a', art: 'group', topicPrefix: 'group/a'), Gespraech(id: 'b', art: 'group', topicPrefix: 'group/b')]);
      final z = DateTime(2026, 12, 1);
      await s.aufnehmen(nachricht('a', 'c1', 'Velo im Keller', z));
      await s.aufnehmen(nachricht('b', 'c2', 'Das VELO ist weg', z.add(const Duration(hours: 1))));
      await s.aufnehmen(nachricht('b', 'c3', 'Anderes', z.add(const Duration(hours: 2))));
      expect(s.suchen('velo').map((n) => n.clientMsgId), ['c2', 'c1']);
      expect(s.suchen(' '), isEmpty);
      s.verbergen('b', ['c2']);
      expect(s.suchen('velo').map((n) => n.clientMsgId), ['c1']);
      final r = await s.aufnehmen(nachricht('b', 'c2', 'Das VELO ist weg', z.add(const Duration(hours: 1))), ausVerlauf: true);
      expect(r.neu, isFalse);
      expect(s.geladen('b').map((n) => n.clientMsgId), ['c3']);
    });

    test('Empfangszeit wird beim Aufnehmen gemerkt', () async {
      final s = NachrichtenSpeicher(SpeicherAblage());
      await s.laden('7');
      s.gespraecheSetzen([Gespraech(id: 'a', art: 'group', topicPrefix: 'group/a')]);
      final r = await s.aufnehmen(nachricht('a', 'c1', 'x', DateTime(2026)));
      expect(r.nachricht.empfangen, isNotNull);
      expect(Nachricht.ausJson(r.nachricht.zuJson()).empfangen!.millisecondsSinceEpoch, r.nachricht.empfangen!.millisecondsSinceEpoch);
    });
  });

  test('Bildart aus der Zwischenablage', () {
    expect(bildTyp(_png), 'image/png');
    expect(bildTyp(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])), 'image/jpeg');
    expect(bildTyp(Uint8List.fromList('GIF89a'.codeUnits)), 'image/gif');
    expect(bildAusBytes(_png).name, endsWith('.png'));
  });

  group('Chatliste verwalten', () {
    testWidgets('Anheften: Chat steht oben mit Nadel, Loesen wieder normal', (t) async {
      await zeigen(t);
      expect(reihe(t).first, isNot('bewohner'));
      await chatMenue(t, 'bewohner');
      await t.tap(find.byKey(const Key('chat-anheften')));
      await t.pumpAndSettle();
      expect(reihe(t).first, 'bewohner');
      expect(find.byIcon(Icons.push_pin), findsOneWidget);
      expect(d.speicher.angeheftet, {'bewohner'});
      await chatMenue(t, 'bewohner');
      expect(find.text('Lösen'), findsOneWidget);
      await t.tap(find.text('Lösen'));
      await t.pumpAndSettle();
      expect(d.speicher.angeheftet, isEmpty);
      await ende(t);
    });

    testWidgets('Archivieren: weg aus der Liste, in der Archiv-Ansicht, zurueckholen', (t) async {
      await zeigen(t);
      await chatMenue(t, 'grp-velokeller');
      await t.tap(find.byKey(const Key('chat-archiv')));
      await t.pumpAndSettle();
      expect(reihe(t), isNot(contains('grp-velokeller')));
      expect(find.byKey(const Key('archiv-zeile')), findsOneWidget);
      expect(find.text('1 Chat'), findsOneWidget);
      await t.tap(find.byKey(const Key('archiv-zeile')));
      await t.pumpAndSettle();
      expect(find.text('Archiv'), findsOneWidget);
      expect(find.text('Velokeller'), findsOneWidget);
      // zurueckholen ueber langes Druecken in der Archiv-Ansicht
      await chatMenue(t, 'grp-velokeller');
      await t.tap(find.text('Aus dem Archiv holen'));
      await t.pumpAndSettle();
      expect(find.text('Keine archivierten Chats.'), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(reihe(t), contains('grp-velokeller'));
      expect(find.byKey(const Key('archiv-zeile')), findsNothing);
      await ende(t);
    });

    testWidgets('Archivierte Chats findet die Suche', (t) async {
      await zeigen(t);
      d.archivieren('grp-velokeller', true);
      await t.pumpAndSettle();
      expect(reihe(t), isNot(contains('grp-velokeller')));
      await t.enterText(find.widgetWithText(TextField, 'Chats und Nachrichten suchen'), 'velo');
      await t.pumpAndSettle();
      expect(reihe(t), contains('grp-velokeller'));
      await ende(t);
    });

    testWidgets('Lokal loeschen nur nach Bestaetigung; neue Nachricht holt den Chat zurueck', (t) async {
      await zeigen(t);
      await chatMenue(t, 'grp-velokeller');
      await t.tap(find.byKey(const Key('chat-loeschen')));
      await t.pumpAndSettle();
      expect(find.text('Chat auf diesem Gerät löschen?'), findsOneWidget);
      await t.tap(find.text('Abbrechen'));
      await t.pumpAndSettle();
      expect(reihe(t), contains('grp-velokeller'));
      await chatMenue(t, 'grp-velokeller');
      await t.tap(find.byKey(const Key('chat-loeschen')));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Löschen'));
      await fertig(t);
      expect(reihe(t), isNot(contains('grp-velokeller')));
      expect(server.verlauf.where((m) => m['conv_id'] == 'grp-velokeller'), isNotEmpty, reason: 'beim Server bleibt alles');
      // Rolf schreibt wieder: Chat erscheint, ohne den alten Verlauf
      broker.vonAussen('group/grp-velokeller/msg/13',
          jsonEncode({'clientMsgId': 'c_neu_1', 'ts': DateTime.now().millisecondsSinceEpoch + 1000, 'body': 'Doch lieber am 15.?'}));
      await fertig(t);
      expect(reihe(t), contains('grp-velokeller'));
      expect(d.nachrichten('grp-velokeller').map((n) => n.text), ['Doch lieber am 15.?']);
      await ende(t);
    });

    testWidgets('Notfall-Kanal: weder archivieren noch loeschen', (t) async {
      await zeigen(t);
      await chatMenue(t, 'notfall');
      expect(find.byKey(const Key('chat-archiv')), findsNothing);
      expect(find.byKey(const Key('chat-loeschen')), findsNothing);
      expect(find.text('Der Notfall-Kanal bleibt immer sichtbar.'), findsOneWidget);
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
      // auch ueber den Dienst nicht
      d.archivieren('notfall', true);
      expect(d.archiviert('notfall'), isFalse);
      expect(await t.runAsync(() => d.lokalLoeschen('notfall')), isFalse);
      expect(reihe(t), contains('notfall'));
      expect(d.darfAusblenden(d.speicher.gespraech('bewohner')!), isTrue);
      await ende(t);
    });

    testWidgets('Als ungelesen markieren: Punkt bis zum Oeffnen; als gelesen markieren', (t) async {
      await zeigen(t);
      await chatMenue(t, 'bewohner');
      await t.tap(find.byKey(const Key('chat-ungelesen')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('ungelesen-punkt')), findsOneWidget);
      await chat(t, 'Bewohner');
      expect(find.byKey(const Key('ungelesen-punkt')), findsNothing);
      // Velokeller hat eine ungelesene Nachricht
      await chatMenue(t, 'grp-velokeller');
      await t.tap(find.byKey(const Key('chat-gelesen')));
      await fertig(t);
      expect(d.speicher.gespraech('grp-velokeller')!.ungelesen, 0);
      await ende(t);
    });
  });

  group('Entwurf', () {
    testWidgets('Text bleibt beim Wechseln erhalten, Liste zeigt «Entwurf: …»', (t) async {
      await zeigen(t);
      await chat(t, 'Bewohner');
      await t.enterText(find.widgetWithText(TextField, 'Nachricht'), 'Ich bringe Kuchen');
      await t.pump(const Duration(seconds: 1));
      await chat(t, 'Velokeller');
      expect(find.text('Entwurf: Ich bringe Kuchen'), findsOneWidget);
      await chat(t, 'Bewohner');
      final feld = t.widget<TextField>(find.widgetWithText(TextField, 'Ich bringe Kuchen'));
      expect(feld.controller!.text, 'Ich bringe Kuchen');
      // senden leert den Entwurf
      await t.tap(find.byTooltip('Senden'));
      await t.pump(const Duration(seconds: 1));
      await fertig(t);
      expect(find.textContaining('Entwurf:'), findsNothing);
      expect(d.entwurf('bewohner'), isNull);
      await ende(t);
    });
  });

  group('Suche', () {
    testWidgets('Im Chat: Lupe, Trefferzahl, vor/zurueck, aeltere nachladen', (t) async {
      await zeigen(t);
      await chat(t, 'Ankündigungen');
      await t.tap(find.byKey(const Key('chat-suche-knopf')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('chat-suche')), 'Wochenhinweis 10');
      await t.pumpAndSettle();
      // 10, 100..109 – soweit geladen; der neueste ist der aktuelle Treffer
      final zahl = t.widget<Text>(find.byKey(const Key('chat-suche-zahl'))).data!;
      expect(zahl, matches(RegExp(r'^\d+ / \d+$')));
      final gesamt = int.parse(zahl.split(' / ').last);
      expect(zahl, '$gesamt / $gesamt');
      expect(find.textContaining('Wochenhinweis 109'), findsOneWidget);
      final aktuell = find.byWidgetPredicate((w) => w is NachrichtenBlase && w.aktuell);
      expect(t.widget<NachrichtenBlase>(aktuell).nachricht.text, startsWith('Wochenhinweis 109'), reason: 'aktueller Treffer markiert');
      expect(find.byWidgetPredicate((w) => w is NachrichtenBlase && w.suche.isNotEmpty), findsWidgets, reason: 'Fundstellen markiert');
      await t.tap(find.byTooltip('Vorheriger Treffer'));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const Key('chat-suche-zahl'))).data, '${gesamt - 1} / $gesamt');
      await t.tap(find.byTooltip('Nächster Treffer'));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const Key('chat-suche-zahl'))).data, '$gesamt / $gesamt');

      // nur in der ersten, nicht geladenen Seite: Pfeil hoch laedt nach
      await t.enterText(find.byKey(const Key('chat-suche')), 'Kellerschlüssel');
      await t.pumpAndSettle();
      expect(find.text('kein Treffer'), findsOneWidget);
      await t.tap(find.byTooltip('Vorheriger Treffer'));
      await fertig(t);
      expect(t.widget<Text>(find.byKey(const Key('chat-suche-zahl'))).data, '1 / 1');
      expect(find.textContaining('liegt neu im Briefkasten'), findsOneWidget, reason: 'zum Treffer gesprungen');
      await t.tap(find.byTooltip('Suche schliessen'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('chat-suche')), findsNothing);
      await ende(t);
    });

    testWidgets('Volltext in der Chatliste: Treffer mit Chat und Absender, Tipp springt hin', (t) async {
      await zeigen(t);
      await t.enterText(find.widgetWithText(TextField, 'Chats und Nachrichten suchen'), 'akkuschrauber');
      await t.pumpAndSettle();
      expect(find.text('Nachrichten (1)'), findsOneWidget);
      final treffer = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('treffer-'));
      expect(treffer, findsOneWidget);
      expect(find.descendant(of: treffer, matching: find.text('Bewohner')), findsOneWidget);
      await t.tap(treffer);
      await fertig(t);
      expect(d.aktiv, 'bewohner');
      expect(find.text('Wer hat einen Akkuschrauber zum Ausleihen?'), findsOneWidget);

      // Treffer in einem langen Verlauf: Sprung weit zurueck
      await t.enterText(find.widgetWithText(TextField, 'Chats und Nachrichten suchen'), 'Wochenhinweis 15:');
      await t.pumpAndSettle();
      await t.tap(treffer);
      await fertig(t);
      expect(d.aktiv, 'allgemein');
      expect(find.descendant(of: find.byType(NachrichtenBlase), matching: find.textContaining('Wochenhinweis 15:')), findsOneWidget);
      await ende(t);
    });
  });

  testWidgets('Handy: Treffer der Volltextsuche oeffnet den Chat an der Nachricht', (t) async {
    await zeigen(t, groesse: const Size(412, 860));
    await t.enterText(find.widgetWithText(TextField, 'Chats und Nachrichten suchen'), 'Wochenhinweis 20:');
    await t.pumpAndSettle();
    await t.tap(find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('treffer-')));
    await fertig(t);
    expect(d.aktiv, 'allgemein');
    expect(find.descendant(of: find.byType(NachrichtenBlase), matching: find.textContaining('Wochenhinweis 20:')), findsOneWidget);
    await ende(t);
  });

  testWidgets('Zitat antippen springt zur (aelteren) Originalnachricht', (t) async {
    await zeigen(t);
    await chat(t, 'Ankündigungen');
    expect(find.textContaining('liegt neu im Briefkasten von Haus 9.'), findsOneWidget, reason: 'nur das Zitat');
    final nachtrag = d.nachrichten('allgemein').firstWhere((n) => n.antwort != null);
    expect(d.nachrichten('allgemein').any((n) => n.clientMsgId == nachtrag.antwort!.clientMsgId), isFalse, reason: 'noch nicht geladen');
    await t.tap(find.byKey(Key('zitat-${nachtrag.clientMsgId}')));
    final original = nachtrag.antwort!.clientMsgId;
    final blase = find.byWidgetPredicate((w) => w is NachrichtenBlase && w.nachricht.clientMsgId == original);
    var geleuchtet = false;
    for (var i = 0; i < 25 && !geleuchtet; i++) {
      await t.pump(const Duration(milliseconds: 20));
      geleuchtet = blase.evaluate().isNotEmpty && t.widget<NachrichtenBlase>(blase).leuchten;
    }
    expect(geleuchtet, isTrue, reason: 'leuchtet kurz auf');
    await fertig(t);
    expect(d.nachrichten('allgemein').any((n) => n.clientMsgId == original), isTrue, reason: 'aeltere nachgeladen');
    expect(blase, findsOneWidget, reason: 'hingescrollt');
    final verlauf = t.getRect(find.byType(ListView).last);
    expect(verlauf.contains(t.getCenter(blase)), isTrue, reason: 'im sichtbaren Bereich');
    await t.pump(const Duration(seconds: 2));
    expect(t.widget<NachrichtenBlase>(blase).leuchten, isFalse);
    await ende(t);
  });

  group('Nachrichtenmenue', () {
    testWidgets('Neue Punkte: Teilen, Text auswaehlen, Details, Auswaehlen, Fuer mich loeschen', (t) async {
      await zeigen(t);
      await chat(t, 'Bewohner');
      await t.longPress(find.text('Ich, steht vor meiner Tür.'));
      await t.pumpAndSettle();
      for (final w in ['antworten', 'kopieren', 'auswaehlen', 'teilen', 'mehrere', 'details', 'fuermich']) {
        expect(find.byKey(Key('menue-$w')), findsOneWidget, reason: w);
      }
      await t.tap(find.byKey(const Key('menue-auswaehlen')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('text-auswahl')), findsOneWidget);
      await t.tap(find.text('Schliessen'));
      await t.pumpAndSettle();

      await t.longPress(find.text('Ich, steht vor meiner Tür.'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('menue-details')));
      await t.pumpAndSettle();
      expect(find.text('Gesendet'), findsOneWidget);
      expect(find.text('Empfangen'), findsOneWidget);
      expect(find.text('Lena Probst'), findsWidgets);
      await t.tap(find.text('Schliessen'));
      await t.pumpAndSettle();
      await ende(t);
    });

    testWidgets('Details eigener Nachricht: Status und Lesestand', (t) async {
      await zeigen(t);
      await chat(t, 'Bewohner');
      await t.longPress(find.text('Danke für die Blumen im Treppenhaus!'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('menue-details')));
      await t.pumpAndSettle();
      expect(find.text('Status'), findsOneWidget);
      expect(find.text('Gelesen'), findsWidgets);
      expect(find.textContaining('von 3'), findsWidgets);
      await t.tap(find.text('Schliessen'));
      await t.pumpAndSettle();
      await ende(t);
    });

    testWidgets('Mehrfachauswahl: mehrere kopieren und fuer mich loeschen', (t) async {
      String? kopiert;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') kopiert = (c.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await zeigen(t);
      await chat(t, 'Bewohner');
      await t.longPress(find.text('Wer hat einen Akkuschrauber zum Ausleihen?'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('menue-mehrere')));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const Key('auswahl-zahl'))).data, '1 ausgewählt');
      await t.tap(find.text('Ich, steht vor meiner Tür.'));
      await t.pumpAndSettle();
      expect(t.widget<Text>(find.byKey(const Key('auswahl-zahl'))).data, '2 ausgewählt');
      await t.tap(find.byTooltip('Kopieren'));
      await t.pumpAndSettle();
      expect(kopiert, contains('Hans Beispiel: Wer hat einen Akkuschrauber zum Ausleihen?'));
      expect(kopiert, contains('Lena Probst: Ich, steht vor meiner Tür.'));
      expect(find.byKey(const Key('auswahl-zahl')), findsNothing, reason: 'nach dem Kopieren fertig');

      await t.longPress(find.text('Ich, steht vor meiner Tür.'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('menue-mehrere')));
      await t.pumpAndSettle();
      expect(find.byTooltip('Für alle löschen'), findsNothing, reason: 'fremde Nachricht');
      await t.tap(find.byTooltip('Für mich löschen'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Löschen'));
      await fertig(t);
      expect(find.text('Ich, steht vor meiner Tür.'), findsNothing);
      expect(server.verlauf.any((m) => m['body'] == 'Ich, steht vor meiner Tür.' && m['deleted_at'] == null), isTrue,
          reason: 'nur auf diesem Geraet');
      await ende(t);
    });
  });

  group('Zwischenablage', () {
    tearDown(() => zwischenablageBild = () async => null);

    testWidgets('Bild aus der Zwischenablage ueber das Anhang-Menue', (t) async {
      zwischenablageBild = () async => bildAusBytes(_png);
      await zeigen(t);
      await chat(t, 'Bewohner');
      await t.tap(find.byTooltip('Bild oder Datei'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('anhang-zwischenablage')));
      await fertig(t);
      await fertig(t);
      expect(server.medien, hasLength(1));
      expect(server.medien.values.single.typ, 'image/png');
      await ende(t);
    });

    testWidgets('Strg+V im Eingabefeld sendet ein Bild', (t) async {
      zwischenablageBild = () async => bildAusBytes(_png);
      await zeigen(t);
      await chat(t, 'Bewohner');
      await t.tap(find.widgetWithText(TextField, 'Nachricht'));
      await t.pump();
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyV);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await fertig(t);
      await fertig(t);
      expect(server.medien, hasLength(1));
      await ende(t);
    });

    testWidgets('Ohne Bild in der Zwischenablage: Hinweis, nichts gesendet', (t) async {
      zwischenablageBild = () async => null;
      await zeigen(t);
      await chat(t, 'Bewohner');
      await t.tap(find.byTooltip('Bild oder Datei'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('anhang-zwischenablage')));
      await fertig(t);
      expect(find.text('In der Zwischenablage liegt kein Bild.'), findsOneWidget);
      expect(server.medien, isEmpty);
      await ende(t);
    });
  });

  testWidgets('Verbindungsband: ohne Verbindung Hinweis auf das WLAN Rosenweg', (t) async {
    server = AttrappeServer(antwortVerzoegerung: null);
    d = MessengerDienst(
      zugang: AttrappeZugang(),
      api: AttrappeStore(server),
      transport: AttrappeBroker(server),
      speicher: NachrichtenSpeicher(SpeicherAblage()),
      geraetId: () async => 'dev_test',
    );
    Future<void> band(DienstStand s) {
      d
        ..stand = s
        ..grund = null;
      return t.pumpWidget(MaterialApp(home: Scaffold(body: VerbindungsBand(dienst: d))));
    }

    await band(DienstStand.getrennt);
    expect(find.byKey(const Key('wlan-hinweis')), findsOneWidget);
    expect(find.text('Wenn das Internet ausgefallen ist: Im WLAN Rosenweg geht der Messenger trotzdem.'), findsOneWidget);
    await band(DienstStand.verbinde);
    expect(find.byKey(const Key('wlan-hinweis')), findsNothing);
    await band(DienstStand.abgelehnt);
    expect(find.byKey(const Key('wlan-hinweis')), findsNothing, reason: 'Server lehnt ab: WLAN ist nicht das Problem');
    d.dispose();
  });
}
