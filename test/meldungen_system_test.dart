// SPDX-License-Identifier: GPL-3.0-or-later
// Stufe 1c: Meldungen aus FCM-Datennachrichten und Systemmeldungen.
import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/app.dart';
import 'package:rosenweg_messenger_app/messenger/ablage/ablage.dart';
import 'package:rosenweg_messenger_app/messenger/erweiterungen.dart';
import 'package:rosenweg_messenger_app/messenger/protokoll.dart';
import 'package:rosenweg_messenger_app/messenger/push_inhalt.dart';
import 'package:rosenweg_messenger_app/messenger/speicher.dart';
import 'package:rosenweg_messenger_app/messenger/store_api.dart';
import 'package:rosenweg_messenger_app/plattform/notfall_android.dart';
import 'package:rosenweg_messenger_app/plattform/system_hinweise.dart';

Nachricht nachricht(String conv, int id, {String von = '11', String? text = 'Hallo zusammen', Map<String, dynamic>? chiffrat, String? prio}) => Nachricht(
      convId: conv,
      art: conv.startsWith('dm-') ? 'dm' : 'group',
      senderId: von,
      clientMsgId: 'c$id',
      zeit: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      serverId: id,
      text: text,
      chiffrat: chiffrat,
      prioritaet: prio,
    );

class _Store implements StoreApi {
  _Store(this.liste, {this.fehler = false});
  final List<Nachricht> liste;
  final bool fehler;
  int? seit;

  @override
  Future<VerlaufSeite> verlauf(String convId, {int? seit, int? vor, int limit = 100}) async {
    this.seit = seit;
    if (fehler) throw ServerNichtErreichbar();
    return (nachrichten: liste.where((n) => n.convId == convId).toList(), mehr: false);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);

  late NachrichtenSpeicher speicher;
  setUp(() async {
    speicher = NachrichtenSpeicher(SpeicherAblage());
    await speicher.laden('7');
    speicher.gespraecheSetzen([
      Gespraech.ausJson({'id': 'bewohner', 'kind': 'group', 'title': 'Bewohner', 'topic_prefix': 'group/bewohner'}),
      Gespraech.ausJson({'id': 'dm-1', 'kind': 'dm', 'topic_prefix': 'dm/dm-1'}),
      Gespraech.ausJson({'id': notfallKanal, 'kind': 'bcast', 'title': 'Notfall', 'topic_prefix': 'bcast/notfall'}),
    ]);
    speicher.personenSetzen([const Person(id: '11', name: 'Hans')]);
  });

  Future<PushMeldung?> auswerten(Map<String, dynamic> d, StoreApi api, {Future<String?> Function(Gespraech, Nachricht)? ent}) =>
      meldungAusPush(d, api: api, speicher: speicher, entschluesseln: ent ?? (_, _) async => null, eigeneId: '7');

  test('Gruppe: Absender · Gruppe, Text, Verlauf ab msgId-1', () async {
    final s = _Store([nachricht('bewohner', 42)]);
    final m = await auswerten({'typ': 'nachricht', 'convId': 'bewohner', 'msgId': '42', 'notfall': '0'}, s);
    expect(s.seit, 41);
    expect(m!.titel, 'Hans · Bewohner');
    expect(m.text, 'Hallo zusammen');
    expect(m.notfall, isFalse);
  });

  test('DM: auf dem Geraet entschluesselt; ohne Schluessel neutral', () async {
    final s = _Store([nachricht('dm-1', 5, text: null, chiffrat: const {'v': 1})]);
    final m = await auswerten({'typ': 'nachricht', 'convId': 'dm-1', 'msgId': '5'}, s, ent: (_, _) async => 'Geheim');
    expect(m!.titel, 'Hans');
    expect(m.text, 'Geheim');
    final ohne = await auswerten({'typ': 'nachricht', 'convId': 'dm-1', 'msgId': '5'}, s);
    expect(ohne!.text, 'Neue verschlüsselte Nachricht');
  });

  test('eigene Nachricht: keine Meldung; ohne Netz: neutral, Notfall bleibt Notfall', () async {
    expect(await auswerten({'typ': 'nachricht', 'convId': 'bewohner', 'msgId': '1'}, _Store([nachricht('bewohner', 1, von: '7')])), isNull);
    final m = await auswerten({'typ': 'notfall-erinnerung', 'convId': notfallKanal}, _Store(const [], fehler: true));
    expect(m!.notfall, isTrue);
    expect(m.titel, contains('NOTFALL'));
    expect(await auswerten({'typ': 'unbekannt'}, _Store(const [])), isNull);
  });

  test('Verlaufsanfrage: Hinweis ohne Chat', () async {
    final m = await auswerten({'typ': 'verlaufsanfrage'}, _Store(const []));
    expect(m!.convId, '');
    expect(meldungsId(''), 1);
    expect(meldungsId('bewohner'), isNot(1));
  });

  group('SystemHinweise', () {
    late List<PushMeldung> gezeigt;
    late bool vorn;
    late SystemHinweise h;
    bool? krise;
    int? ungelesen;
    setUp(() {
      gezeigt = [];
      vorn = false;
      h = SystemHinweise(
        app: appAngaben,
        innen: const StilleHinweise(),
        vordergrund: () => vorn,
        beiKrise: (a) => krise = a,
        beiUngelesen: (n) => ungelesen = n,
        meldung: (_, m) async => gezeigt.add(m),
        konto: () => '7',
      );
    });

    test('Android: Notfall und Entwarnung gehen an den Alarm in Kotlin, nicht als Meldung', () async {
      final nativ = _NativAttrappe();
      final hn = SystemHinweise(
        app: appAngaben,
        innen: const StilleHinweise(),
        vordergrund: () => false,
        meldung: (_, m) async => gezeigt.add(m),
        notfallNativ: nativ,
      );
      final n = speicher.gespraech(notfallKanal)!;
      hn.notfall(n, nachricht(notfallKanal, 2, text: 'Feuer'), 'Hans');
      hn.entwarnung();
      hn.notfallBestaetigt(notfallKanal);
      await Future<void>.delayed(Duration.zero);
      expect(gezeigt, isEmpty);
      expect(nativ.rufe, ['ausloesen notfall Hans Feuer', 'entwarnung', 'quittiert notfall']);
    });

    test('Meldung nur ausserhalb des Vordergrunds, Notfall immer', () {
      final g = speicher.gespraech('bewohner')!;
      final n = speicher.gespraech(notfallKanal)!;
      vorn = true;
      h.neueNachricht(g, nachricht('bewohner', 1), 'Hans', imOffenenChat: false);
      expect(gezeigt, isEmpty);
      h.notfall(n, nachricht(notfallKanal, 2, text: 'Feuer'), 'Hans');
      expect(gezeigt.single.notfall, isTrue);
      vorn = false;
      h.neueNachricht(g, nachricht('bewohner', 3), 'Hans', imOffenenChat: false);
      expect(gezeigt.last.titel, 'Hans · Bewohner');
      // fuer die Meldung im Nachrichtenstil (Android): Absender, Chat, Kennung, Antworten
      expect(gezeigt.last.absender, 'Hans');
      expect(gezeigt.last.chat, 'Bewohner');
      expect(gezeigt.last.nachricht, 'c3');
      expect(gezeigt.last.antworten, isTrue);
      expect(gezeigt.last.konto, '7');
      h.krise(true);
      h.ungelesen(3);
      expect(krise, isTrue);
      expect(ungelesen, 3);
    });
  });
}

class _NativAttrappe implements NotfallNativ {
  final rufe = <String>[];
  @override
  Future<bool> ausloesen(Gespraech g, Nachricht n, String absender) async {
    rufe.add('ausloesen ${g.id} $absender ${n.text}');
    return true;
  }

  @override
  Future<void> entwarnung({DateTime? zeit}) async => rufe.add('entwarnung');

  @override
  Future<void> quittiert(String convId, {String? clientMsgId}) async => rufe.add('quittiert $convId');

  @override
  Future<bool> istBekannt(Gespraech g, Nachricht n) async => false;
}
