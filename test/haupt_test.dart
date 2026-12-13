// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/app.dart';
import 'package:rosenweg_messenger_app/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/ablage/ablage.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/dienst.dart';
import 'package:rosenweg_messenger_app/messenger/speicher.dart';
import 'package:rosenweg_messenger_app/plattform/selbst_loeschen.dart';
import 'package:rosenweg_messenger_app/seiten/einstellungen.dart';
import 'package:rosenweg_messenger_app/seiten/gespraech.dart';
import 'package:rosenweg_messenger_app/seiten/haupt.dart';

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  late AttrappeBroker broker;
  late MessengerDienst d;

  Future<void> zeigen(WidgetTester t, Size groesse) async {
    t.view.physicalSize = groesse;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final server = AttrappeServer(antwortVerzoegerung: null);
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
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
  }

  Future<void> ende(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    d.dispose();
    await t.pump(const Duration(seconds: 2));
  }

  testWidgets('Abmelden am geteilten Telefon: Kotlin ruft vorLoeschen, die offene App vergisst alles', (t) async {
    await zeigen(t, const Size(412, 860));
    expect(find.text('Bewohner'), findsOneWidget);
    // Futures des Dienstes leben in der Test-Zone: abwechselnd echt warten und pumpen
    Future<Object?> rufen(String m) async {
      Object? r;
      unawaited(SelbstLoeschen.behandeln(MethodCall(m)).then((v) => r = v));
      for (var i = 0; i < 40 && r == null; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 50));
      }
      return r;
    }

    expect(await rufen('vorLoeschen'), isTrue);
    await t.pumpAndSettle();
    expect(d.stand, DienstStand.keinZugang);
    expect(d.speicher.gespraeche, isEmpty);
    expect(find.text('Bewohner'), findsNothing, reason: 'keine Chats der vorigen Person mehr');
    expect(await rufen('nachLoeschen'), isTrue);
    await ende(t);
    SelbstLoeschen.zuruecksetzen();
  });

  testWidgets('Handy: Chatliste, Chat oeffnen, senden mit Haekchen', (t) async {
    await zeigen(t, const Size(412, 860));
    expect(find.text('Notfall'), findsOneWidget);
    expect(find.text('Ankündigungen'), findsWidgets);
    expect(find.text('Bewohner'), findsOneWidget);
    expect(find.text('Lena Probst'), findsOneWidget, reason: 'DM zeigt das Gegenueber');
    expect(find.text('1'), findsOneWidget, reason: 'Ungelesen Velokeller');
    await t.tap(find.text('Bewohner'));
    await t.pumpAndSettle();
    expect(find.text('Wer hat einen Akkuschrauber zum Ausleihen?'), findsOneWidget);
    expect(find.text('Hans Beispiel'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'Ich komme vorbei');
    await t.tap(find.byTooltip('Senden'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pumpAndSettle();
    expect(find.text('Ich komme vorbei'), findsOneWidget);
    expect(broker.gesendet.any((s) => s.topic == 'group/bewohner/msg/7' && s.text.contains('Ich komme vorbei')), isTrue);
    expect(find.byType(HaekchenAnzeige), findsWidgets);
    await ende(t);
  });

  testWidgets('Kanal ohne Schreibrecht: kein Eingabefeld', (t) async {
    await zeigen(t, const Size(412, 860));
    await t.tap(find.text('Ankündigungen').first);
    await t.pumpAndSettle();
    expect(find.textContaining('Nur-Lese-Kanal'), findsOneWidget);
    expect(find.byTooltip('Senden'), findsNothing);
    await ende(t);
  });

  testWidgets('Desktop: Liste links, Chat rechts wie der Web-Messenger', (t) async {
    await zeigen(t, const Size(1280, 800));
    expect(find.text('Chat auswählen'), findsOneWidget);
    await t.tap(find.text('Velokeller'));
    await t.pumpAndSettle();
    expect(find.text('Aufräumen am 14. um 10 Uhr?'), findsOneWidget);
    expect(find.text('Velokeller'), findsNWidgets(2), reason: 'Liste und Kopf des Chats');
    await ende(t);
  });

  testWidgets('Nachricht: Menue mit Reaktion und Antworten', (t) async {
    await zeigen(t, const Size(412, 860));
    await t.tap(find.text('Bewohner'));
    await t.pumpAndSettle();
    await t.longPress(find.text('Ich, steht vor meiner Tür.'));
    await t.pumpAndSettle();
    expect(find.text('Antworten'), findsOneWidget);
    expect(find.text('Für alle löschen'), findsNothing, reason: 'fremde Nachricht');
    await t.tap(find.text('Antworten'));
    await t.pumpAndSettle();
    expect(find.text('Antwort an Lena Probst'), findsOneWidget);
    await t.longPress(find.text('Danke für die Blumen im Treppenhaus!'));
    await t.pumpAndSettle();
    expect(find.text('Bearbeiten'), findsOneWidget);
    await t.tap(find.text('👍'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pumpAndSettle();
    expect(find.text('👍 1'), findsOneWidget);
    await ende(t);
  });

  testWidgets('Notfall: rotes Fenster bis Verstanden; Krisenband', (t) async {
    await zeigen(t, const Size(412, 860));
    broker.vonAussen('sys/crisis', '{"active":true}', retain: true);
    broker.vonAussen('bcast/notfall/msg/11',
        jsonEncode({'clientMsgId': 'c_n', 'ts': DateTime.now().millisecondsSinceEpoch, 'body': 'Rauch im Treppenhaus'}));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pumpAndSettle();
    expect(find.textContaining('Notfall-/Offline-Modus aktiv'), findsOneWidget);
    expect(find.text('🚨 NOTFALL'), findsOneWidget);
    expect(find.text('Rauch im Treppenhaus'), findsWidgets);
    await t.tap(find.text('Verstanden'));
    await t.pumpAndSettle();
    expect(find.text('🚨 NOTFALL'), findsNothing);
    expect(broker.gesendet.any((s) => s.topic == 'receipt/notfall/7' && s.text.contains('read')), isTrue);
    await ende(t);
  });

  testWidgets('Verbindung weg: Band mit Neu verbinden', (t) async {
    await zeigen(t, const Size(412, 860));
    broker.abreissen();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump();
    expect(find.text('Neu verbinden'), findsOneWidget);
    await t.tap(find.text('Neu verbinden'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pumpAndSettle();
    expect(find.text('Neu verbinden'), findsNothing);
    await ende(t);
  });

  testWidgets('Einstellungen: Rosenweg-Teil und Toene der App', (t) async {
    await zeigen(t, const Size(412, 860));
    await t.tap(find.byTooltip('Konto'));
    await t.pumpAndSettle();
    expect(find.text('Über ${appAngaben.name}'), findsOneWidget);
    await t.tap(find.text('Einstellungen'));
    await t.pumpAndSettle();
    expect(find.byType(RosenwegEinstellungenSeite), findsOneWidget);
    expect(find.text('Anmeldung'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Ankündigungen als Fenster'), 200,
        scrollable: find.descendant(of: find.byType(RosenwegEinstellungenSeite), matching: find.byType(Scrollable)).first);
    expect(find.text('Töne'), findsOneWidget);
    await ende(t);
  });

  test('Kennung, Ordner und Logo passen zusammen', () {
    expect(appAngaben.kennung, matches(RegExp(r'^ch\.rosenweg4303\.[a-z][a-z0-9]*$')));
    expect(appAngaben.ordner, startsWith('rosenweg-'));
    expect(File('assets/logo/${appAngaben.ordner}-512.png').existsSync(), isTrue);
    expect(File('assets/logo/${appAngaben.ordner}-klein.png').existsSync(), isTrue);
  });
}
