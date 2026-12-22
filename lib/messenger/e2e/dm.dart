// SPDX-License-Identifier: GPL-3.0-or-later
/// Direktnachrichten Ende-zu-Ende (Stufe 1b), Ablauf wie `pwa/app.js`:
/// Geraet anmelden (`POST /api/devices`, Signaturschluessel mit Besitzbeweis),
/// Schluessel der Gegenseite holen (`GET /api/keys/<uid>`), an alle Geraete
/// beider Seiten verschluesseln, Verlauf zwischen Geraeten abgleichen
/// (`/api/link/backfill`, `/api/link/requests`).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart' show ApiFehler, Protokoll;

import '../ablage/ablage_basis.dart';
import '../erweiterungen.dart';
import '../protokoll.dart';
import '../store_api.dart' show StoreApi;
import '../zugang.dart' show GeheimAblage;
import 'geraete.dart';
import 'krypto.dart';
import 'krypto.dart' as krypto;
import 'wiederherstellung.dart' as wh;
import 'wiederherstellung.dart' show CodeFehler, CodeStand, Krypto, NeuerCode;

/// Das Gegenueber hat noch kein Geraet angemeldet.
class KeinGegenueberGeraet implements Exception {
  @override
  String toString() =>
      'Das Gegenüber hat den Messenger noch nicht geöffnet – die verschlüsselte Nachricht geht, sobald es sich einmal angemeldet hat.';
}

/// Offene Verlaufsanfrage eines neuen eigenen Geraets.
class Verlaufsanfrage {
  Verlaufsanfrage({required this.id, required this.deviceId, required this.pubkey, this.label, this.zeit});
  final String id;
  final String deviceId;
  final String pubkey;
  final String? label;
  final DateTime? zeit;
  String get fingerabdruck => krypto.fingerabdruck(pubkey);

  /// Wie `sauberText` der PWA: Steuerzeichen weg, hoechstens 40 Zeichen.
  String get name {
    final t = (label ?? '').replaceAll(RegExp(r'[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]', unicode: true), '');
    final r = t.runes.take(40);
    final s = String.fromCharCodes(r).trim();
    return s.isEmpty ? 'unbekannt' : s;
  }
}

/// Antwort von `GET /api/link/requests`: was dieses Geraet entscheiden darf
/// und – wenn es nicht darf – wer wartet und wo bestaetigt werden kann.
typedef AnfrageLage = ({
  List<Verlaufsanfrage> anfragen,
  bool? kannBestaetigen,
  bool? vertraut,
  List<WartendesGeraet> wartende,
  List<Bestaetiger> bestaetiger,
});

/// Stand der Verlaufsanfrage DIESES Geraets.
enum EigeneAnfrage {
  /// noch nicht gefragt
  unbekannt,

  /// dieses Geraet ist bestaetigt
  bestaetigt,

  /// Anfrage offen: ein bestaetigtes Geraet muss zustimmen
  wartet,

  /// kein bestaetigtes Geraet war in letzter Zeit aktiv: niemand kann zustimmen
  keinBestaetiger,
}

class E2eDm extends ChangeNotifier implements DmVerschluesselung {
  E2eDm({
    required this.geheim,
    required this.ablage,
    this.geraetName = 'Rosenweg Messenger (App)',
    this.syncAbstand = const Duration(minutes: 5),
    this.codePflicht = true,
  });

  /// Muss auf diesem Geraet ein Wiederherstellungscode erzeugt werden, wenn
  /// es darf und noch keiner da ist? false auf geteilten Telefonen (dort
  /// tippt niemand einen Code ab; die Person erzeugt ihn auf ihrem eigenen Geraet).
  final bool codePflicht;

  final GeheimAblage geheim;

  /// Ablage des Speichers (wird beim Widerruf mit geleert).
  final Ablage ablage;
  final String geraetName;
  final Duration syncAbstand;

  static const _schluesselName = 'messenger_e2e';
  static const _backfillDatei = 'e2e-backfill.json';
  static const _wasserDatei = 'e2e-wasserzeichen.json';
  static const _aktivTage = 45;

  DmUmfeld? _u;
  P256Paar? _ecdh;
  P256Paar? _sig;
  String? _geraet;
  Map<String, dynamic>? _backfill; // "<conv>:<id>" → Buendel
  final _schluesselCache = <String, ({DateTime zeit, List<ZielGeraet> keys})>{};
  final _gefragt = <String>{};
  Timer? _syncTimer;
  Timer? _syncIntervall;
  var _synct = false;

  /// Anfragen anderer eigener Geraete, die hier bestaetigt werden sollen.
  final anfragen = <Verlaufsanfrage>[];

  /// Darf dieses Geraet Verlaufsanfragen entscheiden? null = noch nicht
  /// gefragt oder der Server sagt es nicht (alter Stand).
  bool? kannBestaetigen;

  /// Andere eigene Geraete, die auf eine Bestaetigung warten, die dieses
  /// Geraet nicht geben darf (nur wenn [kannBestaetigen] false ist).
  var wartende = <WartendesGeraet>[];

  /// Geraete, auf denen bestaetigt werden kann (fuer [wartende] und fuer die
  /// eigene Anfrage).
  var bestaetiger = <Bestaetiger>[];

  /// Stand der Anfrage dieses Geraets und bis wann sie laeuft.
  var eigeneAnfrage = EigeneAnfrage.unbekannt;
  DateTime? eigeneAnfrageBis;
  bool? _vertraut;
  final _erklaert = <String>{};

  /// Ist dieses Geraet bestaetigt? null = unbekannt.
  bool? get vertraut => switch (eigeneAnfrage) {
        EigeneAnfrage.bestaetigt => true,
        EigeneAnfrage.wartet || EigeneAnfrage.keinBestaetiger => false,
        EigeneAnfrage.unbekannt => _vertraut,
      };

  /// Wartendes Geraet, zu dem die Person noch keine Erklaerung gesehen hat
  /// (je Geraet einmal, nicht je Anfrage: die erneuert sich laufend).
  WartendesGeraet? get unerklaert {
    for (final w in wartende) {
      if (!_erklaert.contains(w.deviceId)) return w;
    }
    return null;
  }

  void erklaert(WartendesGeraet w) => _erklaert.add(w.deviceId);

  /// Text zu [unerklaert]: warum hier nicht bestaetigt werden kann und wo es geht.
  String get nichtBestaetigenHinweis => nichtBestaetigenText(vertraut: vertraut, bestaetiger: bestaetiger);

  /// Stand des Wiederherstellungscodes beim Server; null = noch nicht gefragt
  /// oder der Server kennt ihn nicht (alter Stand).
  CodeStand? codeStand;

  /// Pflicht: dieses Geraet ist bestaetigt, darf einen Code erzeugen, und die
  /// Person hat noch keinen. Nie auf unbestaetigten Geraeten (die koennten gar
  /// keinen hinterlegen) und nie auf geteilten Telefonen – niemand wird ausgesperrt.
  bool get codeFehlt => codePflicht && codeStand != null && !codeStand!.vorhanden && codeStand!.kannErzeugen;

  /// Dieses Geraet ist nicht bestaetigt und die Person hat einen Code: er kann hier eingetippt werden.
  bool get codeEingebbar => codeStand != null && codeStand!.vorhanden && !codeStand!.vertraut;

  /// Kurzer Hinweis fuer die Person (Banner), null = keiner.
  String? hinweis;
  String? _letzterAnfrageStand;

  /// Fingerabdruck des eigenen Schluessels (Einstellungen).
  String? get eigenerFingerabdruck => _ecdh == null ? null : fingerabdruck(_ecdh!.oeffentlichB64);
  String? get geraetId => _geraet;

  @override
  bool get kann => true;

  // ── Schluessel ──

  Future<void> _schluesselLaden(String geraetId) async {
    if (_ecdh != null && _geraet == geraetId) return;
    final roh = await geheim.lesen(_schluesselName);
    Map? j;
    try {
      j = roh == null ? null : jsonDecode(roh) as Map?;
    } catch (_) {}
    // Schluessel und Geraete-ID gehoeren zusammen (wie crypto.js): andere ID = neues Paar
    if (j != null && j['deviceId'] == geraetId && j['ecdh'] is String && j['sig'] is String) {
      _ecdh = P256Paar.aus(j['ecdh'] as String);
      _sig = P256Paar.aus(j['sig'] as String);
    } else {
      final paare = await compute(_neuePaare, null);
      _ecdh = P256Paar.aus(paare.$1);
      _sig = P256Paar.aus(paare.$2);
      await geheim.setzen({
        _schluesselName: jsonEncode({'deviceId': geraetId, 'ecdh': _ecdh!.privatB64, 'sig': _sig!.privatB64}),
      });
    }
    _geraet = geraetId;
  }

  /// Nur vorhandene Schluessel laden (Meldung im Hintergrund: kein neues
  /// Paar, kein Anmelden, kein Abgleich). false = noch keine Schluessel.
  Future<bool> vorbereiten(String geraetId) async {
    if (_ecdh != null && _geraet == geraetId) return true;
    final roh = await geheim.lesen(_schluesselName);
    try {
      final j = roh == null ? null : jsonDecode(roh) as Map?;
      if (j == null || j['deviceId'] != geraetId || j['ecdh'] is! String || j['sig'] is! String) return false;
      _ecdh = P256Paar.aus(j['ecdh'] as String);
      _sig = P256Paar.aus(j['sig'] as String);
      _geraet = geraetId;
      await _backfillLaden();
      return true;
    } catch (_) {
      return false;
    }
  }

  static (String, String) _neuePaare(void _) => (P256Paar.neu().privatB64, P256Paar.neu().privatB64);

  // ── DmVerschluesselung ──

  @override
  Future<void> bereit(DmUmfeld u) async {
    _u = u;
    await _schluesselLaden(u.geraetId);
    await _backfillLaden();
    await _anmelden(u);
    _syncPlanen(const Duration(seconds: 3));
    _syncIntervall ??= Timer.periodic(syncAbstand, (_) => _syncPlanen(Duration.zero));
  }

  Future<void> _anmelden(DmUmfeld u) async {
    final body = {
      'deviceId': u.geraetId,
      'label': geraetName,
      'pubkey': _ecdh!.oeffentlichB64,
      'alg': dmAlg,
      'sigPubkey': _sig!.oeffentlichB64,
    };
    final r = await u.api.json('POST', '/api/devices', body);
    // In „Meine Geräte“ (anderes Geraet) entfernt: der Server gibt diesen Schluessel nicht mehr aus
    entfernt = r is Map && r['revoked'] == true;
    if (entfernt) Protokoll.schreiben('Messenger: dieses Gerät wurde in „Meine Geräte“ entfernt');
    if (r is Map && r['sigBind'] == 'required') {
      // Bestandsgeraet: Signaturschluessel nur mit Besitzbeweis des E2E-Schluessels
      final c = await u.api.json('POST', '/api/devices/sig-bind/challenge', {'deviceId': u.geraetId});
      if (c is! Map || c['nonce'] is! String || c['ephPub'] is! String) return;
      final mac = sigBindBeweis(_ecdh!, c['ephPub'] as String, c['nonce'] as String, u.geraetId, _sig!.oeffentlichB64);
      await u.api.json('POST', '/api/devices', {
        ...body,
        'bind': {'nonce': c['nonce'], 'mac': mac},
      });
    }
  }

  @override
  Future<String?> entschluesseln(Gespraech g, Nachricht n) async {
    final ich = _ecdh;
    final id = _geraet;
    if (ich == null || id == null) return null;
    var t = n.chiffrat == null ? null : dmEntschluesseln(n.chiffrat, ich, id);
    if (t == null && n.serverId != null) {
      // Verlauf von vor diesem Geraet: ein anderes Geraet hat ihn fuer uns neu verschluesselt
      final b = (await _backfillLaden())['${n.convId}:${n.serverId}'];
      if (b != null) t = dmEntschluesseln(b, ich, id);
    }
    return t;
  }

  @override
  Future<Map<String, dynamic>> verschluesseln(Gespraech g, String klartext) async {
    final u = _u;
    final ich = u?.eigeneId;
    if (u == null || ich == null || _ecdh == null) throw StateError('Verschlüsselung noch nicht bereit.');
    final gegenueber = g.partner(ich);
    final andere = gegenueber == null ? const <ZielGeraet>[] : await _schluessel(gegenueber);
    if (andere.isEmpty) throw KeinGegenueberGeraet();
    final meine = await _schluessel(ich);
    final ziele = [...andere, ...meine];
    return compute(_verschluesselnIso, (klartext, ziele));
  }

  static Map<String, dynamic> _verschluesselnIso((String, List<ZielGeraet>) a) => dmVerschluesseln(a.$1, a.$2);

  /// Oeffentliche Schluessel aller nicht widerrufenen Geraete (60 s im Speicher).
  Future<List<ZielGeraet>> _schluessel(String uid, {bool frisch = false}) async {
    final c = _schluesselCache[uid];
    if (!frisch && c != null && DateTime.now().difference(c.zeit) < const Duration(seconds: 60)) return c.keys;
    final r = await _u!.api.json('GET', '/api/keys/${Uri.encodeComponent(uid)}');
    final l = r is Map && r['keys'] is List ? r['keys'] as List : const [];
    final keys = <ZielGeraet>[
      for (final k in l)
        if (k is Map && k['pubkey'] is String && k['revoked_at'] == null) (deviceId: '${k['device_id']}', pubkey: k['pubkey'] as String),
    ];
    _schluesselCache[uid] = (zeit: DateTime.now(), keys: keys);
    return keys;
  }

  @override
  void schluesselGeaendert() {
    _schluesselCache.clear();
    _syncPlanen(const Duration(seconds: 1));
  }

  @override
  void inbox(InboxArt art, Map<String, dynamic> ereignis) {
    if (art == InboxArt.code) {
      _codeEreignis(ereignis);
    } else if (art == InboxArt.verlaufsAnfrage) {
      unawaited(_pruefeAnfragen());
    } else if (art == InboxArt.verlaufsEntscheid) {
      final meins = ereignis['deviceId'] == _geraet;
      final wer = 'Gerät: ${Verlaufsanfrage(id: '', deviceId: '', pubkey: '', label: '${ereignis['label'] ?? ''}').name}';
      final d = ereignis['decision'];
      if (d == 'confirmed') {
        _hinweisen(meins ? 'Bestätigt: dein Verlauf wird übertragen.' : 'Verlauf für neues Gerät bestätigt. $wer');
        if (meins) {
          // Gerade bestaetigt: gleich fragen, ob ein Wiederherstellungscode fehlt (Pflicht-Seite ohne Neustart);
          // der Abgleich unten kaeme erst in einigen Sekunden und nicht, solange ein anderer laeuft.
          unawaited(codeStandLaden().then((_) {}, onError: (Object _) {}));
          _syncPlanen(const Duration(seconds: 3));
          Timer(const Duration(seconds: 30), () => _syncPlanen(Duration.zero));
        }
      } else if (d == 'denied') {
        _hinweisen(meins ? 'Verlauf abgelehnt: es wird nichts übertragen.' : 'Verlaufsanfrage abgelehnt. $wer');
      }
      anfragen.removeWhere((a) => a.id == '${ereignis['requestId'] ?? ereignis['id']}');
      notifyListeners();
    }
  }

  @override
  Future<void> vergessen() async {
    _syncTimer?.cancel();
    _syncIntervall?.cancel();
    _syncIntervall = null;
    _ecdh = null;
    _sig = null;
    _geraet = null;
    _backfill = null;
    _schluesselCache.clear();
    anfragen.clear();
    wartende = [];
    bestaetiger = [];
    kannBestaetigen = null;
    _vertraut = null;
    eigeneAnfrage = EigeneAnfrage.unbekannt;
    eigeneAnfrageBis = null;
    _erklaert.clear();
    codeStand = null;
    _letzterAnfrageStand = null;
    await geheim.setzen({_schluesselName: null});
  }

  void _hinweisen(String t) {
    hinweis = t;
    notifyListeners();
  }

  void hinweisWeg() {
    hinweis = null;
    notifyListeners();
  }

  // ── Abgleich zwischen Geraeten ──

  void _syncPlanen(Duration d) {
    _syncTimer?.cancel();
    _syncTimer = Timer(d, () => unawaited(abgleichen()));
  }

  /// Wie `syncDevices` der PWA: anfragen, pruefen, holen, nachschieben.
  Future<void> abgleichen() async {
    if (_synct || _u == null || _ecdh == null) return;
    _synct = true;
    try {
      await _verlaufAnfragen();
      await _pruefeAnfragen();
      await codeStandLaden();
      await _backfillHolen();
      await _nachschieben();
    } catch (e) {
      Protokoll.schreiben('Messenger: Geräteabgleich', e);
    } finally {
      _synct = false;
    }
  }

  Future<Map<String, dynamic>> _backfillLaden() async {
    if (_backfill != null) return _backfill!;
    try {
      final t = await ablage.lesen(_backfillDatei);
      _backfill = t == null ? {} : Map<String, dynamic>.from(jsonDecode(t) as Map);
    } catch (_) {
      _backfill = {};
    }
    return _backfill!;
  }

  Future<void> _backfillHolen() async {
    final u = _u!;
    final r = await u.api.json('GET', '/api/link/backfill?deviceId=${Uri.encodeComponent(u.geraetId)}');
    final l = r is Map && r['entries'] is List ? r['entries'] as List : const [];
    if (l.isEmpty) return;
    final b = await _backfillLaden();
    for (final e in l) {
      if (e is Map && e['convId'] != null && e['origMsgId'] != null && e['ciphertext'] != null) {
        b['${e['convId']}:${e['origMsgId']}'] = e['ciphertext'];
      }
    }
    // GET ist einmalig (Server loescht danach): sofort sichern
    await ablage.schreiben(_backfillDatei, jsonEncode(b));
    u.neuLesbar();
  }

  Future<void> _verlaufAnfragen() async {
    final u = _u!;
    Object? r;
    try {
      r = await u.api.json('POST', '/api/link/requests', {'deviceId': u.geraetId});
    } on ApiFehler catch (e) {
      // 429: zu viele Anfragen in einer Stunde – die Anfrage gilt weiter als
      // wartend; der restliche Abgleich (holen, nachschieben) laeuft trotzdem
      if (e.status != 429) rethrow;
      _anfrageStand(EigeneAnfrage.wartet, null);
      return;
    }
    if (r is! Map) return;
    final st = r['status'];
    if (st == 'open') {
      bestaetiger = Bestaetiger.aus(r['confirmers']);
      final q = r['request'];
      _anfrageStand(EigeneAnfrage.wartet, q is Map ? DateTime.tryParse('${q['expiresAt']}')?.toLocal() : null);
      // einmal je Lauf, nicht je Anfrage (die laeuft ab und wird erneuert)
      if (_letzterAnfrageStand != 'open') {
        _letzterAnfrageStand = 'open';
        final wo = bestaetigerText(bestaetiger);
        _hinweisen('Dieses Gerät wartet auf Bestätigung, damit es deinen alten Verlauf bekommt. '
            '${wo.isEmpty ? 'Bestätige auf deinem anderen Gerät.' : 'Öffne den Messenger auf $wo und bestätige dort.'} '
            '(Schlüssel ${eigenerFingerabdruck ?? ''})');
      }
    } else if (st == 'none') {
      bestaetiger = [];
      _anfrageStand(EigeneAnfrage.keinBestaetiger, null);
      if (_letzterAnfrageStand != 'none') {
        _letzterAnfrageStand = 'none';
        if (u.gespraeche().any((g) => g.istDm)) {
          _hinweisen('Kein bestätigtes Gerät von dir war in letzter Zeit aktiv: alte Einzelchats können hier nicht '
              'wiederhergestellt werden. Neue Nachrichten funktionieren.');
        }
      }
    } else {
      if (st == 'confirmed') _anfrageStand(EigeneAnfrage.bestaetigt, null);
      _letzterAnfrageStand = '$st';
    }
  }

  void _anfrageStand(EigeneAnfrage s, DateTime? bis) {
    if (eigeneAnfrage == s && eigeneAnfrageBis == bis) return;
    eigeneAnfrage = s;
    eigeneAnfrageBis = bis;
    notifyListeners();
  }

  Future<void> _pruefeAnfragen() async {
    final u = _u;
    if (u == null) return;
    final lage = await anfrageLage(u.api, u.geraetId);
    var neu = kannBestaetigen != lage.kannBestaetigen ||
        _vertraut != lage.vertraut ||
        !listEquals([for (final w in wartende) w.deviceId], [for (final w in lage.wartende) w.deviceId]);
    kannBestaetigen = lage.kannBestaetigen;
    _vertraut = lage.vertraut;
    wartende = lage.wartende;
    // darf dieses Geraet nicht entscheiden, sagt der Server hier, wo es geht
    if (lage.kannBestaetigen == false) bestaetiger = lage.bestaetiger;
    for (final a in lage.anfragen) {
      if (!_gefragt.add(a.id)) continue;
      anfragen.add(a);
      neu = true;
    }
    if (neu) notifyListeners();
  }

  /// Offene Verlaufsanfragen anderer eigener Geraete beim Server (auch fuer
  /// die Meldung aus FCM, ohne angemeldeten Schluessel).
  static Future<List<Verlaufsanfrage>> offeneAnfragen(StoreApi api, String geraetId) async =>
      (await anfrageLage(api, geraetId)).anfragen;

  /// Wie [offeneAnfragen], dazu ob dieses Geraet ueberhaupt entscheiden darf
  /// und – wenn nicht – wer wartet und wo bestaetigt werden kann.
  static Future<AnfrageLage> anfrageLage(StoreApi api, String geraetId) async {
    final r = await api.json('GET', '/api/link/requests?deviceId=${Uri.encodeComponent(geraetId)}');
    final l = r is Map && r['requests'] is List ? r['requests'] as List : const [];
    return (
      anfragen: _anfragenAus(l),
      kannBestaetigen: r is Map && r['canConfirm'] is bool ? r['canConfirm'] as bool : null,
      vertraut: r is Map && r['trusted'] is bool ? r['trusted'] as bool : null,
      wartende: WartendesGeraet.aus(r is Map ? r['waiting'] : null),
      bestaetiger: Bestaetiger.aus(r is Map ? r['confirmers'] : null),
    );
  }

  static List<Verlaufsanfrage> _anfragenAus(List l) {
    return [
      for (final q in l)
        if (q is Map && q['pubkey'] is String && !'${q['deviceId']}'.startsWith('hist-'))
          Verlaufsanfrage(
            id: '${q['id']}',
            deviceId: '${q['deviceId']}',
            pubkey: q['pubkey'] as String,
            label: q['label'] as String?,
            zeit: DateTime.tryParse('${q['createdAt']}')?.toLocal(),
          ),
    ];
  }

  /// Angemeldete Person (nach [bereit]).
  String? get eigeneId => _u?.eigeneId;

  /// Angemeldet und bereit zum Entscheiden (nach [bereit])?
  bool get kannEntscheiden => _u != null && _sig != null;

  /// Eine Anfrage, frisch vom Server (Knopf in der Meldung): null = nicht
  /// (mehr) offen. Der Fingerabdruck wird hier aus dem Schluessel berechnet.
  Future<Verlaufsanfrage?> offeneAnfrage(String id) async {
    final u = _u;
    if (u == null) return null;
    for (final a in await offeneAnfragen(u.api, u.geraetId)) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// Bestaetigen oder ablehnen (mit Besitzbeweis); bestaetigt = Verlauf nur an
  /// dieses Geraet mit diesem Schluessel nachschieben. [abwarten]: bis das
  /// Nachschieben fertig ist (kurze Engine ohne Fenster, die danach endet).
  Future<void> entscheiden(Verlaufsanfrage a, bool ok, {bool abwarten = false}) async {
    final u = _u;
    if (u == null) return;
    anfragen.removeWhere((x) => x.id == a.id);
    notifyListeners();
    final fp = a.fingerabdruck; // selbst berechnet
    final decision = ok ? 'confirm' : 'deny';
    try {
      final c = await u.api.json('POST', '/api/link/requests/${Uri.encodeComponent(a.id)}/challenge', {'deviceId': u.geraetId});
      if (c is! Map || c['nonce'] is! String) throw EntscheidFehler('Bestätigen ging nicht: unerwartete Antwort des Servers.');
      final text = ['rw-history-decision-v1', a.id, decision, c['nonce'], fp, u.geraetId].join('|');
      final sig = b64(_sig!.signieren(utf8.encode(text)));
      await u.api.json('POST', '/api/link/requests/${Uri.encodeComponent(a.id)}/decision', {
        'deviceId': u.geraetId,
        'decision': decision,
        'nonce': c['nonce'],
        'signature': sig,
        'sigFormat': 'p1363',
      });
    } on ApiFehler catch (e) {
      // verstaendlich statt „403 not a trusted device“
      final f = entscheidFehlerAus(e.status, e.feld('error') ?? e.text);
      if (f.nichtVertraut) {
        // Stand neu holen: danach erklaert die App, wo bestaetigt werden kann
        unawaited(_pruefeAnfragen().catchError((Object x) => Protokoll.schreiben('Messenger: Verlaufsanfragen', x)));
      }
      throw f;
    }
    if (!ok) return;
    final f = _nachschieben(nur: (deviceId: a.deviceId, pubkey: a.pubkey), fp: fp);
    if (abwarten) {
      await f;
    } else {
      unawaited(f);
    }
  }

  // ── Wiederherstellungscode (wiederherstellung.dart) ──

  /// Der Server meldet allen Geraeten der Person, was mit dem Code geschah
  /// (`recovery-set|trusted|failed|removed|kept`): Stand neu laden und sagen,
  /// was los ist – ausser auf dem Geraet, das es selbst ausgeloest hat.
  void _codeEreignis(Map<String, dynamic> e) {
    unawaited(codeStandLaden().then((_) {}, onError: (Object _) {}));
    final art = '${e['type'] ?? ''}'.replaceFirst('recovery-', '');
    final meins = e['deviceId'] == _geraet;
    if (meins && art != 'failed') return;
    final text = wh.codeMeldung(art, '${e['label'] ?? ''}');
    if (text != null) _hinweisen('${text.titel}. ${text.text}');
    if (art == 'trusted' && !meins) _syncPlanen(const Duration(seconds: 3));
  }

  /// `GET /api/recovery`: gibt es einen Code, darf dieses Geraet einen
  /// hinterlegen? Kennt der Server das nicht (alter Stand), bleibt es null.
  Future<CodeStand?> codeStandLaden() async {
    final u = _u;
    if (u == null) return null;
    CodeStand? neu;
    try {
      neu = CodeStand.aus(await u.api.json('GET', '/api/recovery?deviceId=${Uri.encodeComponent(u.geraetId)}'));
    } on ApiFehler catch (e) {
      if (e.status != 404) rethrow;
    }
    final anders = neu?.vorhanden != codeStand?.vorhanden ||
        neu?.kannErzeugen != codeStand?.kannErzeugen ||
        neu?.vertraut != codeStand?.vertraut ||
        neu?.erstellt != codeStand?.erstellt ||
        neu?.benutzt != codeStand?.benutzt;
    codeStand = neu;
    if (anders) notifyListeners();
    return neu;
  }

  /// Einen frisch erzeugten Code hinterlegen (ersetzt einen alten). Nur auf
  /// einem bestaetigten Geraet: es unterschreibt mit seinem Signaturschluessel,
  /// der neue Code-Schluessel beweist seinen Besitz. Der Code selbst verlaesst
  /// das Geraet nicht.
  Future<void> codeHinterlegen(Krypto k, NeuerCode c) async {
    final u = _u;
    final uid = u?.eigeneId;
    if (u == null || uid == null || _sig == null) throw StateError('Noch nicht verbunden.');
    final salz = wh.neuesSalz(k);
    final s = wh.schluesselFuerNeuenCode(k, c, salz);
    try {
      final ch = await u.api.json('POST', '/api/recovery/challenge', {'deviceId': u.geraetId, 'purpose': 'set'});
      if (ch is! Map || ch['nonce'] is! String) throw CodeFehler('Der Code konnte nicht hinterlegt werden: unerwartete Antwort des Servers.');
      final text = wh.hinterlegenText(
        userId: uid,
        deviceId: u.geraetId,
        nonce: ch['nonce'] as String,
        salt: base64.encode(salz),
        ops: wh.standardOps,
        mem: wh.standardMem,
        sigPubkey: s.oeffentlichB64,
      );
      await u.api.json('POST', '/api/recovery', {
        'deviceId': u.geraetId,
        'nonce': ch['nonce'],
        'salt': base64.encode(salz),
        'ops': wh.standardOps,
        'mem': wh.standardMem,
        'sigPubkey': s.oeffentlichB64,
        'deviceSignature': b64(_sig!.signieren(utf8.encode(text))),
        'sigFormat': 'p1363',
        'codeSignature': s.signieren(text),
      });
    } on ApiFehler catch (e) {
      throw CodeFehler(switch ((e.status, e.feld('error') ?? e.text)) {
        (403, 'not a trusted device') => 'Dieses Gerät darf keinen Code hinterlegen, weil es selbst noch nicht bestätigt ist.',
        (429, _) => 'Zu viele Versuche. Bitte in einer Stunde nochmals.',
        _ => 'Der Code konnte nicht hinterlegt werden (Fehler ${e.status}). Bitte nochmals versuchen.',
      });
    } finally {
      s.dispose();
    }
    await codeStandLaden();
  }

  /// Dieses (nicht bestaetigte) Geraet mit dem eingetippten Code bestaetigen.
  /// Wirft [CodeFehler] mit einem Text fuer die Person.
  Future<void> mitCodeBestaetigen(Krypto k, String eingabe) async {
    final u = _u;
    final uid = u?.eigeneId;
    if (u == null || uid == null || _ecdh == null) throw StateError('Noch nicht verbunden.');
    final bytes = wh.codeLesen(k, eingabe);
    try {
      // Salz und Aufwand zuerst (frisch vom Server), dann rechnen, erst danach die kurzlebige Sicherheitsabfrage
      final stand = await codeStandLaden();
      if (stand == null) throw CodeFehler('Bestätigen ging nicht: der Server kennt den Wiederherstellungscode noch nicht.');
      if (!stand.vorhanden) throw CodeFehler('Für dein Konto ist kein Wiederherstellungscode hinterlegt.');
      final salz = stand.salz, ops = stand.ops, mem = stand.mem;
      Uint8List? salzBytes;
      try {
        salzBytes = salz == null ? null : base64.decode(salz);
      } on FormatException {
        salzBytes = null;
      }
      if (salzBytes == null || salzBytes.length != 16 || ops == null || mem == null) {
        throw CodeFehler('Bestätigen ging nicht: unerwartete Antwort des Servers.');
      }
      // der Server bestimmt den Aufwand nicht frei: nie schwaecher als der Standard, nie absurd teuer
      if (ops < wh.standardOps || ops > 10 || mem < wh.standardMem || mem > 1024 * 1024 * 1024) {
        throw CodeFehler('Bestätigen ging nicht: der Server nennt unerwartete Parameter.');
      }
      final s = wh.codeSchluessel(k, bytes, salzBytes, ops: ops, mem: mem);
      try {
        final ch = await u.api.json('POST', '/api/recovery/challenge', {'deviceId': u.geraetId, 'purpose': 'trust'});
        if (ch is! Map || ch['nonce'] is! String) throw CodeFehler('Bestätigen ging nicht: unerwartete Antwort des Servers.');
        // Hash des EIGENEN Schluessels lokal berechnet. Fuehrt der Server fuer dieses Geraet einen anderen, wuerde
        // der Code einen fremden Schluessel bestaetigen – dann nicht unterschreiben.
        final eigen = wh.schluesselHash(_ecdh!.oeffentlichB64);
        if (ch['keyHash'] != eigen) {
          throw CodeFehler('Bestätigen ging nicht: der Server führt für dieses Gerät einen anderen Schlüssel. Bitte App neu starten und nochmals versuchen.');
        }
        final text = wh.bestaetigenText(userId: uid, deviceId: u.geraetId, keyHash: eigen, nonce: ch['nonce'] as String);
        await u.api.json('POST', '/api/recovery/trust', {'deviceId': u.geraetId, 'nonce': ch['nonce'], 'signature': s.signieren(text)});
      } finally {
        s.dispose();
      }
    } on ApiFehler catch (e) {
      final f = e.feld('error') ?? e.text;
      if (e.status == 409 && f == 'already trusted') {
        // schon bestaetigt (z. B. inzwischen auf einem anderen Geraet): nichts zu tun
      } else {
        throw CodeFehler(switch ((e.status, f)) {
          (403, 'bad signature') => 'Der Code passt nicht zu deinem Konto. Hast du inzwischen einen neueren Code erzeugt?',
          (403, _) => 'Bestätigen ging nicht: die Sicherheitsabfrage ist abgelaufen. Bitte nochmals versuchen.',
          (404, _) => 'Für dein Konto ist kein Wiederherstellungscode hinterlegt.',
          (429, _) => 'Zu viele Versuche auf diesem Gerät. Bitte in einer Stunde nochmals.',
          _ => 'Bestätigen ging nicht (Fehler ${e.status}). Bitte später nochmals versuchen.',
        });
      }
    }
    _anfrageStand(EigeneAnfrage.bestaetigt, null);
    _hinweisen('Dieses Gerät ist jetzt bestätigt. Dein Verlauf wird übertragen, soweit er noch vorhanden ist.');
    _syncPlanen(const Duration(seconds: 1));
  }

  bool _kuerzlich(Object? ts) {
    final t = ts == null ? null : DateTime.tryParse('$ts');
    return t == null || DateTime.now().difference(t) < const Duration(days: _aktivTage);
  }

  // ── Meine Geraete (von Hand, wie die PWA) ──

  /// Dieses Geraet wurde auf einem anderen entfernt (`POST /api/devices` → `revoked`):
  /// Direktnachrichten werden nicht mehr fuer es verschluesselt.
  var entfernt = false;

  /// „Gerät entfernen“: `DELETE /api/devices/:id` (nur eigene, nicht dieses Geraet
  /// und nicht das Verlauf-Postfach). Der Server setzt `revoked_at`, loescht die
  /// Push-Abos des Geraets und meldet es auf `keys/<uid>`; danach verschluesselt
  /// niemand mehr fuer dieses Geraet.
  Future<void> geraetEntfernen(EigenesGeraet g) async {
    final u = _u;
    if (u == null) throw StateError('Noch nicht verbunden.');
    if (g.diesesGeraet || g.deviceId == u.geraetId || g.verlaufPostfach) {
      throw UebertragungAbgelehnt('Dieses Gerät lässt sich hier nicht entfernen. Zum Entfernen bitte abmelden.');
    }
    // Hat das entfernte Geraet den Wiederherstellungscode erzeugt, loescht der Server ihn nur, wenn ein bestaetigtes
    // Geraet das Entfernen unterschreibt (blosses Login reicht nicht). Geht das nicht, wird trotzdem entfernt.
    Map<String, dynamic>? beleg;
    final uid = u.eigeneId;
    if (uid != null && _sig != null && codeStand?.vorhanden == true && codeStand?.kannErzeugen == true) {
      try {
        final ch = await u.api.json('POST', '/api/recovery/challenge', {'deviceId': u.geraetId, 'purpose': 'remove'});
        if (ch is Map && ch['nonce'] is String) {
          final text = wh.entfernenText(userId: uid, byDeviceId: u.geraetId, deviceId: g.deviceId, nonce: ch['nonce'] as String);
          beleg = {'byDeviceId': u.geraetId, 'nonce': ch['nonce'], 'signature': b64(_sig!.signieren(utf8.encode(text))), 'sigFormat': 'p1363'};
        }
      } on ApiFehler catch (_) {
        // aelterer Server, nicht (mehr) bestaetigt, zu viele Versuche: ohne Beleg entfernen, der Code bleibt
      }
    }
    final r = await u.api.json('DELETE', '/api/devices/${Uri.encodeComponent(g.deviceId)}', beleg);
    _schluesselCache.clear();
    final code = r is Map ? r['recoveryCode'] : null;
    if (code == 'deleted' || code == 'kept') {
      final m = wh.codeMeldung(code == 'deleted' ? 'removed' : 'kept');
      if (m != null) _hinweisen('${m.titel}. ${m.text}');
      await codeStandLaden().then((_) {}, onError: (Object _) {});
    }
  }

  /// Eigene angemeldete Geraete (`GET /api/link/devices`), dieses zuerst.
  Future<List<EigenesGeraet>> eigeneGeraete() async {
    final u = _u;
    if (u == null) throw StateError('Noch nicht verbunden.');
    return geraeteAus(await u.api.json('GET', '/api/link/devices'), meineId: u.geraetId);
  }

  /// „Verlauf übertragen“ (PWA `backfillToDevice`): allen hier lesbaren
  /// DM-Verlauf fuer [g] neu verschluesseln und hochladen, auch wenn der
  /// automatische Abgleich ihn schon geschickt hat (der Server legt jede
  /// Nachricht nur einmal ab). -> Anzahl abgelegter Nachrichten.
  /// Wirft [UebertragungAbgelehnt], wenn der Schluessel des Geraets sich
  /// geaendert hat oder (noch) nicht bestaetigt ist.
  Future<int> verlaufUebertragen(EigenesGeraet g) async {
    if (_u?.eigeneId == null || _ecdh == null) throw StateError('Noch nicht verbunden.');
    if (g.diesesGeraet || g.verlaufPostfach) throw UebertragungAbgelehnt('Dieses Gerät hat keinen Verlauf zu bekommen.');
    return _nachschieben(nur: (deviceId: g.deviceId, pubkey: g.pubkey), vonHand: true);
  }

  /// Lesbaren DM-Verlauf fuer eigene andere und fremde Geraete neu
  /// verschluesseln (`autoBackfillDevices`). Wasserzeichen je Gespraech,
  /// Geraet und Schluessel verhindern doppelte Arbeit. [vonHand]: nur das
  /// eigene Geraet [nur], ohne Wasserzeichen und Alter, Fehler werfen.
  /// -> Anzahl abgelegter Nachrichten.
  Future<int> _nachschieben({ZielGeraet? nur, String? fp, bool vonHand = false}) async {
    final u = _u!;
    final ich = u.eigeneId;
    if (ich == null) return 0;
    var abgelegt = 0;
    Map<String, dynamic> wz;
    try {
      final t = await ablage.lesen(_wasserDatei);
      wz = t == null ? {} : Map<String, dynamic>.from(jsonDecode(t) as Map);
    } catch (_) {
      wz = {};
    }
    var geaendert = false;
    final meine = <({String deviceId, String pubkey, String owner})>[];
    try {
      final r = await u.api.json('GET', '/api/link/devices');
      for (final d in (r is Map && r['devices'] is List ? r['devices'] as List : const [])) {
        if (d is Map && d['pubkey'] is String && d['deviceId'] != u.geraetId && (vonHand || _kuerzlich(d['lastSeen']))) {
          meine.add((deviceId: '${d['deviceId']}', pubkey: d['pubkey'] as String, owner: ich));
        }
      }
    } catch (e) {
      if (vonHand) rethrow;
      Protokoll.schreiben('Messenger: eigene Geräte', e);
    }
    if (vonHand && !meine.any((t) => t.deviceId == nur?.deviceId && t.pubkey == nur?.pubkey)) {
      throw UebertragungAbgelehnt('Das Gerät ist nicht mehr angemeldet oder hat einen neuen Schlüssel. Bitte Liste neu laden.');
    }
    var geprueft = false;
    for (final g in u.gespraeche().where((g) => g.istDm).toList()) {
      final peer = g.partner(ich);
      final fremde = <({String deviceId, String pubkey, String owner})>[];
      if (peer != null && !vonHand) {
        try {
          final r = await u.api.json('GET', '/api/keys/${Uri.encodeComponent(peer)}');
          for (final k in (r is Map && r['keys'] is List ? r['keys'] as List : const [])) {
            if (k is Map && k['pubkey'] is String && k['revoked_at'] == null && _kuerzlich(k['last_seen'])) {
              fremde.add((deviceId: '${k['device_id']}', pubkey: k['pubkey'] as String, owner: peer));
            }
          }
        } catch (_) {}
      }
      final ziele = [
        for (final t in [...meine, ...fremde])
          if (!t.deviceId.startsWith('hist-') && (nur == null || (t.deviceId == nur.deviceId && t.pubkey == nur.pubkey))) t,
      ];
      if (ziele.isEmpty) continue;
      final lesbar = <({int id, String senderId, Object? createdAt, String klar})>[];
      try {
        final r = await u.api.json('GET', '/api/history/${Uri.encodeComponent(g.id)}?limit=1000');
        for (final m in (r is Map && r['messages'] is List ? r['messages'] as List : const [])) {
          if (m is! Map || m['ciphertext'] == null || m['id'] == null) continue;
          final k = dmEntschluesseln(m['ciphertext'], _ecdh!, u.geraetId);
          if (k != null) lesbar.add((id: (m['id'] as num).toInt(), senderId: '${m['sender_id']}', createdAt: m['created_at'], klar: k));
        }
      } catch (e) {
        if (vonHand) rethrow;
        Protokoll.schreiben('Messenger: Verlauf fürs Nachschieben', e);
        continue;
      }
      if (lesbar.isEmpty) continue;
      final maxId = lesbar.map((m) => m.id).reduce((a, b) => a > b ? a : b);
      for (final d in ziele) {
        final pk = d.pubkey;
        final key = '${g.id}:${d.deviceId}:${pk.substring(pk.length > 16 ? pk.length - 16 : 0)}';
        if (!vonHand && ((wz[key] as num?) ?? 0) >= maxId) continue;
        if (!vonHand || !geprueft) {
          if (!await _schluesselUnveraendert(d, fp)) {
            if (vonHand) throw UebertragungAbgelehnt('Der Schlüssel des Zielgeräts hat sich geändert. Bitte Liste neu laden.');
            continue;
          }
          geprueft = true;
        }
        final eintraege = <Map<String, dynamic>>[];
        for (final m in lesbar) {
          try {
            eintraege.add({
              'convId': g.id,
              'origMsgId': m.id,
              'senderId': m.senderId,
              'createdAt': m.createdAt,
              'ciphertext': dmVerschluesseln(m.klar, [(deviceId: d.deviceId, pubkey: pk)]),
            });
          } catch (_) {}
        }
        if (eintraege.isEmpty) continue;
        try {
          // in Teilen zu 200 wie die PWA
          for (var i = 0; i < eintraege.length; i += 200) {
            final teil = eintraege.sublist(i, i + 200 > eintraege.length ? eintraege.length : i + 200);
            final r = await u.api.json('POST', '/api/link/backfill', {'targetDeviceId': d.deviceId, 'targetPubkey': pk, 'entries': teil});
            abgelegt += r is Map && r['stored'] is num ? (r['stored'] as num).toInt() : teil.length;
          }
          wz[key] = maxId;
          geaendert = true;
        } catch (e) {
          if (vonHand) {
            if (geaendert) await ablage.schreiben(_wasserDatei, jsonEncode(wz));
            // 403: Schluessel des Zielgeraets (noch) nicht bestaetigt
            if (e is ApiFehler && e.status == 403) {
              throw UebertragungAbgelehnt('Das Gerät ist noch nicht bestätigt. Erst die Verlaufsanfrage des Geräts bestätigen.');
            }
            rethrow;
          }
          Protokoll.schreiben('Messenger: Verlauf nachschieben', e);
        }
      }
    }
    if (geaendert) await ablage.schreiben(_wasserDatei, jsonEncode(wz));
    return abgelegt;
  }

  /// Direkt vor dem Verschluesseln: aktueller Schluessel des Zielgeraets noch
  /// derselbe (und bei Bestaetigung derselbe Fingerabdruck)?
  Future<bool> _schluesselUnveraendert(({String deviceId, String pubkey, String owner}) d, String? fp) async {
    try {
      final r = await _u!.api.json('GET', '/api/keys/${Uri.encodeComponent(d.owner)}');
      final l = [
        for (final k in (r is Map && r['keys'] is List ? r['keys'] as List : const []))
          if (k is Map && k['device_id'] == d.deviceId && k['revoked_at'] == null) k,
      ];
      final aktuell = l.isEmpty ? null : l.last['pubkey'];
      if (aktuell != d.pubkey) return false;
      if (fp != null && fingerabdruck(aktuell as String) != fp) return false;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _syncIntervall?.cancel();
    super.dispose();
  }
}
