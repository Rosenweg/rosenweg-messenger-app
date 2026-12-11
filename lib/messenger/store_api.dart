// SPDX-License-Identifier: GPL-3.0-or-later
/// REST am message-store (`https://chat.rosenweg4303.ch/api/…`, Bearer =
/// Messenger-Token). Pfade und Felder wie message-store/server.js.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:rosenweg_basis/rosenweg_basis.dart';

import 'protokoll.dart';
import 'zugang.dart';

/// Broker-Zugang aus `POST /api/token`.
class MqttDaten {
  const MqttDaten({required this.benutzer, required this.passwort, required this.gilt});

  /// `msg-<uid>` bzw. eigenes Handy `msg-<uid>-z<mz>` (mqttUsername).
  final String benutzer;

  /// Das MQTT-JWT (nur als Passwort, Mosquitto loggt Passwoerter nie).
  final String passwort;
  final Duration gilt;
}

/// Eine Person aus `GET /api/directory`.
class Person {
  const Person({required this.id, this.name, this.email, this.stweg, this.avatar});
  final String id;
  final String? name;
  final String? email;
  final String? stweg;

  /// data:-URL oder null.
  final String? avatar;

  String get anzeige => (name?.isNotEmpty ?? false) ? name! : ((email?.isNotEmpty ?? false) ? email! : 'Unbekannt');

  factory Person.ausJson(Map j) => Person(
        id: '${j['id']}',
        name: j['name'] as String?,
        email: j['email'] as String?,
        stweg: j['stweg']?.toString(),
        avatar: j['avatar'] as String?,
      );

  Map<String, dynamic> zuJson() => {'id': id, 'name': name, 'email': email, 'stweg': stweg, 'avatar': avatar};
}

/// Ein Mitglied aus `GET /api/conversations/:id/members`.
class Mitglied {
  const Mitglied({required this.userId, required this.rolle});
  final String userId;

  /// `admin`, `member`, `readonly` (Kanaele auch `publisher`).
  final String rolle;

  factory Mitglied.ausJson(Map j) => Mitglied(userId: '${j['userId']}', rolle: '${j['role'] ?? 'member'}');
}

/// Rollen, die Admins in Gruppen vergeben (wie CONV_ROLES im message-store).
const gruppenRollen = ['admin', 'member', 'readonly'];

/// Eine Seite Verlauf.
typedef VerlaufSeite = ({List<Nachricht> nachrichten, bool mehr});

/// Der message-store hat das (frische) Token abgelehnt.
class StoreAbgelehnt implements Exception {
  StoreAbgelehnt(this.status);
  final int status;
  @override
  String toString() => 'Der Messenger-Server lehnt den Zugang ab ($status).';
}

abstract class StoreApi {
  /// `POST /api/token {deviceId}`.
  Future<MqttDaten> mqttToken(String geraetId);

  /// `GET /api/conversations`.
  Future<List<Gespraech>> gespraeche();

  /// `GET /api/history/:conv`: vorwaerts ab [seit] (aelteste zuerst), sonst die
  /// neueste Seite (`order=desc`) bzw. vor [vor].
  Future<VerlaufSeite> verlauf(String convId, {int? seit, int? vor, int limit = 100});

  /// `POST /api/conversations/:id/read`.
  Future<void> gelesen(String convId);

  /// `POST /api/messages/:conv/react {clientMsgId, emoji, op}`.
  Future<void> reagieren(String convId, String clientMsgId, String emoji, {required bool hinzu});

  /// `POST /api/messages/:conv/delete {clientMsgId}`.
  Future<void> loeschen(String convId, String clientMsgId);

  /// `POST /api/messages/:conv/edit {clientMsgId, body}` (nicht in DMs).
  Future<void> bearbeiten(String convId, String clientMsgId, String text);

  /// `GET /api/directory` (ohne sich selbst).
  Future<List<Person>> verzeichnis();

  /// `POST /api/conversations {kind, title?, memberIds}` → neues Gespraech.
  Future<Gespraech?> anlegen({required String art, required List<String> mitglieder, String? titel});

  /// `GET /api/conversations/:id/members` (jedes Mitglied darf lesen).
  Future<List<Mitglied>> mitglieder(String convId);

  /// `PATCH /api/conversations/:id {title}` (nur Admins).
  Future<void> umbenennen(String convId, String titel);

  /// `PATCH /api/conversations/:id {avatar}`: kleine data:-URL, null = entfernen
  /// (nur Admins, hoechstens 400 000 Zeichen).
  Future<void> gruppenBildSetzen(String convId, String? dataUrl);

  /// `POST /api/conversations/:id/members {userIds}` (nur Admins, Rolle member).
  Future<void> mitgliederHinzufuegen(String convId, List<String> userIds);

  /// `DELETE /api/conversations/:id/members/:userId` (nur Admins).
  Future<void> mitgliedEntfernen(String convId, String userId);

  /// `POST /api/conversations/:id/members/:userId/role {role}` (nur Admins).
  Future<void> rolleSetzen(String convId, String userId, String rolle);

  /// Beliebiger JSON-Aufruf (Geraete, Schluessel, Verlaufsabgleich).
  Future<Object?> json(String methode, String pfad, [Object? koerper]);

  /// `POST /api/media/:conv` (roh) → `mediaId`. [verschluesselt] = DM-Chiffrat.
  Future<String> hochladen(String convId, Uint8List bytes, {required String name, required String typ, required bool verschluesselt});

  /// `GET /api/media/:id` → Bytes (in DMs Chiffrat).
  Future<Uint8List> herunterladen(String mediaId);
}

/// Antwort des message-store „am Server nicht eingerichtet“ (503 mit
/// `code` fcm_not_configured / webpush_not_configured; aeltere Server nur mit
/// dem Text in `error`). Ein 503 des Webservers (message-store weg) hat beides
/// nicht und bleibt „Server nicht erreichbar“.
bool nichtEingerichtet(Object? j) {
  if (j is! Map) return false;
  const codes = {'fcm_not_configured', 'webpush_not_configured'};
  const texte = {'fcm not configured', 'web-push not configured'};
  return codes.contains(j['code']) || texte.contains(j['error']);
}

class HttpStoreApi implements StoreApi {
  HttpStoreApi(this.zugang, {http.Client? client}) : _http = client ?? http.Client();
  final MessengerZugang zugang;
  final http.Client _http;

  Future<Object?> _anfrage(String methode, String pfad, [Object? koerper]) async {
    var k = await zugang.holen();
    var r = await _einmal(k, methode, pfad, koerper);
    if (r.statusCode == 401) {
      // einmal mit frischem Token, dann ehrlich melden
      k = await zugang.holen(erzwingen: true);
      r = await _einmal(k, methode, pfad, koerper);
      if (r.statusCode == 401) throw StoreAbgelehnt(401);
    }
    Object? j;
    try {
      j = r.body.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      if (r.statusCode >= 500 || r.statusCode < 200) throw ServerNichtErreichbar();
      j = null;
    }
    if (r.statusCode >= 200 && r.statusCode < 300) return j;
    final text = j is Map && j['error'] is String ? j['error'] as String : 'Messenger-Server: Fehler ${r.statusCode}';
    if (r.statusCode == 403) throw KeineBerechtigung(text, j);
    // 503 des message-store selbst („kein Schluessel am Server“) ist eine Antwort,
    // kein Ausfall: FCM schaltet dann auf die eigene Verbindung um.
    if (r.statusCode == 503 && nichtEingerichtet(j)) throw ApiFehler(503, text, j);
    if (r.statusCode >= 502 && r.statusCode <= 504) throw ServerNichtErreichbar();
    throw ApiFehler(r.statusCode, text, j);
  }

  Future<http.Response> _einmal(MessengerKonto k, String methode, String pfad, Object? koerper,
      {Map<String, String> kopf = const {}, Duration zeit = const Duration(seconds: 20)}) {
    final rq = http.Request(methode, Uri.parse('${k.server}$pfad'))
      ..headers['Authorization'] = 'Bearer ${k.token}'
      ..headers['Accept'] = 'application/json'
      ..headers.addAll(kopf);
    if (koerper is Uint8List) {
      rq.headers['Content-Type'] = 'application/octet-stream';
      rq.bodyBytes = koerper;
    } else if (koerper != null) {
      rq.headers['Content-Type'] = 'application/json; charset=utf-8';
      rq.body = jsonEncode(koerper);
    }
    return _http.send(rq).then(http.Response.fromStream).timeout(zeit);
  }

  /// Roh (Medien): einmal mit frischem Token wiederholen wie [_anfrage].
  Future<http.Response> _roh(String methode, String pfad, Object? koerper, Map<String, String> kopf) async {
    const zeit = Duration(minutes: 5);
    var k = await zugang.holen();
    var r = await _einmal(k, methode, pfad, koerper, kopf: kopf, zeit: zeit);
    if (r.statusCode == 401) {
      k = await zugang.holen(erzwingen: true);
      r = await _einmal(k, methode, pfad, koerper, kopf: kopf, zeit: zeit);
      if (r.statusCode == 401) throw StoreAbgelehnt(401);
    }
    if (r.statusCode == 403) throw KeineBerechtigung('Kein Zugriff auf diese Datei.');
    if (r.statusCode >= 502 && r.statusCode <= 504) throw ServerNichtErreichbar();
    if (r.statusCode < 200 || r.statusCode >= 300) throw ApiFehler(r.statusCode, 'Datei: Fehler ${r.statusCode}');
    return r;
  }

  @override
  Future<Object?> json(String methode, String pfad, [Object? koerper]) => _anfrage(methode, pfad, koerper);

  @override
  Future<String> hochladen(String convId, Uint8List bytes, {required String name, required String typ, required bool verschluesselt}) async {
    final r = await _roh('POST', '/api/media/${_c(convId)}', bytes, {
      'X-Filename': Uri.encodeComponent(name.isEmpty ? 'datei' : name),
      'X-Mime': typ,
      'X-Encrypted': verschluesselt ? '1' : '0',
    });
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (j is! Map || j['mediaId'] == null) throw ApiFehler(r.statusCode, 'Hochladen: unerwartete Antwort');
    return '${j['mediaId']}';
  }

  @override
  Future<Uint8List> herunterladen(String mediaId) async => (await _roh('GET', '/api/media/${_c(mediaId)}', null, const {})).bodyBytes;

  @override
  Future<Gespraech?> anlegen({required String art, required List<String> mitglieder, String? titel}) async {
    final j = await _anfrage('POST', '/api/conversations', {'kind': art, 'title': ?titel, 'memberIds': mitglieder});
    final g = j is Map ? j['conversation'] : null;
    return g is Map<String, dynamic> ? Gespraech.ausJson(g) : null;
  }

  static String _c(String id) => Uri.encodeComponent(id);

  @override
  Future<List<Mitglied>> mitglieder(String convId) async {
    final j = await _anfrage('GET', '/api/conversations/${_c(convId)}/members');
    final l = j is Map ? j['members'] : null;
    return [for (final x in (l is List ? l : const [])) if (x is Map) Mitglied.ausJson(x)];
  }

  @override
  Future<void> umbenennen(String convId, String titel) => _anfrage('PATCH', '/api/conversations/${_c(convId)}', {'title': titel});

  @override
  Future<void> gruppenBildSetzen(String convId, String? dataUrl) =>
      _anfrage('PATCH', '/api/conversations/${_c(convId)}', {'avatar': dataUrl});

  @override
  Future<void> mitgliederHinzufuegen(String convId, List<String> userIds) =>
      _anfrage('POST', '/api/conversations/${_c(convId)}/members', {'userIds': userIds});

  @override
  Future<void> mitgliedEntfernen(String convId, String userId) =>
      _anfrage('DELETE', '/api/conversations/${_c(convId)}/members/${_c(userId)}');

  @override
  Future<void> rolleSetzen(String convId, String userId, String rolle) =>
      _anfrage('POST', '/api/conversations/${_c(convId)}/members/${_c(userId)}/role', {'role': rolle});

  @override
  Future<MqttDaten> mqttToken(String geraetId) async {
    final j = await _anfrage('POST', '/api/token', {'deviceId': geraetId});
    if (j is! Map || j['token'] is! String) throw ApiFehler(200, 'MQTT-Token: unerwartete Antwort');
    final token = j['token'] as String;
    final sek = (j['expiresIn'] as num?)?.toInt() ?? 3600;
    final sub = JwtInhalt.lesen(token)?.sub ?? '${j['username']}';
    return MqttDaten(
      benutzer: j['mqttUsername'] is String ? j['mqttUsername'] as String : 'msg-$sub',
      passwort: token,
      gilt: Duration(seconds: sek),
    );
  }

  @override
  Future<List<Gespraech>> gespraeche() async {
    final j = await _anfrage('GET', '/api/conversations');
    final l = j is Map ? j['conversations'] : null;
    return [for (final x in (l is List ? l : const [])) if (x is Map<String, dynamic>) Gespraech.ausJson(x)];
  }

  @override
  Future<VerlaufSeite> verlauf(String convId, {int? seit, int? vor, int limit = 100}) async {
    final q = <String, String>{'limit': '$limit'};
    if (seit != null) {
      q['since'] = '$seit';
    } else if (vor != null) {
      q['before'] = '$vor';
    } else {
      q['order'] = 'desc';
    }
    final j = await _anfrage('GET', '/api/history/${_c(convId)}?${Uri(queryParameters: q).query}');
    final l = j is Map ? j['messages'] : null;
    return (
      nachrichten: [for (final x in (l is List ? l : const [])) if (x is Map<String, dynamic>) Nachricht.ausVerlauf(x)],
      mehr: j is Map && j['hasMore'] == true,
    );
  }

  @override
  Future<void> gelesen(String convId) => _anfrage('POST', '/api/conversations/${_c(convId)}/read');

  @override
  Future<void> reagieren(String convId, String clientMsgId, String emoji, {required bool hinzu}) =>
      _anfrage('POST', '/api/messages/${_c(convId)}/react', {'clientMsgId': clientMsgId, 'emoji': emoji, 'op': hinzu ? 'add' : 'remove'});

  @override
  Future<void> loeschen(String convId, String clientMsgId) =>
      _anfrage('POST', '/api/messages/${_c(convId)}/delete', {'clientMsgId': clientMsgId});

  @override
  Future<void> bearbeiten(String convId, String clientMsgId, String text) =>
      _anfrage('POST', '/api/messages/${_c(convId)}/edit', {'clientMsgId': clientMsgId, 'body': text});

  @override
  Future<List<Person>> verzeichnis() async {
    final j = await _anfrage('GET', '/api/directory');
    final l = j is Map ? j['users'] : (j is List ? j : null);
    return [for (final x in (l is List ? l : const [])) if (x is Map) Person.ausJson(x)];
  }
}
