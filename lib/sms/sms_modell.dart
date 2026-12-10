// SPDX-License-Identifier: GPL-3.0-or-later
/// SMS/MMS (Stufe 2): Typen und reine Regeln, ohne Plattform. Die Werte kommen
/// aus dem Telephony-Provider von Android (android/.../sms/SmsLeser.kt).
library;

/// Typen wie Telephony.Sms.TYPE bzw. Mms.MESSAGE_BOX.
abstract final class SmsTyp {
  static const eingang = 1;
  static const gesendet = 2;
  static const entwurf = 3;
  static const ausgang = 4;
  static const fehler = 5;
  static const wartet = 6;
}

/// Telephony.Sms.STATUS
abstract final class SmsStatus {
  static const keiner = -1;
  static const zugestellt = 0;
  static const unterwegs = 32;
  static const fehler = 64;
}

int _i(Object? o) => o is num ? o.toInt() : int.tryParse('$o') ?? 0;
DateTime _zeit(Object? o) => DateTime.fromMillisecondsSinceEpoch(_i(o));

class SmsGespraech {
  SmsGespraech({
    required this.id,
    required this.adressen,
    this.namen = const [],
    this.snippet = '',
    required this.datum,
    this.ungelesen = 0,
    this.anzahl = 0,
  });

  factory SmsGespraech.aus(Map<Object?, Object?> m) => SmsGespraech(
        id: _i(m['id']),
        adressen: [for (final a in (m['adressen'] as List? ?? const [])) '$a'],
        namen: [for (final n in (m['namen'] as List? ?? const [])) n as String?],
        snippet: '${m['snippet'] ?? ''}',
        datum: _zeit(m['datum']),
        ungelesen: _i(m['ungelesen']),
        anzahl: _i(m['anzahl']),
      );

  final int id;
  final List<String> adressen;
  final List<String?> namen;
  final String snippet;
  final DateTime datum;
  final int ungelesen;
  final int anzahl;

  bool get istGruppe => adressen.length > 1;

  /// Name aus den Kontakten, sonst die Nummer.
  String anzeige(int i) => (i < namen.length ? namen[i] : null) ?? adressen[i];

  String get titel => [for (var i = 0; i < adressen.length; i++) anzeige(i)].join(', ');

  /// Liste-Kennung neben den Rosenweg-Chats.
  String get listenId => 'sms:$id';
}

class SmsAnhang {
  const SmsAnhang({required this.teil, required this.typ, this.name = ''});
  factory SmsAnhang.aus(Map<Object?, Object?> m) => SmsAnhang(teil: _i(m['teil']), typ: '${m['typ'] ?? ''}', name: '${m['name'] ?? ''}');

  final int teil;
  final String typ;
  final String name;

  bool get istBild => typ.startsWith('image/');
  bool get istVideo => typ.startsWith('video/');
  bool get istTon => typ.startsWith('audio/');
  bool get istVcard => typ == 'text/x-vcard' || typ == 'text/vcard' || name.toLowerCase().endsWith('.vcf');
}

class SmsNachricht {
  SmsNachricht({
    required this.id,
    required this.mms,
    required this.threadId,
    this.adresse = '',
    this.text = '',
    this.betreff = '',
    required this.datum,
    this.gesendetAm,
    required this.typ,
    this.status = SmsStatus.keiner,
    this.gelesen = true,
    this.sim = -1,
    this.anhaenge = const [],
  });

  factory SmsNachricht.aus(Map<Object?, Object?> m) {
    final g = _i(m['datumGesendet']);
    return SmsNachricht(
      id: _i(m['id']),
      mms: m['mms'] == true,
      threadId: _i(m['threadId']),
      adresse: '${m['adresse'] ?? ''}',
      text: '${m['text'] ?? ''}',
      betreff: '${m['betreff'] ?? ''}',
      datum: _zeit(m['datum']),
      gesendetAm: g > 0 ? _zeit(g) : null,
      typ: _i(m['typ']),
      status: m['status'] == null ? SmsStatus.keiner : _i(m['status']),
      gelesen: m['gelesen'] != false,
      sim: m['sim'] == null ? -1 : _i(m['sim']),
      anhaenge: [for (final a in (m['anhaenge'] as List? ?? const [])) SmsAnhang.aus(a as Map<Object?, Object?>)],
    );
  }

  final int id;
  final bool mms;
  final int threadId;
  final String adresse;
  final String text;
  final String betreff;
  final DateTime datum;
  final DateTime? gesendetAm;
  final int typ;
  final int status;
  final bool gelesen;
  final int sim;
  final List<SmsAnhang> anhaenge;

  bool get eingehend => typ == SmsTyp.eingang;
  bool get fehlgeschlagen => typ == SmsTyp.fehler || (!mms && status == SmsStatus.fehler);
  bool get unterwegs => typ == SmsTyp.ausgang || typ == SmsTyp.wartet;
  bool get zugestellt => !mms && typ == SmsTyp.gesendet && status == SmsStatus.zugestellt;

  /// Schluessel im Papierkorb: "s12" (SMS) oder "m7" (MMS).
  String get schluessel => '${mms ? 'm' : 's'}$id';
}

/// Eine geplante Nachricht (android/.../sms/SmsGeplant.kt).
class GeplanteSms {
  const GeplanteSms({required this.id, required this.threadId, required this.adressen, required this.text, required this.zeit, this.sim = -1, this.anhaenge = const []});
  factory GeplanteSms.aus(Map<String, dynamic> m) => GeplanteSms(
        id: _i(m['id']),
        threadId: _i(m['threadId']),
        adressen: [for (final a in (m['adressen'] as List? ?? const [])) '$a'],
        text: '${m['text'] ?? ''}',
        zeit: _zeit(m['zeit']),
        sim: m['sim'] == null ? -1 : _i(m['sim']),
        anhaenge: [for (final a in (m['anhaenge'] as List? ?? const [])) '${(a as Map)['name'] ?? ''}'],
      );

  final int id;
  final int threadId;
  final List<String> adressen;
  final String text;
  final DateTime zeit;
  final int sim;
  final List<String> anhaenge;
}

class SmsSim {
  const SmsSim({required this.id, required this.platz, required this.name});
  factory SmsSim.aus(Map<Object?, Object?> m) => SmsSim(id: _i(m['id']), platz: _i(m['platz']), name: '${m['name'] ?? ''}');
  final int id;
  final int platz;
  final String name;
  String get anzeige => 'SIM $platz – $name';
}

class SmsKontakt {
  const SmsKontakt({required this.name, required this.nummern});
  factory SmsKontakt.aus(Map<Object?, Object?> m) =>
      SmsKontakt(name: '${m['name'] ?? ''}', nummern: [for (final n in (m['nummern'] as List? ?? const [])) '$n']);
  final String name;
  final List<String> nummern;
}

/// Zustand von Android: geteiltes Telefon, Standard-SMS-App, Rechte.
class SmsModus {
  const SmsModus({this.telefonie = false, this.geteilt = false, this.standard = false, this.smsRecht = false, this.kontakte = false, this.telefon = false});
  factory SmsModus.aus(Map<Object?, Object?> m) => SmsModus(
        telefonie: m['telefonie'] == true,
        geteilt: m['geteilt'] == true,
        standard: m['standard'] == true,
        smsRecht: m['smsRecht'] == true,
        kontakte: m['kontakte'] == true,
        telefon: m['telefon'] == true,
      );
  final bool telefonie;
  final bool geteilt;
  final bool standard;
  final bool smsRecht;
  final bool kontakte;
  final bool telefon;

  /// SMS in der App: nur auf dem geteilten Telefon und als Standard-SMS-App.
  bool get smsAn => geteilt && standard;

  /// Geteilt, aber noch nicht Standard-SMS-App: Knopf "Als SMS-App einrichten".
  bool get einrichten => geteilt && telefonie && !standard;

  /// Privat und (aus einer frueheren Version) noch Standard-SMS-App: Hinweis.
  bool get rolleAbgeben => !geteilt && standard;
}

/// Einstellungen wie Config.kt des Forks (Standardwerte gleich).
class SmsEinstellungen {
  SmsEinstellungen([Map<String, dynamic>? m]) : _m = {...?m};
  final Map<String, dynamic> _m;

  bool _b(String k, bool s) => _m[k] is bool ? _m[k] as bool : s;

  bool get zeichenzaehler => _b('zeichenzaehler', false);
  bool get einfacheZeichen => _b('einfacheZeichen', false);
  bool get enterSendet => _b('enterSendet', false);
  bool get zustellberichte => _b('zustellberichte', false);
  bool get langAlsMms => _b('langAlsMms', false);
  bool get gruppenMms => _b('gruppenMms', true);

  /// Gruppen-MMS schon gewaehlt (Abfrage beim ersten Gruppenversand oder
  /// Schalter in den Einstellungen), wie isGroupMessageMmsPreferenceResolved des Forks.
  bool get gruppenMmsEntschieden => _m['gruppenMms'] is bool;
  bool get papierkorb => _b('papierkorb', false);
  bool get archivBehalten => _b('archivBehalten', false);
  bool get unbekannteSperren => _b('unbekannteSperren', false);

  /// 1 Absender und Text, 2 nur Absender, 3 nichts
  int get sperrbildschirm => _m['sperrbildschirm'] is int ? _m['sperrbildschirm'] as int : 1;

  /// Bytes je MMS-Anhang, -1 = ohne Grenze (Standard 200 KB wie im Fork)
  int get mmsGrenze => _m['mmsGrenze'] is int ? _m['mmsGrenze'] as int : 204800;

  SmsEinstellungen mit(String k, Object v) => SmsEinstellungen({..._m, k: v});
  Map<String, dynamic> get json => {..._m};
}

/// Auswahl fuer das MMS-Groessenlimit (wie im Fork).
const mmsGrenzen = <int, String>{
  102400: '100 KB',
  204800: '200 KB',
  307200: '300 KB',
  614400: '600 KB',
  1048576: '1 MB',
  2097152: '2 MB',
  -1: 'ohne Grenze',
};

const sperrbildschirmText = <int, String>{
  1: 'Absender und Text',
  2: 'Nur Absender',
  3: 'Nichts',
};

// --- Zeichen und Laenge ---

const _gsm = '@£\$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞÆæßÉ !"#¤%&\'()*+,-./0123456789:;<=>?'
    '¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà';
const _gsmErweitert = '^{}\\[~]|€\f';

/// Laenge wie SmsMessage.calculateLength: (Teile, Zeichen uebrig im letzten
/// Teil, Unicode). GSM-7: 160 je SMS, 153 je Teil; sonst 70 bzw. 67.
({int teile, int uebrig, bool unicode}) smsLaenge(String text) {
  var einheiten = 0;
  var unicode = false;
  for (final r in text.runes) {
    final z = String.fromCharCode(r);
    if (_gsm.contains(z)) {
      einheiten++;
    } else if (_gsmErweitert.contains(z)) {
      einheiten += 2;
    } else {
      unicode = true;
      break;
    }
  }
  if (unicode) einheiten = text.length; // UTF-16-Einheiten
  final einzeln = unicode ? 70 : 160;
  final teil = unicode ? 67 : 153;
  if (einheiten <= einzeln) return (teile: 1, uebrig: einzeln - einheiten, unicode: unicode);
  final teile = (einheiten + teil - 1) ~/ teil;
  return (teile: teile, uebrig: teile * teil - einheiten, unicode: unicode);
}

const _ohneZeichen = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ù': 'u',
  'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y', 'À': 'A', 'Á': 'A', 'Â': 'A', 'Ã': 'A', 'Ä': 'A', 'Å': 'A',
  'Ç': 'C', 'È': 'E', 'É': 'E', 'Ê': 'E', 'Ë': 'E', 'Ì': 'I', 'Í': 'I', 'Î': 'I', 'Ï': 'I', 'Ñ': 'N', 'Ò': 'O',
  'Ó': 'O', 'Ô': 'O', 'Õ': 'O', 'Ö': 'O', 'Ù': 'U', 'Ú': 'U', 'Û': 'U', 'Ü': 'U', 'Ý': 'Y',
};

/// "Einfache Zeichen": Akzente weg (wie normalizeString im Fork). Gesendet
/// wird mit derselben Regel in Kotlin (java.text.Normalizer); hier fuer den
/// Zeichenzaehler.
String einfacheZeichen(String t) => t.split('').map((z) => _ohneZeichen[z] ?? z).join();

// --- Nummern ---

/// Leerzeichen, Striche, Klammern und Punkte weg (wie PhoneNumberUtils.stripSeparators).
String nummerNormal(String s) => s.replaceAll(RegExp(r'[\s\-().]'), '');

/// Gleiche Nummer? Letzte 9 Ziffern (079 … = +4179 …).
bool gleicheNummer(String a, String b) {
  String z(String s) => s.replaceAll(RegExp(r'\D'), '');
  final x = z(a), y = z(b);
  if (x.isEmpty || y.isEmpty) return a.trim() == b.trim();
  final n = x.length < 9 || y.length < 9 ? (x.length < y.length ? x.length : y.length) : 9;
  return x.substring(x.length - n) == y.substring(y.length - n);
}

/// Kurznummer mit Buchstaben (z. B. "Swisscom"): darauf antworten geht nicht.
bool istKurznummerMitBuchstaben(String a) =>
    !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(a) && a.runes.any((r) => RegExp(r'[A-Za-zÄÖÜäöü]').hasMatch(String.fromCharCode(r)));

/// Hinweis zu einer Nummer, auf die man nicht senden kann (InvalidNumberDialog
/// des Forks); null = in Ordnung. Mail-Adressen gehen (MMS an E-Mail).
String? ungueltigeNummer(String a) {
  final t = a.trim();
  if (t.isEmpty) return 'Keine Nummer.';
  if (RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(t)) return null;
  if (istKurznummerMitBuchstaben(t)) return kurznummerHinweis;
  if (t.replaceAll(RegExp(r'\D'), '').length < 3) return '„$t“ ist keine gültige Telefonnummer.';
  return null;
}

/// Text des Forks (invalid_short_code_desc) auf Deutsch.
const kurznummerHinweis = 'Auf Kurznummern antwortet man nur, wenn sie aus Ziffern bestehen wie «503501», '
    'nicht bei Namen oder Buchstaben und Ziffern wie «AB-CD0».';

/// Gesperrte Nummern aus einer Datei: getrennt mit Komma (Export des Forks),
/// Strichpunkt oder Zeilenumbruch; ohne Doppelte.
List<String> nummernAus(String text) {
  final l = <String>[];
  for (final t in text.split(RegExp(r'[,;\r\n]'))) {
    final n = nummerNormal(t);
    if (n.isNotEmpty && !l.any((x) => x == n)) l.add(n);
  }
  return l;
}

/// Empfaenger aus einem Eingabefeld: getrennt mit Komma, Strichpunkt oder Zeilenumbruch.
List<String> empfaengerAus(String s) => [
      for (final t in s.split(RegExp(r'[,;\n]')))
        if (nummerNormal(t).isNotEmpty) nummerNormal(t),
    ];

// --- vCard ---

class VKarte {
  const VKarte({required this.name, this.telefon = const [], this.mail = const [], this.firma = ''});
  final String name;
  final List<String> telefon;
  final List<String> mail;
  final String firma;
}

/// Einfache vCard (2.1/3.0/4.0): Name, Telefon, Mail, Firma; mehrere Karten moeglich.
List<VKarte> vcardLesen(String text) {
  final l = <VKarte>[];
  // gefaltete Zeilen (Fortsetzung mit Leerzeichen) zusammenziehen
  final zeilen = text.replaceAll('\r\n', '\n').replaceAll(RegExp(r'\n[ \t]'), '').split('\n');
  String? fn, n, org;
  var tel = <String>[], mail = <String>[];
  for (final z in zeilen) {
    final p = z.indexOf(':');
    if (p < 0) continue;
    final kopf = z.substring(0, p).toUpperCase();
    final wert = z.substring(p + 1).trim();
    final schl = kopf.split(';').first.split('.').last;
    switch (schl) {
      case 'BEGIN':
        fn = n = org = null;
        tel = [];
        mail = [];
      case 'FN':
        fn = wert;
      case 'N':
        n = wert.split(';').where((s) => s.isNotEmpty).toList().reversed.join(' ');
      case 'TEL':
        tel.add(wert.replaceFirst(RegExp(r'^tel:', caseSensitive: false), ''));
      case 'EMAIL':
        mail.add(wert);
      case 'ORG':
        org = wert.replaceAll(';', ' ').trim();
      case 'END':
        l.add(VKarte(name: fn ?? n ?? tel.firstOrNull ?? 'Kontakt', telefon: tel, mail: mail, firma: org ?? ''));
    }
  }
  return l;
}

String _vcardWert(String s) => s.replaceAll('\\', '\\\\').replaceAll(',', '\\,').replaceAll(';', '\\;').replaceAll('\n', '\\n');

/// Kontakt als vCard 3.0 zum Senden (MMS-Anhang text/x-vcard).
String vcardSchreiben(SmsKontakt k) {
  final teile = k.name.trim().split(RegExp(r'\s+'));
  final nach = teile.length > 1 ? teile.last : k.name.trim();
  final vor = teile.length > 1 ? teile.sublist(0, teile.length - 1).join(' ') : '';
  return [
    'BEGIN:VCARD',
    'VERSION:3.0',
    'N:${_vcardWert(nach)};${_vcardWert(vor)};;;',
    'FN:${_vcardWert(k.name.trim())}',
    for (final n in k.nummern) 'TEL;TYPE=CELL:$n',
    'END:VCARD',
    '',
  ].join('\r\n');
}

/// Dateiname fuer eine vCard ("Anna Muster.vcf").
String vcardName(SmsKontakt k) {
  final n = k.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
  return '${n.isEmpty ? 'kontakt' : n}.vcf';
}

/// Stichwoerter-Datei (Export/Import): eine Zeile je Stichwort.
List<String> stichwoerterAus(String text) {
  final s = <String>{};
  for (final z in text.split(RegExp(r'\r?\n'))) {
    final t = z.trim();
    if (t.isNotEmpty) s.add(t);
  }
  return s.toList();
}

/// Text gesperrt? (Gross/klein egal, Teilwort reicht – wie der Fork.)
bool stichwortGesperrt(String text, Iterable<String> woerter) {
  final k = text.toLowerCase();
  return woerter.any((w) => w.trim().isNotEmpty && k.contains(w.trim().toLowerCase()));
}
