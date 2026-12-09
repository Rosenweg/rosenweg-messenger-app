// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_messenger_app/messenger/attrappe.dart';
import 'package:rosenweg_messenger_app/messenger/protokoll.dart';

void main() {
  test('clientMsgId wie PWA/Kotlin: c_<ms>_<6 base36>', () {
    final id = neueClientMsgId(jetzt: DateTime.fromMillisecondsSinceEpoch(1732440000000), zufall: Random(1));
    expect(id, matches(RegExp(r'^c_1732440000000_[0-9a-z]{6}$')));
  });

  test('Entwarnung und Notfall', () {
    for (final w in ['Stopp', 'entwarnung!', ' Alles OK. ', 'vorbei']) {
      expect(istEntwarnung(w), isTrue, reason: w);
    }
    expect(istEntwarnung('Stopp, Feuer im Keller'), isFalse);
    expect(istNotfall('notfall', null), isTrue);
    expect(istNotfall('bewohner', 'emergency'), isTrue);
    expect(istNotfall('allgemein', null), isFalse);
    final n = Nachricht(convId: 'notfall', art: 'bcast', senderId: '1', clientMsgId: 'c', zeit: DateTime.now(), text: 'Stopp');
    expect(n.istEntwarnungImNotfall, isTrue);
    expect(n.alarmiert, isFalse);
    final a = Nachricht(convId: 'notfall', art: 'bcast', senderId: '1', clientMsgId: 'c', zeit: DateTime.now(), text: 'Wasser im Keller');
    expect(a.alarmiert, isTrue);
  });

  test('Gespraech aus /api/conversations: Schreibrecht und Haekchen-Zahl', () {
    final k = Gespraech.ausJson({
      'id': 'allgemein',
      'kind': 'bcast',
      'title': 'Ankündigungen',
      'topic_prefix': 'bcast/allgemein',
      'role': 'member',
      'member_count': 40,
      'unread': 3,
      'updated_at': '2026-12-01T10:00:00Z',
    });
    expect(k.istKanal, isTrue);
    expect(k.kannSchreiben(istAdmin: false), isFalse);
    expect(k.kannSchreiben(istAdmin: true), isTrue);
    expect(k.andere, 39);
    expect(k.ungelesen, 3);
    final p = Gespraech.ausJson({'id': 'allgemein', 'kind': 'bcast', 'topic_prefix': 'bcast/allgemein', 'role': 'publisher'});
    expect(p.kannSchreiben(istAdmin: false), isTrue);
    final ro = Gespraech.ausJson({'id': 'g', 'kind': 'group', 'topic_prefix': 'group/g', 'role': 'readonly'});
    expect(ro.kannSchreiben(istAdmin: true), isFalse);
    final dm = Gespraech.ausJson({
      'id': 'dm-x',
      'kind': 'dm',
      'topic_prefix': 'dm/dm-x',
      'metadata': {'participants': ['7', '12']},
    });
    expect(dm.partner('7'), '12');
    expect(dm.andere, 1);
    expect(Gespraech.ausJson(dm.zuJson()).partner('7'), '12');
  });

  test('Nachricht aus dem Verlauf: geloescht, Reaktionen, Haekchen', () {
    final n = Nachricht.ausVerlauf({
      'id': 42,
      'conv_id': 'bewohner',
      'sender_id': 7,
      'kind': 'group',
      'body': 'Hallo',
      'client_msg_id': 'c_1_abcdef',
      'created_at': '2026-12-09T08:00:00.000Z',
      'reply_to': {'clientMsgId': 'c_0', 'senderId': '11', 'preview': 'Frage'},
      'edited_at': '2026-12-09T08:01:00.000Z',
      'reactions': [
        {'emoji': '👍', 'users': ['11', 12]}
      ],
      'receipt': {'delivered': 3, 'read': 1, 'of': 3},
    });
    expect(n.serverId, 42);
    expect(n.senderId, '7');
    expect(n.antwort!.vorschau, 'Frage');
    expect(n.bearbeitet, isNotNull);
    expect(n.reaktionen['👍'], {'11', '12'});
    expect(n.quittung!.stufe, Haekchen.zugestellt);
    final zurueck = Nachricht.ausJson(jsonDecode(jsonEncode(n.zuJson())) as Map<String, dynamic>);
    expect(zurueck.text, 'Hallo');
    expect(zurueck.quittung!.stufe, Haekchen.zugestellt);
    expect(zurueck.reaktionen['👍'], {'11', '12'});

    final weg = Nachricht.ausVerlauf({'id': 1, 'conv_id': 'b', 'sender_id': '1', 'client_msg_id': 'c', 'deleted': true, 'body': null});
    expect(weg.geloescht, isTrue);
    expect(weg.vorschau, 'Nachricht gelöscht');
  });

  test('Live-Nachricht: Absender aus dem Topic, nicht aus dem Inhalt', () {
    final n = nachrichtLive('group/bewohner/msg/12', {'senderId': '99', 'clientMsgId': 'c_1_a', 'ts': 1000, 'body': 'x'})!;
    expect(n.senderId, '12');
    expect(n.convId, 'bewohner');
    expect(n.zeit.millisecondsSinceEpoch, 1000);
    // altes Topic ohne Absender = Dienst
    expect(nachrichtLive('bcast/allgemein/msg', {'body': 'y'})!.senderId, 'system');
    expect(nachrichtLive('presence/7', {}), isNull);
    expect(nachrichtenTopic('dm/dm-1/msg/7')!.art, 'dm');
  });

  test('Haekchen: unterwegs, gesendet, zugestellt, gelesen; ohne Doppelzaehlung', () {
    final q = Quittung(von: 2);
    expect(q.stufe, Haekchen.unterwegs);
    q.gespeichert = true;
    expect(q.stufe, Haekchen.gesendet);
    expect(q.live('11', gelesen: false), isTrue);
    expect(q.live('11', gelesen: false), isFalse);
    expect(q.stufe, Haekchen.gesendet);
    q.live('12', gelesen: true);
    expect(q.stufe, Haekchen.zugestellt);
    q.live('11', gelesen: true);
    expect(q.stufe, Haekchen.gelesen);
    expect((Quittung(von: 0, gespeichert: true)).stufe, Haekchen.gesendet);
    final v = Quittung()..ausVerlauf({'delivered': 2, 'read': 0, 'of': 3});
    v.live('11', gelesen: false);
    expect(v.unsicher, isTrue);
  });

  test('Bestaetigung: Nutzlast und Empfang', () {
    final p = jsonDecode(quittungsNutzlast('c_1', gelesen: true)) as Map<String, dynamic>;
    expect(p['msgId'], 'c_1');
    expect(p['state'], 'read');
    final q = quittungLive('receipt/bewohner/12', p)!;
    expect(q.userId, '12');
    expect(q.gelesen, isTrue);
    expect(quittungLive('receipt/bewohner', p), isNull);
    expect(quittungLive('receipt/b/12', {'msgId': 'c', 'state': 'seen'}), isNull);
  });

  test('Control- und Inbox-Ereignisse', () {
    expect(ControlEreignis.aus({'type': 'reaction', 'clientMsgId': 'c', 'userId': 5, 'emoji': '👍', 'op': 'remove'}),
        isA<ReaktionEreignis>().having((e) => e.hinzu, 'hinzu', false));
    expect(ControlEreignis.aus({'type': 'delete', 'clientMsgId': 'c'}), isA<LoeschEreignis>());
    expect(ControlEreignis.aus({'type': 'edit', 'clientMsgId': 'c', 'body': 'neu', 'editedAt': 5}), isA<BearbeitEreignis>());
    expect(ControlEreignis.aus({'type': 'group'}), isA<GruppenEreignis>());
    expect(ControlEreignis.aus({'type': 'x'}), isNull);
    expect(inboxEreignis({'type': 'read', 'convId': 'a'})!.art, InboxArt.gelesen);
    expect(inboxEreignis({'type': 'conversations', 'action': 'added', 'convId': 'a'})!.art, InboxArt.gespraeche);
  });

  test('Abos wie die PWA', () {
    final g = Gespraech.ausJson({'id': 'bewohner', 'kind': 'group', 'topic_prefix': 'group/bewohner'});
    final a = Topics.abos('7', [g]);
    expect(a, containsPair('sys/crisis', 1));
    expect(a, containsPair('presence/#', 1));
    expect(a, containsPair('inbox/7', 1));
    expect(a, containsPair('group/bewohner/msg/#', 1));
    expect(a, containsPair('receipt/bewohner/#', 1));
    expect(a, containsPair('typing/bewohner', 0));
    expect(a, containsPair('control/bewohner', 1));
    expect(Topics.senden('group/bewohner', '7'), 'group/bewohner/msg/7');
  });

  test('Sende-Nutzlast', () {
    final p = sendeNutzlast(
      senderId: '7',
      clientMsgId: 'c',
      zeit: DateTime.fromMillisecondsSinceEpoch(5),
      text: 'Hallo',
      antwort: const Antwort(clientMsgId: 'c0', senderId: '1', vorschau: 'x'),
    );
    expect(p, {
      'senderId': '7',
      'clientMsgId': 'c',
      'ts': 5,
      'body': 'Hallo',
      'replyTo': {'clientMsgId': 'c0', 'senderId': '1', 'preview': 'x'},
    });
    expect(sendeNutzlast(senderId: '7', clientMsgId: 'c', zeit: DateTime(2026), text: 'Stopp', entwarnung: true)['clear'], true);
  });

  test('JWT lesen', () {
    final j = JwtInhalt.lesen(attrappenJwt({'sub': 7, 'name': 'Erika', 'groups': ['Technik'], 'exp': 10}))!;
    expect(j.sub, '7');
    expect(j.istAdmin, isTrue);
    expect(j.exp, 10);
    expect(JwtInhalt.lesen('kein.token'), isNull);
  });
}
