// SPDX-License-Identifier: GPL-3.0-or-later
// Stufe 1b in der Oberflaeche: DM schreiben, Medien in der Blase, neuer Chat,
// Verlaufsanfrage bestaetigen.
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
import 'package:rosenweg_messenger_app/messenger/e2e/dm.dart';
import 'package:rosenweg_messenger_app/messenger/e2e/krypto.dart';
import 'package:rosenweg_messenger_app/messenger/speicher.dart';
import 'package:rosenweg_messenger_app/messenger/zugang.dart';
import 'package:rosenweg_messenger_app/seiten/einstellungen.dart';
import 'package:rosenweg_messenger_app/seiten/haupt.dart';
import 'package:rosenweg_messenger_app/seiten/medien.dart';

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  late AttrappeServer server;
  late AttrappeBroker broker;
  late E2eDm e2e;
  late MessengerDienst d;

  Future<void> echt(WidgetTester t, [int ms = 300]) async {
    await t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    await t.pumpAndSettle();
  }

  Future<void> zeigen(WidgetTester t) async {
    t.view.physicalSize = const Size(412, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    server = AttrappeServer(antwortVerzoegerung: null);
    broker = AttrappeBroker(server);
    final ablage = SpeicherAblage();
    e2e = E2eDm(geheim: GeheimAblage.imSpeicher(), ablage: ablage, syncAbstand: const Duration(hours: 1));
    d = MessengerDienst(
      zugang: AttrappeZugang(),
      api: AttrappeStore(server),
      transport: broker,
      speicher: NachrichtenSpeicher(ablage),
      geraetId: () async => 'dev_test',
      dm: e2e,
      notfallWiederholung: const Duration(hours: 1),
    );
    final s = RosenwegSitzung(appAngaben, transport: Attrappe());
    await s.starten();
    await t.pumpWidget(RosenwegRahmen(
      sitzung: s,
      inhalt: (_) => Haupt(sitzung: s, dienst: d, einstellungen: MessengerEinstellungen(AppSpeicher.imSpeicher())),
    ));
    await echt(t, 600);
  }

  Future<void> ende(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    d.dispose();
    await t.pump(const Duration(seconds: 2));
  }

  testWidgets('DM: schreiben geht, raus geht nur Chiffrat', (t) async {
    await zeigen(t);
    await t.tap(find.text('Lena Probst'));
    await echt(t);
    expect(find.byTooltip('Bild oder Datei'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'Nur für dich');
    await t.tap(find.byTooltip('Senden'));
    await echt(t);
    expect(find.text('Nur für dich'), findsOneWidget);
    final p = jsonDecode(broker.gesendet.lastWhere((x) => x.topic.startsWith('dm/')).text) as Map;
    expect(p['body'], isNull);
    expect(dmEntschluesseln(p['ciphertext'], server.lena, 'dev_lena'), 'Nur für dich');
    await ende(t);
  });

  testWidgets('Datei in der Gruppe als Karte mit Name und Groesse', (t) async {
    await zeigen(t);
    await t.runAsync(() => d.medienSenden('bewohner', name: 'Hausordnung.pdf', bytes: Uint8List(2048), typ: 'application/pdf', text: 'Neu'));
    await t.tap(find.text('Bewohner'));
    await echt(t);
    expect(find.byType(MedienAnzeige), findsOneWidget);
    expect(find.text('Hausordnung.pdf'), findsOneWidget);
    expect(find.text('2.0 KB'), findsOneWidget);
    expect(find.text('Neu'), findsWidgets);
    await ende(t);
  });

  testWidgets('Neuer Chat: Direktnachricht mit Hans', (t) async {
    await zeigen(t);
    await t.tap(find.byTooltip('Neuer Chat'));
    await t.pumpAndSettle();
    await t.tap(find.text('Hans Beispiel'));
    await echt(t, 500);
    expect(server.gespraeche.where((g) => g['kind'] == 'dm').length, 2);
    expect(find.text('Hans Beispiel'), findsWidgets);
    await ende(t);
  });

  testWidgets('Verlaufsanfrage: Fenster, Bestaetigen signiert', (t) async {
    await zeigen(t);
    final neu = P256Paar.neu();
    server.anfragen.add({'id': 9, 'deviceId': 'dev_neu', 'pubkey': neu.oeffentlichB64, 'label': 'Pixel 9', 'createdAt': DateTime.now().toIso8601String()});
    await t.runAsync(e2e.abgleichen);
    await t.pumpAndSettle();
    expect(find.text('Neues Gerät will deinen Verlauf'), findsOneWidget);
    expect(find.textContaining(fingerabdruck(neu.oeffentlichB64)), findsOneWidget);
    await t.tap(find.text('Bestätigen'));
    await echt(t);
    expect(server.entscheide.single['decision'], 'confirm');
    await ende(t);
  });
  testWidgets('Nicht bestätigtes Gerät: Erklärfenster statt Bestätigen, mit Geräteliste', (t) async {
    await zeigen(t);
    server.anfrageZusatz.addAll({
      'canConfirm': false,
      'trusted': false,
      'waiting': [
        {'id': '71', 'deviceId': 'dev_pc', 'label': 'Rosenweg Messenger (Linux-PC)', 'createdAt': DateTime.now().toIso8601String()},
      ],
      'confirmers': [
        {'deviceId': 'dev_alt', 'label': 'Altes Handy', 'lastSeen': DateTime.now().subtract(const Duration(days: 2)).toUtc().toIso8601String()},
      ],
    });
    await t.runAsync(e2e.abgleichen);
    await t.pumpAndSettle();
    expect(find.text('Neues Gerät will deinen Verlauf'), findsNothing);
    expect(find.text('Bestätigen'), findsNothing);
    expect(find.text('Hier kannst du nicht bestätigen'), findsOneWidget);
    expect(find.textContaining('«Rosenweg Messenger (Linux-PC)» möchte deinen Verlauf'), findsOneWidget);
    expect(find.textContaining('weil es selbst noch nicht bestätigt ist. Bestätige auf «Altes Handy» (zuletzt aktiv'), findsOneWidget);
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    // kein zweites Mal fuer dasselbe Geraet
    await t.runAsync(e2e.abgleichen);
    await t.pumpAndSettle();
    expect(find.text('Hier kannst du nicht bestätigen'), findsNothing);
    await ende(t);
  });

  testWidgets('Bestätigen scheitert am Server: verständliche Meldung', (t) async {
    await zeigen(t);
    final neu = P256Paar.neu();
    server.anfragen.add({'id': 9, 'deviceId': 'dev_neu', 'pubkey': neu.oeffentlichB64, 'label': 'Pixel 9', 'createdAt': DateTime.now().toIso8601String()});
    server.entscheidFehler = ApiFehler(409, 'request not open', {'error': 'request not open'});
    await t.runAsync(e2e.abgleichen);
    await t.pumpAndSettle();
    await t.tap(find.text('Bestätigen'));
    await echt(t);
    expect(find.textContaining('Die Anfrage ist nicht mehr offen'), findsOneWidget);
    expect(server.entscheide, isEmpty);
    await ende(t);
  });
}
