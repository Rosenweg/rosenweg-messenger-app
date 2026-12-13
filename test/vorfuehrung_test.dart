// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/app.dart';
import 'package:rosenweg_messenger_app/seiten/vorfuehrung.dart';

/// Play-Fassung: Startseite vor der Anmeldung und Vorfuehrung ohne Konto.
void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  testWidgets('Startseite: Anmelden und Vorfuehrung; Vorfuehrung zeigt erfundene Chats', (t) async {
    t.view.physicalSize = const Size(412, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = RosenwegSitzung(appAngaben);
    await t.pumpWidget(MaterialApp(home: StartOhneAnmeldung(sitzung: s)));
    expect(find.text('Rosenweg Messenger'), findsOneWidget);
    expect(find.byKey(const Key('start-anmelden')), findsOneWidget);

    await t.tap(find.byKey(const Key('start-vorfuehrung')));
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pump(const Duration(seconds: 2));
    expect(find.text('Notfall'), findsOneWidget);
    expect(find.text('Velokeller'), findsOneWidget);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  });
}
