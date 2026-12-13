// SPDX-License-Identifier: GPL-3.0-or-later
/// Darstellung des Messengers (Issue #15, Punkt 6, wie die Kotlin-App /
/// Fossify Messages): Thema, Schriftgrösse, Datums- und Zeitformat, Sprache
/// und die App-Sperre. Gilt fuer das ganze Geraet (nicht je Person) und
/// steht im [AppSpeicher] `einstellungen` neben [MessengerEinstellungen].
///
/// Die Werte braucht schon die MaterialApp ([MessengerRahmen]), deshalb
/// laedt [Darstellung.laden] sie vor dem ersten Bild, und es gibt eine
/// Instanz fuer die App ([Darstellung.aktuell]).
library;

import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

/// Hell, dunkel oder wie das System; „Schwarz“ = dunkel mit schwarzem Grund
/// (OLED, wie „Schwarz-Weiss“ in Fossify), Farben bleiben Rosenweg.
enum Thema { system, hell, dunkel, schwarz }

/// Schriftgrösse wie Fossify (klein, mittel, gross, sehr gross); wirkt
/// zusaetzlich zur Schriftgrösse des Systems.
enum Schrift {
  klein(0.875),
  normal(1),
  gross(1.15),
  sehrGross(1.3);

  const Schrift(this.faktor);
  final double faktor;
}

/// Sprache der App. [system]: Englisch, wenn das Geraet Englisch spricht,
/// sonst Deutsch.
enum Sprache { system, deutsch, englisch }

/// Art der App-Sperre: [geraet] = Fingerabdruck, Gesicht oder Geraete-PIN
/// (Android, Bildschirmsperre des Geraets); [pin] = eigene PIN des Messengers
/// (alle Plattformen).
enum SperrArt { aus, geraet, pin }

/// Datumsformate: „Standard“ wie bisher (3.12.2026), dann die acht von
/// Fossify (ChangeDateTimeFormatDialog, DATE_FORMAT_ONE … EIGHT).
const datumsFormate = [
  'd.M.yyyy',
  'dd.MM.yyyy',
  'dd/MM/yyyy',
  'MM/dd/yyyy',
  'yyyy-MM-dd',
  'd MMMM yyyy',
  'MMMM d yyyy',
  'MM-dd-yyyy',
  'dd-MM-yyyy',
];

/// Wartezeit im Hintergrund, nach der die App-Sperre wieder greift (Sekunden;
/// Fossify: 30 s).
const sperrZeiten = [0, 30, 60, 300, 900];

class Darstellung extends ChangeNotifier {
  Darstellung([this._speicher]);

  /// Die Darstellung der laufenden App (Tests: eigene setzen).
  static Darstellung aktuell = Darstellung(AppSpeicher.imSpeicher());

  AppSpeicher? _speicher;

  Thema thema = Thema.system;
  Schrift schrift = Schrift.normal;
  String datumsformat = datumsFormate.first;
  bool uhr24 = true;
  Sprache sprache = Sprache.deutsch;
  SperrArt sperre = SperrArt.aus;

  /// Sekunden im Hintergrund bis zur Sperre.
  int sperrZeit = 30;

  /// Zaehlt Aenderungen an Format und Sprache: dann baut der Rahmen alles neu.
  int formatStand = 0;

  Future<void> laden() async {
    final s = _speicher ??= await AppSpeicher.app('einstellungen');
    T wahl<T extends Enum>(List<T> werte, Object? name, T sonst) => werte.where((w) => w.name == name).firstOrNull ?? sonst;
    thema = wahl(Thema.values, await s.lesen('thema'), Thema.system);
    schrift = wahl(Schrift.values, await s.lesen('schrift'), Schrift.normal);
    final f = await s.lesen('datumsformat');
    datumsformat = datumsFormate.contains(f) ? f as String : datumsFormate.first;
    uhr24 = await s.lesen('uhr24') != false;
    sprache = wahl(Sprache.values, await s.lesen('sprache'), Sprache.deutsch);
    sperre = wahl(SperrArt.values, await s.lesen('sperre'), SperrArt.aus);
    final z = await s.lesen('sperre_zeit');
    sperrZeit = z is int && z >= 0 ? z : 30;
    // ohne gespeicherte PIN keine PIN-Sperre (sonst kaeme man nicht mehr hinein)
    if (sperre == SperrArt.pin && await s.lesen('sperre_pin') is! Map) sperre = SperrArt.aus;
    notifyListeners();
  }

  Future<void> _schreiben(String k, Object? v) async => (_speicher ??= await AppSpeicher.app('einstellungen')).schreiben(k, v);

  Future<void> themaSetzen(Thema t) async {
    thema = t;
    notifyListeners();
    await _schreiben('thema', t.name);
  }

  Future<void> schriftSetzen(Schrift s) async {
    schrift = s;
    notifyListeners();
    await _schreiben('schrift', s.name);
  }

  Future<void> datumsformatSetzen(String f) async {
    datumsformat = f;
    formatStand++;
    notifyListeners();
    await _schreiben('datumsformat', f);
  }

  Future<void> uhr24Setzen(bool an) async {
    uhr24 = an;
    formatStand++;
    notifyListeners();
    await _schreiben('uhr24', an);
  }

  Future<void> spracheSetzen(Sprache s) async {
    sprache = s;
    formatStand++;
    notifyListeners();
    await _schreiben('sprache', s.name);
  }

  Future<void> sperrZeitSetzen(int sekunden) async {
    sperrZeit = sekunden;
    notifyListeners();
    await _schreiben('sperre_zeit', sekunden);
  }

  /// Sperre setzen; [pin] (nur bei [SperrArt.pin]): Salz und Ableitung.
  Future<void> sperreSetzen(SperrArt art, {Map<String, String>? pin}) async {
    if (art == SperrArt.pin && pin == null) throw ArgumentError('PIN fehlt');
    await _schreiben('sperre_pin', art == SperrArt.pin ? pin : null);
    await _schreiben('sperre', art.name);
    sperre = art;
    notifyListeners();
  }

  Future<Map<String, String>?> gespeichertePin() async {
    final p = await (_speicher ??= await AppSpeicher.app('einstellungen')).lesen('sperre_pin');
    return p is Map ? p.map((k, v) => MapEntry('$k', '$v')) : null;
  }

  // ---- Werte fuer die MaterialApp ----

  ThemeMode get themaModus => switch (thema) {
        Thema.system => ThemeMode.system,
        Thema.hell => ThemeMode.light,
        Thema.dunkel || Thema.schwarz => ThemeMode.dark,
      };

  /// null = wie das Geraet (MaterialApp loest es ueber die unterstuetzten auf).
  Locale? get locale => switch (sprache) {
        Sprache.system => null,
        Sprache.deutsch => const Locale('de', 'CH'),
        Sprache.englisch => const Locale('en'),
      };

  /// Englisch tatsaechlich in Gebrauch (auch ueber „wie das Gerät“).
  bool get englisch => switch (sprache) {
        Sprache.englisch => true,
        Sprache.deutsch => false,
        Sprache.system => PlatformDispatcher.instance.locale.languageCode == 'en',
      };

  // ---- Formate ----

  String _zwei(int x) => x.toString().padLeft(2, '0');

  /// Uhrzeit: 14:05 oder 2:05 PM.
  String uhr(DateTime z) {
    if (uhr24) return '${_zwei(z.hour)}:${_zwei(z.minute)}';
    final h = z.hour % 12 == 0 ? 12 : z.hour % 12;
    return '$h:${_zwei(z.minute)} ${z.hour < 12 ? 'AM' : 'PM'}';
  }

  /// Datum im gewaehlten Format.
  String datum(DateTime z) => formatieren(datumsformat, z, englisch: englisch);

  /// Datum ohne Jahr (Chatliste): 3.12., 03/12, December 3 …
  String datumKurz(DateTime z) => formatieren(ohneJahr(datumsformat), z, englisch: englisch);

  String datumZeit(DateTime z) => '${datum(z)} ${uhr(z)}';

  String get heute => englisch ? 'Today' : 'Heute';
  String get gestern => englisch ? 'yesterday' : 'gestern';
  String get gesternGross => englisch ? 'Yesterday' : 'Gestern';

  /// Kurzer Wochentag (Montag = 1).
  String wochentag(int tag) =>
      (englisch ? const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'] : const ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'])[tag - 1];
}

const _monateDe = ['Januar', 'Februar', 'März', 'April', 'Mai', 'Juni', 'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember'];
const _monateEn = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// Muster mit d, dd, M, MM, MMMM, yy, yyyy; alles andere bleibt stehen.
String formatieren(String muster, DateTime z, {bool englisch = false}) {
  final b = StringBuffer();
  var i = 0;
  while (i < muster.length) {
    final c = muster[i];
    var n = 1;
    while (i + n < muster.length && muster[i + n] == c) {
      n++;
    }
    final teil = switch (c) {
      'd' => n >= 2 ? z.day.toString().padLeft(2, '0') : '${z.day}',
      'M' => n >= 3
          ? (englisch ? _monateEn : _monateDe)[z.month - 1]
          : (n == 2 ? z.month.toString().padLeft(2, '0') : '${z.month}'),
      'y' => n >= 3 ? '${z.year}' : (z.year % 100).toString().padLeft(2, '0'),
      _ => muster.substring(i, i + n),
    };
    b.write(teil);
    i += n;
  }
  return b.toString();
}

/// Muster ohne Jahr: „dd.MM.yyyy“ → „dd.MM.“ (Punkt bleibt, wie bisher
/// „3.12.“), „yyyy-MM-dd“ → „MM-dd“, „d MMMM yyyy“ → „d MMMM“.
String ohneJahr(String muster) {
  final a = muster.indexOf('y');
  if (a < 0) return muster;
  var e = a;
  while (e < muster.length && muster[e] == 'y') {
    e++;
  }
  if (a == 0) {
    // Jahr vorne: auch das Trennzeichen danach weg
    return muster.substring(e < muster.length ? e + 1 : e);
  }
  final vor = muster[a - 1];
  final rest = muster.substring(e);
  return vor == '.' ? muster.substring(0, a) + rest : muster.substring(0, a - 1) + rest;
}
