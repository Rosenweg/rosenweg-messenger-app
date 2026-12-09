// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/messenger/ablage/ablage_io.dart';
import 'package:rosenweg_messenger_app/messenger/protokoll.dart';
import 'package:rosenweg_messenger_app/messenger/store_api.dart';
import 'package:rosenweg_messenger_app/messenger/speicher.dart';

Nachricht n(String cmid, {int? id, String von = '11', String text = 'x', int ms = 0, String conv = 'bewohner'}) => Nachricht(
      convId: conv,
      art: 'group',
      senderId: von,
      clientMsgId: cmid,
      zeit: DateTime.fromMillisecondsSinceEpoch(1700000000000 + ms),
      serverId: id,
      text: text,
    );

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);
  late Directory ordner;

  setUp(() => ordner = Directory.systemTemp.createTempSync('rw-messenger-test'));
  tearDown(() {
    if (ordner.existsSync()) ordner.deleteSync(recursive: true);
  });

  final g = Gespraech.ausJson({'id': 'bewohner', 'kind': 'group', 'topic_prefix': 'group/bewohner', 'member_count': 4});

  test('aufnehmen, zusammenfuehren, sichern und wieder laden', () async {
    final s = NachrichtenSpeicher(OrdnerAblage(ordner));
    await s.laden('7');
    s.gespraecheSetzen([g]);
    s.personenSetzen([const Person(id: '11', name: 'Hans')]);
    expect((await s.aufnehmen(n('c1', ms: 2))).neu, isTrue);
    await s.aufnehmen(n('c0', id: 5, ms: 1));
    // gleiche clientMsgId aus dem Verlauf: Server-ID, Reaktionen, Haekchen
    final verlauf = n('c1', id: 6, ms: 2)
      ..reaktionen['👍'] = {'12'}
      ..quittung = (Quittung()..ausVerlauf({'delivered': 1, 'read': 0, 'of': 3}));
    final r = await s.aufnehmen(verlauf, ausVerlauf: true);
    expect(r.neu, isFalse);
    expect(r.nachricht.serverId, 6);
    expect(r.nachricht.reaktionen['👍'], {'12'});
    expect(s.letzteServerId('bewohner'), 6);
    expect((await s.nachrichten('bewohner')).map((x) => x.clientMsgId), ['c0', 'c1']);
    await s.sichern();

    final s2 = NachrichtenSpeicher(OrdnerAblage(ordner));
    await s2.laden('7');
    expect(s2.gespraeche.single.id, 'bewohner');
    expect(s2.personen['11']!.name, 'Hans');
    expect(s2.letzteServerId('bewohner'), 6);
    final l = await s2.nachrichten('bewohner');
    expect(l, hasLength(2));
    expect(l.last.quittung!.zugestelltBasis, 1);
  });

  test('anderer Person gehoert der Speicher: alles weg', () async {
    final s = NachrichtenSpeicher(OrdnerAblage(ordner));
    await s.laden('7');
    s.gespraecheSetzen([g]);
    await s.aufnehmen(n('c1'));
    await s.sichern();
    expect(await s.gespeichertePerson(), '7');

    final s2 = NachrichtenSpeicher(OrdnerAblage(ordner));
    await s2.laden('8');
    expect(s2.gespraeche, isEmpty);
    expect(await s2.nachrichten('bewohner'), isEmpty);
  });

  test('Loeschen in der Verlaufszeile entfernt den Inhalt', () async {
    final s = NachrichtenSpeicher(OrdnerAblage(ordner));
    await s.laden('7');
    s.gespraecheSetzen([g]);
    await s.aufnehmen(n('c1', text: 'geheim'));
    await s.aufnehmen(n('c1', id: 3)..geloescht = true..text = null, ausVerlauf: true);
    final x = (await s.nachrichten('bewohner')).single;
    expect(x.geloescht, isTrue);
    expect(x.text, isNull);
  });

  test('Ausgang, Kuerzen, verschwundene Gespraeche und allesLoeschen', () async {
    final s = NachrichtenSpeicher(OrdnerAblage(ordner), jeGespraech: 3);
    await s.laden('7');
    s.gespraecheSetzen([g]);
    await s.aufnehmen(n('a', von: '7', ms: 0)..ausstehend = true);
    for (var i = 1; i <= 4; i++) {
      await s.aufnehmen(n('m$i', ms: i));
    }
    final l = await s.nachrichten('bewohner');
    expect(l.length, lessThanOrEqualTo(4));
    expect(l.first.clientMsgId, 'a', reason: 'Ausstehende bleiben');
    expect((await s.ausstehende()).single.clientMsgId, 'a');

    s.gespraecheSetzen([]);
    expect(await s.nachrichten('bewohner'), isEmpty);
    await s.sichern();
    await s.allesLoeschen();
    expect(ordner.existsSync(), isFalse);
    expect(s.person, isNull);
  });
}
