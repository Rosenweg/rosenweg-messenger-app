// SPDX-License-Identifier: GPL-3.0-or-later
/// Messenger-Zugang wie in der Kotlin-App (messages-rosenweg
/// RosenwegPrivatAnmeldung.kt, RosenwegKonto.kt):
///
/// - Eigenes Geraet (Handy, Computer): mit der Anmeldung der App
///   (rosenweg_basis: Rosenweg-Konto, Karte, QR) EINMAL bei der Website einen
///   festen Zugang holen (`POST /api/messenger/zugang` → `{zugang, geheimnis}`)
///   und damit laufend ein Messenger-Token (`POST /api/messenger/zugang/token`,
///   1 h). 401 = Zugang widerrufen (App, Portal /smartphones, Technik) → die
///   App loescht ihre Messenger-Daten und meldet sich ab.
/// - Geteiltes Rosenweg-Telefon: Rosenweg Geraet gibt den Zugang der am
///   Telefon angemeldeten Person (`AnlageProvider.call("messenger_konto")`).
///
/// Nie Token oder Geheimnis protokollieren.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:rosenweg_basis/rosenweg_basis.dart';

import 'protokoll.dart';

/// Zugang zum message-store fuer eine Person.
class MessengerKonto {
  MessengerKonto({
    required this.server,
    required this.token,
    required this.gueltigBis,
    required this.userId,
    this.name,
    this.gruppen = const [],
    this.erneuernVor = const Duration(minutes: 10),
    this.geteilt = false,
  });

  /// Adresse des message-store, z. B. `https://chat.rosenweg4303.ch`.
  final String server;

  /// Bearer fuer den message-store (Website- bzw. Anlage-Token).
  final String token;
  final DateTime gueltigBis;
  final String userId;
  final String? name;
  final List<String> gruppen;
  final Duration erneuernVor;

  /// Geteiltes Rosenweg-Telefon (Zugang ueber Rosenweg Geraet).
  final bool geteilt;

  /// Technik und Praesident verwalten alle Gespraeche (wie requireAuth).
  bool get istAdmin => JwtInhalt(groups: gruppen).istAdmin;

  bool laeuftBaldAb([DateTime? jetzt]) => gueltigBis.difference(jetzt ?? DateTime.now()) < erneuernVor;

  /// Aus einem Token (`sub`, `name`, `groups`, `exp`); [gueltigBisSek] hat
  /// Vorrang vor `exp`.
  static MessengerKonto? ausToken(String server, String token,
      {int? gueltigBisSek, Duration erneuernVor = const Duration(minutes: 10), bool geteilt = false, String? name}) {
    final j = JwtInhalt.lesen(token);
    final sub = j?.sub;
    if (j == null || sub == null || sub.isEmpty || server.isEmpty) return null;
    final sek = (gueltigBisSek != null && gueltigBisSek > 0) ? gueltigBisSek : (j.exp ?? 0);
    return MessengerKonto(
      server: server.replaceAll(RegExp(r'/+$'), ''),
      token: token,
      gueltigBis: DateTime.fromMillisecondsSinceEpoch(sek * 1000),
      userId: sub,
      name: j.name ?? name,
      gruppen: j.groups,
      erneuernVor: erneuernVor,
      geteilt: geteilt,
    );
  }
}

/// 401 auf das Token: Zugang an der Website geloescht. Die App meldet ab und
/// loescht ihre Messenger-Daten.
class ZugangWiderrufen implements Exception {
  @override
  String toString() => 'Der Messenger-Zugang dieses Geräts wurde abgemeldet.';
}

/// 403: abgewiesen (z. B. Adresse gesperrt). Nicht wiederholen, Daten behalten.
class ZugangAbgelehnt implements Exception {
  ZugangAbgelehnt([this.text]);
  final String? text;
  @override
  String toString() => text ?? 'Der Rosenweg hat den Messenger-Zugang abgewiesen. Bitte später neu verbinden.';
}

/// Kein Zugang moeglich (niemand am geteilten Telefon, keine Anmeldung).
class KeinZugang implements Exception {
  KeinZugang(this.text);
  final String text;
  @override
  String toString() => text;
}

/// Woher das Messenger-Token kommt.
abstract class MessengerZugang {
  /// Gueltiges Konto (bei Bedarf erneuert). [erzwingen] = nicht zwischen-
  /// gespeichert (der message-store hat abgelehnt). Wirft [ZugangWiderrufen],
  /// [ZugangAbgelehnt], [KeinZugang] oder Netzfehler.
  Future<MessengerKonto> holen({bool erzwingen = false});

  /// Zuletzt geholtes Konto ohne Abfrage.
  MessengerKonto? get bekannt;

  /// Abmelden: Zugang beim Server loeschen (soweit moeglich) und vergessen.
  Future<void> abmelden();

  /// Geteiltes Rosenweg-Telefon?
  bool get geteilt;
}

/// Ablage fuer Geheimnisse (Schluesselbund der Basis; in Tests im Speicher).
abstract class GeheimAblage {
  Future<String?> lesen(String schluessel);
  Future<void> setzen(Map<String, String?> werte);

  factory GeheimAblage.schluesselbund(Schluesselbund s) = _SchluesselbundAblage;
  factory GeheimAblage.imSpeicher() = _SpeicherAblage;
}

class _SchluesselbundAblage implements GeheimAblage {
  _SchluesselbundAblage(this._s);
  final Schluesselbund _s;
  @override
  Future<String?> lesen(String schluessel) => _s.lesen(schluessel);
  @override
  Future<void> setzen(Map<String, String?> werte) => _s.setzen(werte);
}

class _SpeicherAblage implements GeheimAblage {
  final _w = <String, String>{};
  @override
  Future<String?> lesen(String schluessel) async => _w[schluessel];
  @override
  Future<void> setzen(Map<String, String?> werte) async {
    werte.forEach((k, v) => v == null ? _w.remove(k) : _w[k] = v);
  }
}

/// Eigenes Geraet: fester Zugang an der Website.
class PrivatZugang implements MessengerZugang {
  PrivatZugang({
    required this.website,
    required this.kontoToken,
    required this.ablage,
    required this.geraetName,
    http.Client? client,
  }) : _http = client ?? http.Client();

  /// Haupt-API der Website, z. B. `https://rosenweg4303.ch`.
  final String website;

  /// Token der App-Anmeldung (rosenweg_basis `sitzung.zugang.zugangsToken`),
  /// nur fuer das einmalige Einrichten.
  final Future<String?> Function() kontoToken;
  final GeheimAblage ablage;
  final String geraetName;
  final http.Client _http;

  static const _kZugang = 'messenger_zugang';
  static const _kGeheimnis = 'messenger_geheimnis';
  static const _kKennung = 'messenger_geraet_kennung';

  MessengerKonto? _konto;
  Future<MessengerKonto>? _laeuft;

  @override
  MessengerKonto? get bekannt => _konto;

  @override
  bool get geteilt => false;

  /// Ist ein Zugang gespeichert?
  Future<bool> get eingerichtet async => await ablage.lesen(_kZugang) != null && await ablage.lesen(_kGeheimnis) != null;

  @override
  Future<MessengerKonto> holen({bool erzwingen = false}) {
    final k = _konto;
    if (!erzwingen && k != null && !k.laeuftBaldAb()) return Future.value(k);
    // gleichzeitige Aufrufe teilen sich eine Anfrage
    return _laeuft ??= _holen(k).whenComplete(() => _laeuft = null);
  }

  Future<MessengerKonto> _holen(MessengerKonto? alt) async {
    var zugang = await ablage.lesen(_kZugang);
    var geheimnis = await ablage.lesen(_kGeheimnis);
    if (zugang == null || geheimnis == null) {
      final neu = await einrichten();
      return _konto = neu;
    }
    final http.Response r;
    try {
      r = await _post('/api/messenger/zugang/token', {
        'zugang': zugang,
        'geheimnis': geheimnis,
        'geraet_kennung': await _kennung(),
      });
    } catch (e) {
      // Website nicht erreichbar: mit dem bisherigen Token weiter, solange es gilt
      if (alt != null && alt.gueltigBis.isAfter(DateTime.now().add(const Duration(minutes: 1)))) return alt;
      rethrow;
    }
    if (r.statusCode == 401) {
      Protokoll.schreiben('Messenger: Zugang widerrufen (401)');
      await _vergessen();
      throw ZugangWiderrufen();
    }
    if (r.statusCode == 403) throw ZugangAbgelehnt();
    final j = _json(r);
    if (r.statusCode != 200) {
      if (alt != null && alt.gueltigBis.isAfter(DateTime.now().add(const Duration(minutes: 1)))) return alt;
      throw ApiFehler(r.statusCode, _fehlertext(j, r.statusCode), j);
    }
    final k = _kontoAus(j);
    if (k == null) throw ApiFehler(200, 'Messenger-Token unvollständig.');
    return _konto = k;
  }

  /// Zugang fuer dieses Geraet einrichten (mit der Anmeldung der App).
  Future<MessengerKonto> einrichten() async {
    final t = await kontoToken();
    if (t == null) throw KeinZugang('Bitte mit dem Rosenweg-Konto anmelden.');
    final r = await _post('/api/messenger/zugang', {'geraet': geraetName, 'geraet_kennung': await _kennung()}, bearer: t);
    final j = _json(r);
    if (r.statusCode == 401) throw NichtAngemeldet();
    if (r.statusCode != 200) throw ApiFehler(r.statusCode, _fehlertext(j, r.statusCode), j);
    final zugang = j['zugang'], geheimnis = j['geheimnis'];
    if (zugang == null || geheimnis is! String || geheimnis.isEmpty) throw ApiFehler(200, 'Antwort ohne Zugang.');
    final alt = (await ablage.lesen(_kZugang), await ablage.lesen(_kGeheimnis));
    await ablage.setzen({_kZugang: '$zugang', _kGeheimnis: geheimnis});
    Protokoll.schreiben('Messenger: Zugang eingerichtet');
    // abgelehnter alter Zugang: an der Website aufraeumen (Ergebnis egal)
    if (alt.$1 != null && alt.$2 != null && alt.$1 != '$zugang') {
      unawaited(_post('/api/messenger/zugang/abmelden', {'zugang': alt.$1, 'geheimnis': alt.$2}).then((_) {}, onError: (_) {}));
    }
    final k = _kontoAus(j);
    if (k != null) return k;
    // aeltere Website ohne Token in der Antwort: gleich eins holen
    return _holen(null);
  }

  @override
  Future<void> abmelden() async {
    final zugang = await ablage.lesen(_kZugang), geheimnis = await ablage.lesen(_kGeheimnis);
    if (zugang != null && geheimnis != null) {
      try {
        final r = await _post('/api/messenger/zugang/abmelden', {'zugang': zugang, 'geheimnis': geheimnis});
        Protokoll.schreiben('Messenger: an der Website abgemeldet (${r.statusCode})');
      } catch (e) {
        Protokoll.schreiben('Messenger: Abmelden an der Website ging nicht', e);
      }
    }
    await _vergessen();
  }

  Future<void> _vergessen() async {
    _konto = null;
    await ablage.setzen({_kZugang: null, _kGeheimnis: null});
  }

  /// Zufaellige, gemerkte Geraetekennung (sha256-Hex wie GeraetKennung.ausZufall
  /// der Basis): dieselbe Installation ersetzt beim Neu-Einrichten ihren alten Zugang.
  Future<String> _kennung() async {
    final k = await ablage.lesen(_kKennung);
    if (k != null) return k;
    final r = Random.secure();
    final zufall = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final neu = sha256.convert(utf8.encode('rosenweg:zufall:$zufall')).toString();
    await ablage.setzen({_kKennung: neu});
    return neu;
  }

  MessengerKonto? _kontoAus(Map<String, dynamic> j) {
    final token = j['token'], server = j['server'];
    if (token is! String || server is! String) return null;
    return MessengerKonto.ausToken(server, token,
        gueltigBisSek: (j['gueltig_bis'] as num?)?.toInt(), name: j['name'] is String && (j['name'] as String).isNotEmpty ? j['name'] as String : null);
  }

  Future<http.Response> _post(String pfad, Map<String, Object?> koerper, {String? bearer}) => _http
      .post(Uri.parse('$website$pfad'),
          headers: {
            'Content-Type': 'application/json; charset=utf-8',
            'Accept': 'application/json',
            if (bearer != null) 'Authorization': 'Bearer $bearer',
          },
          body: jsonEncode(koerper))
      .timeout(const Duration(seconds: 15));
}

/// Geteiltes Rosenweg-Telefon: Zugang von Rosenweg Geraet
/// (`content://ch.rosenweg4303.telefon.anlage`, Methode `messenger_konto`,
/// Argument = Paketname der App). Antwort `{server, token, gueltig_bis}`;
/// leer = niemand am Telefon angemeldet.
class GeraetZugang implements MessengerZugang {
  GeraetZugang({required this.paket, Future<Map<String, Object?>> Function(String methode, String? arg)? rufen})
      : _rufen = rufen ?? ((m, a) => RosenwegPlattform.geraetRufen(m, arg: a));

  final String paket;
  final Future<Map<String, Object?>> Function(String methode, String? arg) _rufen;
  MessengerKonto? _konto;

  @override
  MessengerKonto? get bekannt => _konto;

  @override
  bool get geteilt => true;

  @override
  Future<MessengerKonto> holen({bool erzwingen = false}) async {
    final alt = _konto;
    if (!erzwingen && alt != null && !alt.laeuftBaldAb()) return alt;
    final b = await _rufen('messenger_konto', paket);
    final art = b['fehler_art'];
    if (art != null) {
      throw KeinZugang(art == 'signatur'
          ? 'Rosenweg Gerät gibt dieser App keinen Messenger-Zugang (Signatur).'
          : 'Rosenweg Gerät antwortet nicht ($art).');
    }
    final server = b['server'], token = b['token'];
    if (server is! String || token is! String || server.isEmpty || token.isEmpty) {
      _konto = null;
      throw KeinZugang('Am Telefon ist niemand angemeldet.');
    }
    final bis = num.tryParse('${b['gueltig_bis'] ?? ''}')?.toInt();
    final k = MessengerKonto.ausToken(server, token, gueltigBisSek: bis, erneuernVor: const Duration(minutes: 30), geteilt: true);
    if (k == null) throw KeinZugang('Rosenweg Gerät gab ein ungültiges Token.');
    return _konto = k;
  }

  /// Am geteilten Telefon meldet Rosenweg Geraet ab, nicht die App.
  @override
  Future<void> abmelden() async => _konto = null;

  /// Personenwechsel: Zwischenspeicher verwerfen.
  void vergessen() => _konto = null;
}

String _fehlertext(Map<String, dynamic> j, int status) {
  final e = j['error'];
  if (e is String && e.isNotEmpty) return e;
  return 'Rosenweg nicht erreichbar ($status).';
}

Map<String, dynamic> _json(http.Response r) {
  try {
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    return j is Map<String, dynamic> ? j : <String, dynamic>{};
  } catch (_) {
    return <String, dynamic>{};
  }
}
