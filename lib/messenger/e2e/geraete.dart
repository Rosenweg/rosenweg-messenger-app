// SPDX-License-Identifier: GPL-3.0-or-later
/// „Meine Geräte“ wie die PWA (`openDevices`, `renderDevices`): die eigenen
/// angemeldeten Geräte aus `GET /api/link/devices`, mit Name, Plattform und
/// zuletzt aktiv. Den Verlauf von Hand an ein Gerät übertragen macht
/// [E2eDm.verlaufUebertragen] (lib/messenger/e2e/dm.dart).
library;

import 'krypto.dart' as krypto;

/// Ein eigenes Gerät mit Schlüssel (Zeile aus `/api/link/devices`).
class EigenesGeraet {
  EigenesGeraet({
    required this.deviceId,
    required this.pubkey,
    this.label,
    this.hinzugefuegt,
    this.zuletzt,
    this.diesesGeraet = false,
    this.vertraut,
    this.kannBestaetigen,
  });

  /// Eine Zeile der Server-Antwort; null = unbrauchbar (ohne ID oder Schlüssel).
  static EigenesGeraet? aus(Object? j, {String? meineId}) {
    if (j is! Map || j['deviceId'] is! String || j['pubkey'] is! String) return null;
    final id = j['deviceId'] as String;
    return EigenesGeraet(
      deviceId: id,
      pubkey: j['pubkey'] as String,
      label: j['label'] is String ? j['label'] as String : null,
      hinzugefuegt: j['addedAt'] == null ? null : DateTime.tryParse('${j['addedAt']}')?.toLocal(),
      zuletzt: j['lastSeen'] == null ? null : DateTime.tryParse('${j['lastSeen']}')?.toLocal(),
      diesesGeraet: id == meineId,
      vertraut: j['trusted'] is bool ? j['trusted'] as bool : null,
      kannBestaetigen: j['canConfirm'] is bool ? j['canConfirm'] as bool : null,
    );
  }

  final String deviceId;
  final String pubkey;
  final String? label;
  final DateTime? hinzugefuegt;
  final DateTime? zuletzt;
  final bool diesesGeraet;

  /// Bestätigt (`trusted`): der aktuelle Schlüssel des Geräts ist bestätigt, es
  /// bekommt den Verlauf. null = der Server sagt es (noch) nicht.
  final bool? vertraut;

  /// Darf Verlaufsanfragen anderer eigener Geräte entscheiden (`canConfirm`:
  /// bestätigt und mit Signaturschlüssel). null = unbekannt.
  final bool? kannBestaetigen;

  /// Verlauf-Postfach des Servers (`hist-…`): kein echtes Gerät, keine Übertragung.
  bool get verlaufPostfach => deviceId.startsWith('hist-');

  String get fingerabdruck => krypto.fingerabdruck(pubkey);

  /// Anzeigename: Name des Geräts; alte Zeilen der PWA mit rohem User-Agent
  /// („Mozilla/…“) oder ohne Namen als Gerätetyp (`prettyDeviceLabel`).
  String get name {
    final t = String.fromCharCodes((label ?? '').replaceAll(RegExp(r'[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]', unicode: true), '').runes.take(60))
        .trim();
    if (t.isEmpty || RegExp(r'^Mozilla/', caseSensitive: false).hasMatch(t)) return _typAusAgent(t);
    return t;
  }

  /// Plattform, soweit aus dem Namen erkennbar (die Apps melden
  /// „Rosenweg Messenger (Android)“, „… (Browser)“, die PWA das Modell oder
  /// den Gerätetyp). null = unbekannt.
  GeraetePlattform? get plattform => plattformAus(label);
}

enum GeraetePlattform {
  android('Android'),
  ios('iPhone/iPad'),
  mac('Mac'),
  windows('Windows'),
  linux('Linux'),
  browser('Browser');

  const GeraetePlattform(this.text);
  final String text;
}

GeraetePlattform? plattformAus(String? label) {
  final l = (label ?? '').toLowerCase();
  if (l.isEmpty) return null;
  // Rosenweg-Apps: Plattform in Klammern am Ende
  if (l.contains('(browser)')) return GeraetePlattform.browser;
  if (l.contains('mozilla/')) {
    // roher User-Agent der alten PWA: immer ein Browser
    return GeraetePlattform.browser;
  }
  if (l.contains('android')) return GeraetePlattform.android;
  if (l.contains('iphone') || l.contains('ipad') || l.contains('ios')) return GeraetePlattform.ios;
  if (l.contains('windows')) return GeraetePlattform.windows;
  if (l.contains('mac')) return GeraetePlattform.mac;
  if (l.contains('linux') || l.contains('chromebook')) return GeraetePlattform.linux;
  return null;
}

String _typAusAgent(String ua) {
  bool hat(String m) => RegExp(m, caseSensitive: false).hasMatch(ua);
  if (hat('iPhone')) return 'iPhone';
  if (hat('iPad')) return 'iPad';
  if (hat('Android')) return 'Android-Gerät';
  if (hat('CrOS')) return 'Chromebook';
  if (hat('Windows')) return 'Windows-PC';
  if (hat('Mac OS X|Macintosh')) return 'Mac';
  if (hat('Linux')) return 'Linux-PC';
  return 'Gerät';
}

/// Antwort von `GET /api/link/devices` → Liste, dieses Gerät zuerst, dann
/// zuletzt aktiv absteigend.
List<EigenesGeraet> geraeteAus(Object? antwort, {String? meineId}) {
  final roh = antwort is Map && antwort['devices'] is List ? antwort['devices'] as List : const [];
  final l = [
    for (final d in roh)
      if (EigenesGeraet.aus(d, meineId: meineId) case final g? when !g.verlaufPostfach) g,
  ];
  int zeit(EigenesGeraet g) => (g.zuletzt ?? g.hinzugefuegt)?.millisecondsSinceEpoch ?? 0;
  l.sort((a, b) {
    if (a.diesesGeraet != b.diesesGeraet) return a.diesesGeraet ? -1 : 1;
    return zeit(b).compareTo(zeit(a));
  });
  return l;
}

/// Datum und Uhrzeit kurz (heute nur die Uhrzeit).
String geraetZeit(DateTime z, {DateTime? jetzt}) {
  final n = jetzt ?? DateTime.now();
  String zwei(int x) => x.toString().padLeft(2, '0');
  final uhr = '${zwei(z.hour)}:${zwei(z.minute)}';
  if (z.year == n.year && z.month == n.month && z.day == n.day) return 'heute $uhr';
  return '${z.day}.${z.month}.${z.year} $uhr';
}

/// Eigenes Gerät, das Verlaufsanfragen bestätigen darf (Server: `confirmers`,
/// nur in den letzten 45 Tagen aktive).
class Bestaetiger {
  Bestaetiger({required this.deviceId, this.label, this.zuletzt});
  final String deviceId;
  final String? label;
  final DateTime? zuletzt;

  String get name => EigenesGeraet(deviceId: deviceId, pubkey: '', label: label).name;

  /// «Name» (zuletzt aktiv …)
  String text({DateTime? jetzt}) => '«$name»${zuletzt == null ? '' : ' (zuletzt aktiv ${geraetZeit(zuletzt!, jetzt: jetzt)})'}';

  static List<Bestaetiger> aus(Object? l) => [
        if (l is List)
          for (final g in l)
            if (g is Map && g['deviceId'] is String)
              Bestaetiger(
                deviceId: g['deviceId'] as String,
                label: g['label'] is String ? g['label'] as String : null,
                zuletzt: g['lastSeen'] == null ? null : DateTime.tryParse('${g['lastSeen']}')?.toLocal(),
              ),
      ];
}

/// „auf «A» (zuletzt aktiv …) oder «B»“; leer, wenn keins bestätigen kann.
String bestaetigerText(List<Bestaetiger> l, {DateTime? jetzt}) => l.take(4).map((b) => b.text(jetzt: jetzt)).join(' oder ');

/// Anderes eigenes Gerät, das auf eine Bestätigung wartet, die dieses Gerät
/// nicht geben darf (Server: `waiting`, ohne Schlüssel).
class WartendesGeraet {
  WartendesGeraet({required this.id, required this.deviceId, this.label, this.seit, this.bis});
  final String id;
  final String deviceId;
  final String? label;
  final DateTime? seit;
  final DateTime? bis;

  String get name => EigenesGeraet(deviceId: deviceId, pubkey: '', label: label).name;

  static List<WartendesGeraet> aus(Object? l) => [
        if (l is List)
          for (final g in l)
            if (g is Map && g['deviceId'] is String && !(g['deviceId'] as String).startsWith('hist-'))
              WartendesGeraet(
                id: '${g['id']}',
                deviceId: g['deviceId'] as String,
                label: g['label'] is String ? g['label'] as String : null,
                seit: DateTime.tryParse('${g['createdAt']}')?.toLocal(),
                bis: DateTime.tryParse('${g['expiresAt']}')?.toLocal(),
              ),
      ];
}

/// Warum dieses Gerät nicht bestätigen darf und wo es geht (Fenster, Meldung).
String nichtBestaetigenText({required bool? vertraut, required List<Bestaetiger> bestaetiger, DateTime? jetzt}) {
  final warum = vertraut == true
      ? 'Dieses Gerät darf nicht bestätigen, weil es beim Server keinen Signaturschlüssel hinterlegt hat.'
      : 'Dieses Gerät darf nicht bestätigen, weil es selbst noch nicht bestätigt ist.';
  final wo = bestaetigerText(bestaetiger, jetzt: jetzt);
  return wo.isEmpty
      ? '$warum Im Moment kann keines deiner Geräte bestätigen: es war keines der bestätigten Geräte in den letzten 45 Tagen aktiv.'
      : '$warum Bestätige auf $wo.';
}

/// Der Entscheid über eine Verlaufsanfrage ging nicht; [text] ist für die Person.
class EntscheidFehler implements Exception {
  EntscheidFehler(this.text, {this.nichtVertraut = false});
  final String text;

  /// Der Server lässt dieses Gerät nicht entscheiden (nicht bestätigt).
  final bool nichtVertraut;
  @override
  String toString() => text;
}

/// Antworten von `…/challenge` und `…/decision` verständlich.
EntscheidFehler entscheidFehlerAus(int status, String? fehler) {
  if (status == 403 && fehler == 'not a trusted device') {
    return EntscheidFehler(
        'Dieses Gerät darf nicht bestätigen, weil es selbst noch nicht bestätigt ist. '
        'Bestätige auf einem bereits bestätigten Gerät (Einstellungen → Meine Geräte).',
        nichtVertraut: true);
  }
  if (status == 403 && fehler == 'bad signature') {
    return EntscheidFehler(
        'Bestätigen ging nicht: der Server erkennt den Schlüssel dieses Geräts nicht (mehr). '
        'Bestätige auf einem anderen bestätigten Gerät (Einstellungen → Meine Geräte).',
        nichtVertraut: true);
  }
  if (status == 403) return EntscheidFehler('Bestätigen ging nicht: die Sicherheitsabfrage ist abgelaufen. Bitte nochmals versuchen.');
  if (status == 409) {
    return EntscheidFehler('Die Anfrage ist nicht mehr offen (abgelaufen oder schon entschieden). Das neue Gerät fragt von selbst erneut.');
  }
  if (status == 429) return EntscheidFehler('Zu viele Versuche. Bitte in einer Minute nochmals.');
  return EntscheidFehler('Bestätigen ging nicht (Fehler $status). Bitte später nochmals versuchen.');
}

/// Kein Ziel für die Übertragung (Schlüssel geändert, nicht bestätigt).
class UebertragungAbgelehnt implements Exception {
  UebertragungAbgelehnt(this.text);
  final String text;
  @override
  String toString() => text;
}
