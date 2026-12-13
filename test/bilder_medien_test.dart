// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/app.dart';
import 'package:rosenweg_messenger_app/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/ablage/ablage.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe_bilder.dart';
import 'package:rosenweg_messenger_app/messenger/dienst.dart';
import 'package:rosenweg_messenger_app/messenger/protokoll.dart';
import 'package:rosenweg_messenger_app/messenger/speicher.dart';
import 'package:rosenweg_messenger_app/messenger/store_api.dart';
import 'package:rosenweg_messenger_app/seiten/bilder.dart';
import 'package:rosenweg_messenger_app/seiten/einstellungen.dart';
import 'package:rosenweg_messenger_app/seiten/geteilte_medien.dart';
import 'package:rosenweg_messenger_app/seiten/haupt.dart';

/// 1×1 PNG als eigenes Gruppenbild.
const _png = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

/// Bilder (Logos, Profilbilder) und geteilte Medien (#15).
void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  MessengerDienst dienst() {
    final server = AttrappeServer(antwortVerzoegerung: null);
    return MessengerDienst(
      zugang: AttrappeZugang(),
      api: AttrappeStore(server),
      transport: AttrappeBroker(server),
      speicher: NachrichtenSpeicher(SpeicherAblage()),
      geraetId: () async => 'dev_test',
    );
  }

  Gespraech gruppe(String id, {String art = 'group', Map<String, dynamic> metadata = const {}}) =>
      Gespraech(id: id, art: art, topicPrefix: '$art/$id', titel: id, metadata: metadata);

  Future<void> bild(WidgetTester t, Widget w) => t.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: w))));

  ImageProvider? quelle(WidgetTester t) {
    final f = find.byType(Image);
    return f.evaluate().isEmpty ? null : t.widget<Image>(f.first).image;
  }

  group('Gruppenlogos wie die PWA', () {
    test('Zuordnung: eigene Logos, sonst Rosenweg', () {
      for (final id in ['technik', 'ausschuss', 'stweg3', 'stweg6']) {
        expect(gruppenLogo(id), 'assets/gruppen/$id.png');
      }
      expect(gruppenLogo('bewohner'), 'assets/gruppen/rosenweg.png');
      expect(gruppenLogo('grp-velokeller'), 'assets/gruppen/rosenweg.png');
    });

    testWidgets('Gruppe zeigt ihr Logo, eigenes Bild hat Vorrang', (t) async {
      final d = dienst();
      await bild(t, GespraechsBild(dienst: d, gespraech: gruppe('technik')));
      expect(quelle(t), isA<AssetImage>().having((a) => a.assetName, 'asset', 'assets/gruppen/technik.png'));

      await bild(t, GespraechsBild(dienst: d, gespraech: gruppe('bewohner')));
      expect(quelle(t), isA<AssetImage>().having((a) => a.assetName, 'asset', 'assets/gruppen/rosenweg.png'));

      await bild(t, GespraechsBild(dienst: d, gespraech: gruppe('technik', metadata: {'avatar': _png})));
      expect(quelle(t), isA<MemoryImage>());
      d.dispose();
    });

    testWidgets('Kanaele: Notfall rot, Ankuendigungen Megafon, ohne Logo', (t) async {
      final d = dienst();
      await bild(t, GespraechsBild(dienst: d, gespraech: gruppe('notfall', art: 'bcast')));
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(find.byType(Image), findsNothing);

      await bild(t, GespraechsBild(dienst: d, gespraech: gruppe('allgemein', art: 'bcast')));
      expect(find.byIcon(Icons.campaign_outlined), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      d.dispose();
    });

    testWidgets('Direktnachricht: Bild der Person', (t) async {
      final d = dienst();
      d.speicher.personenSetzen([const Person(id: '12', name: 'Lena Probst', avatar: attrappeBildLena)]);
      // Dienst nicht gestartet (keine eigene ID): Lena steht deshalb vorne
      final dm = Gespraech(id: 'dm-1', art: 'dm', topicPrefix: 'dm/dm-1', metadata: const {
        'participants': ['12', '7'],
      });
      await bild(t, GespraechsBild(dienst: d, gespraech: dm));
      expect(quelle(t), isA<MemoryImage>());
      expect(find.text('LP'), findsNothing);
      d.dispose();
    });
  });

  group('Personenbild', () {
    testWidgets('mit Bild: Bild, ohne: Initialen', (t) async {
      await bild(t, const PersonenBild(name: 'Hans Beispiel', avatar: attrappeBildHans));
      expect(quelle(t), isA<MemoryImage>());
      expect(find.text('HB'), findsNothing);

      await bild(t, const PersonenBild(name: 'Hans Beispiel'));
      expect(find.byType(Image), findsNothing);
      expect(find.text('HB'), findsOneWidget);
    });

    testWidgets('http-Adresse wird geladen, unlesbare data:-URL zeigt Initialen', (t) async {
      await bild(t, const PersonenBild(name: 'Rolf Muster', avatar: 'https://example.org/rolf.png'));
      expect(quelle(t), isA<NetworkImage>());

      await bild(t, const PersonenBild(name: 'Rolf Muster', avatar: 'data:image/png;base64,'));
      expect(find.text('RM'), findsOneWidget);
    });
  });

  test('geteilteMedien: neueste zuerst, je Medium einmal, ohne Geloeschtes', () {
    Nachricht n(String cmid, int min, Map<String, dynamic>? m, {bool weg = false}) => Nachricht(
          convId: 'technik',
          art: 'group',
          senderId: '11',
          clientMsgId: cmid,
          zeit: DateTime(2026, 12, 10, 10, min),
          medien: m,
          geloescht: weg,
        );
    final r = geteilteMedien([
      n('a', 1, {'mediaId': 'b1', 'mtype': 'image', 'mime': 'image/png'}),
      n('b', 2, {'mediaId': 'd1', 'mtype': 'file', 'mime': 'application/pdf', 'filename': 'x.pdf'}),
      n('c', 3, {'mediaId': 'b2', 'mtype': 'image', 'mime': 'image/jpeg'}),
      n('d', 4, {'mediaId': 'b2', 'mtype': 'image', 'mime': 'image/jpeg'}), // weitergeleitet: gleiches Medium
      n('e', 5, {'mediaId': 'b3', 'mime': 'image/png'}, weg: true),
      n('f', 6, null),
    ]);
    expect([for (final x in r.bilder) x.medien!['mediaId']], ['b2', 'b1']);
    expect([for (final x in r.dateien) x.medien!['mediaId']], ['d1']);
  });

  group('in der App (Attrappe)', () {
    late MessengerDienst d;

    Future<void> fertig(WidgetTester t) async {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pumpAndSettle();
    }

    Future<void> zeigen(WidgetTester t) async {
      t.view.physicalSize = const Size(1280, 860);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      d = dienst();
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

    testWidgets('Chatliste: Logos, Profilbilder und eigenes Bild', (t) async {
      await zeigen(t);
      final logos = {
        for (final i in t.widgetList<Image>(find.byType(Image)))
          if (i.image case AssetImage(:final assetName)) assetName,
      };
      expect(logos, containsAll(['assets/gruppen/technik.png', 'assets/gruppen/rosenweg.png']));
      // eigenes Bild oben in der Liste, Name als Hinweis
      final eigen = find.byKey(const Key('eigenes-bild'));
      expect(eigen, findsOneWidget);
      expect(find.descendant(of: eigen, matching: find.byType(Image)), findsOneWidget);
      expect(find.byTooltip('Erika Muster'), findsOneWidget);
      await ende(t);
    });

    testWidgets('Gruppen-Info: Medien und Dateien, Raster und Liste', (t) async {
      await zeigen(t);
      await t.tap(find.text('Technik').first);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('gespraech-kopf')));
      await fertig(t);
      expect(find.text('Medien und Dateien'), findsOneWidget);
      expect(find.text('2 Bilder · 1 Datei'), findsOneWidget);
      // Mitglieder mit Profilbild (Hans), ohne Bild mit Initialen (Rolf)
      expect(find.descendant(of: find.byKey(const ValueKey('mitglied-11')), matching: find.byType(Image)), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('mitglied-13')), matching: find.text('RM')), findsOneWidget);

      await t.ensureVisible(find.byKey(const Key('medien-oeffnen')));
      await t.tap(find.byKey(const Key('medien-oeffnen')));
      await fertig(t);
      expect(find.text('Bilder'), findsOneWidget);
      expect(find.text('Dateien'), findsOneWidget);
      expect(find.text('Hausordnung.pdf'), findsOneWidget);
      final kacheln = find.descendant(of: find.byType(GeteilteMedienSeite), matching: find.byType(MedienKachel));
      expect(kacheln, findsNWidgets(2));
      await fertig(t);
      expect(find.descendant(of: kacheln, matching: find.bySemanticsLabel('abendstimmung.png')), findsOneWidget);

      // Tipp auf ein Bild oeffnet es gross (wie im Chat)
      await t.tap(kacheln.first);
      await t.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await ende(t);
    });

    testWidgets('Kontakt: Abschnitt Medien und Dateien, noch leer', (t) async {
      await zeigen(t);
      await t.tap(find.text('Lena Probst').first);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('gespraech-kopf')));
      await fertig(t);
      expect(find.text('Kontakt'), findsOneWidget);
      expect(find.text('Noch keine geteilten Medien'), findsOneWidget);
      await ende(t);
    });
  });
}
