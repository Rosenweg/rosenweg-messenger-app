// SPDX-License-Identifier: GPL-3.0-or-later
/// Der Messenger als eine Stelle: Zugang, message-store, MQTT, lokaler
/// Speicher. Ablauf wie PWA (boot → token → MQTT → Verlauf) und Kotlin-App
/// (MessengerVerbindung.kt: Verbinden, Nachholen, Ausgang, Erneuern):
///
///  1. letzten Stand aus dem Speicher zeigen (local-first),
///  2. Konto (Messenger-Token) → Gespraeche → MQTT-JWT (`/api/token`),
///  3. MQTT verbinden, Presence, Abos (Topics.abos),
///  4. Verlauf nachholen (`since` bzw. neueste Seite), Ausgang senden,
///  5. kurz vor Ablauf von JWT oder Konto neu verbinden; verloren →
///     2, 4, 8 … 60 s.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart' show Protokoll, NichtAngemeldet;

import 'e2e/krypto.dart' show bytesEntschluesseln, bytesVerschluesseln, medienAusKlartext, medienKlartext;
import 'erweiterungen.dart';
import 'mqtt/transport.dart';
import 'protokoll.dart';
import 'speicher.dart';
import 'store_api.dart';
import 'zugang.dart';

enum DienstStand {
  /// noch nichts versucht
  start,

  /// verbinde gerade
  verbinde,

  /// MQTT live
  live,

  /// keine Verbindung, neuer Versuch folgt
  getrennt,

  /// Server/Broker lehnt ab: angehalten bis „Neu verbinden“
  abgelehnt,

  /// kein Zugang (niemand am geteilten Telefon, nicht angemeldet)
  keinZugang,

  /// Zugang widerrufen: Daten geloescht
  widerrufen,
}

/// Offener Alarm/Hinweis fuer die Oberflaeche.
class Meldung {
  const Meldung(this.gespraech, this.nachricht, this.absender);
  final Gespraech gespraech;
  final Nachricht nachricht;
  final String absender;
}

class MessengerDienst extends ChangeNotifier {
  MessengerDienst({
    required this.zugang,
    required this.api,
    required this.transport,
    required this.speicher,
    required this.geraetId,
    this.hinweise = const StilleHinweise(),
    this.dm = const OhneDm(),
    this.zustellung = const [],
    this.mqttAdresse = MqttVerbindungsDaten.standardAdresse,
    this.kennungVorsilbe = 'app',
    this.onWiderrufen,
    this.notfallWiederholung = const Duration(minutes: 2),
    this.notfallSelbstWiederholen = true,
    this.notfallBekannt,
  });

  final MessengerZugang zugang;
  final StoreApi api;
  final MessengerTransport transport;
  final NachrichtenSpeicher speicher;
  final Future<String> Function() geraetId;
  final Hinweise hinweise;
  final DmVerschluesselung dm;

  /// Push-Dienste (FCM), Stufe 1c.
  final List<Zustellung> zustellung;
  final String mqttAdresse;
  final String kennungVorsilbe;

  /// Zugang widerrufen (401): die App meldet sich ab (Daten sind schon weg).
  final Future<void> Function()? onWiderrufen;

  /// Notfall-Alarm wiederholen, bis bestaetigt (2 min wie die Erinnerungen
  /// des Servers).
  final Duration notfallWiederholung;

  /// false auf Android: dort wiederholt der Alarm in Kotlin ueber den
  /// AlarmManager (auch ohne laufende App), nicht dieser Timer.
  final bool notfallSelbstWiederholen;

  /// Schon bestaetigt oder entwarnt (Android: „Verstanden“ auf dem Vollbild,
  /// Bestaetigung noch in der Warteschlange)? Dann kein Fenster mehr.
  final Future<bool> Function(Gespraech g, Nachricht n)? notfallBekannt;

  DienstStand stand = DienstStand.start;

  /// Satz fuer die Person bei [DienstStand.abgelehnt]/[keinZugang]/[getrennt].
  String? grund;
  MessengerKonto? konto;
  bool krise = false;

  /// Offener Notfall (rotes Fenster bis „Verstanden“).
  Meldung? notfall;

  /// Ankuendigung (Fenster mit „OK“).
  Meldung? ankuendigung;

  /// Online-Stand je Person (`presence/<uid>`).
  final presence = <String, ({bool online, DateTime zeit})>{};

  /// Wer tippt gerade: convId → Personen.
  final tippen = <String, Set<String>>{};
  final _tippTimer = <String, Timer>{};

  String? _aktiv;
  var _sichtbar = true;
  var _versuch = 0;
  var _brokerAbgelehnt = 0;
  var _kontoNeu = false;
  var _zu = false;
  var _verbindetGerade = false;
  Timer? _wieder;
  Timer? _erneuern;
  Timer? _inboxTimer;
  Timer? _resync;
  Timer? _gelesenTimer;
  Timer? _notfallTimer;
  StreamSubscription<MqttEingang>? _eingangAbo;
  StreamSubscription<void>? _verlorenAbo;
  final _geladen = <String>{};

  String? get eigeneId => konto?.userId ?? speicher.person;
  bool get istAdmin => konto?.istAdmin ?? false;
  bool get dmMoeglich => dm.kann;
  String? get aktiv => _aktiv;

  // ── Start und Verbindung ──

  /// Letzten Stand zeigen, dann verbinden.
  Future<void> starten() async {
    _zu = false;
    _eingangAbo ??= transport.eingang.listen(_eingang);
    _verlorenAbo ??= transport.verloren.listen((_) => _verloren());
    final p = zugang.bekannt?.userId ?? await speicher.gespeichertePerson();
    if (p != null) {
      await speicher.laden(p);
      await speicher.alleLaden();
      notifyListeners();
    }
    await _verbinden();
  }

  /// Knopf „Neu verbinden“ (auch nach Ablehnung) und App wieder im Vordergrund.
  Future<void> neuVerbinden({bool erzwingen = false}) async {
    if (_zu) return;
    if (!erzwingen && (stand == DienstStand.live || _verbindetGerade)) return;
    _versuch = 0;
    if (stand == DienstStand.abgelehnt) {
      // von Hand nach einer Ablehnung: neu zaehlen, frischen Zugang holen
      _kontoNeu = true;
      _brokerAbgelehnt = 0;
    }
    _wieder?.cancel();
    await _verbinden();
  }

  void _setzen(DienstStand s, [String? g]) {
    stand = s;
    grund = g;
    notifyListeners();
  }

  Future<void> _verbinden() async {
    if (_zu || _verbindetGerade) return;
    _verbindetGerade = true;
    _wieder?.cancel();
    _erneuern?.cancel();
    if (stand != DienstStand.live) _setzen(DienstStand.verbinde);
    try {
      final k = await zugang.holen(erzwingen: _kontoNeu);
      _kontoNeu = false;
      konto = k;
      if (speicher.person != k.userId) {
        await speicher.laden(k.userId);
        await speicher.alleLaden();
      }
      speicher.gespraecheSetzen(await api.gespraeche());
      notifyListeners();
      unawaited(_verzeichnisLaden());
      final id = await geraetId();
      final m = await api.mqttToken(id);
      await transport.trennen();
      await transport.verbinden(MqttVerbindungsDaten(
        adresse: mqttAdresse,
        kennung: '${kennungVorsilbe}_$id',
        benutzer: m.benutzer,
        passwort: m.passwort,
        willTopic: Topics.presence(k.userId),
        willText: presenceNutzlast(false),
      ));
      _versuch = 0;
      _brokerAbgelehnt = 0;
      transport.senden(Topics.presence(k.userId), presenceNutzlast(true), behalten: true);
      transport.abonnieren(Topics.abos(k.userId, speicher.gespraeche));
      _setzen(DienstStand.live);
      // Neues JWT kurz vor Ablauf (bzw. vor Ablauf des Kontos) → neu verbinden
      final bisToken = m.gilt - const Duration(minutes: 2);
      final bisKonto = k.gueltigBis.difference(DateTime.now()) - k.erneuernVor;
      var bis = bisToken < bisKonto ? bisToken : bisKonto;
      if (bis < const Duration(minutes: 1)) bis = const Duration(minutes: 1);
      _erneuern = Timer(bis, () => neuVerbinden(erzwingen: true));
      _verbindetGerade = false;
      unawaited(_nachVerbindung(k, id));
    } on ZugangWiderrufen {
      _verbindetGerade = false;
      await _widerrufen();
    } on ZugangAbgelehnt catch (e) {
      _verbindetGerade = false;
      _setzen(DienstStand.abgelehnt, '$e');
    } on KeinZugang catch (e) {
      _verbindetGerade = false;
      _setzen(DienstStand.keinZugang, e.text);
    } on NichtAngemeldet catch (e) {
      _verbindetGerade = false;
      _setzen(DienstStand.keinZugang, '$e');
    } on StoreAbgelehnt catch (e) {
      _verbindetGerade = false;
      _kontoNeu = true;
      if (zugang.geteilt) {
        _spaeter('$e');
      } else {
        // eigenes Geraet: sofort aufhoeren (Kotlin markiereAbgelehnt)
        _setzen(DienstStand.abgelehnt, '$e');
      }
    } on MqttAbgelehnt catch (e) {
      _verbindetGerade = false;
      _kontoNeu = true;
      _brokerAbgelehnt++;
      Protokoll.schreiben('Messenger: $e');
      if (_brokerAbgelehnt >= 2 && !zugang.geteilt) {
        _setzen(DienstStand.abgelehnt, 'Der Messenger-Server lehnt die Verbindung ab.');
      } else {
        _spaeter('Verbindung abgelehnt');
      }
    } catch (e) {
      _verbindetGerade = false;
      Protokoll.schreiben('Messenger: Verbindung ging nicht', e);
      _spaeter('Keine Verbindung zum Rosenweg.');
    }
  }

  void _spaeter(String g) {
    if (_zu) return;
    _setzen(DienstStand.getrennt, g);
    _versuch++;
    final s = min(60, 2 << min(_versuch - 1, 5)); // 2, 4, 8, 16, 32, 60 s
    _wieder?.cancel();
    _wieder = Timer(Duration(seconds: s), _verbinden);
  }

  void _verloren() {
    if (_zu) return;
    _erneuern?.cancel();
    _spaeter('Verbindung verloren – verbinde neu …');
  }

  Future<void> _nachVerbindung(MessengerKonto k, String id) async {
    try {
      await dm.bereit(DmUmfeld(
        api: api,
        geraetId: id,
        eigeneIdLesen: () => eigeneId,
        gespraeche: () => speicher.gespraeche,
        neuLesbar: () => unawaited(_neuEntschluesseln()),
      ));
    } catch (e) {
      Protokoll.schreiben('Messenger: Geräteschlüssel', e);
    }
    for (final z in zustellung) {
      unawaited(z.verbunden(api, id).catchError((Object e) => Protokoll.schreiben('Messenger: Zustellung anmelden', e)));
    }
    await _nachholen();
    await _ausgangSenden();
    _gelesenMelden();
  }

  Future<void> _verzeichnisLaden() async {
    try {
      speicher.personenSetzen(await api.verzeichnis());
      notifyListeners();
    } catch (e) {
      Protokoll.schreiben('Messenger: Verzeichnis', e);
    }
  }

  /// Verlauf vom Server (Quelle der Wahrheit): je Gespraech ab der bekannten
  /// Server-ID vorwaerts, sonst die neueste Seite (Erstimport).
  Future<void> _nachholen() async {
    for (final g in speicher.gespraeche) {
      if (_zu) return;
      try {
        final ab = speicher.letzteServerId(g.id);
        if (ab == 0) {
          final s = await api.verlauf(g.id);
          speicher.mehrSetzen(g.id, s.mehr);
          await _aufnehmenVerlauf(g, s.nachrichten);
        } else {
          var seiten = 0;
          while (seiten++ < 20) {
            final s = await api.verlauf(g.id, seit: speicher.letzteServerId(g.id), limit: 500);
            await _aufnehmenVerlauf(g, s.nachrichten);
            if (s.nachrichten.length < 500) break;
          }
        }
      } catch (e) {
        Protokoll.schreiben('Messenger: Verlauf ${g.id}', e);
      }
    }
    notifyListeners();
  }

  Future<void> _aufnehmenVerlauf(Gespraech g, List<Nachricht> liste) async {
    final ich = eigeneId;
    for (final n in liste) {
      if (n.chiffrat != null && n.text == null && !n.geloescht) await _entschluesseln(g, n);
      final r = await speicher.aufnehmen(n, ausVerlauf: true);
      final x = r.nachricht;
      if (x.senderId == ich || x.geloescht) continue;
      _quittieren(g, x);
      // Notfall auch ueber den Verlauf: frisch, fremd, noch nicht bestaetigt
      if (r.neu && x.gemeldet < 2 && DateTime.now().difference(x.zeit) < const Duration(minutes: 10) && x.alarmiert) {
        unawaited(_notfallAusloesen(g, x));
      }
      if (n.zeit.isAfter(g.aktualisiert)) g.aktualisiert = n.zeit;
    }
  }

  /// DM-Klartext setzen; Medien stecken im Klartext (`RWMEDIA1|…`).
  Future<bool> _entschluesseln(Gespraech g, Nachricht n) async {
    String? t;
    try {
      t = await dm.entschluesseln(g, n);
    } catch (e) {
      t = null;
    }
    if (t == null) return false;
    final m = medienAusKlartext(t);
    if (m != null) {
      n.text = m.text;
      n.medien = m.medien;
    } else {
      n.text = t;
    }
    return true;
  }

  /// Verlauf von einem anderen Geraet ist da: Unlesbares nochmals versuchen.
  Future<void> _neuEntschluesseln() async {
    var etwas = false;
    for (final g in speicher.gespraeche.where((g) => g.istDm).toList()) {
      for (final n in await speicher.nachrichten(g.id)) {
        if (n.chiffrat != null && n.text == null && !n.geloescht && await _entschluesseln(g, n)) {
          etwas = true;
          await speicher.aendern(g.id, n.clientMsgId, (_) {});
        }
      }
    }
    if (etwas) {
      speicher.gespraechGeaendert();
      notifyListeners();
    }
  }

  /// Ist die DM fuer dieses Geraet nicht lesbar?
  bool unlesbar(Nachricht n) => n.chiffrat != null && n.text == null && n.medien == null && !n.geloescht;

  Future<void> _ausgangSenden() async {
    for (final n in await speicher.ausstehende()) {
      final g = speicher.gespraech(n.convId);
      if (g == null || !_veroeffentlichen(g, n)) return;
      n.ausstehend = false;
    }
    await speicher.sichern();
    notifyListeners();
  }

  // ── Eingang ──

  void _eingang(MqttEingang e) {
    Object? j;
    try {
      j = jsonDecode(e.text);
    } catch (_) {
      return;
    }
    if (j is! Map<String, dynamic>) return;
    final t = e.topic;
    final ich = eigeneId;
    if (t == krisenTopic) {
      krise = j['active'] == true;
      hinweise.krise(krise);
      notifyListeners();
    } else if (ich != null && t == Topics.inbox(ich)) {
      _inbox(j);
    } else if (ich != null && t == Topics.schluessel(ich)) {
      dm.schluesselGeaendert();
    } else if (t.startsWith('presence/')) {
      final uid = t.substring(9);
      if (uid.isNotEmpty) {
        presence[uid] = (online: j['online'] == true, zeit: zeitAus(j['ts']));
        notifyListeners();
      }
    } else if (t.startsWith('typing/')) {
      _tippen(t.substring(7), j);
    } else if (t.startsWith('receipt/')) {
      unawaited(_quittung(t, j));
    } else if (t.startsWith('control/')) {
      unawaited(_control(t.substring(8), j));
    } else {
      unawaited(_nachricht(t, j));
    }
  }

  void _inbox(Map<String, dynamic> j) {
    final ev = inboxEreignis(j);
    if (ev == null) return;
    switch (ev.art) {
      case InboxArt.gelesen:
        final g = ev.convId == null ? null : speicher.gespraech(ev.convId!);
        if (g != null && g.ungelesen != 0) {
          g.ungelesen = 0;
          speicher.gespraechGeaendert();
          _ungelesenMelden();
          notifyListeners();
        }
      case InboxArt.verlaufsAnfrage:
      case InboxArt.verlaufsEntscheid:
      case InboxArt.code:
        dm.inbox(ev.art, j);
      case InboxArt.gespraeche:
        // Chat-Liste geaendert: neues Token (traegt die Topics), Liste, neu verbinden
        _inboxTimer?.cancel();
        _inboxTimer = Timer(const Duration(milliseconds: 1500), () => neuVerbinden(erzwingen: true));
    }
  }

  void _tippen(String convId, Map<String, dynamic> j) {
    final uid = j['userId'] == null ? null : '${j['userId']}';
    if (uid == null || uid == eigeneId) return;
    final k = '$convId|$uid';
    _tippTimer.remove(k)?.cancel();
    final menge = tippen[convId] ??= {};
    if (j['typing'] == true) {
      menge.add(uid);
      _tippTimer[k] = Timer(const Duration(seconds: 4), () {
        tippen[convId]?.remove(uid);
        notifyListeners();
      });
    } else {
      menge.remove(uid);
    }
    notifyListeners();
  }

  Future<void> _quittung(String topic, Map<String, dynamic> j) async {
    final q = quittungLive(topic, j);
    if (q == null) return;
    if (q.userId == eigeneId) {
      // eigene Lesebestaetigung, auch von einem anderen Geraet: der Notfall ist hier erledigt
      final m = notfall;
      if (q.gelesen && m != null && m.gespraech.id == q.convId && m.nachricht.clientMsgId == q.clientMsgId) {
        _notfallTimer?.cancel();
        notfall = null;
        m.nachricht.gemeldet = 2;
        hinweise.notfallBestaetigt(q.convId);
        notifyListeners();
      }
      return;
    }
    final n = await speicher.finden(q.convId, q.clientMsgId);
    if (n == null || n.senderId != eigeneId) return;
    final r = n.quittung ??= Quittung(von: speicher.gespraech(q.convId)?.andere);
    if (!r.live(q.userId, gelesen: q.gelesen)) return;
    await speicher.aendern(q.convId, q.clientMsgId, (_) {});
    notifyListeners();
    if (r.unsicher && r.stufe != Haekchen.gelesen) {
      _resync?.cancel();
      _resync = Timer(const Duration(seconds: 2), () => _quittungenNachladen(q.convId));
    }
  }

  /// Haekchen-Zahlen eigener Nachrichten neu vom Server (PWA resyncReceipts).
  Future<void> _quittungenNachladen(String convId) async {
    if (convId != _aktiv) return;
    final ids = [
      for (final n in speicher.geladen(convId))
        if (n.senderId == eigeneId && n.serverId != null && n.quittung?.stufe != Haekchen.gelesen) n.serverId!
    ];
    if (ids.isEmpty) return;
    try {
      final s = await api.verlauf(convId, seit: ids.reduce(min) - 1, limit: 500);
      for (final m in s.nachrichten) {
        if (m.quittung != null) await speicher.aufnehmen(m, ausVerlauf: true);
      }
      notifyListeners();
    } catch (e) {
      Protokoll.schreiben('Messenger: Haekchen nachladen', e);
    }
  }

  Future<void> _control(String convId, Map<String, dynamic> j) async {
    final ev = ControlEreignis.aus(j);
    switch (ev) {
      case null:
        return;
      case ReaktionEreignis(:final clientMsgId, :final userId, :final emoji, :final hinzu):
        await speicher.aendern(convId, clientMsgId, (n) => n.reaktion(userId, emoji, hinzu: hinzu));
      case LoeschEreignis(:final clientMsgId):
        await speicher.aendern(convId, clientMsgId, _geloescht);
      case BearbeitEreignis(:final clientMsgId, :final text, :final zeit):
        await speicher.aendern(convId, clientMsgId, (n) {
          if (n.geloescht) return;
          n.text = text;
          n.bearbeitet = zeit;
        });
      case GruppenEreignis():
        try {
          speicher.gespraecheSetzen(await api.gespraeche());
        } catch (e) {
          Protokoll.schreiben('Messenger: Gespraeche neu', e);
        }
    }
    notifyListeners();
  }

  static void _geloescht(Nachricht n) {
    n.geloescht = true;
    n.text = null;
    n.chiffrat = null;
    n.medien = null;
    n.reaktionen.clear();
  }

  Future<void> _nachricht(String topic, Map<String, dynamic> j) async {
    final n = nachrichtLive(topic, j);
    if (n == null) return;
    final g = speicher.gespraech(n.convId);
    if (g == null) return;
    final ich = eigeneId;
    final eigen = n.senderId == ich;
    if (eigen) {
      // Eigenes Echo = beim Server angekommen (✓); auch von einem anderen Geraet
      n.quittung = Quittung(von: g.andere, gespeichert: true);
    }
    // DM: auch das Echo eines anderen eigenen Geraets hat nur Chiffrat
    if (n.chiffrat != null && n.text == null && (await speicher.finden(n.convId, n.clientMsgId))?.text == null) {
      await _entschluesseln(g, n);
    }
    final r = await speicher.aufnehmen(n);
    if (n.zeit.isAfter(g.aktualisiert)) g.aktualisiert = n.zeit;
    if (!r.neu || eigen) {
      speicher.gespraechGeaendert();
      notifyListeners();
      return;
    }
    final x = r.nachricht;
    final offen = _aktiv == g.id && _sichtbar;
    if (!offen) g.ungelesen++;
    speicher.gespraechGeaendert();
    _quittieren(g, x);
    final absender = name(x.senderId);
    if (!x.entwarnung) hinweise.neueNachricht(g, x, absender, imOffenenChat: offen);
    _ungelesenMelden();
    if (g.istKanal || x.prioritaet == 'emergency') {
      if (x.istEntwarnungImNotfall) {
        _notfallTimer?.cancel();
        notfall = null;
        hinweise.entwarnung();
      } else if (x.alarmiert) {
        unawaited(_notfallAusloesen(g, x));
      } else {
        ankuendigung = Meldung(g, x, absender);
        hinweise.ankuendigung(g, x, absender);
      }
    }
    notifyListeners();
  }

  Future<void> _notfallAusloesen(Gespraech g, Nachricht n) async {
    final bekannt = notfallBekannt;
    if (bekannt != null) {
      var ja = false;
      try {
        ja = await bekannt(g, n);
      } catch (_) {}
      if (ja) return;
    }
    final absender = name(n.senderId);
    notfall = Meldung(g, n, absender);
    hinweise.notfall(g, n, absender);
    _notfallTimer?.cancel();
    if (!notfallSelbstWiederholen) {
      notifyListeners();
      return;
    }
    _notfallTimer = Timer.periodic(notfallWiederholung, (_) {
      final m = notfall;
      if (m == null) {
        _notfallTimer?.cancel();
        return;
      }
      hinweise.notfall(m.gespraech, m.nachricht, m.absender);
    });
    notifyListeners();
  }

  /// „Verstanden“: Lesebestaetigung an den Absender (das IST die Bestaetigung).
  void notfallBestaetigen() {
    final m = notfall;
    _notfallTimer?.cancel();
    notfall = null;
    if (m != null) {
      _melden(m.gespraech, m.nachricht, gelesen: true);
      hinweise.notfallBestaetigt(m.gespraech.id);
    }
    notifyListeners();
  }

  /// „Verstanden“ ausserhalb der App (Android-Vollbild): Lesebestaetigung fuer
  /// die Nachricht ([clientMsgId] aus MQTT oder [serverId] aus FCM) senden und
  /// ein offenes Fenster schliessen. true = gesendet oder nichts mehr zu tun;
  /// false = spaeter nochmals (nicht verbunden).
  Future<bool> notfallQuittieren(String convId, {String? clientMsgId, int? serverId}) async {
    if (!transport.verbunden || eigeneId == null) return false;
    final g = speicher.gespraech(convId);
    if (g == null) return true; // kein Mitglied mehr
    Nachricht? n;
    if (clientMsgId != null) n = await speicher.finden(convId, clientMsgId);
    if (n == null && serverId != null) {
      for (final x in speicher.geladen(convId)) {
        if (x.serverId == serverId) n = x;
      }
      if (n == null) {
        try {
          final s = await api.verlauf(convId, seit: max(0, serverId - 1), limit: 5);
          for (final x in s.nachrichten) {
            if (x.serverId == serverId) n = x;
          }
        } catch (e) {
          Protokoll.schreiben('Messenger: Notfall-Nachricht holen', e);
          return false;
        }
      }
    }
    final m = notfall;
    if (n == null && clientMsgId == null && serverId == null && m != null && m.gespraech.id == convId) n = m.nachricht;
    if (n == null) return true; // geloescht oder unbekannt: nichts zu bestaetigen
    if (m != null && m.gespraech.id == convId && (m.nachricht.clientMsgId == n.clientMsgId || clientMsgId == null)) {
      _notfallTimer?.cancel();
      notfall = null;
      notifyListeners();
    }
    return _melden(g, n, gelesen: true);
  }

  void ankuendigungGesehen() {
    ankuendigung = null;
    notifyListeners();
  }

  // ── Bestaetigungen ──

  /// Fremde Nachricht: `read`, wenn sie im offenen, sichtbaren Chat steht,
  /// sonst `delivered` – je Nachricht und Stufe nur einmal.
  void _quittieren(Gespraech g, Nachricht n) =>
      _melden(g, n, gelesen: _aktiv == g.id && _sichtbar && !n.alarmiert);

  /// true = gemeldet oder nichts zu melden; false = nicht verbunden.
  bool _melden(Gespraech g, Nachricht n, {required bool gelesen}) {
    final ich = eigeneId;
    if (ich == null) return false;
    if (n.senderId == ich || n.geloescht || n.clientMsgId.startsWith('l_')) return true;
    final stufe = gelesen ? 2 : 1;
    if (n.gemeldet >= stufe) return true;
    if (!transport.verbunden) return false; // ohne Verbindung nichts merken: spaeter nachholen
    if (transport.senden(Topics.quittung(g.id, ich), quittungsNutzlast(n.clientMsgId, gelesen: gelesen))) {
      n.gemeldet = stufe;
      unawaited(speicher.aendern(g.id, n.clientMsgId, (_) {}));
      return true;
    }
    return false;
  }

  void _gelesenMelden() {
    final id = _aktiv;
    if (id == null || !_sichtbar) return;
    final g = speicher.gespraech(id);
    if (g == null) return;
    for (final n in speicher.geladen(id)) {
      // Notfall bestaetigt nur „Verstanden“
      if (!(n.alarmiert && notfall?.nachricht.clientMsgId == n.clientMsgId)) _melden(g, n, gelesen: true);
    }
    // „als ungelesen markiert“ gilt bis zum naechsten Oeffnen
    final markiert = speicher.alsUngelesen.contains(id);
    if (markiert) speicher.ungelesenMarkieren(id, false);
    if (g.ungelesen != 0 || markiert) {
      g.ungelesen = 0;
      speicher.gespraechGeaendert();
      _ungelesenMelden();
      notifyListeners();
    }
    // Gelesen-Stand fuer die anderen Geraete nachziehen (gedaempft)
    _gelesenTimer?.cancel();
    _gelesenTimer = Timer(const Duration(milliseconds: 1500), () {
      api.gelesen(id).catchError((Object e) => Protokoll.schreiben('Messenger: gelesen', e));
    });
  }

  /// „Als gelesen markieren“ (Meldung): alle fremden Nachrichten des Chats
  /// gelesen melden, Zaehler auf 0, Stand fuer die anderen Geraete. Auch ohne
  /// offenen Chat. Notfaelle bleiben offen (die bestaetigt nur „Verstanden“).
  /// false = nicht verbunden (spaeter nochmals).
  Future<bool> gelesenMarkieren(String convId) async {
    final g = speicher.gespraech(convId);
    if (g == null) return true;
    if (!transport.verbunden) return false;
    for (final n in await speicher.nachrichten(convId)) {
      if (!n.alarmiert) _melden(g, n, gelesen: true);
    }
    if (g.ungelesen != 0) {
      g.ungelesen = 0;
      speicher.gespraechGeaendert();
      _ungelesenMelden();
      notifyListeners();
    }
    try {
      await api.gelesen(convId);
    } catch (e) {
      Protokoll.schreiben('Messenger: gelesen', e);
    }
    return true;
  }

  int get ungelesenGesamt => speicher.gespraeche.fold(0, (s, g) => s + g.ungelesen);
  void _ungelesenMelden() => hinweise.ungelesen(ungelesenGesamt);

  // ── Oberflaeche ──

  /// Gespraeche sortiert: zuletzt aktiv zuerst.
  List<Gespraech> get gespraeche {
    final l = speicher.gespraeche;
    DateTime zuletzt(Gespraech g) {
      final n = speicher.letzte(g.id)?.zeit;
      return n != null && n.isAfter(g.aktualisiert) ? n : g.aktualisiert;
    }

    l.sort((a, b) => zuletzt(b).compareTo(zuletzt(a)));
    return l;
  }

  List<Nachricht> nachrichten(String convId) => speicher.geladen(convId);

  /// Anzeigename einer Person (nie eine rohe ID).
  String name(String? userId) {
    if (userId == null || userId.isEmpty) return 'Unbekannt';
    if (userId == 'system') return 'Rosenweg';
    if (userId == eigeneId) return konto?.name ?? 'Du';
    return speicher.personen[userId]?.anzeige ?? 'Unbekannt';
  }

  /// Titel: DMs zeigen das Gegenueber.
  String titel(Gespraech g) {
    if (g.istDm) {
      final p = g.partner(eigeneId ?? '');
      final n = p == null ? null : speicher.personen[p]?.anzeige;
      return n ?? g.titel ?? 'Direktnachricht';
    }
    return g.titel ?? g.id;
  }

  /// Gespraech geoeffnet (null = keins). Laedt den Verlauf, meldet gelesen.
  Future<void> oeffnen(String? convId) async {
    _aktiv = convId;
    if (convId == null) return;
    await speicher.nachrichten(convId);
    if (_geladen.add(convId) && speicher.geladen(convId).isEmpty && transport.verbunden) {
      try {
        final s = await api.verlauf(convId);
        speicher.mehrSetzen(convId, s.mehr);
        final g = speicher.gespraech(convId);
        if (g != null) await _aufnehmenVerlauf(g, s.nachrichten);
      } catch (e) {
        Protokoll.schreiben('Messenger: Verlauf $convId', e);
      }
    }
    _gelesenMelden();
    notifyListeners();
  }

  /// App im Vordergrund/Hintergrund.
  void sichtbar(bool ja) {
    _sichtbar = ja;
    if (ja) {
      _gelesenMelden();
      if (stand == DienstStand.getrennt) unawaited(neuVerbinden());
    }
  }

  bool hatAeltere(String convId) => speicher.hatMehr(convId);

  /// „Ältere Nachrichten laden“ (`before=<kleinste id>`).
  Future<void> aeltereLaden(String convId) async {
    final ids = [for (final n in speicher.geladen(convId)) if (n.serverId != null) n.serverId!];
    final g = speicher.gespraech(convId);
    if (g == null) return;
    final s = ids.isEmpty ? await api.verlauf(convId) : await api.verlauf(convId, vor: ids.reduce(min));
    speicher.mehrSetzen(convId, s.mehr);
    await _aufnehmenVerlauf(g, s.nachrichten);
    notifyListeners();
  }

  // ── Aktionen ──

  bool _veroeffentlichen(Gespraech g, Nachricht n) {
    final ich = eigeneId;
    if (ich == null) return false;
    return transport.senden(
      Topics.senden(g.topicPrefix, ich),
      jsonEncode(sendeNutzlast(
        senderId: ich,
        clientMsgId: n.clientMsgId,
        zeit: n.zeit,
        text: g.istDm ? null : n.text,
        chiffrat: g.istDm ? n.chiffrat : null,
        antwort: n.antwort == null
            ? null
            // DM: der Server soll den zitierten Text nicht sehen
            : (g.istDm ? Antwort(clientMsgId: n.antwort!.clientMsgId, senderId: n.antwort!.senderId, vorschau: 'Antwort') : n.antwort),
        medien: g.istDm ? null : n.medien,
        prioritaet: n.prioritaet,
        entwarnung: n.entwarnung,
      )),
    );
  }

  /// Text senden (ohne Verbindung: in den Ausgang). [clientMsgId] fest
  /// (Antwort aus der Meldung): schon gesendet = nicht nochmals.
  Future<Nachricht> senden(String convId, String text, {Antwort? antwort, String? prioritaet, bool entwarnung = false, String? clientMsgId}) async {
    final g = speicher.gespraech(convId);
    final ich = eigeneId;
    final t = text.trim();
    if (g == null || ich == null || t.isEmpty) throw StateError('Senden nicht möglich');
    if (!g.kannSchreiben(istAdmin: istAdmin)) throw StateError('Hier dürfen nur bestimmte Personen schreiben.');
    if (clientMsgId != null) {
      final schon = await speicher.finden(convId, clientMsgId);
      if (schon != null) return schon;
    }
    final n = Nachricht(
      convId: convId,
      art: g.art,
      senderId: ich,
      clientMsgId: clientMsgId ?? neueClientMsgId(),
      zeit: DateTime.now(),
      text: t,
      antwort: antwort == null ? null : Antwort(clientMsgId: antwort.clientMsgId, senderId: antwort.senderId, vorschau: _kurz(antwort.vorschau, 120)),
      prioritaet: prioritaet,
      entwarnung: entwarnung,
      quittung: Quittung(von: g.andere),
      ausstehend: true,
    );
    if (g.istDm) n.chiffrat = await dm.verschluesseln(g, t);
    await speicher.aufnehmen(n);
    g.aktualisiert = n.zeit;
    if (_veroeffentlichen(g, n)) n.ausstehend = false;
    await speicher.aendern(convId, n.clientMsgId, (_) {});
    tippenSenden(convId, false);
    notifyListeners();
    return n;
  }

  /// Hoechstens 25 MB je Datei (wie die PWA).
  static const medienHoechstens = 25 * 1024 * 1024;

  final _medienCache = <String, Uint8List>{};
  var _medienCacheBytes = 0;

  /// Bild oder Datei senden. Gruppen: Klartext hochladen, Beschreibung lesbar
  /// in `media`. DMs: Bytes verschluesselt hochladen, Beschreibung samt
  /// Schluessel nur im Ende-zu-Ende-Text (`RWMEDIA1|…`). Braucht Verbindung.
  Future<Nachricht> medienSenden(String convId, {required String name, required Uint8List bytes, required String typ, String text = '', Antwort? antwort}) async {
    final g = speicher.gespraech(convId);
    final ich = eigeneId;
    if (g == null || ich == null) throw StateError('Senden nicht möglich');
    if (!g.kannSchreiben(istAdmin: istAdmin)) throw StateError('Hier dürfen nur bestimmte Personen schreiben.');
    if (bytes.length > medienHoechstens) throw StateError('Datei zu gross (höchstens 25 MB).');
    final art = typ.startsWith('image/') ? 'image' : 'file';
    final cap = text.trim();
    Map<String, dynamic> beschreibung;
    Map<String, dynamic>? chiffrat;
    if (g.istDm) {
      final v = await compute(bytesVerschluesseln, bytes);
      final id = await api.hochladen(convId, v.chiffrat, name: name, typ: typ, verschluesselt: true);
      beschreibung = {'mediaId': id, 'key': v.key, 'iv': v.iv, 'mime': typ, 'filename': name, 'size': bytes.length, 'mtype': art};
      chiffrat = await dm.verschluesseln(g, medienKlartext(cap, beschreibung));
    } else {
      final id = await api.hochladen(convId, bytes, name: name, typ: typ, verschluesselt: false);
      beschreibung = {'mediaId': id, 'mime': typ, 'filename': name, 'size': bytes.length, 'mtype': art};
    }
    _merken('${beschreibung['mediaId']}', bytes);
    final n = Nachricht(
      convId: convId,
      art: g.art,
      senderId: ich,
      clientMsgId: neueClientMsgId(),
      zeit: DateTime.now(),
      text: cap,
      chiffrat: chiffrat,
      medien: beschreibung,
      antwort: antwort == null ? null : Antwort(clientMsgId: antwort.clientMsgId, senderId: antwort.senderId, vorschau: _kurz(antwort.vorschau, 120)),
      quittung: Quittung(von: g.andere),
      ausstehend: true,
    );
    await speicher.aufnehmen(n);
    g.aktualisiert = n.zeit;
    if (_veroeffentlichen(g, n)) n.ausstehend = false;
    await speicher.aendern(convId, n.clientMsgId, (_) {});
    notifyListeners();
    return n;
  }

  void _merken(String id, Uint8List b) {
    if (b.length > 8 * 1024 * 1024) return;
    _medienCache[id] = b;
    _medienCacheBytes += b.length;
    while (_medienCacheBytes > 64 * 1024 * 1024 && _medienCache.isNotEmpty) {
      final k = _medienCache.keys.first;
      _medienCacheBytes -= _medienCache.remove(k)!.length;
    }
  }

  /// Bytes eines Anhangs (in DMs entschluesselt), im Speicher zwischengelagert.
  Future<Uint8List> medienLaden(Map<String, dynamic> m) async {
    final id = '${m['mediaId']}';
    final c = _medienCache[id];
    if (c != null) return c;
    var b = await api.herunterladen(id);
    final key = m['key'];
    final iv = m['iv'];
    if (key is String && iv is String) b = await compute(_medienAuf, (b, key, iv));
    _merken(id, b);
    return b;
  }

  static Uint8List _medienAuf((Uint8List, String, String) a) => bytesEntschluesseln(a.$1, a.$2, a.$3);

  /// Neuer Chat: DM mit einer Person oder Gruppe. Danach neues Token und neu
  /// verbinden (die Abos/ACL decken das neue Topic erst dann ab).
  Future<String?> neuerChat({required List<String> personen, String? titel}) async {
    final dmArt = titel == null;
    final g = await api.anlegen(art: dmArt ? 'dm' : 'group', mitglieder: personen, titel: titel);
    if (g == null) return null;
    final liste = [...speicher.gespraeche.where((x) => x.id != g.id), g];
    speicher.gespraecheSetzen(liste);
    notifyListeners();
    unawaited(_gespraecheNeu());
    return g.id;
  }

  Future<void> _gespraecheNeu() async {
    try {
      // holt Token (traegt das neue Topic) und Liste neu
      await neuVerbinden(erzwingen: true);
    } catch (e) {
      Protokoll.schreiben('Messenger: neuer Chat', e);
    }
  }

  // ── Gruppen-Info (wie PWA openGroupInfo / Kotlin RosenwegGruppeActivity) ──

  /// Mitglieder eines Gespraechs (jedes Mitglied darf die Liste sehen).
  Future<List<Mitglied>> mitglieder(String convId) => api.mitglieder(convId);

  /// Darf die eigene Person diese Gruppe verwalten? Wie isConvAdmin im
  /// message-store: Rolle admin (im Gespraech oder in der frisch geladenen
  /// [liste]) oder Admin des Servers. Kanaele (Ankuendigungen, Notfall) nie:
  /// ihre Mitglieder fuehrt der Server bei jedem Token aus den Rosenweg-Gruppen
  /// nach, Aenderungen von Hand hielten nicht.
  bool darfVerwalten(Gespraech g, [List<Mitglied>? liste]) {
    if (!g.istGruppe) return false;
    if (istAdmin || g.rolle == 'admin') return true;
    final ich = eigeneId;
    return liste?.any((m) => m.userId == ich && m.rolle == 'admin') ?? false;
  }

  Future<void> umbenennen(String convId, String titel) async {
    await api.umbenennen(convId, titel.trim());
    await _gespraecheAktualisieren();
  }

  Future<void> gruppenBildSetzen(String convId, String? dataUrl) async {
    await api.gruppenBildSetzen(convId, dataUrl);
    await _gespraecheAktualisieren();
  }

  Future<void> mitgliederHinzufuegen(String convId, List<String> userIds) async {
    if (userIds.isEmpty) return;
    await api.mitgliederHinzufuegen(convId, userIds);
    await _gespraecheAktualisieren();
  }

  Future<void> mitgliedEntfernen(String convId, String userId) async {
    await api.mitgliedEntfernen(convId, userId);
    await _gespraecheAktualisieren();
  }

  Future<void> rolleSetzen(String convId, String userId, String rolle) async {
    await api.rolleSetzen(convId, userId, rolle);
    await _gespraecheAktualisieren();
  }

  /// Chatliste neu (Titel, Bild, Mitgliederzahl, eigene Rolle). Fehler nur
  /// ins Protokoll: die Aenderung selbst hat geklappt, das control-Ereignis
  /// des Servers holt die Liste sonst nach.
  Future<void> _gespraecheAktualisieren() async {
    try {
      speicher.gespraecheSetzen(await api.gespraeche());
      notifyListeners();
    } catch (e) {
      Protokoll.schreiben('Messenger: Gespraeche neu', e);
    }
  }

  DateTime? _tippZuletzt;

  /// Tippen melden (gedrosselt auf 3 s; nicht in Kanaelen ohne Schreibrecht).
  void tippenSenden(String convId, bool tippt) {
    final g = speicher.gespraech(convId);
    final ich = eigeneId;
    if (g == null || ich == null || g.istKanal || g.rolle == 'readonly') return;
    final jetzt = DateTime.now();
    if (tippt && _tippZuletzt != null && jetzt.difference(_tippZuletzt!) < const Duration(seconds: 3)) return;
    if (!tippt && _tippZuletzt == null) return;
    _tippZuletzt = tippt ? jetzt : null;
    transport.senden(Topics.tippen(convId), jsonEncode({'userId': ich, 'typing': tippt}), qos: 0);
  }

  /// Reaktion umschalten (sofort sichtbar, dann REST).
  Future<void> reagieren(String convId, String clientMsgId, String emoji) async {
    final ich = eigeneId;
    if (ich == null) return;
    var hinzu = true;
    await speicher.aendern(convId, clientMsgId, (n) {
      hinzu = !(n.reaktionen[emoji]?.contains(ich) ?? false);
      n.reaktion(ich, emoji, hinzu: hinzu);
    });
    notifyListeners();
    try {
      await api.reagieren(convId, clientMsgId, emoji, hinzu: hinzu);
    } catch (e) {
      await speicher.aendern(convId, clientMsgId, (n) => n.reaktion(ich, emoji, hinzu: !hinzu));
      notifyListeners();
      rethrow;
    }
  }

  /// Fuer alle loeschen (Absender, Gruppen-Admin, Technik/Praesident).
  Future<void> loeschen(String convId, String clientMsgId) async {
    await api.loeschen(convId, clientMsgId);
    await speicher.aendern(convId, clientMsgId, _geloescht);
    notifyListeners();
  }

  /// Bearbeiten (nur eigene, nicht in DMs).
  Future<void> bearbeiten(String convId, String clientMsgId, String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    await api.bearbeiten(convId, clientMsgId, t);
    await speicher.aendern(convId, clientMsgId, (n) {
      n.text = t;
      n.bearbeitet = DateTime.now();
    });
    notifyListeners();
  }

  /// Darf die Person diese Nachricht loeschen?
  bool darfLoeschen(Gespraech g, Nachricht n) => !n.geloescht && (n.senderId == eigeneId || g.rolle == 'admin' || istAdmin);

  bool darfBearbeiten(Gespraech g, Nachricht n) => !n.geloescht && !g.istDm && n.senderId == eigeneId && n.text != null;

  // ── Nur auf diesem Geraet (Chatliste, Entwuerfe, Suche) ──

  /// Darf ein Chat archiviert oder lokal geloescht werden? Der Notfall-Kanal
  /// nie: dort kommen Alarme und Entwarnungen an, die niemand uebersehen
  /// darf. Archiviert oder geloescht waere er aus der Liste verschwunden und
  /// ein neuer Notfall faende ihn nicht dort, wo alle ihn suchen.
  bool darfAusblenden(Gespraech g) => !g.istNotfallKanal;

  bool angeheftet(String convId) => speicher.angeheftet.contains(convId);
  bool archiviert(String convId) => speicher.archiv.contains(convId);

  /// Ungelesen: neue Nachrichten oder von Hand markiert.
  bool ungelesen(Gespraech g) => g.ungelesen > 0 || speicher.alsUngelesen.contains(g.id);

  void anheften(String convId, bool ja) {
    speicher.anheften(convId, ja);
    notifyListeners();
  }

  void archivieren(String convId, bool ja) {
    final g = speicher.gespraech(convId);
    if (ja && (g == null || !darfAusblenden(g))) return;
    speicher.archivieren(convId, ja);
    notifyListeners();
  }

  /// Als ungelesen markieren (bis zum naechsten Oeffnen).
  void alsUngelesen(String convId) {
    speicher.ungelesenMarkieren(convId, true);
    notifyListeners();
  }

  /// Als gelesen markieren, ohne den Chat zu oeffnen.
  Future<void> alsGelesen(String convId) async {
    final g = speicher.gespraech(convId);
    if (g == null) return;
    speicher.ungelesenMarkieren(convId, false);
    if (g.ungelesen != 0) {
      g.ungelesen = 0;
      speicher.gespraechGeaendert();
      _ungelesenMelden();
      try {
        await api.gelesen(convId);
      } catch (e) {
        Protokoll.schreiben('Messenger: gelesen', e);
      }
    }
    notifyListeners();
  }

  /// Chat nur auf diesem Geraet loeschen (Kotlin RosenwegHooks.gespraechGeloescht):
  /// die anderen und der Server behalten alles; mit der naechsten Nachricht
  /// erscheint der Chat wieder. Nicht beim Notfall-Kanal ([darfAusblenden]).
  Future<bool> lokalLoeschen(String convId) async {
    final g = speicher.gespraech(convId);
    if (g == null || !darfAusblenden(g)) return false;
    await alsGelesen(convId);
    speicher.verlaufLokalLoeschen(convId);
    if (_aktiv == convId) _aktiv = null;
    notifyListeners();
    return true;
  }

  /// Nachrichten nur hier entfernen („Für mich löschen“).
  void fuerMichLoeschen(String convId, Iterable<String> clientMsgIds) {
    speicher.verbergen(convId, clientMsgIds);
    notifyListeners();
  }

  String? entwurf(String convId) => speicher.entwurf(convId);

  /// Entwurf merken. [spaeter]: Liste erst nach dem laufenden Bild
  /// auffrischen (beim Schliessen des Chats).
  void entwurfSetzen(String convId, String text, {bool spaeter = false}) {
    if (!speicher.entwurfSetzen(convId, text)) return;
    if (spaeter) {
      scheduleMicrotask(notifyListeners);
    } else {
      notifyListeners();
    }
  }

  /// Volltextsuche ueber die Nachrichten auf diesem Geraet.
  List<Nachricht> suchen(String q) =>
      [for (final n in speicher.suchen(q)) if (speicher.gespraech(n.convId) != null && !unlesbar(n)) n];

  final _sprung = <String, String>{};

  /// Chat an einer Nachricht oeffnen (Suche): die Ansicht holt das Ziel mit
  /// [sprungNehmen].
  void springen(String convId, String clientMsgId) {
    _sprung[convId] = clientMsgId;
    notifyListeners();
  }

  String? sprungNehmen(String convId) => _sprung.remove(convId);

  // ── Ende ──

  Future<void> _widerrufen() async {
    Protokoll.schreiben('Messenger: Zugang widerrufen – Daten werden gelöscht');
    await _anhalten();
    await speicher.allesLoeschen();
    await dm.vergessen();
    konto = null;
    _setzen(DienstStand.widerrufen, 'Der Messenger-Zugang dieses Geräts wurde abgemeldet.');
    await onWiderrufen?.call();
  }

  Future<void> _anhalten() async {
    _wieder?.cancel();
    _erneuern?.cancel();
    _inboxTimer?.cancel();
    _resync?.cancel();
    _gelesenTimer?.cancel();
    _notfallTimer?.cancel();
    for (final t in _tippTimer.values) {
      t.cancel();
    }
    final ich = eigeneId;
    if (ich != null && transport.verbunden) transport.senden(Topics.presence(ich), presenceNutzlast(false), behalten: true);
    await transport.trennen();
  }

  /// Abmelden: offline melden, Zugang loeschen, alle Messenger-Daten weg.
  Future<void> abmelden() async {
    _zu = true;
    await _anhalten();
    for (final z in zustellung) {
      try {
        await z.abmelden(api).timeout(const Duration(seconds: 5));
      } catch (e) {
        Protokoll.schreiben('Messenger: Zustellung abmelden', e);
      }
    }
    await zugang.abmelden();
    await speicher.allesLoeschen();
    await dm.vergessen();
    konto = null;
  }

  /// Abmelden am geteilten Telefon (Kotlin loescht danach alle Dateien): sofort
  /// zu, ohne Server, alles im Speicher vergessen. Danach schreibt der Dienst
  /// nichts mehr (auch nicht beim [dispose]).
  Future<void> lokalBeenden() async {
    _zu = true;
    await _anhalten();
    await zugang.abmelden();
    await speicher.allesLoeschen();
    await dm.vergessen();
    konto = null;
    notfall = null;
    ankuendigung = null;
    _setzen(DienstStand.keinZugang, 'Am Telefon ist niemand angemeldet.');
  }

  var _entsorgt = false;

  @override
  void notifyListeners() {
    // laufende Anfragen koennen nach dispose zurueckkommen
    if (!_entsorgt) super.notifyListeners();
  }

  @override
  void dispose() {
    _entsorgt = true;
    _zu = true;
    unawaited(_anhalten());
    unawaited(speicher.sichern());
    _eingangAbo?.cancel();
    _verlorenAbo?.cancel();
    final d = dm;
    if (d is ChangeNotifier) (d as ChangeNotifier).dispose();
    super.dispose();
  }
}

String _kurz(String s, int n) => s.length <= n ? s : '${s.substring(0, n - 1)}…';
