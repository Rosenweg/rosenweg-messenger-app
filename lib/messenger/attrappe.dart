// SPDX-License-Identifier: GPL-3.0-or-later
/// Messenger ohne Server: message-store, Broker und Zugang im Speicher, mit
/// erfundenen Personen (keine echten). Fuer Tests, Bildschirmfotos und
/// `--dart-define=RW_ATTRAPPE=1`.
library;

import 'e2e/wiederherstellung.dart' show schluesselHash;
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rosenweg_basis/rosenweg_basis.dart' show ApiFehler, KeineBerechtigung, mqttThemaPasst;

import 'attrappe_bilder.dart';
import 'e2e/krypto.dart';

import 'mqtt/transport.dart';
import 'protokoll.dart';
import 'store_api.dart';
import 'zugang.dart';

/// Unsigniertes JWT mit [inhalt] (die Attrappe prueft keine Signatur).
String attrappenJwt(Map<String, Object?> inhalt) {
  String b(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${b({'alg': 'none', 'typ': 'JWT'})}.${b(inhalt)}.x';
}

/// Der "Server": Gespraeche, Nachrichten, Bestaetigungen, Verzeichnis.
class AttrappeServer {
  AttrappeServer({this.ich = '7', this.antwortVerzoegerung = const Duration(seconds: 1), this.istAdmin = false}) {
    final jetzt = DateTime.now();
    gespraeche.addAll([
      {'id': 'notfall', 'kind': 'bcast', 'title': 'Notfall', 'topic_prefix': 'bcast/notfall', 'role': 'member', 'member_count': 4},
      {'id': 'allgemein', 'kind': 'bcast', 'title': 'Ankündigungen', 'topic_prefix': 'bcast/allgemein', 'role': 'member', 'member_count': 4},
      {'id': 'bewohner', 'kind': 'group', 'title': 'Bewohner', 'topic_prefix': 'group/bewohner', 'role': 'member', 'member_count': 4},
      // eigene Gruppe mit Standardlogo (assets/gruppen/technik.png)
      {'id': 'technik', 'kind': 'group', 'title': 'Technik', 'topic_prefix': 'group/technik', 'role': 'member', 'member_count': 3},
      {'id': 'grp-velokeller', 'kind': 'group', 'title': 'Velokeller', 'topic_prefix': 'group/grp-velokeller', 'role': 'admin', 'member_count': 3},
      {
        'id': 'dm-0123456789abcdef0123',
        'kind': 'dm',
        'title': null,
        'topic_prefix': 'dm/dm-0123456789abcdef0123',
        'role': 'member',
        'member_count': 2,
        'metadata': {'participants': [ich, '12']},
      },
    ]);
    // Mitglieder je Gespraech (conversation_members), passend zu member_count
    for (final k in ['notfall', 'allgemein']) {
      mitgliedschaft[k] = {ich: 'member', '11': 'publisher', '12': 'member', '13': 'member'};
    }
    mitgliedschaft['bewohner'] = {ich: 'member', '11': 'admin', '12': 'member', '13': 'member'};
    mitgliedschaft['grp-velokeller'] = {ich: 'admin', '13': 'member', '11': 'readonly'};
    mitgliedschaft['technik'] = {ich: 'member', '11': 'admin', '13': 'member'};
    mitgliedschaft['dm-0123456789abcdef0123'] = {ich: 'member', '12': 'member'};
    Map<String, dynamic> n(String conv, String von, String? text, Duration vor,
            {String? prio, Map<String, dynamic>? media, Map<String, dynamic>? antwort}) =>
        _ablegen(conv, {
          'senderId': von,
          'clientMsgId': 'c_${jetzt.subtract(vor).millisecondsSinceEpoch}_attr${verlauf.length}',
          'ts': jetzt.subtract(vor).millisecondsSinceEpoch,
          'body': text,
          'priority': ?prio,
          'media': ?media,
          'replyTo': ?antwort,
        });
    // geteilte Medien in «Technik» (Gruppen-Info → Medien und Dateien), erfunden
    Map<String, dynamic> datei(String id, Uint8List bytes, String typ, String name) {
      beispielMedien[id] = (bytes: bytes, verschluesselt: false, typ: typ);
      return {'mediaId': id, 'mime': typ, 'filename': name, 'size': bytes.length, 'mtype': typ.startsWith('image/') ? 'image' : 'file'};
    }

    n('technik', '11', 'Abendstimmung vom Dach', const Duration(days: 3), media: datei('a1', attrappeBytes(attrappeBildLandschaft), 'image/png', 'abendstimmung.png'));
    n('technik', '12', 'Die neue Hausordnung', const Duration(days: 2, hours: 3), media: datei('a2', attrappePdf, 'application/pdf', 'Hausordnung.pdf'));
    n('technik', '13', null, const Duration(hours: 26), media: datei('a3', attrappeBytes(attrappeBildHaus), 'image/png', 'haus.png'));
    n('technik', '13', 'Die Heizung läuft wieder.', const Duration(hours: 3));
    // Ankuendigungen mit langem Verlauf (mehr als eine Seite): Suche im Chat
    // mit Nachladen, Volltextsuche, Sprung zu einem alten Zitat
    final schluessel = n('allgemein', '11', 'Der Kellerschlüssel liegt neu im Briefkasten von Haus 9.', const Duration(days: 60));
    for (var i = 1; i <= 110; i++) {
      n('allgemein', '11', 'Wochenhinweis $i: Kehricht am Dienstag, Papier am Donnerstag.', Duration(days: 59) - Duration(hours: 12 * i));
    }
    n('allgemein', '11', 'Nachtrag: Der Ersatzschlüssel hängt im Velokeller.', const Duration(days: 2, hours: 1), antwort: {
      'clientMsgId': schluessel['client_msg_id'],
      'senderId': '11',
      'preview': schluessel['body'],
    });
    n('allgemein', '11', 'Am Samstag ist von 9 bis 12 Uhr Wasser abgestellt (Haus 9).', const Duration(days: 2));
    n('bewohner', '11', 'Wer hat einen Akkuschrauber zum Ausleihen?', const Duration(hours: 5));
    n('bewohner', '12', 'Ich, steht vor meiner Tür.', const Duration(hours: 4, minutes: 50));
    n('bewohner', ich, 'Danke für die Blumen im Treppenhaus!', const Duration(hours: 1));
    n('grp-velokeller', '13', 'Aufräumen am 14. um 10 Uhr?', const Duration(minutes: 30));
    for (final g in gespraeche) {
      if (g['id'] == 'grp-velokeller') g['unread'] = 1;
    }
  }

  final String ich;

  /// Die eigene Person ist Admin des Servers (verwaltet jedes Gespraech).
  final bool istAdmin;

  /// Mitglieder je Gespraech: convId → userId → Rolle.
  final mitgliedschaft = <String, Map<String, String>>{};

  /// Nach so langer Zeit bestaetigen die anderen eigene Nachrichten
  /// (zugestellt, dann gelesen). null = nie.
  final Duration? antwortVerzoegerung;

  final gespraeche = <Map<String, dynamic>>[];
  final verlauf = <Map<String, dynamic>>[];
  final personen = const [
    // eigener Eintrag (Profilbild oben in der Chatliste und unter Einstellungen)
    {'id': '7', 'name': 'Erika Muster', 'email': 'erika.muster@example.org', 'stweg': '5', 'avatar': attrappeBildErika},
    {'id': '11', 'name': 'Hans Beispiel', 'email': 'hans@example.org', 'stweg': '9', 'avatar': attrappeBildHans},
    {'id': '12', 'name': 'Lena Probst', 'email': 'lena@example.org', 'stweg': '11', 'avatar': attrappeBildLena},
    {'id': '13', 'name': 'Rolf Muster', 'email': 'rolf@example.org', 'stweg': '9'},
  ];

  /// Bestaetigungen `conv|cmid` → uid → read?
  final quittungen = <String, Map<String, bool>>{};

  /// Ende-zu-Ende: Lena (12) hat ein Geraet; eigene melden sich an.
  final lena = P256Paar.neu();
  late final geraete = <String, List<Map<String, dynamic>>>{
    '12': [
      {'device_id': 'dev_lena', 'pubkey': lena.oeffentlichB64, 'revoked_at': null, 'last_seen': null},
    ],
  };

  /// Verlauf fuer neue Geraete (`/api/link/backfill`): deviceId → Eintraege.
  final backfill = <String, List<Map<String, dynamic>>>{};

  /// Geraete, deren Schluessel (noch) nicht bestaetigt ist: Backfill → 403 wie der Server.
  final unbestaetigt = <String>{};

  /// Web-Push: VAPID-Schluessel (null = am Server nicht eingerichtet, 503) und Abos.
  String? vapid = 'BAttrappeVapidSchluessel';
  final pushAbos = <Map<String, dynamic>>[];

  /// Meldungen des Servers an den Broker (z. B. `keys/<uid>` beim Entfernen eines Geraets).
  void Function(String topic, String text)? anBroker;

  /// Offene Verlaufsanfragen fuer eigene Geraete.
  final anfragen = <Map<String, dynamic>>[];
  final entscheide = <Map<String, dynamic>>[];

  /// Zusatz zur Antwort von `GET /api/link/requests` (`canConfirm`, `trusted`,
  /// `waiting`, `confirmers`); leer = alter Server ohne diese Felder.
  final anfrageZusatz = <String, dynamic>{};

  /// Antwort von `POST /api/link/requests` (eigene Verlaufsanfrage).
  Map<String, dynamic> eigeneAnfrage = {'status': 'none', 'otherDevices': 0};

  /// Fehler von `…/challenge` (z. B. 403 „not a trusted device“), null = geht.
  ApiFehler? entscheidFehler;

  /// Wiederherstellungscode (`/api/recovery`): null = der Server kennt ihn
  /// nicht (alter Stand, keine Antwort). Sonst `canSet`/`trusted` dieses
  /// Geraets; [code] ist das Hinterlegte (salt, ops, mem, sigPubkey).
  ({bool kannErzeugen, bool vertraut})? codeGeraet;
  Map<String, dynamic>? code;
  final codeAufrufe = <Map<String, dynamic>>[];

  /// Was `DELETE /api/devices/:id` mitbekam (Beleg zum Loeschen des Codes).
  final entfernBelege = <Map<String, dynamic>>[];

  /// Prueft die Signatur von `POST /api/recovery/trust` (Tests: mit libsodium
  /// gegen den hinterlegten Schluessel); false = 403 „bad signature“.
  bool Function(Map<String, dynamic> code, String nonce, String signature)? codePruefer;

  /// `keyHash` in der Antwort auf `…/challenge` (trust): der Schluessel, den der
  /// Server fuer das Geraet fuehrt.
  String? Function()? codeSchluesselHash;
  final medien = <String, ({Uint8List bytes, bool verschluesselt, String typ})>{};

  /// Vorhandene Bilder und Dateien der erfundenen Chats (getrennt von [medien],
  /// das nur Hochgeladenes enthaelt).
  final beispielMedien = <String, ({Uint8List bytes, bool verschluesselt, String typ})>{};
  var _id = 0;

  Map<String, dynamic> _ablegen(String conv, Map<String, dynamic> p) {
    final g = gespraeche.firstWhere((g) => g['id'] == conv);
    final m = {
      'id': ++_id,
      'conv_id': conv,
      'sender_id': '${p['senderId']}',
      'kind': g['kind'],
      'body': p['body'],
      'ciphertext': p['ciphertext'],
      'client_msg_id': p['clientMsgId'],
      'created_at': DateTime.fromMillisecondsSinceEpoch(p['ts'] as int? ?? DateTime.now().millisecondsSinceEpoch).toUtc().toIso8601String(),
      'reply_to': p['replyTo'],
      'edited_at': null,
      'deleted_at': null,
      'media': p['media'],
      'priority': p['priority'],
      'reactions': <Map<String, dynamic>>[],
    };
    verlauf.add(m);
    g['updated_at'] = m['created_at'];
    return m;
  }

  /// `GET /api/notfall/stand` wie der Server: bestaetigt = eigene Lesebestaetigung
  /// (oder eigene Nachricht), entwarnt = Stoppwort danach im Kanal notfall.
  Map<String, dynamic> notfallStand(Map<String, String> q) {
    final conv = q['convId'] ?? '';
    final cmid = q['clientMsgId'];
    final id = int.tryParse(q['msgId'] ?? '');
    if (conv.isEmpty || (cmid == null && id == null)) throw ApiFehler(400, 'clientMsgId or msgId required');
    final m = verlauf.where((m) => m['conv_id'] == conv && ((cmid != null && m['client_msg_id'] == cmid) || m['id'] == id)).firstOrNull;
    if (m == null) {
      return {'convId': conv, 'gefunden': false, 'bestaetigt': false, 'entwarnt': false, 'geloescht': false, 'abgelaufen': false, 'erledigt': false};
    }
    final bestaetigt = m['sender_id'] == ich || quittungen['$conv|${m['client_msg_id']}']?[ich] == true;
    final entwarnt = conv == notfallKanal &&
        verlauf.any((x) => x['conv_id'] == conv && (x['id'] as int) > (m['id'] as int) && istEntwarnung(x['body'] as String?));
    final geloescht = m['deleted_at'] != null;
    return {
      'convId': conv,
      'msgId': m['id'],
      'clientMsgId': m['client_msg_id'],
      'gefunden': true,
      'bestaetigt': bestaetigt,
      'entwarnt': entwarnt,
      'geloescht': geloescht,
      'abgelaufen': false,
      'erledigt': bestaetigt || entwarnt || geloescht,
    };
  }

  Map<String, dynamic>? _finden(String conv, String cmid) {
    for (final m in verlauf) {
      if (m['conv_id'] == conv && m['client_msg_id'] == cmid) return m;
    }
    return null;
  }
}

/// Zugang der Attrappe (Erika Muster, erfunden).
class AttrappeZugang implements MessengerZugang {
  AttrappeZugang({this.server = 'https://chat.example.org', this.ich = '7', this.gruppen = const ['bewohner']});
  final String server;
  final String ich;
  final List<String> gruppen;
  var abgemeldet = false;

  /// Naechstes [holen] wirft das (Tests).
  Object? fehler;
  MessengerKonto? _k;

  @override
  MessengerKonto? get bekannt => _k;
  @override
  bool get geteilt => false;

  @override
  Future<MessengerKonto> holen({bool erzwingen = false}) async {
    final f = fehler;
    if (f != null) {
      fehler = null;
      throw f;
    }
    final bis = DateTime.now().add(const Duration(hours: 1));
    return _k = MessengerKonto.ausToken(
        server,
        attrappenJwt({
          'sub': ich,
          'name': 'Erika Muster',
          'groups': gruppen,
          'exp': bis.millisecondsSinceEpoch ~/ 1000,
        }))!;
  }

  @override
  Future<void> abmelden() async {
    abgemeldet = true;
    _k = null;
  }
}

/// REST der Attrappe.
class AttrappeStore implements StoreApi {
  AttrappeStore(this.s);
  final AttrappeServer s;
  final aufrufe = <String>[];

  @override
  Future<MqttDaten> mqttToken(String geraetId) async {
    aufrufe.add('token');
    return MqttDaten(benutzer: 'msg-${s.ich}', passwort: attrappenJwt({'sub': s.ich}), gilt: const Duration(hours: 1));
  }

  @override
  Future<List<Gespraech>> gespraeche() async {
    aufrufe.add('gespraeche');
    return [for (final g in s.gespraeche) Gespraech.ausJson(Map.of(g))];
  }

  @override
  Future<VerlaufSeite> verlauf(String convId, {int? seit, int? vor, int limit = 100}) async {
    aufrufe.add('verlauf $convId ${seit ?? ''} ${vor ?? ''}');
    var l = s.verlauf.where((m) => m['conv_id'] == convId).toList();
    if (seit != null) l = l.where((m) => (m['id'] as int) > seit).toList();
    if (vor != null) l = l.where((m) => (m['id'] as int) < vor).toList();
    var mehr = false;
    if (seit == null && l.length > limit) {
      mehr = true;
      l = l.sublist(l.length - limit);
    } else if (seit != null && l.length > limit) {
      l = l.sublist(0, limit);
    }
    return (
      nachrichten: [
        for (final m in l)
          Nachricht.ausVerlauf({
            ...m,
            if (m['deleted_at'] != null) ...{'body': null, 'deleted': true},
            if (m['sender_id'] == s.ich) 'receipt': _quittung(convId, m['client_msg_id'] as String),
          })
      ],
      mehr: mehr,
    );
  }

  Map<String, int> _quittung(String conv, String cmid) {
    final q = s.quittungen['$conv|$cmid'] ?? const {};
    final g = s.gespraeche.firstWhere((g) => g['id'] == conv);
    final of = g['kind'] == 'dm' ? 1 : ((g['member_count'] as int) - 1);
    return {'delivered': q.length, 'read': q.values.where((r) => r).length, 'of': of};
  }

  @override
  Future<void> gelesen(String convId) async {
    aufrufe.add('gelesen $convId');
    for (final g in s.gespraeche) {
      if (g['id'] == convId) g['unread'] = 0;
    }
  }

  @override
  Future<void> reagieren(String convId, String clientMsgId, String emoji, {required bool hinzu}) async {
    aufrufe.add('reagieren $clientMsgId $emoji $hinzu');
  }

  @override
  Future<void> loeschen(String convId, String clientMsgId) async {
    aufrufe.add('loeschen $clientMsgId');
    s._finden(convId, clientMsgId)?['deleted_at'] = DateTime.now().toIso8601String();
  }

  @override
  Future<void> bearbeiten(String convId, String clientMsgId, String text) async {
    aufrufe.add('bearbeiten $clientMsgId');
    final m = s._finden(convId, clientMsgId);
    if (m != null) {
      m['body'] = text;
      m['edited_at'] = DateTime.now().toIso8601String();
    }
  }

  @override
  Future<List<Person>> verzeichnis() async => [for (final p in s.personen) Person.ausJson(p)];

  @override
  Future<Gespraech?> anlegen({required String art, required List<String> mitglieder, String? titel}) async {
    aufrufe.add('anlegen $art ${mitglieder.join(',')}');
    final paar = ([s.ich, ...mitglieder]..sort()).join('|');
    final id = art == 'dm' ? 'dm-${paar.hashCode.toRadixString(16).padLeft(20, '0')}' : 'grp-${s.gespraeche.length}';
    var g = s.gespraeche.where((g) => g['id'] == id).firstOrNull;
    if (g == null) {
      g = {
        'id': id,
        'kind': art,
        'title': titel,
        'topic_prefix': '$art/$id',
        'role': art == 'group' ? 'admin' : 'member',
        'member_count': mitglieder.length + 1,
        'metadata': {'participants': [s.ich, ...mitglieder]},
      };
      s.gespraeche.add(g);
      s.mitgliedschaft[id] = {s.ich: art == 'group' ? 'admin' : 'member', for (final m in mitglieder) m: 'member'};
    }
    return Gespraech.ausJson(Map.of(g));
  }

  // ── Gruppenverwaltung wie message-store (isConvAdmin: Rolle admin oder Server-Admin) ──

  Map<String, dynamic> _gespraech(String convId) {
    final g = s.gespraeche.where((g) => g['id'] == convId).firstOrNull;
    if (g == null) throw ApiFehler(404, 'not found');
    return g;
  }

  void _nurAdmin(String convId) {
    if (!s.istAdmin && s.mitgliedschaft[convId]?[s.ich] != 'admin') throw KeineBerechtigung('admin only');
  }

  void _zaehlen(String convId) => _gespraech(convId)['member_count'] = s.mitgliedschaft[convId]?.length ?? 0;

  @override
  Future<List<Mitglied>> mitglieder(String convId) async {
    aufrufe.add('mitglieder $convId');
    final m = s.mitgliedschaft[convId];
    if (m == null || (!m.containsKey(s.ich) && !s.istAdmin)) throw KeineBerechtigung('not a member');
    return [for (final e in m.entries) Mitglied(userId: e.key, rolle: e.value)];
  }

  @override
  Future<void> umbenennen(String convId, String titel) async {
    aufrufe.add('umbenennen $convId $titel');
    if (titel.trim().isEmpty) throw ApiFehler(400, 'title required');
    _nurAdmin(convId);
    _gespraech(convId)['title'] = titel.trim();
  }

  @override
  Future<void> gruppenBildSetzen(String convId, String? dataUrl) async {
    aufrufe.add('gruppenbild $convId ${dataUrl == null ? 'weg' : 'neu'}');
    if (dataUrl != null && dataUrl.length > 400000) throw ApiFehler(400, 'avatar too large');
    _nurAdmin(convId);
    final g = _gespraech(convId);
    g['metadata'] = {...?(g['metadata'] as Map?)?.cast<String, dynamic>(), 'avatar': dataUrl};
  }

  @override
  Future<void> mitgliederHinzufuegen(String convId, List<String> userIds) async {
    aufrufe.add('hinzufuegen $convId ${userIds.join(',')}');
    _nurAdmin(convId);
    final m = s.mitgliedschaft[convId] ??= {};
    for (final u in userIds) {
      m.putIfAbsent(u, () => 'member');
    }
    _zaehlen(convId);
  }

  @override
  Future<void> mitgliedEntfernen(String convId, String userId) async {
    aufrufe.add('entfernen $convId $userId');
    _nurAdmin(convId);
    s.mitgliedschaft[convId]?.remove(userId);
    _zaehlen(convId);
  }

  @override
  Future<void> rolleSetzen(String convId, String userId, String rolle) async {
    aufrufe.add('rolle $convId $userId $rolle');
    if (!gruppenRollen.contains(rolle)) throw ApiFehler(400, 'invalid role');
    _nurAdmin(convId);
    final m = s.mitgliedschaft[convId];
    if (m == null || !m.containsKey(userId)) throw ApiFehler(404, 'not a member');
    m[userId] = rolle;
    if (userId == s.ich) _gespraech(convId)['role'] = rolle;
  }

  @override
  Future<Object?> json(String methode, String pfad, [Object? koerper]) async {
    final u = Uri.parse(pfad);
    final b = koerper is Map ? koerper : const {};
    final w = u.pathSegments;
    aufrufe.add('$methode ${u.path}');
    switch ((methode, w.length > 1 ? w[1] : '')) {
      case ('POST', 'devices') when w.length == 2:
        final l = s.geraete[s.ich] ??= [];
        // wie der Server: ein entferntes Geraet bleibt entfernt
        final weg = l.where((d) => d['device_id'] == b['deviceId']).firstOrNull?['revoked_at'];
        l.removeWhere((d) => d['device_id'] == b['deviceId']);
        final jetzt = DateTime.now().toUtc().toIso8601String();
        l.add({'device_id': b['deviceId'], 'pubkey': b['pubkey'], 'revoked_at': weg, 'last_seen': jetzt, 'added_at': jetzt, 'label': b['label']});
        return {'ok': true, if (weg != null) 'revoked': true};
      case ('DELETE', 'devices') when w.length == 3:
        final d = (s.geraete[s.ich] ?? const <Map<String, dynamic>>[]).where((d) => d['device_id'] == w[2]).firstOrNull;
        if (w[2].startsWith('hist-')) throw ApiFehler(400, 'reserved device id');
        if (d == null) throw ApiFehler(404, 'device not found');
        final schon = d['revoked_at'] != null;
        d['revoked_at'] ??= DateTime.now().toUtc().toIso8601String();
        s.pushAbos.removeWhere((a) => a['deviceId'] == w[2]);
        s.backfill.remove(w[2]);
        s.anBroker?.call('keys/${s.ich}', jsonEncode({'deviceId': w[2], 'revoked': true, 'ts': DateTime.now().millisecondsSinceEpoch}));
        s.entfernBelege.add(b.cast<String, dynamic>());
        String? codeStand;
        if (s.code != null && s.code!['deviceId'] == w[2]) {
          // wie der Server: nur mit Beleg eines anderen bestaetigten Geraets (Signatur prueft der echte Server)
          codeStand = b['nonce'] == 'nonce-remove' && b['byDeviceId'] != w[2] && b['signature'] is String ? 'deleted' : 'kept';
          if (codeStand == 'deleted') s.code = null;
        }
        return {'ok': true, 'deviceId': w[2], 'revoked': true, 'schon': schon, 'recoveryCode': ?codeStand};
      case ('GET', 'keys'):
        return {'userId': w[2], 'keys': [...?s.geraete[w[2]]?.where((d) => d['revoked_at'] == null)]};
      case ('GET', 'notfall') when w.length == 3 && w[2] == 'stand':
        return s.notfallStand(u.queryParameters);
      case ('GET', 'history'):
        return {'messages': s.verlauf.where((m) => m['conv_id'] == w[2]).toList()};
      case ('GET', 'link') when w[2] == 'devices':
        return {
          'devices': [
            for (final d in s.geraete[s.ich] ?? const <Map<String, dynamic>>[])
              if (d['revoked_at'] == null)
              {
                'deviceId': d['device_id'],
                'pubkey': d['pubkey'],
                'label': d['label'],
                'addedAt': d['added_at'],
                'lastSeen': d['last_seen'],
                if (d['trusted'] != null) 'trusted': d['trusted'],
                if (d['canConfirm'] != null) 'canConfirm': d['canConfirm'],
              },
          ],
        };
      case ('GET', 'link') when w[2] == 'backfill':
        return {'entries': s.backfill.remove(u.queryParameters['deviceId']) ?? const []};
      case ('POST', 'link') when w[2] == 'backfill':
        if (s.unbestaetigt.contains(b['targetDeviceId'])) throw ApiFehler(403, 'device key not confirmed');
        final l = s.backfill['${b['targetDeviceId']}'] ??= [];
        var neu = 0;
        for (final e in (b['entries'] as List).map((e) => (e as Map).cast<String, dynamic>())) {
          // wie der Server: je Gespraech und Nachricht nur einmal
          if (l.any((x) => x['convId'] == e['convId'] && x['origMsgId'] == e['origMsgId'])) continue;
          l.add(e);
          neu++;
        }
        return {'ok': true, 'stored': neu};
      case ('GET', 'push') when w[2] == 'vapid':
        if (s.vapid == null) throw ApiFehler(503, 'web-push not configured', {'error': 'web-push not configured', 'code': 'webpush_not_configured'});
        return {'vapidPublicKey': s.vapid};
      case ('POST', 'push') when w[2] == 'subscribe':
        s.pushAbos.add(b.cast<String, dynamic>());
        return {'ok': true, 'vapidPublicKey': s.vapid};
      case ('DELETE', 'push') when w[2] == 'subscribe':
        final e = b['endpoint'] ?? (b['subscription'] is Map ? (b['subscription'] as Map)['endpoint'] : null);
        if (e is! String || e.isEmpty) throw ApiFehler(400, 'endpoint required');
        final vorher = s.pushAbos.length;
        s.pushAbos.removeWhere((a) => a['subscription'] is Map && (a['subscription'] as Map)['endpoint'] == e);
        return {'ok': true, 'entfernt': vorher - s.pushAbos.length};
      case ('GET', 'recovery') when w.length == 2:
        final g = s.codeGeraet;
        if (g == null) return null;
        return {
          'exists': s.code != null,
          'createdAt': s.code?['createdAt'],
          'lastUsedAt': null,
          if (s.code != null) ...{'salt': s.code!['salt'], 'ops': s.code!['ops'], 'mem': s.code!['mem']},
          'canSet': g.kannErzeugen,
          'trusted': g.vertraut,
        };
      case ('POST', 'recovery') when w.length == 3 && w[2] == 'challenge':
        final g = s.codeGeraet;
        if (g == null) throw ApiFehler(404, 'not found');
        if (b['purpose'] == 'set') {
          if (!g.kannErzeugen) throw ApiFehler(403, 'not a trusted device', {'error': 'not a trusted device'});
          return {'nonce': 'nonce-set', 'fingerprint': ''};
        }
        if (b['purpose'] == 'remove') {
          if (!g.kannErzeugen) throw ApiFehler(403, 'not a trusted device', {'error': 'not a trusted device'});
          return {'nonce': 'nonce-remove'};
        }
        if (s.code == null) throw ApiFehler(404, 'no recovery code', {'error': 'no recovery code'});
        if (g.vertraut) throw ApiFehler(409, 'already trusted', {'error': 'already trusted'});
        final pk = (s.geraete[s.ich] ?? const <Map<String, dynamic>>[]).where((d) => d['device_id'] == b['deviceId']).firstOrNull?['pubkey'];
        return {'nonce': 'nonce-trust', 'keyHash': s.codeSchluesselHash != null ? s.codeSchluesselHash!() : (pk is String ? schluesselHash(pk) : null), 'fingerprint': ''};
      case ('POST', 'recovery') when w.length == 2:
        s.codeAufrufe.add(b.cast<String, dynamic>());
        s.code = {...b.cast<String, dynamic>(), 'createdAt': DateTime.now().toUtc().toIso8601String()};
        return {'ok': true, 'replaced': false};
      case ('POST', 'recovery') when w.length == 3 && w[2] == 'trust':
        final ok = s.codePruefer?.call(s.code!, '${b['nonce']}', '${b['signature']}') ?? true;
        if (!ok) throw ApiFehler(403, 'bad signature', {'error': 'bad signature'});
        s.codeGeraet = (kannErzeugen: true, vertraut: true);
        return {'ok': true, 'trusted': true};
      case ('POST', 'link') when w[2] == 'requests' && w.length == 3:
        return s.eigeneAnfrage;
      case ('GET', 'link') when w[2] == 'requests':
        final l = List.of(s.anfragen);
        s.anfragen.clear();
        return {'requests': l, ...s.anfrageZusatz};
      case ('POST', 'link') when w.length == 5 && w[4] == 'challenge':
        if (s.entscheidFehler != null) throw s.entscheidFehler!;
        return {'requestId': w[3], 'nonce': 'nonce-${w[3]}'};
      case ('POST', 'link') when w.length == 5 && w[4] == 'decision':
        s.entscheide.add({'id': w[3], ...b.cast<String, dynamic>()});
        return {'ok': true};
    }
    return null;
  }

  @override
  Future<String> hochladen(String convId, Uint8List bytes, {required String name, required String typ, required bool verschluesselt}) async {
    final id = 'm${s.medien.length + 1}';
    s.medien[id] = (bytes: bytes, verschluesselt: verschluesselt, typ: typ);
    aufrufe.add('hochladen $convId $verschluesselt');
    return id;
  }

  @override
  Future<Uint8List> herunterladen(String mediaId) async {
    final m = s.medien[mediaId] ?? s.beispielMedien[mediaId];
    if (m == null) throw ApiFehler(404, 'not found');
    return m.bytes;
  }
}

/// Broker der Attrappe: verteilt an passende Abos, speichert Nachrichten
/// beim "Server" und laesst die anderen nach [AttrappeServer.antwortVerzoegerung]
/// bestaetigen.
class AttrappeBroker implements MessengerTransport {
  AttrappeBroker(this.s) {
    s.anBroker = (t, x) => vonAussen(t, x);
  }
  final AttrappeServer s;
  final _eingang = StreamController<MqttEingang>.broadcast();
  final _verloren = StreamController<void>.broadcast();
  final abos = <String>{};
  final gesendet = <({String topic, String text, bool behalten})>[];
  final behalten = <String, String>{'sys/crisis': '{"active":false}'};
  var _verbunden = false;

  /// Naechstes [verbinden] wirft das (Tests).
  Object? fehler;
  MqttVerbindungsDaten? zuletzt;

  @override
  Stream<MqttEingang> get eingang => _eingang.stream;
  @override
  Stream<void> get verloren => _verloren.stream;
  @override
  bool get verbunden => _verbunden;

  @override
  Future<void> verbinden(MqttVerbindungsDaten d) async {
    final f = fehler;
    if (f != null) {
      fehler = null;
      throw f;
    }
    zuletzt = d;
    _verbunden = true;
  }

  @override
  void abonnieren(Map<String, int> topics) {
    abos.addAll(topics.keys);
    for (final e in behalten.entries) {
      if (topics.keys.any((f) => mqttThemaPasst(f, e.key))) {
        scheduleMicrotask(() => _eingang.add(MqttEingang(e.key, e.value, behalten: true)));
      }
    }
  }

  @override
  void abbestellen(Iterable<String> topics) => abos.removeAll(topics);

  /// Wie vom Broker (eine andere Person, der Server).
  void vonAussen(String topic, String text, {bool retain = false}) {
    if (retain) behalten[topic] = text;
    final t = nachrichtenTopic(topic);
    if (t != null) {
      try {
        s._ablegen(t.convId, jsonDecode(text) as Map<String, dynamic>);
      } catch (_) {}
    }
    if (_verbunden && abos.any((f) => mqttThemaPasst(f, topic))) _eingang.add(MqttEingang(topic, text, behalten: false));
  }

  /// Verbindung reisst ab (Tests).
  void abreissen() {
    _verbunden = false;
    _verloren.add(null);
  }

  @override
  bool senden(String topic, String text, {int qos = 1, bool behalten = false}) {
    if (!_verbunden) return false;
    gesendet.add((topic: topic, text: text, behalten: behalten));
    if (behalten) this.behalten[topic] = text;
    final t = nachrichtenTopic(topic);
    if (t != null) {
      final p = jsonDecode(text) as Map<String, dynamic>;
      s._ablegen(t.convId, p);
      _bestaetigen(t.convId, '${p['clientMsgId']}');
    }
    final q = quittungLive(topic, (jsonDecode(text) as Map).cast<String, dynamic>());
    if (q != null) (s.quittungen['${q.convId}|${q.clientMsgId}'] ??= {})[q.userId] = q.gelesen;
    if (abos.any((f) => mqttThemaPasst(f, topic))) {
      scheduleMicrotask(() => _eingang.add(MqttEingang(topic, text)));
    }
    return true;
  }

  void _bestaetigen(String conv, String cmid) {
    final v = s.antwortVerzoegerung;
    if (v == null) return;
    final andere = s.personen.map((p) => p['id']!).where((id) => id != s.ich).take(conv.startsWith('dm-') ? 1 : 3).toList();
    void alle(bool gelesen) {
      for (final u in andere) {
        (s.quittungen['$conv|$cmid'] ??= {})[u] = gelesen;
        vonAussen('receipt/$conv/$u', quittungsNutzlast(cmid, gelesen: gelesen));
      }
    }

    Timer(v, () => alle(false));
    Timer(v * 3, () => alle(true));
    if (conv.startsWith('dm-')) Timer(v * 4, () => antworten(conv, 'Gern geschehen! 🌹'));
  }

  /// Lena (12) schreibt in [conv], verschluesselt fuer alle Geraete beider Seiten.
  void antworten(String conv, String text) {
    final ziele = [
      for (final d in [...?s.geraete[s.ich], ...?s.geraete['12']]) (deviceId: '${d['device_id']}', pubkey: '${d['pubkey']}'),
    ];
    final p = {
      'senderId': '12',
      'clientMsgId': neueClientMsgId(),
      'ts': DateTime.now().millisecondsSinceEpoch,
      'ciphertext': dmVerschluesseln(text, ziele),
    };
    s._ablegen(conv, p);
    vonAussen('dm/$conv/msg/12', jsonEncode(p));
  }

  @override
  Future<void> trennen() async => _verbunden = false;
}
