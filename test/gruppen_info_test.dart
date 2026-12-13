// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/app.dart';
import 'package:rosenweg_messenger_app/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/ablage/ablage.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/dienst.dart';
import 'package:rosenweg_messenger_app/messenger/protokoll.dart';
import 'package:rosenweg_messenger_app/messenger/speicher.dart';
import 'package:rosenweg_messenger_app/messenger/store_api.dart';
import 'package:rosenweg_messenger_app/seiten/einstellungen.dart';
import 'package:rosenweg_messenger_app/seiten/gruppen_info.dart';
import 'package:rosenweg_messenger_app/seiten/haupt.dart';

/// 1×1 PNG als Gruppenbild.
const _png = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  late AttrappeServer server;
  late MessengerDienst d;

  Future<void> fertig(WidgetTester t) async {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pumpAndSettle();
  }

  Future<void> zeigen(WidgetTester t, {Size groesse = const Size(1280, 860), List<String> gruppen = const ['bewohner']}) async {
    t.view.physicalSize = groesse;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    server = AttrappeServer(antwortVerzoegerung: null, istAdmin: JwtInhalt(groups: gruppen).istAdmin);
    d = MessengerDienst(
      zugang: AttrappeZugang(gruppen: gruppen),
      api: AttrappeStore(server),
      transport: AttrappeBroker(server),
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

  Future<void> infoOeffnen(WidgetTester t, String chat) async {
    await t.tap(find.text(chat).first);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('gespraech-kopf')));
    await fertig(t);
  }

  Future<void> zurueck(WidgetTester t) async {
    Navigator.of(t.element(find.text('Gruppen-Info'))).pop();
    await t.pumpAndSettle();
  }

  Finder verwalten(String uid) => find.descendant(of: find.byKey(ValueKey('mitglied-$uid')), matching: find.byTooltip('Mitglied verwalten'));

  testWidgets('Gruppen-Info: Tipp auf den Kopf zeigt Mitglieder mit Rollen', (t) async {
    await zeigen(t);
    await infoOeffnen(t, 'Velokeller');
    expect(find.text('Gruppen-Info'), findsOneWidget);
    expect(find.text('Gruppe · 3 Mitglieder'), findsOneWidget);
    expect(find.text('Erika Muster (du)'), findsOneWidget);
    expect(find.text('Rolf Muster'), findsOneWidget);
    expect(find.text('Hans Beispiel'), findsOneWidget);
    expect(find.text('Admin'), findsOneWidget);
    expect(find.text('Nur-Lesen'), findsOneWidget);
    expect(find.text('Rosenweg 9'), findsNWidgets(2));
    expect(verwalten('7'), findsNothing, reason: 'eigene Zeile ohne Verwaltung');
    expect(verwalten('13'), findsOneWidget);
    await ende(t);
  });

  testWidgets('Admin: Mitglied hinzufuegen, Zahl im Kopf folgt', (t) async {
    await zeigen(t);
    await infoOeffnen(t, 'Velokeller');
    await t.tap(find.widgetWithText(TextButton, 'Hinzufügen'));
    await t.pumpAndSettle();
    expect(find.text('Mitglieder hinzufügen'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, 'Rolf Muster'), findsNothing, reason: 'schon Mitglied');
    await t.tap(find.widgetWithText(CheckboxListTile, 'Lena Probst'));
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Hinzufügen'));
    await fertig(t);
    expect(server.mitgliedschaft['grp-velokeller']!['12'], 'member');
    expect(find.text('Gruppe · 4 Mitglieder'), findsOneWidget);
    expect(find.text('Lena Probst'), findsOneWidget);
    expect(d.speicher.gespraech('grp-velokeller')!.mitglieder, 4, reason: 'Chatliste neu geladen');
    await zurueck(t);
    await t.pumpAndSettle();
    expect(find.text('Gruppe · 4 Mitglieder'), findsOneWidget, reason: 'Kopf des Chats');
    await ende(t);
  });

  testWidgets('Admin: Mitglied entfernen nur nach Bestaetigung', (t) async {
    await zeigen(t);
    await infoOeffnen(t, 'Velokeller');
    await t.tap(verwalten('13'));
    await t.pumpAndSettle();
    await t.tap(find.text('Aus der Gruppe entfernen'));
    await t.pumpAndSettle();
    expect(find.text('Mitglied entfernen?'), findsOneWidget);
    await t.tap(find.text('Abbrechen'));
    await t.pumpAndSettle();
    expect(server.mitgliedschaft['grp-velokeller']!.containsKey('13'), isTrue);
    await t.tap(verwalten('13'));
    await t.pumpAndSettle();
    await t.tap(find.text('Aus der Gruppe entfernen'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Entfernen'));
    await fertig(t);
    expect(server.mitgliedschaft['grp-velokeller']!.containsKey('13'), isFalse);
    expect(find.text('Rolf Muster'), findsNothing);
    expect(find.text('Gruppe · 2 Mitglieder'), findsOneWidget);
    await ende(t);
  });

  testWidgets('Admin: Rolle aendern', (t) async {
    await zeigen(t);
    await infoOeffnen(t, 'Velokeller');
    await t.tap(verwalten('11'));
    await t.pumpAndSettle();
    expect(find.text('Auf Nur-Lesen setzen'), findsNothing, reason: 'hat diese Rolle schon');
    await t.tap(find.text('Zum Admin machen'));
    await fertig(t);
    expect(server.mitgliedschaft['grp-velokeller']!['11'], 'admin');
    expect(find.text('Admin'), findsNWidgets(2));
    expect(find.text('Nur-Lesen'), findsNothing);
    await ende(t);
  });

  testWidgets('Admin: Gruppe umbenennen, Liste und Kopf folgen', (t) async {
    await zeigen(t);
    await infoOeffnen(t, 'Velokeller');
    await t.tap(find.byTooltip('Gruppe umbenennen'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Velokeller'), 'Velo und Werkstatt');
    await t.tap(find.text('Speichern'));
    await fertig(t);
    expect(server.gespraeche.firstWhere((g) => g['id'] == 'grp-velokeller')['title'], 'Velo und Werkstatt');
    expect(find.text('Velo und Werkstatt'), findsOneWidget);
    await zurueck(t);
    await t.pumpAndSettle();
    expect(find.text('Velo und Werkstatt'), findsNWidgets(2), reason: 'Liste und Kopf des Chats');
    expect(find.text('Velokeller'), findsNothing);
    await ende(t);
  });

  testWidgets('Admin: Gruppenbild entfernen', (t) async {
    await zeigen(t);
    await d.gruppenBildSetzen('grp-velokeller', _png);
    await infoOeffnen(t, 'Velokeller');
    expect(find.text('Bild ändern'), findsOneWidget);
    await t.tap(find.text('Bild entfernen'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Entfernen'));
    await fertig(t);
    expect(server.gespraeche.firstWhere((g) => g['id'] == 'grp-velokeller')['metadata']['avatar'], isNull);
    expect(find.text('Bild hinzufügen'), findsOneWidget);
    expect(find.text('Bild entfernen'), findsNothing);
    await ende(t);
  });

  testWidgets('Mitglied ohne Admin-Rolle: nur lesen', (t) async {
    await zeigen(t, groesse: const Size(412, 860));
    await infoOeffnen(t, 'Bewohner');
    expect(find.text('Gruppen-Info'), findsOneWidget);
    expect(find.text('Gruppe · 4 Mitglieder'), findsOneWidget);
    expect(find.text('Hans Beispiel'), findsOneWidget);
    expect(find.text('Admin'), findsOneWidget);
    expect(find.text('Hinzufügen'), findsNothing);
    expect(find.byTooltip('Mitglied verwalten'), findsNothing);
    expect(find.byTooltip('Gruppe umbenennen'), findsNothing);
    expect(find.text('Bild hinzufügen'), findsNothing);
    await ende(t);
  });

  testWidgets('Server-Admin verwaltet jede Gruppe', (t) async {
    await zeigen(t, gruppen: const ['bewohner', 'technik']);
    await infoOeffnen(t, 'Bewohner');
    expect(find.byTooltip('Mitglied verwalten'), findsNWidgets(3));
    await t.tap(verwalten('12'));
    await t.pumpAndSettle();
    await t.tap(find.text('Auf Nur-Lesen setzen'));
    await fertig(t);
    expect(server.mitgliedschaft['bewohner']!['12'], 'readonly');
    await ende(t);
  });

  testWidgets('Kanal: Mitglieder nur lesend, auch fuer Server-Admins', (t) async {
    await zeigen(t, gruppen: const ['bewohner', 'technik']);
    await infoOeffnen(t, 'Ankündigungen');
    expect(find.text('Ankündigungskanal · 4 Mitglieder'), findsOneWidget);
    expect(find.textContaining('ergibt sich aus den Rosenweg-Gruppen'), findsOneWidget);
    expect(find.text('Sender'), findsOneWidget);
    expect(find.byTooltip('Mitglied verwalten'), findsNothing);
    expect(find.text('Hinzufügen'), findsNothing);
    expect(find.byTooltip('Gruppe umbenennen'), findsNothing);
    await ende(t);
  });

  testWidgets('Direktnachricht: Kontakt mit Rosenweg-Nr. und Verschluesselung', (t) async {
    await zeigen(t, groesse: const Size(412, 860));
    await infoOeffnen(t, 'Lena Probst');
    expect(find.text('Kontakt'), findsOneWidget);
    expect(find.text('Gruppen-Info'), findsNothing);
    expect(find.text('Lena Probst'), findsOneWidget);
    expect(find.text('Rosenweg 11'), findsOneWidget);
    expect(find.textContaining('Ende-zu-Ende verschlüsselt'), findsOneWidget);
    d.presence['12'] = (online: true, zeit: DateTime.now());
    d.notifyListeners();
    await t.pump();
    expect(find.text('online'), findsOneWidget);
    await ende(t);
  });

  test('Attrappe: nur Admins duerfen verwalten (wie isConvAdmin)', () async {
    final s = AttrappeServer(antwortVerzoegerung: null);
    final api = AttrappeStore(s);
    await expectLater(api.mitgliederHinzufuegen('bewohner', ['12']), throwsA(isA<KeineBerechtigung>()));
    await expectLater(api.rolleSetzen('grp-velokeller', '13', 'chef'), throwsA(isA<ApiFehler>()));
    await api.umbenennen('grp-velokeller', 'Velo');
    expect(s.gespraeche.firstWhere((g) => g['id'] == 'grp-velokeller')['title'], 'Velo');
    expect(rollenText('readonly'), 'Nur-Lesen');
  });

  group('HttpStoreApi: Gruppenverwaltung', () {
    late List<http.Request> anfragen;
    late HttpStoreApi api;

    setUp(() {
      anfragen = [];
      api = HttpStoreApi(
        AttrappeZugang(server: 'https://chat.example'),
        client: MockClient((r) async {
          anfragen.add(r);
          final body = r.url.path.endsWith('/members') && r.method == 'GET'
              ? {
                  'members': [
                    {'userId': '7', 'role': 'admin'},
                    {'userId': 11, 'role': 'readonly'},
                  ],
                }
              : {'ok': true};
          return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      );
    });

    Map<String, dynamic> koerper(http.Request r) => jsonDecode(r.body) as Map<String, dynamic>;

    test('Mitglieder lesen', () async {
      final l = await api.mitglieder('grp 1');
      expect(anfragen.single.url.path, '/api/conversations/grp%201/members');
      expect([for (final m in l) '${m.userId}:${m.rolle}'], ['7:admin', '11:readonly']);
    });

    test('Pfade, Methoden und Felder wie message-store', () async {
      await api.umbenennen('g1', 'Neu');
      await api.gruppenBildSetzen('g1', null);
      await api.mitgliederHinzufuegen('g1', ['11', '12']);
      await api.mitgliedEntfernen('g1', '11');
      await api.rolleSetzen('g1', '12', 'readonly');
      expect([for (final r in anfragen) '${r.method} ${r.url.path}'], [
        'PATCH /api/conversations/g1',
        'PATCH /api/conversations/g1',
        'POST /api/conversations/g1/members',
        'DELETE /api/conversations/g1/members/11',
        'POST /api/conversations/g1/members/12/role',
      ]);
      expect(koerper(anfragen[0]), {'title': 'Neu'});
      expect(koerper(anfragen[1]), {'avatar': null}, reason: 'null entfernt das Bild');
      expect(koerper(anfragen[2]), {'userIds': ['11', '12']});
      expect(koerper(anfragen[4]), {'role': 'readonly'});
    });
  });
}
