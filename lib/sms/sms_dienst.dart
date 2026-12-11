// SPDX-License-Identifier: GPL-3.0-or-later
/// SMS/MMS fuer die Seiten (Stufe 2): Liste, Gespraeche, Senden, Archiv,
/// Papierkorb, Anheften, Sperren, geplante Nachrichten, Entwuerfe,
/// Einstellungen – wie der Kotlin-Fork messages-rosenweg. Die Nachrichten
/// selbst liegen im SMS-Speicher von Android; die Zusaetze (Archiv, Papierkorb …)
/// in den Einstellungen der App auf Kotlin-Seite (SmsZusatz.kt), damit auch die
/// Empfaenger sie lesen.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'sms_modell.dart';
import 'sms_plattform.dart';

/// Ein Eingang von aussen: sms:-Link, Teilen, Meldung/Verknuepfung.
sealed class SmsEingang {}

class EingangZiel extends SmsEingang {
  EingangZiel(this.ziel);
  final String ziel;
}

class EingangSms extends SmsEingang {
  EingangSms(this.adressen, this.text);
  final List<String> adressen;
  final String text;
}

class EingangTeilen extends SmsEingang {
  EingangTeilen(this.text, this.dateien);
  final String text;
  final List<({String name, String typ, Uint8List bytes})> dateien;
}

/// Zu sendender Anhang.
typedef SmsAnhangDaten = ({String name, String typ, Uint8List bytes});

/// Papierkorb: nach 30 Tagen endgueltig weg (wie der Fork).
const papierkorbTage = 30;

class SmsDienst extends ChangeNotifier {
  SmsDienst(this.plattform, {this.moeglich = true, DateTime Function()? jetzt}) : _jetzt = jetzt ?? DateTime.now;

  /// Fuer Android; sonst ein Dienst, der nie etwas tut.
  factory SmsDienst.fuerPlattform() => SmsDienst(KanalSmsPlattform(), moeglich: SmsPlattform.moeglich);

  final SmsPlattform plattform;
  final bool moeglich;
  final DateTime Function() _jetzt;

  SmsModus modus = const SmsModus();
  List<SmsGespraech> _alle = [];
  var _geladen = false;
  bool get geladen => _geladen;
  List<SmsSim> sims = [];
  List<SmsKontakt>? _kontakte;

  // Zusaetze
  SmsEinstellungen einstellungen = SmsEinstellungen();
  Set<int> angeheftet = {};
  Set<int> archiv = {};

  /// `<thread>/<schluessel>` → Zeit (ms) im Papierkorb
  Map<String, int> papierkorb = {};
  Map<int, String> namen = {};
  Map<int, ({String text, DateTime zeit})> entwuerfe = {};
  List<String> stichwoerter = [];
  List<GeplanteSms> geplant = [];
  Map<int, int> simJeGespraech = {};
  Set<int> eigeneMeldung = {};

  /// Ausfuehrlicher Grund je nicht gesendeter Nachricht ("s12"/"m7" → Text),
  /// von Kotlin (SendeFehler.kt) geschrieben.
  Map<String, String> sendefehler = {};

  /// Zaehlt jede Aenderung im SMS-Speicher (die offene Ansicht laedt dann neu).
  final aenderung = ValueNotifier<int>(0);
  final _fehler = StreamController<String>.broadcast();
  Stream<String> get fehler => _fehler.stream;
  final _eingaenge = StreamController<SmsEingang>.broadcast();
  Stream<SmsEingang> get eingaenge => _eingaenge.stream;
  final _abgespielt = StreamController<int>.broadcast();
  Stream<int> get abgespielt => _abgespielt.stream;

  /// Die Aufnahme hat die MMS-Grenze erreicht und ist schon beendet.
  final _aufnahmeVoll = StreamController<void>.broadcast();
  Stream<void> get aufnahmeVoll => _aufnahmeVoll.stream;

  StreamSubscription<Map<Object?, Object?>>? _ab;
  Timer? _neu;
  var _zu = false;

  /// SMS in der App (geteiltes Telefon und Standard-SMS-App).
  bool get an => moeglich && modus.smsAn;

  Future<Object?> _r(String m, [Map<String, Object?>? a]) => plattform.rufen(m, a);

  Future<void> starten() async {
    if (!moeglich) return;
    _ab = plattform.ereignisse.listen(_ereignis, onError: (_) {});
    await modusLaden();
    await _eingangHolen();
  }

  Future<void> modusLaden() async {
    try {
      final m = await _r('modus');
      if (m is Map) modus = SmsModus.aus(m);
    } catch (_) {
      modus = const SmsModus();
    }
    if (an) {
      await _zusatzLaden();
      await _papierkorbAufraeumen();
      await neuLaden();
      unawaited(_simsLaden());
    }
    _melden();
  }

  void _ereignis(Map<Object?, Object?> e) {
    switch (e['art']) {
      case 'neu' || 'geaendert':
        _neu?.cancel();
        _neu = Timer(const Duration(milliseconds: 250), () => unawaited(neuLaden()));
        aenderung.value++;
      case 'fehler':
        final k = e['schluessel'];
        if (k is String && e['text'] is String) {
          sendefehler[k] = e['text'] as String;
          _melden();
        }
        _fehler.add('${e['text'] ?? 'Fehler'}');
      case 'modus':
        unawaited(modusLaden());
      case 'eingang':
        unawaited(_eingangHolen());
      case 'abgespielt':
        _abgespielt.add(e['teil'] is int ? e['teil'] as int : 0);
      case 'aufnahmeVoll':
        _aufnahmeVoll.add(null);
    }
  }

  Future<void> _eingangHolen() async {
    try {
      final m = await _r('startEingang');
      if (m is Map) {
        final e = eingangAus(m);
        if (e != null) _eingaenge.add(e);
      }
    } catch (_) {}
  }

  static SmsEingang? eingangAus(Map<Object?, Object?> m) => switch (m['art']) {
        'ziel' => EingangZiel('${m['ziel']}'),
        'sms' => EingangSms([for (final a in (m['adressen'] as List? ?? const [])) '$a'], '${m['text'] ?? ''}'),
        'teilen' => EingangTeilen('${m['text'] ?? ''}', [
            for (final d in (m['dateien'] as List? ?? const []))
              if (d is Map && d['bytes'] is Uint8List) (name: '${d['name']}', typ: '${d['typ']}', bytes: d['bytes'] as Uint8List),
          ]),
        _ => null,
      };

  Future<void> neuLaden() async {
    if (!an) return;
    try {
      final l = await _r('gespraeche');
      _alle = [for (final g in (l as List? ?? const [])) SmsGespraech.aus(g as Map<Object?, Object?>)];
      _geladen = true;
    } catch (e) {
      _fehler.add('SMS laden: $e');
    }
    _melden();
  }

  Future<void> _simsLaden() async {
    try {
      final l = await _r('sims');
      sims = [for (final s in (l as List? ?? const [])) SmsSim.aus(s as Map<Object?, Object?>)];
      _melden();
    } catch (_) {}
  }

  void _melden() {
    if (!_zu) notifyListeners();
  }

  // --- Rolle und Rechte ---

  Future<bool> rolleAnfragen() async {
    final ja = await _r('rolleAnfragen') == true;
    if (ja) await rechteAnfragen();
    await modusLaden();
    return ja;
  }

  Future<void> rechteAnfragen() async {
    final m = await _r('rechteAnfragen');
    if (m is Map) modus = SmsModus.aus(m);
    _melden();
  }

  Future<void> standardAppsOeffnen() => _r('standardApps');

  // --- Zusaetze ---

  Future<void> _zusatzLaden() async {
    Map<Object?, Object?> z;
    try {
      z = (await _r('zusatz') as Map?) ?? const {};
    } catch (_) {
      return;
    }
    Object? j(String k) {
      final s = z[k];
      if (s is! String) return null;
      try {
        return jsonDecode(s);
      } catch (_) {
        return null;
      }
    }

    Set<int> menge(Object? o) => {for (final x in (o as List? ?? const [])) if (x is num) x.toInt()};
    einstellungen = SmsEinstellungen((j('einstellungen') as Map?)?.cast<String, dynamic>());
    angeheftet = menge(j('angeheftet'));
    archiv = menge(j('archiv'));
    eigeneMeldung = menge(j('eigene_meldung'));
    papierkorb = {for (final e in ((j('papierkorb') as Map?) ?? const {}).entries) '${e.key}': (e.value as num).toInt()};
    namen = {for (final e in ((j('namen') as Map?) ?? const {}).entries) int.parse('${e.key}'): '${e.value}'};
    entwuerfe = {
      for (final e in ((j('entwuerfe') as Map?) ?? const {}).entries)
        int.parse('${e.key}'): (text: '${(e.value as Map)['text']}', zeit: DateTime.fromMillisecondsSinceEpoch(((e.value as Map)['zeit'] as num).toInt())),
    };
    stichwoerter = [for (final s in (j('stichwoerter') as List? ?? const [])) '$s'];
    geplant = [for (final g in (j('geplant') as List? ?? const [])) GeplanteSms.aus((g as Map).cast<String, dynamic>())];
    simJeGespraech = {for (final e in ((j('sim') as Map?) ?? const {}).entries) int.parse('${e.key}'): (e.value as num).toInt()};
    sendefehler = {for (final e in ((j('sendefehler') as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
  }

  Future<void> _speichern(String k, Object? wert) => _r('zusatzSetzen', {'schluessel': k, 'json': wert == null ? null : jsonEncode(wert)});

  Future<void> einstellungSetzen(String k, Object v) async {
    einstellungen = einstellungen.mit(k, v);
    _melden();
    await _speichern('einstellungen', einstellungen.json);
    if (k == 'papierkorb' && v == false) await papierkorbLeeren();
  }

  // --- Listen ---

  int _imPapierkorb(int threadId) => papierkorb.keys.where((k) => k.startsWith('$threadId/')).length;

  bool _versteckt(SmsGespraech g) => g.anzahl > 0 && _imPapierkorb(g.id) >= g.anzahl;

  /// Hauptliste: nicht archiviert, nicht ganz im Papierkorb. Angeheftete zuerst.
  List<SmsGespraech> get gespraeche {
    final l = [for (final g in _alle) if (!archiv.contains(g.id) && !_versteckt(g)) g];
    l.sort((a, b) {
      final p = (angeheftet.contains(b.id) ? 1 : 0) - (angeheftet.contains(a.id) ? 1 : 0);
      return p != 0 ? p : zeit(b).compareTo(zeit(a));
    });
    return l;
  }

  List<SmsGespraech> get archiviert => [for (final g in _alle) if (archiv.contains(g.id) && !_versteckt(g)) g];

  List<SmsGespraech> get imPapierkorb => [for (final g in _alle) if (_imPapierkorb(g.id) > 0) g];

  SmsGespraech? gespraech(int id) => _alle.where((g) => g.id == id).firstOrNull;

  /// Zeit fuer die Sortierung: ein neuerer Entwurf zaehlt (wie im Fork).
  DateTime zeit(SmsGespraech g) {
    final e = entwuerfe[g.id];
    return e != null && e.zeit.isAfter(g.datum) ? e.zeit : g.datum;
  }

  String titel(SmsGespraech g) => namen[g.id] ?? g.titel;

  int get ungelesen => gespraeche.fold(0, (s, g) => s + g.ungelesen);

  // --- Nachrichten ---

  Future<List<SmsNachricht>> nachrichten(int threadId, {DateTime? vor}) async {
    final l = await _r('nachrichten', {'thread': threadId, 'vor': vor?.millisecondsSinceEpoch ?? 0});
    final alle = [for (final n in (l as List? ?? const [])) SmsNachricht.aus(n as Map<Object?, Object?>)];
    return [for (final n in alle) if (!papierkorb.containsKey('$threadId/${n.schluessel}')) n];
  }

  Future<List<SmsNachricht>> papierkorbNachrichten(int threadId) async {
    final l = await _r('nachrichten', {'thread': threadId, 'vor': 0, 'grenze': 2000});
    return [
      for (final n in (l as List? ?? const []))
        if (papierkorb.containsKey('$threadId/${SmsNachricht.aus(n as Map<Object?, Object?>).schluessel}')) SmsNachricht.aus(n),
    ];
  }

  Future<Uint8List?> teilLesen(int teil) async => await _r('teilLesen', {'teil': teil}) as Uint8List?;

  /// Grund, warum eine Nachricht nicht gesendet wurde (null = unbekannt).
  String? fehlerText(SmsNachricht n) => n.fehlgeschlagen ? sendefehler[n.schluessel] : null;

  /// Gesendete Nachrichten seit einem Zeitpunkt nachladen, bis [schluessel]
  /// da ist (Sprung aus der Suche). null = nicht gefunden.
  Future<List<SmsNachricht>?> nachrichtenBis(int threadId, String schluessel, {List<SmsNachricht>? schon, int seiten = 30}) async {
    var l = schon ?? await nachrichten(threadId);
    for (var i = 0; i < seiten && !l.any((n) => n.schluessel == schluessel); i++) {
      if (l.isEmpty) return null;
      final alt = await nachrichten(threadId, vor: l.first.datum);
      final neu = [for (final n in alt) if (!l.any((x) => x.schluessel == n.schluessel)) n];
      if (neu.isEmpty) return null;
      l = [...neu, ...l];
    }
    return l.any((n) => n.schluessel == schluessel) ? l : null;
  }

  /// Senden; gibt die Gespraechs-ID zurueck. [alt]: erneut senden (die alte faellt weg).
  Future<int> senden(List<String> adressen, String text, {int? sim, List<SmsAnhangDaten> anhaenge = const [], SmsNachricht? alt}) async {
    final r = await _r('senden', {
      'adressen': adressen,
      'text': text,
      'sim': sim,
      'anhaenge': [for (final a in anhaenge) {'name': a.name, 'typ': a.typ, 'bytes': a.bytes}],
      'alteId': alt?.id,
      'alteMms': alt?.mms ?? false,
    });
    final tid = r is num ? r.toInt() : 0;
    if (tid > 0) await entwurfSetzen(tid, '');
    return tid;
  }

  Future<int> threadId(List<String> adressen) async {
    final r = await _r('threadId', {'adressen': adressen});
    return r is num ? r.toInt() : 0;
  }

  Future<void> aktiv(int? threadId) => _r('aktiv', {'thread': threadId ?? -1});

  // --- Gelesen, Archiv, Anheften, Umbenennen ---

  Future<void> gelesen(int threadId, {bool ja = true}) async {
    await _r('gelesen', {'thread': threadId, 'ja': ja});
    await neuLaden();
  }

  Future<void> anheften(Iterable<int> ids, bool ja) async {
    ja ? angeheftet.addAll(ids) : angeheftet.removeAll(ids);
    _melden();
    await _speichern('angeheftet', angeheftet.toList());
  }

  Future<void> archivieren(Iterable<int> ids, bool ja) async {
    ja ? archiv.addAll(ids) : archiv.removeAll(ids);
    _melden();
    await _speichern('archiv', archiv.toList());
  }

  /// Archiv leeren = die Gespraeche loeschen (wie der Fork).
  Future<void> archivLeeren() async {
    final ids = [for (final g in archiviert) g.id];
    await gespraecheLoeschen(ids);
    archiv.removeAll(ids);
    await _speichern('archiv', archiv.toList());
  }

  Future<void> umbenennen(int threadId, String? name) async {
    if (name == null || name.trim().isEmpty) {
      namen.remove(threadId);
    } else {
      namen[threadId] = name.trim();
    }
    _melden();
    await _speichern('namen', {for (final e in namen.entries) '${e.key}': e.value});
  }

  Future<void> entwurfSetzen(int threadId, String text) async {
    final alt = entwuerfe[threadId]?.text ?? '';
    if (alt == text) return;
    if (text.trim().isEmpty) {
      entwuerfe.remove(threadId);
    } else {
      entwuerfe[threadId] = (text: text, zeit: _jetzt());
    }
    _melden();
    await _speichern('entwuerfe', {
      for (final e in entwuerfe.entries) '${e.key}': {'text': e.value.text, 'zeit': e.value.zeit.millisecondsSinceEpoch},
    });
  }

  Future<void> simSetzen(int threadId, int sim) async {
    simJeGespraech[threadId] = sim;
    _melden();
    await _speichern('sim', {for (final e in simJeGespraech.entries) '${e.key}': e.value});
  }

  // --- Loeschen und Papierkorb ---

  Future<void> nachrichtenLoeschen(int threadId, List<SmsNachricht> l) async {
    if (einstellungen.papierkorb) {
      final t = _jetzt().millisecondsSinceEpoch;
      for (final n in l) {
        papierkorb['$threadId/${n.schluessel}'] = t;
      }
      await _papierkorbSpeichern();
    } else {
      for (final n in l) {
        await _r('loeschen', {'id': n.id, 'mms': n.mms});
      }
    }
    aenderung.value++;
    await neuLaden();
  }

  Future<void> gespraecheLoeschen(List<int> ids) async {
    for (final id in ids) {
      if (einstellungen.papierkorb) {
        final l = await nachrichten(id, vor: null);
        final t = _jetzt().millisecondsSinceEpoch;
        for (final n in l) {
          papierkorb['$id/${n.schluessel}'] = t;
        }
      } else {
        await _r('gespraechLoeschen', {'thread': id});
        angeheftet.remove(id);
        namen.remove(id);
        entwuerfe.remove(id);
      }
    }
    if (einstellungen.papierkorb) await _papierkorbSpeichern();
    await neuLaden();
  }

  Future<void> wiederherstellen(int threadId, [List<SmsNachricht>? nur]) async {
    if (nur == null) {
      papierkorb.removeWhere((k, _) => k.startsWith('$threadId/'));
    } else {
      for (final n in nur) {
        papierkorb.remove('$threadId/${n.schluessel}');
      }
    }
    await _papierkorbSpeichern();
    aenderung.value++;
    _melden();
  }

  Future<void> endgueltigLoeschen(Iterable<String> schluessel) async {
    for (final k in schluessel.toList()) {
      final s = k.split('/').last;
      await _r('loeschen', {'id': int.parse(s.substring(1)), 'mms': s.startsWith('m')});
      papierkorb.remove(k);
    }
    await _papierkorbSpeichern();
    await neuLaden();
  }

  Future<void> papierkorbLeeren([int? threadId]) =>
      endgueltigLoeschen(papierkorb.keys.where((k) => threadId == null || k.startsWith('$threadId/')));

  Future<void> _papierkorbAufraeumen() async {
    final grenze = _jetzt().subtract(const Duration(days: papierkorbTage)).millisecondsSinceEpoch;
    final alt = [for (final e in papierkorb.entries) if (e.value < grenze) e.key];
    if (alt.isNotEmpty) await endgueltigLoeschen(alt);
  }

  Future<void> _papierkorbSpeichern() => _speichern('papierkorb', papierkorb);

  // --- Sperren ---

  Future<List<String>> gesperrteNummern() async => [for (final n in (await _r('gesperrteNummern') as List? ?? const [])) '$n'];

  Future<void> nummerSperren(String nr, {bool ja = true}) async {
    await _r('sperren', {'nummer': nr, 'ja': ja});
    await neuLaden();
  }

  Future<void> stichwoerterSetzen(List<String> l) async {
    stichwoerter = {for (final s in l) if (s.trim().isNotEmpty) s.trim()}.toList()..sort();
    _melden();
    await _speichern('stichwoerter', stichwoerter);
  }

  String stichwoerterExport() => stichwoerter.join('\n');

  /// Gesperrte Nummern als Text, mit Komma getrennt (wie der Export des Forks).
  Future<String> nummernExport() async => (await gesperrteNummern()).join(',');

  /// Nummern aus einer Datei sperren; gibt die Zahl der neuen zurueck.
  Future<int> nummernImport(String text) async {
    final schon = await gesperrteNummern();
    var n = 0;
    for (final nr in nummernAus(text)) {
      if (schon.any((x) => gleicheNummer(x, nr))) continue;
      await _r('sperren', {'nummer': nr, 'ja': true});
      n++;
    }
    await neuLaden();
    return n;
  }

  Future<int> stichwoerterImport(String text) async {
    final neu = stichwoerterAus(text).where((s) => !stichwoerter.contains(s)).toList();
    await stichwoerterSetzen([...stichwoerter, ...neu]);
    return neu.length;
  }

  // --- Geplante Nachrichten ---

  Future<void> planen({required int threadId, required List<String> adressen, required String text, required DateTime zeit, int? sim, List<SmsAnhangDaten> anhaenge = const [], int? id}) async {
    await _r('planen', {
      'id': id,
      'threadId': threadId,
      'adressen': adressen,
      'text': text,
      'zeit': zeit.millisecondsSinceEpoch,
      'sim': sim,
      'anhaenge': [for (final a in anhaenge) {'name': a.name, 'typ': a.typ, 'bytes': a.bytes}],
    });
    await _zusatzLaden();
    _melden();
  }

  Future<void> planLoeschen(int id) async {
    await _r('planLoeschen', {'id': id});
    await _zusatzLaden();
    _melden();
  }

  Future<void> planJetzt(int id) async {
    await _r('planJetzt', {'id': id});
    await _zusatzLaden();
    _melden();
  }

  List<GeplanteSms> geplantFuer(int threadId) => [for (final g in geplant) if (g.threadId == threadId) g]..sort((a, b) => a.zeit.compareTo(b.zeit));

  // --- Kontakte, Suche, Weiteres ---

  Future<List<SmsKontakt>> kontakte({bool neu = false}) async {
    if (_kontakte != null && !neu) return _kontakte!;
    if (neu) _fotos.clear();
    final l = await _r('kontakte');
    return _kontakte = [for (final k in (l as List? ?? const [])) SmsKontakt.aus(k as Map<Object?, Object?>)];
  }

  final _fotos = <String, Future<Uint8List?>>{};

  /// Kontaktfoto zu einer Nummer (gemerkt); null = keins.
  Future<Uint8List?> kontaktFoto(String nummer) => _fotos.putIfAbsent(nummer, () async {
        try {
          final b = await _r('kontaktFoto', {'nummer': nummer});
          return b is Uint8List && b.isNotEmpty ? b : null;
        } catch (_) {
          return null;
        }
      });

  // --- Sprachnachricht, Video ---

  /// Aufnahme starten (fragt nach dem Mikrofon); false = nicht erlaubt.
  Future<bool> aufnahmeStarten() async =>
      await _r('aufnahmeStarten', {'grenze': einstellungen.mmsGrenze}) == true;

  /// Aufnahme beenden: die Sprachnachricht als Anhang (null = nichts aufgenommen).
  Future<SmsAnhangDaten?> aufnahmeBeenden({DateTime? zeit}) async {
    final b = await _r('aufnahmeBeenden');
    if (b is! Uint8List || b.isEmpty) return null;
    final z = zeit ?? _jetzt();
    String zwei(int x) => x.toString().padLeft(2, '0');
    return (name: 'sprachnachricht-${z.year}${zwei(z.month)}${zwei(z.day)}-${zwei(z.hour)}${zwei(z.minute)}${zwei(z.second)}.3gp', typ: 'audio/3gpp', bytes: b);
  }

  Future<void> aufnahmeVerwerfen() => _r('aufnahmeVerwerfen');

  /// Video auf die MMS-Grenze verkleinern (Android neu kodiert); null = geht nicht.
  Future<Uint8List?> videoVerkleinern(Uint8List bytes, int grenze) async {
    try {
      final b = await _r('videoVerkleinern', {'bytes': bytes, 'grenze': grenze});
      return b is Uint8List && b.isNotEmpty && b.length <= grenze ? b : null;
    } catch (_) {
      return null;
    }
  }

  Future<List<SmsNachricht>> suchen(String q) async {
    if (q.trim().length < 2) return const [];
    final l = await _r('suchen', {'q': q.trim()});
    return [for (final n in (l as List? ?? const [])) SmsNachricht.aus(n as Map<Object?, Object?>)];
  }

  Future<void> waehlen(String nr) => _r('waehlen', {'nummer': nr});
  Future<void> kontaktHinzufuegen(String nr) => _r('kontaktHinzufuegen', {'nummer': nr});
  Future<void> teilenText(String t) => _r('teilenText', {'text': t});
  Future<void> abspielen(int teil) => _r('abspielen', {'teil': teil});
  Future<void> anhalten() => _r('anhalten');

  Future<void> eigeneMeldungSetzen(SmsGespraech g, bool an) async {
    if (an) {
      eigeneMeldung.add(g.id);
      await _speichern('eigene_meldung', eigeneMeldung.toList());
      await _r('eigeneMeldung', {'thread': g.id, 'titel': titel(g)});
    } else {
      eigeneMeldung.remove(g.id);
      await _speichern('eigene_meldung', eigeneMeldung.toList());
      await _r('eigeneMeldungWeg', {'thread': g.id});
    }
    _melden();
  }

  Future<String> exportieren({bool sms = true, bool mms = true}) async => '${await _r('exportieren', {'sms': sms, 'mms': mms})}';

  /// JSON (wie Fossify Messages) oder XML (wie SMS Backup & Restore); Kotlin
  /// erkennt die Art am Anfang (XmlSicherung.kt).
  Future<int> importieren(String inhalt, {bool sms = true, bool mms = true}) async {
    final n = await _r('importieren', {'json': inhalt, 'sms': sms, 'mms': mms});
    await neuLaden();
    return n is num ? n.toInt() : 0;
  }

  @override
  void dispose() {
    _zu = true;
    _neu?.cancel();
    unawaited(_ab?.cancel());
    unawaited(_fehler.close());
    unawaited(_eingaenge.close());
    unawaited(_abgespielt.close());
    unawaited(_aufnahmeVoll.close());
    aenderung.dispose();
    super.dispose();
  }
}
