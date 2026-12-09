// SPDX-License-Identifier: GPL-3.0-or-later
/// Lokaler Speicher (local-first): Gespraeche, Personen und Nachrichten
/// stehen auf dem Geraet und sind beim Oeffnen sofort da, auch ohne Netz.
/// Der message-store bleibt die Quelle der Wahrheit; beim Verbinden holt der
/// [MessengerDienst] Fehlendes ueber die History-API nach.
///
/// Aufbau: `index` (Person, Gespraeche, Verzeichnis, Stand je Gespraech) und
/// eine Datei `c_<conv>` je Gespraech. Geschrieben wird gebuendelt (300 ms).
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
  }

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
      unawaited(ablage.entfernen(_name(id)));
    }
    _index();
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
    if (alt == null) {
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
