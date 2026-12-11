// SPDX-License-Identifier: GPL-3.0-or-later
/// Lokaler Speicher (local-first): Gespraeche, Personen und Nachrichten
/// stehen auf dem Geraet und sind beim Oeffnen sofort da, auch ohne Netz.
/// Der message-store bleibt die Quelle der Wahrheit; beim Verbinden holt der
/// [MessengerDienst] Fehlendes ueber die History-API nach.
///
/// Aufbau: `index` (Person, Gespraeche, Verzeichnis, Stand je Gespraech,
/// Lokales wie Anheften/Archiv/Entwuerfe) und eine Datei `c_<conv>` je
/// Gespraech. Geschrieben wird gebuendelt (300 ms).
/// Warum JSON-Dateien und nicht SQLite/drift: siehe docs/aufbau.md.
library;

import 'dart:async';
import 'dart:convert';

import 'package:rosenweg_basis/rosenweg_basis.dart' show Protokoll;

import 'ablage/ablage.dart';
import 'protokoll.dart';
import 'store_api.dart';

class NachrichtenSpeicher {
  NachrichtenSpeicher(this.ablage, {this.jeGespraech = 2000});

  final Ablage ablage;

  /// So viele Nachrichten je Gespraech bleiben lokal (aeltere holt die App
  /// beim Hochscrollen vom Server).
  final int jeGespraech;

  String? _person;
  final _gespraeche = <String, Gespraech>{};
  final _personen = <String, Person>{};

  /// Hoechste bekannte Server-ID je Gespraech (Nachholen mit `since`).
  final _letzte = <String, int>{};

  /// Gibt es aeltere Nachrichten beim Server (nur fuer die Anzeige)?
  final _mehr = <String, bool>{};
  final _nachrichten = <String, Map<String, Nachricht>>{};
  final _geladen = <String>{};

  // Nur auf diesem Geraet (wie Fossify/Kotlin-App, der Server kennt das nicht):
  final _angeheftet = <String>{};
  final _archiv = <String>{};
  final _alsUngelesen = <String>{};
  final _entwuerfe = <String, String>{};

  /// Lokal geloescht (Zeit in ms): Nachrichten bis dahin kommen auch ueber
  /// den Verlauf nicht wieder (Kotlin RosenwegSpeicher.loescheVerlaufLokal).
  final _geleert = <String, int>{};

  /// „Für mich gelöscht“: clientMsgIds je Gespraech.
  final _verborgen = <String, Set<String>>{};
  final _schmutzig = <String>{};
  var _indexSchmutzig = false;
  Timer? _timer;
  Future<void> _schreibt = Future.value();

  String? get person => _person;

  /// Person des gespeicherten Index (ohne zu laden), z. B. um beim Start
  /// ohne Netz sofort den letzten Stand zu zeigen.
  Future<String?> gespeichertePerson() async {
    try {
      final t = await ablage.lesen('index');
      if (t == null) return null;
      final p = (jsonDecode(t) as Map)['person'];
      return p == null ? null : '$p';
    } catch (_) {
      return null;
    }
  }

  /// Index laden. Gehoert er einer anderen Person (geteiltes Telefon), wird
  /// alles geloescht.
  Future<void> laden(String userId) async {
    if (_person == userId) return;
    _leeren();
    final t = await ablage.lesen('index');
    if (t != null) {
      try {
        final j = jsonDecode(t) as Map<String, dynamic>;
        if ('${j['person']}' == userId) {
          for (final g in (j['gespraeche'] as List? ?? const [])) {
            final x = Gespraech.ausJson((g as Map).cast<String, dynamic>());
            _gespraeche[x.id] = x;
          }
          for (final p in (j['personen'] as List? ?? const [])) {
            final x = Person.ausJson(p as Map);
            _personen[x.id] = x;
          }
          (j['letzte'] as Map? ?? const {}).forEach((k, v) => _letzte['$k'] = (v as num).toInt());
          (j['mehr'] as Map? ?? const {}).forEach((k, v) => _mehr['$k'] = v == true);
          _lokalLesen(j['lokal']);
        } else {
          Protokoll.schreiben('Messenger: Speicher einer anderen Person – geleert');
          await ablage.allesLoeschen();
        }
      } catch (e) {
        Protokoll.schreiben('Messenger: Index unlesbar – neu', e);
      }
    }
    _person = userId;
  }

  void _leeren() {
    _person = null;
    _gespraeche.clear();
    _personen.clear();
    _letzte.clear();
    _mehr.clear();
    _nachrichten.clear();
    _geladen.clear();
    _schmutzig.clear();
    _angeheftet.clear();
    _archiv.clear();
    _alsUngelesen.clear();
    _entwuerfe.clear();
    _geleert.clear();
    _verborgen.clear();
  }

  void _lokalLesen(Object? j) {
    if (j is! Map) return;
    Iterable<String> liste(Object? x) => x is List ? x.map((e) => '$e') : const [];
    _angeheftet.addAll(liste(j['pin']));
    _archiv.addAll(liste(j['archiv']));
    _alsUngelesen.addAll(liste(j['ungelesen']));
    (j['entwurf'] as Map? ?? const {}).forEach((k, v) => _entwuerfe['$k'] = '$v');
    (j['geleert'] as Map? ?? const {}).forEach((k, v) => _geleert['$k'] = (v as num).toInt());
    (j['verborgen'] as Map? ?? const {}).forEach((k, v) => _verborgen['$k'] = liste(v).toSet());
  }

  Map<String, dynamic> _lokalJson() => {
        'pin': _angeheftet.toList(),
        'archiv': _archiv.toList(),
        'ungelesen': _alsUngelesen.toList(),
        'entwurf': _entwuerfe,
        'geleert': _geleert,
        'verborgen': {for (final e in _verborgen.entries) e.key: e.value.toList()},
      };

  // ── Gespraeche und Personen ──

  List<Gespraech> get gespraeche => _gespraeche.values.toList();
  Gespraech? gespraech(String id) => _gespraeche[id];

  /// Liste vom Server uebernehmen; verschwundene Gespraeche fallen weg.
  void gespraecheSetzen(List<Gespraech> liste) {
    final weg = _gespraeche.keys.toSet()..removeAll(liste.map((g) => g.id));
    _gespraeche
      ..clear()
      ..addEntries(liste.map((g) => MapEntry(g.id, g)));
    for (final id in weg) {
      _nachrichten.remove(id);
      _letzte.remove(id);
      _lokalVergessen(id);
      _geleert.remove(id);
      _verborgen.remove(id);
      unawaited(ablage.entfernen(_name(id)));
    }
    _index();
  }

  // ── Nur auf diesem Geraet: Anheften, Archiv, ungelesen, Entwuerfe ──

  Set<String> get angeheftet => Set.unmodifiable(_angeheftet);
  Set<String> get archiv => Set.unmodifiable(_archiv);
  Set<String> get alsUngelesen => Set.unmodifiable(_alsUngelesen);

  void anheften(String convId, bool ja) => _menge(_angeheftet, convId, ja);
  void archivieren(String convId, bool ja) => _menge(_archiv, convId, ja);
  void ungelesenMarkieren(String convId, bool ja) => _menge(_alsUngelesen, convId, ja);

  void _menge(Set<String> m, String id, bool ja) {
    if (ja ? m.add(id) : m.remove(id)) _index();
  }

  /// Angefangener Text eines Chats (null = keiner).
  String? entwurf(String convId) => _entwuerfe[convId];

  /// Entwurf merken; leer = weg. true = geaendert.
  bool entwurfSetzen(String convId, String text) {
    final alt = _entwuerfe[convId];
    if (text.trim().isEmpty) {
      if (alt == null) return false;
      _entwuerfe.remove(convId);
    } else {
      if (alt == text) return false;
      _entwuerfe[convId] = text;
    }
    _index();
    return true;
  }

  void _lokalVergessen(String id) {
    _angeheftet.remove(id);
    _archiv.remove(id);
    _alsUngelesen.remove(id);
    _entwuerfe.remove(id);
  }

  /// Verlauf nur hier loeschen: Nachrichten, Entwurf, Markierungen weg; der
  /// Chat erscheint erst mit einer neuen Nachricht wieder in der Liste.
  /// Beim Server und bei den anderen bleibt alles.
  void verlaufLokalLoeschen(String convId) {
    final m = _nachrichten[convId];
    var bis = DateTime.now().millisecondsSinceEpoch;
    for (final n in m?.values ?? const <Nachricht>[]) {
      if (n.zeit.millisecondsSinceEpoch > bis) bis = n.zeit.millisecondsSinceEpoch;
    }
    _geleert[convId] = bis;
    m?.clear();
    _geladen.add(convId);
    _mehr[convId] = false;
    _lokalVergessen(convId);
    _verborgen.remove(convId);
    _geaendert(convId);
    _index();
  }

  /// Lokal geloescht und seither nichts Neues: nicht in der Liste zeigen.
  bool ausgeblendet(String convId) => _geleert.containsKey(convId) && (_nachrichten[convId]?.isEmpty ?? true);

  /// Nachrichten „für mich löschen“: weg und kommen nicht wieder.
  void verbergen(String convId, Iterable<String> clientMsgIds) {
    final m = _nachrichten[convId];
    final v = _verborgen[convId] ??= {};
    for (final id in clientMsgIds) {
      v.add(id);
      m?.remove(id);
    }
    _geaendert(convId);
    _index();
  }

  bool _ausgeschlossen(Nachricht n) {
    if (_verborgen[n.convId]?.contains(n.clientMsgId) ?? false) return true;
    final bis = _geleert[n.convId];
    return bis != null && n.zeit.millisecondsSinceEpoch <= bis;
  }

  /// Volltextsuche ueber alle Nachrichten auf diesem Geraet (auch entschluesselte
  /// DMs: der Server kann sie nicht durchsuchen), neueste zuerst.
  List<Nachricht> suchen(String q, {int hoechstens = 200}) {
    final s = q.trim().toLowerCase();
    if (s.isEmpty) return const [];
    final l = <Nachricht>[];
    for (final m in _nachrichten.values) {
      for (final n in m.values) {
        if (n.geloescht) continue;
        final t = n.text ?? n.medien?['filename'] as String?;
        if (t != null && t.toLowerCase().contains(s)) l.add(n);
      }
    }
    final r = _sortiert(l).reversed;
    return r.take(hoechstens).toList();
  }

  void gespraechGeaendert() => _index();

  Map<String, Person> get personen => Map.unmodifiable(_personen);

  void personenSetzen(List<Person> liste) {
    _personen
      ..clear()
      ..addEntries(liste.map((p) => MapEntry(p.id, p)));
    _index();
  }

  int letzteServerId(String convId) => _letzte[convId] ?? 0;
  bool hatMehr(String convId) => _mehr[convId] ?? true;
  void mehrSetzen(String convId, bool mehr) {
    _mehr[convId] = mehr;
    _index();
  }

  // ── Nachrichten ──

  Future<Map<String, Nachricht>> _von(String convId) async {
    final m = _nachrichten[convId] ??= {};
    if (_geladen.add(convId)) {
      final t = await ablage.lesen(_name(convId));
      if (t != null) {
        try {
          for (final x in jsonDecode(t) as List) {
            final n = Nachricht.ausJson((x as Map).cast<String, dynamic>());
            m.putIfAbsent(n.clientMsgId, () => n);
          }
        } catch (e) {
          Protokoll.schreiben('Messenger: Verlauf $convId unlesbar', e);
        }
      }
    }
    return m;
  }

  /// Nachrichten eines Gespraechs, aelteste zuerst.
  Future<List<Nachricht>> nachrichten(String convId) async => _sortiert((await _von(convId)).values);

  /// Schon geladene Nachrichten (ohne Warten), aelteste zuerst.
  List<Nachricht> geladen(String convId) => _sortiert(_nachrichten[convId]?.values ?? const []);

  /// Letzte Nachricht (fuer die Liste); null = keine geladen.
  Nachricht? letzte(String convId) {
    final m = _nachrichten[convId];
    if (m == null || m.isEmpty) return null;
    return _sortiert(m.values).last;
  }

  /// Alle Gespraeche laden (fuer Vorschau in der Liste).
  Future<void> alleLaden() async {
    for (final id in _gespraeche.keys.toList()) {
      await _von(id);
    }
  }

  static List<Nachricht> _sortiert(Iterable<Nachricht> l) => l.toList()
    ..sort((a, b) {
      final z = a.zeit.compareTo(b.zeit);
      if (z != 0) return z;
      return (a.serverId ?? 1 << 52).compareTo(b.serverId ?? 1 << 52);
    });

  /// Nachricht aufnehmen (Verlauf, live oder eigene). Gleiche `clientMsgId` =
  /// dieselbe Nachricht: der Verlauf gilt fuer Server-ID, Inhalt, Reaktionen
  /// und Haekchen-Zahlen; Live-Mengen bleiben erhalten.
  Future<({Nachricht nachricht, bool neu})> aufnehmen(Nachricht n, {bool ausVerlauf = false}) async {
    final m = await _von(n.convId);
    final alt = m[n.clientMsgId];
    final sid = n.serverId;
    if (sid != null && sid > (_letzte[n.convId] ?? 0)) {
      _letzte[n.convId] = sid;
      _indexSchmutzig = true;
    }
    // lokal geloescht oder fuer mich geloescht: nicht wieder aufnehmen
    if (alt == null && _ausgeschlossen(n)) return (nachricht: n, neu: false);
    if (alt == null) {
      n.empfangen ??= DateTime.now();
      m[n.clientMsgId] = n;
      _kuerzen(m);
      _geaendert(n.convId);
      return (nachricht: n, neu: true);
    }
    if (sid != null) alt.serverId = sid;
    alt.ausstehend = false;
    if (ausVerlauf) {
      alt.geloescht = n.geloescht;
      if (n.geloescht) {
        alt.text = null;
        alt.chiffrat = null;
        alt.medien = null;
      } else {
        // eigene DM: den lokalen Klartext behalten (der Verlauf hat nur Chiffrat)
        alt.text = n.text ?? alt.text;
        alt.chiffrat = n.chiffrat ?? alt.chiffrat;
        alt.medien = n.medien ?? alt.medien;
      }
      alt.bearbeitet = n.bearbeitet ?? alt.bearbeitet;
      alt.reaktionen
        ..clear()
        ..addAll(n.reaktionen);
      final q = n.quittung;
      if (q != null) {
        final a = alt.quittung ??= Quittung();
        a
          ..gespeichert = true
          ..von = q.von
          ..zugestelltBasis = q.zugestelltBasis
          ..gelesenBasis = q.gelesenBasis;
      }
    } else {
      alt.quittung?.gespeichert = true;
    }
    _geaendert(n.convId);
    return (nachricht: alt, neu: false);
  }

  /// Nachricht aendern (Reaktion, Loeschen, Bearbeiten, Haekchen).
  Future<Nachricht?> aendern(String convId, String clientMsgId, void Function(Nachricht n) f) async {
    final n = (await _von(convId))[clientMsgId];
    if (n == null) return null;
    f(n);
    _geaendert(convId);
    return n;
  }

  Future<Nachricht?> finden(String convId, String clientMsgId) async => (await _von(convId))[clientMsgId];

  /// Noch nicht gesendete eigene Nachrichten (Ausgang), aelteste zuerst.
  Future<List<Nachricht>> ausstehende() async {
    final l = <Nachricht>[];
    for (final id in _gespraeche.keys) {
      l.addAll((await _von(id)).values.where((n) => n.ausstehend));
    }
    return _sortiert(l);
  }

  void _kuerzen(Map<String, Nachricht> m) {
    if (m.length <= jeGespraech) return;
    final weg = _sortiert(m.values).take(m.length - jeGespraech).where((n) => !n.ausstehend);
    for (final n in weg.toList()) {
      m.remove(n.clientMsgId);
    }
  }

  static String _name(String convId) => 'c_${convId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}';

  // ── Schreiben ──

  void _geaendert(String convId) {
    _schmutzig.add(convId);
    _planen();
  }

  void _index() {
    _indexSchmutzig = true;
    _planen();
  }

  void _planen() {
    _timer ??= Timer(const Duration(milliseconds: 300), () {
      _timer = null;
      unawaited(sichern());
    });
  }

  /// Alles Geaenderte jetzt schreiben.
  Future<void> sichern() {
    _timer?.cancel();
    _timer = null;
    final person = _person;
    if (person == null) return _schreibt;
    final dateien = <String, String>{};
    for (final id in _schmutzig) {
      final m = _nachrichten[id];
      if (m != null) dateien[_name(id)] = jsonEncode([for (final n in _sortiert(m.values)) n.zuJson()]);
    }
    _schmutzig.clear();
    if (_indexSchmutzig || dateien.isNotEmpty) {
      _indexSchmutzig = false;
      dateien['index'] = jsonEncode({
        'person': person,
        'gespraeche': [for (final g in _gespraeche.values) g.zuJson()],
        'personen': [for (final p in _personen.values) p.zuJson()],
        'letzte': _letzte,
        'mehr': _mehr,
        'lokal': _lokalJson(),
      });
    }
    if (dateien.isEmpty) return _schreibt;
    return _schreibt = _schreibt.then((_) async {
      for (final e in dateien.entries) {
        try {
          await ablage.schreiben(e.key, e.value);
        } catch (err) {
          Protokoll.schreiben('Messenger: ${e.key} nicht gespeichert', err);
        }
      }
    });
  }

  /// Alles loeschen (Abmelden, Zugang widerrufen, Personenwechsel).
  Future<void> allesLoeschen() async {
    _timer?.cancel();
    _timer = null;
    await _schreibt;
    _leeren();
    await ablage.allesLoeschen();
  }
}
