// SPDX-License-Identifier: GPL-3.0-or-later
/// Protokoll des Rosenweg Messengers, 1:1 wie die PWA (rosenweg-messenger
/// pwa/app.js) und die Kotlin-App (messages-rosenweg RosenwegProtokoll.kt).
/// Rein Dart, ohne Netz und Oberflaeche – darum gut testbar.
///
/// Mehr: docs/aufbau.md (Abschnitt Protokollabbildung) und im Messenger-Repo
/// docs/protokoll.md.
library;

import 'dart:convert';
import 'dart:math';

/// Kanal-ID des Notfall-Kanals (catalog.js).
const notfallKanal = 'notfall';

/// Topic des Krisenmodus (retained, nur Admins schreiben).
const krisenTopic = 'sys/crisis';

/// Algorithmus der Ende-zu-Ende-Verschluesselung der PWA (Stufe 1b).
const dmAlgorithmus = 'ecdh-p256-aesgcm-v1';

/// Topics. Clients senden immer ins EIGENE Unter-Topic (`<prefix>/msg/<uid>`),
/// der Absender gilt nur aus dem Topic.
abstract final class Topics {
  static String senden(String topicPrefix, String eigeneId) => '$topicPrefix/msg/$eigeneId';
  static String empfang(String topicPrefix) => '$topicPrefix/msg/#';
  static String quittung(String convId, String eigeneId) => 'receipt/$convId/$eigeneId';
  static String quittungen(String convId) => 'receipt/$convId/#';
  static String control(String convId) => 'control/$convId';
  static String tippen(String convId) => 'typing/$convId';
  static String presence(String userId) => 'presence/$userId';
  static const presenceAlle = 'presence/#';
  static String inbox(String userId) => 'inbox/$userId';
  static String schluessel(String userId) => 'keys/$userId';

  /// Alle Abos fuer eine Person und ihre Gespraeche (wie PWA connectMqtt und
  /// Kotlin nachVerbindung), mit QoS.
  static Map<String, int> abos(String eigeneId, Iterable<Gespraech> gespraeche) => {
        krisenTopic: 1,
        presenceAlle: 1,
        inbox(eigeneId): 1,
        schluessel(eigeneId): 1,
        for (final g in gespraeche) ...{
          empfang(g.topicPrefix): 1,
          quittungen(g.id): 1,
          tippen(g.id): 0,
          control(g.id): 1,
        },
      };
}

/// `c_<ms>_<6 base36>` wie PWA und Kotlin.
String neueClientMsgId({DateTime? jetzt, Random? zufall}) {
  const zeichen = '0123456789abcdefghijklmnopqrstuvwxyz';
  final r = zufall ?? Random.secure();
  final suffix = List.generate(6, (_) => zeichen[r.nextInt(zeichen.length)]).join();
  return 'c_${(jetzt ?? DateTime.now()).millisecondsSinceEpoch}_$suffix';
}

const _entwarnWoerter = {'stop', 'stopp', 'entwarnung', 'entwarnt', 'ende', 'vorbei', 'aufgehoben', 'alles ok', 'alles gut'};

/// Entwarnung im Notfall-Kanal (Text, ohne Satzzeichen am Ende).
bool istEntwarnung(String? text) {
  final n = (text ?? '').trim().toLowerCase().replaceAll(RegExp(r'[.!?\s]+$'), '');
  return _entwarnWoerter.contains(n);
}

/// Notfall: Kanal `notfall` oder Prioritaet `emergency`.
bool istNotfall(String convId, String? priority) => convId == notfallKanal || priority == 'emergency';

/// Zeit aus Millisekunden, ISO-Text oder null.
DateTime zeitAus(Object? v, {DateTime? sonst}) {
  if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
  if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.round());
  if (v is String) {
    final n = int.tryParse(v);
    if (n != null) return DateTime.fromMillisecondsSinceEpoch(n);
    final d = DateTime.tryParse(v);
    if (d != null) return d.toLocal();
  }
  return sonst ?? DateTime.now();
}

String? _text(Object? v) => v == null ? null : '$v';

/// Ein Gespraech aus `GET /api/conversations`.
class Gespraech {
  Gespraech({
    required this.id,
    required this.art,
    required this.topicPrefix,
    this.titel,
    this.rolle,
    this.metadata = const {},
    this.mitglieder,
    this.ungelesen = 0,
    this.lastReadMsgId,
    DateTime? aktualisiert,
  }) : aktualisiert = aktualisiert ?? DateTime.fromMillisecondsSinceEpoch(0);

  final String id;

  /// `group`, `bcast` oder `dm` (Stufe 2: `sms`).
  final String art;
  final String topicPrefix;
  final String? titel;

  /// `admin`, `member`, `readonly`, `publisher`.
  final String? rolle;
  final Map<String, dynamic> metadata;

  /// `member_count` (alle Mitglieder inkl. sich selbst).
  final int? mitglieder;
  int ungelesen;
  final int? lastReadMsgId;
  DateTime aktualisiert;

  bool get istDm => art == 'dm';
  bool get istKanal => art == 'bcast';
  bool get istGruppe => art == 'group';
  bool get istNotfallKanal => id == notfallKanal;

  /// Partner einer DM (`metadata.participants`).
  String? partner(String eigeneId) {
    final p = metadata['participants'];
    if (p is! List) return null;
    for (final x in p) {
      if ('$x' != eigeneId) return '$x';
    }
    return null;
  }

  /// Darf die Person hier schreiben? Wie PWA openConversation.
  bool kannSchreiben({required bool istAdmin}) =>
      istKanal ? (rolle == 'publisher' || rolle == 'admin' || istAdmin) : rolle != 'readonly';

  /// Zahl der anderen Mitglieder fuer Haekchen neuer eigener Nachrichten
  /// (`member_count − 1`, DM 1). null = unbekannt.
  int? get andere => istDm ? 1 : (mitglieder == null ? null : max(0, mitglieder! - 1));

  factory Gespraech.ausJson(Map<String, dynamic> j) {
    final md = j['metadata'];
    return Gespraech(
      id: '${j['id']}',
      art: '${j['kind'] ?? 'group'}',
      topicPrefix: '${j['topic_prefix'] ?? '${j['kind']}/${j['id']}'}',
      titel: _text(j['title']),
      rolle: _text(j['role']),
      metadata: md is Map ? md.cast<String, dynamic>() : const {},
      mitglieder: (j['member_count'] as num?)?.toInt(),
      ungelesen: (j['unread'] as num?)?.toInt() ?? 0,
      lastReadMsgId: int.tryParse('${j['last_read_msg_id'] ?? ''}'),
      aktualisiert: zeitAus(j['updated_at'], sonst: DateTime.fromMillisecondsSinceEpoch(0)),
    );
  }

  Map<String, dynamic> zuJson() => {
        'id': id,
        'kind': art,
        'topic_prefix': topicPrefix,
        'title': titel,
        'role': rolle,
        'metadata': metadata,
        'member_count': mitglieder,
        'unread': ungelesen,
        'last_read_msg_id': lastReadMsgId,
        'updated_at': aktualisiert.millisecondsSinceEpoch,
      };
}

/// Zitat einer Antwort (`replyTo`).
class Antwort {
  const Antwort({required this.clientMsgId, required this.senderId, required this.vorschau});
  final String clientMsgId;
  final String senderId;
  final String vorschau;

  static Antwort? aus(Object? j) {
    if (j is! Map) return null;
    final c = j['clientMsgId'];
    if (c == null) return null;
    return Antwort(clientMsgId: '$c', senderId: '${j['senderId'] ?? ''}', vorschau: '${j['preview'] ?? ''}');
  }

  Map<String, dynamic> zuJson() => {'clientMsgId': clientMsgId, 'senderId': senderId, 'preview': vorschau};
}

/// Haekchen einer eigenen Nachricht.
enum Haekchen {
  /// 🕓 noch nicht beim Server
  unterwegs,

  /// ✓ beim Server (eigenes Echo oder im Verlauf)
  gesendet,

  /// ✓✓ grau: allen anderen zugestellt
  zugestellt,

  /// ✓✓ blau: von allen gelesen
  gelesen,
}

/// Stand der Bestaetigungen einer eigenen Nachricht (PWA state.rcpt):
/// Zahlen aus dem Verlauf plus live eingetroffene Empfaenger.
class Quittung {
  Quittung({this.von, this.zugestelltBasis = 0, this.gelesenBasis = 0, this.gespeichert = false, Set<String>? zugestelltVon, Set<String>? gelesenVon})
      : zugestelltVon = zugestelltVon ?? {},
        gelesenVon = gelesenVon ?? {};

  /// Zahl der anderen Mitglieder (`of`). null = unbekannt.
  int? von;
  int zugestelltBasis;
  int gelesenBasis;
  bool gespeichert;
  final Set<String> zugestelltVon;
  final Set<String> gelesenVon;

  int get gelesen => max(gelesenBasis, gelesenVon.length);
  int get zugestellt => max(max(zugestelltBasis, zugestelltVon.length), gelesen);

  Haekchen get stufe {
    if (!gespeichert && zugestellt == 0) return Haekchen.unterwegs;
    if (von == 0) return Haekchen.gesendet;
    final n = von ?? 1; // unbekannt: "mindestens einer"
    if (gelesen >= n) return Haekchen.gelesen;
    if (zugestellt >= n) return Haekchen.zugestellt;
    return Haekchen.gesendet;
  }

  /// Live-Bestaetigung von [userId]. true = neu (Anzeige auffrischen).
  bool live(String userId, {required bool gelesen}) {
    gespeichert = true;
    final menge = gelesen ? gelesenVon : zugestelltVon;
    if (menge.contains(userId)) return false;
    menge.add(userId);
    zugestelltVon.add(userId);
    return true;
  }

  /// Mehrdeutig (Verlauf hatte Zahlen, Live-Menge nicht groesser): beim
  /// Server nachladen statt raten (PWA onReceipt).
  bool get unsicher =>
      (zugestelltBasis > 0 && zugestelltVon.length <= zugestelltBasis) || (gelesenBasis > 0 && gelesenVon.length <= gelesenBasis);

  void ausVerlauf(Map j) {
    gespeichert = true;
    von = (j['of'] as num?)?.toInt();
    zugestelltBasis = (j['delivered'] as num?)?.toInt() ?? 0;
    gelesenBasis = (j['read'] as num?)?.toInt() ?? 0;
  }

  Map<String, dynamic> zuJson() => {
        'of': von,
        'd': zugestelltBasis,
        'r': gelesenBasis,
        's': gespeichert,
        'dv': zugestelltVon.toList(),
        'rv': gelesenVon.toList(),
      };

  factory Quittung.ausJson(Map j) => Quittung(
        von: (j['of'] as num?)?.toInt(),
        zugestelltBasis: (j['d'] as num?)?.toInt() ?? 0,
        gelesenBasis: (j['r'] as num?)?.toInt() ?? 0,
        gespeichert: j['s'] == true,
        zugestelltVon: {for (final x in (j['dv'] as List? ?? const [])) '$x'},
        gelesenVon: {for (final x in (j['rv'] as List? ?? const [])) '$x'},
      );
}

/// Eine Nachricht (aus dem Verlauf, live oder lokal geschrieben).
class Nachricht {
  Nachricht({
    required this.convId,
    required this.art,
    required this.senderId,
    required this.clientMsgId,
    required this.zeit,
    this.serverId,
    this.text,
    this.chiffrat,
    this.antwort,
    this.bearbeitet,
    this.geloescht = false,
    this.medien,
    this.prioritaet,
    this.entwarnung = false,
    Map<String, Set<String>>? reaktionen,
    this.quittung,
    this.ausstehend = false,
    this.gemeldet = 0,
    this.empfangen,
  }) : reaktionen = reaktionen ?? {};

  /// `messages.id` beim Server (fuer `since`/`before`); null = live/lokal.
  int? serverId;
  final String convId;
  final String art;
  final String senderId;
  final String clientMsgId;
  final DateTime zeit;

  /// Klartext (Gruppen/Kanaele; DMs nach dem Entschluesseln, Stufe 1b).
  String? text;

  /// DM-Buendel `{v, alg, epk, perDevice}` (Stufe 1b).
  Map<String, dynamic>? chiffrat;
  final Antwort? antwort;
  DateTime? bearbeitet;
  bool geloescht;

  /// Medien-Verweis der Gruppen (`{mediaId,mime,filename,size,mtype}`, Stufe 1b).
  Map<String, dynamic>? medien;
  final String? prioritaet;

  /// `clear: true` (Entwarnung im Notfall-Kanal).
  final bool entwarnung;

  /// Emoji → Personen.
  final Map<String, Set<String>> reaktionen;

  /// Nur eigene Nachrichten.
  Quittung? quittung;

  /// Noch nicht gesendet (ohne Verbindung geschrieben, Ausgang).
  bool ausstehend;

  /// Fremde Nachricht: schon gemeldet – 0 nichts, 1 zugestellt, 2 gelesen
  /// (je Nachricht und Stufe nur einmal, wie die PWA in localStorage).
  int gemeldet;

  /// Auf diesem Geraet angekommen (Details der Nachricht); null = unbekannt
  /// (aeltere Ablage).
  DateTime? empfangen;

  /// Loest den Notfall-Alarm aus (nicht bei einer Entwarnung).
  bool get alarmiert => !istEntwarnungImNotfall && istNotfall(convId, prioritaet);

  /// Entwarnung im Notfall-Kanal (`clear` oder Stopp-Wort).
  bool get istEntwarnungImNotfall => convId == notfallKanal && (entwarnung || istEntwarnung(text));

  /// Zeile aus `GET /api/history/:conv`.
  factory Nachricht.ausVerlauf(Map<String, dynamic> j) {
    final geloescht = j['deleted'] == true || j['deleted_at'] != null;
    final r = <String, Set<String>>{};
    for (final x in (j['reactions'] as List? ?? const [])) {
      if (x is Map && x['emoji'] != null) r['${x['emoji']}'] = {for (final u in (x['users'] as List? ?? const [])) '$u'};
    }
    final rc = j['receipt'];
    final ct = j['ciphertext'];
    final md = j['media'];
    return Nachricht(
      serverId: int.tryParse('${j['id'] ?? ''}'),
      convId: '${j['conv_id']}',
      art: '${j['kind'] ?? 'group'}',
      senderId: '${j['sender_id'] ?? 'system'}',
      clientMsgId: '${j['client_msg_id'] ?? 's_${j['id']}'}',
      zeit: zeitAus(j['created_at']),
      text: geloescht ? null : _text(j['body']),
      chiffrat: geloescht || ct is! Map ? null : ct.cast<String, dynamic>(),
      antwort: geloescht ? null : Antwort.aus(j['reply_to']),
      bearbeitet: j['edited_at'] == null ? null : zeitAus(j['edited_at']),
      geloescht: geloescht,
      medien: geloescht || md is! Map ? null : md.cast<String, dynamic>(),
      prioritaet: _text(j['priority']),
      reaktionen: r,
      quittung: rc is Map ? (Quittung()..ausVerlauf(rc)) : null,
    );
  }

  Map<String, dynamic> zuJson() => {
        'id': serverId,
        'conv': convId,
        'kind': art,
        'from': senderId,
        'cmid': clientMsgId,
        'ts': zeit.millisecondsSinceEpoch,
        'body': text,
        'ct': chiffrat,
        'reply': antwort?.zuJson(),
        'edited': bearbeitet?.millisecondsSinceEpoch,
        'del': geloescht,
        'media': medien,
        'prio': prioritaet,
        'clear': entwarnung,
        'react': {for (final e in reaktionen.entries) e.key: e.value.toList()},
        'rcpt': quittung?.zuJson(),
        'pend': ausstehend,
        'mq': gemeldet,
        'rx': empfangen?.millisecondsSinceEpoch,
      };

  factory Nachricht.ausJson(Map<String, dynamic> j) => Nachricht(
        serverId: (j['id'] as num?)?.toInt(),
        convId: '${j['conv']}',
        art: '${j['kind']}',
        senderId: '${j['from']}',
        clientMsgId: '${j['cmid']}',
        zeit: zeitAus(j['ts']),
        text: _text(j['body']),
        chiffrat: (j['ct'] as Map?)?.cast<String, dynamic>(),
        antwort: Antwort.aus(j['reply']),
        bearbeitet: j['edited'] == null ? null : zeitAus(j['edited']),
        geloescht: j['del'] == true,
        medien: (j['media'] as Map?)?.cast<String, dynamic>(),
        prioritaet: _text(j['prio']),
        entwarnung: j['clear'] == true,
        reaktionen: {
          for (final e in ((j['react'] as Map?) ?? const {}).entries) '${e.key}': {for (final u in e.value as List) '$u'}
        },
        quittung: j['rcpt'] is Map ? Quittung.ausJson(j['rcpt'] as Map) : null,
        ausstehend: j['pend'] == true,
        gemeldet: (j['mq'] as num?)?.toInt() ?? 0,
        empfangen: j['rx'] == null ? null : zeitAus(j['rx']),
      );

  /// Reaktion setzen/entfernen.
  void reaktion(String userId, String emoji, {required bool hinzu}) {
    if (hinzu) {
      (reaktionen[emoji] ??= {}).add(userId);
    } else {
      reaktionen[emoji]?.remove(userId);
      if (reaktionen[emoji]?.isEmpty ?? false) reaktionen.remove(emoji);
    }
  }

  /// Kurzer Text fuer Liste, Zitat und Benachrichtigung.
  String get vorschau {
    if (geloescht) return 'Nachricht gelöscht';
    final t = text;
    if (t != null && t.isNotEmpty) return t;
    final m = medien;
    if (m != null) return m['mtype'] == 'image' ? '📷 Bild' : '📄 ${m['filename'] ?? 'Datei'}';
    if (chiffrat != null) return '🔒 Verschlüsselte Nachricht';
    return '';
  }
}

/// Zerlegtes Nachrichten-Topic `<kind>/<conv>/msg/<sender>`.
typedef NachrichtenTopic = ({String art, String convId, String? absender});

/// null = kein Nachrichten-Topic.
NachrichtenTopic? nachrichtenTopic(String topic) {
  final t = topic.split('/');
  if (t.length < 3 || t[2] != 'msg') return null;
  if (t[0] != 'group' && t[0] != 'bcast' && t[0] != 'dm') return null;
  return (art: t[0], convId: t[1], absender: t.length > 3 && t[3].isNotEmpty ? t[3] : null);
}

/// Live-Nachricht vom Broker. Absender aus dem Topic (nicht faelschbar);
/// altes Topic ohne Absender = Dienst/Sensor.
Nachricht? nachrichtLive(String topic, Map<String, dynamic> p) {
  final t = nachrichtenTopic(topic);
  if (t == null) return null;
  final cmid = p['clientMsgId'];
  final ct = p['ciphertext'] ?? p['bundle'];
  final md = p['media'];
  return Nachricht(
    convId: t.convId,
    art: t.art,
    senderId: t.absender ?? '${p['senderId'] ?? p['sender'] ?? 'system'}',
    clientMsgId: cmid == null ? 'l_${DateTime.now().microsecondsSinceEpoch}' : '$cmid',
    zeit: zeitAus(p['ts']),
    text: _text(p['body']),
    chiffrat: ct is Map ? ct.cast<String, dynamic>() : null,
    antwort: Antwort.aus(p['replyTo']),
    medien: md is Map ? md.cast<String, dynamic>() : null,
    prioritaet: _text(p['priority']),
    entwarnung: p['clear'] == true,
  );
}

/// Nutzlast zum Senden in Gruppe/Kanal (DM: [chiffrat] statt [text], Stufe 1b).
Map<String, dynamic> sendeNutzlast({
  required String senderId,
  required String clientMsgId,
  required DateTime zeit,
  String? text,
  Map<String, dynamic>? chiffrat,
  Antwort? antwort,
  Map<String, dynamic>? medien,
  String? prioritaet,
  bool entwarnung = false,
}) =>
    {
      'senderId': senderId,
      'clientMsgId': clientMsgId,
      'ts': zeit.millisecondsSinceEpoch,
      'body': ?text,
      'ciphertext': ?chiffrat,
      if (antwort != null) 'replyTo': antwort.zuJson(),
      'media': ?medien,
      'priority': ?prioritaet,
      if (entwarnung) 'clear': true,
    };

/// `receipt/<conv>/<uid>` `{msgId, state, ts}`.
String quittungsNutzlast(String clientMsgId, {required bool gelesen, DateTime? zeit}) =>
    jsonEncode({'msgId': clientMsgId, 'state': gelesen ? 'read' : 'delivered', 'ts': (zeit ?? DateTime.now()).millisecondsSinceEpoch});

/// Eingehende Bestaetigung; null = ungueltig.
({String convId, String userId, String clientMsgId, bool gelesen})? quittungLive(String topic, Map<String, dynamic> p) {
  final t = topic.split('/');
  if (t.length != 3 || t[0] != 'receipt') return null;
  final cmid = p['msgId'];
  final st = p['state'];
  if (cmid == null || (st != 'read' && st != 'delivered') || t[2].isEmpty) return null;
  return (convId: t[1], userId: t[2], clientMsgId: '$cmid', gelesen: st == 'read');
}

/// `presence/<uid>` `{online, ts}`.
String presenceNutzlast(bool online, {DateTime? zeit}) =>
    jsonEncode({'online': online, 'ts': (zeit ?? DateTime.now()).millisecondsSinceEpoch});

/// Ereignis aus `control/<conv>` (nur der Server schreibt).
sealed class ControlEreignis {
  const ControlEreignis();

  static ControlEreignis? aus(Map<String, dynamic> j) {
    final cmid = '${j['clientMsgId'] ?? ''}';
    switch (j['type']) {
      case 'reaction':
        if (cmid.isEmpty || j['userId'] == null || j['emoji'] == null) return null;
        return ReaktionEreignis(cmid, '${j['userId']}', '${j['emoji']}', hinzu: j['op'] != 'remove');
      case 'delete':
        return cmid.isEmpty ? null : LoeschEreignis(cmid);
      case 'edit':
        return cmid.isEmpty ? null : BearbeitEreignis(cmid, '${j['body'] ?? ''}', zeitAus(j['editedAt']));
      case 'group':
        return const GruppenEreignis();
    }
    return null;
  }
}

class ReaktionEreignis extends ControlEreignis {
  const ReaktionEreignis(this.clientMsgId, this.userId, this.emoji, {required this.hinzu});
  final String clientMsgId, userId, emoji;
  final bool hinzu;
}

class LoeschEreignis extends ControlEreignis {
  const LoeschEreignis(this.clientMsgId);
  final String clientMsgId;
}

class BearbeitEreignis extends ControlEreignis {
  const BearbeitEreignis(this.clientMsgId, this.text, this.zeit);
  final String clientMsgId, text;
  final DateTime zeit;
}

/// Titel/Mitglieder/Rolle geaendert: Liste neu laden.
class GruppenEreignis extends ControlEreignis {
  const GruppenEreignis();
}

/// Ereignis aus `inbox/<uid>`.
enum InboxArt {
  /// Chat-Liste geaendert: neues Token, Liste laden, neu verbinden.
  gespraeche,

  /// Auf einem anderen eigenen Geraet gelesen: nur Zaehler loeschen.
  gelesen,

  /// Verlaufsanfrage eines neuen Geraets (Stufe 1b).
  verlaufsAnfrage,

  /// Entscheid ueber eine Verlaufsanfrage (Stufe 1b).
  verlaufsEntscheid,

  /// Wiederherstellungscode: neu erzeugt, benutzt, falsch eingegeben, geloescht (`recovery-…`).
  code,
}

({InboxArt art, String? convId})? inboxEreignis(Map<String, dynamic> j) {
  final c = j['convId'] == null ? null : '${j['convId']}';
  return switch (j['type']) {
    'read' => (art: InboxArt.gelesen, convId: c),
    'history-request' => (art: InboxArt.verlaufsAnfrage, convId: c),
    'history-decided' => (art: InboxArt.verlaufsEntscheid, convId: c),
    'recovery-set' || 'recovery-trusted' || 'recovery-failed' || 'recovery-removed' || 'recovery-kept' => (art: InboxArt.code, convId: c),
    _ => (art: InboxArt.gespraeche, convId: c),
  };
}

/// Inhalt eines JWT (ohne Pruefung der Signatur; die prueft der Server).
class JwtInhalt {
  const JwtInhalt({this.sub, this.name, this.groups = const [], this.exp});
  final String? sub;
  final String? name;
  final List<String> groups;

  /// Ablauf (Sekunden seit 1970).
  final int? exp;

  bool get istAdmin => groups.any((g) => const {'technik', 'präsident', 'praesident'}.contains(g.toLowerCase()));

  static JwtInhalt? lesen(String token) {
    final t = token.split('.');
    if (t.length != 3) return null;
    try {
      final j = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(t[1]))));
      if (j is! Map) return null;
      return JwtInhalt(
        sub: j['sub'] == null ? null : '${j['sub']}',
        name: j['name'] == null ? null : '${j['name']}',
        groups: [for (final g in (j['groups'] as List? ?? const [])) '$g'],
        exp: (j['exp'] as num?)?.toInt(),
      );
    } catch (_) {
      return null;
    }
  }
}
