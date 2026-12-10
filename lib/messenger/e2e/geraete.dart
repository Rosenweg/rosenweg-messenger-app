// SPDX-License-Identifier: GPL-3.0-or-later
/// „Meine Geräte“ wie die PWA (`openDevices`, `renderDevices`): die eigenen
/// angemeldeten Geräte aus `GET /api/link/devices`, mit Name, Plattform und
/// zuletzt aktiv. Den Verlauf von Hand an ein Gerät übertragen macht
/// [E2eDm.verlaufUebertragen] (lib/messenger/e2e/dm.dart).
library;

import 'krypto.dart' as krypto;

/// Ein eigenes Gerät mit Schlüssel (Zeile aus `/api/link/devices`).
class EigenesGeraet {
  EigenesGeraet({required this.deviceId, required this.pubkey, this.label, this.hinzugefuegt, this.zuletzt, this.diesesGeraet = false});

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
    );
  }

  final String deviceId;
  final String pubkey;
  final String? label;
  final DateTime? hinzugefuegt;
  final DateTime? zuletzt;
  final bool diesesGeraet;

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

/// Kein Ziel für die Übertragung (Schlüssel geändert, nicht bestätigt).
class UebertragungAbgelehnt implements Exception {
  UebertragungAbgelehnt(this.text);
  final String text;
  @override
  String toString() => text;
}
