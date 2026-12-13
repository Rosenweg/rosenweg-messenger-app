// SPDX-License-Identifier: GPL-3.0-or-later
/// Dauerhafter Speicher im Browser (nur Web), wie die PWA
/// (`ensurePersistentStorage`): Der Schluessel fuer Direktnachrichten liegt im
/// Speicher der Seite. Raeumt der Browser ihn weg (Platzmangel, In-App- oder
/// privates Fenster, nicht installiert), bekommt das Geraet beim naechsten
/// Besuch einen neuen Schluessel und alte Direktnachrichten sind nicht mehr
/// lesbar. Darum `navigator.storage.persist()` erbitten und, wenn der Browser
/// es nicht zusagt, warnen (Band mit „Später“ fuer 30 Tage, Einstellungen).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import 'browser_stub.dart' if (dart.library.js_interop) 'browser_web.dart' as plattform;

class SpeicherDauer {
  SpeicherDauer._();

  /// Nur im Browser.
  static bool get moeglich => _testMoeglich ?? kIsWeb;
  static bool? _testMoeglich;

  /// Tests: wie im Browser (true) bzw. zurueck (null).
  @visibleForTesting
  static set testMoeglich(bool? v) => _testMoeglich = v;

  /// Fragt den Browser: haelt er den Speicher? [erbitten]: sonst um Dauer
  /// bitten. null = unbekannt (keine Storage-API). Fuer Tests ersetzbar.
  @visibleForTesting
  static Future<bool?> Function({required bool erbitten}) browser = plattform.speicherDauerhaft;

  /// true = dauerhaft, false = kann weggeraeumt werden, null = unbekannt/nicht Web.
  static final stand = ValueNotifier<bool?>(null);

  static Future<bool?>? _laeuft;

  /// Einmal je Start (Band) bzw. erneut auf Wunsch (Einstellungen).
  static Future<bool?> pruefen({bool erbitten = true}) {
    if (!moeglich) return Future.value(null);
    return _laeuft ??= () async {
      try {
        final ok = await browser(erbitten: erbitten);
        stand.value = ok;
        return ok;
      } catch (e) {
        Protokoll.schreiben('Speicher: dauerhaft?', e);
        return null;
      } finally {
        _laeuft = null;
      }
    }();
  }

  static const _spaeterSchluessel = 'speicher_warnung_bis';

  /// Band weggetippt: 30 Tage Ruhe (wie die PWA).
  static Future<void> spaeter() async {
    final s = await AppSpeicher.app('einstellungen');
    await s.schreiben(_spaeterSchluessel, DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch);
  }

  static Future<bool> _ruhig() async {
    final s = await AppSpeicher.app('einstellungen');
    final bis = await s.lesen(_spaeterSchluessel);
    return bis is num && DateTime.now().millisecondsSinceEpoch < bis;
  }

  @visibleForTesting
  static void zuruecksetzen() {
    stand.value = null;
    _laeuft = null;
  }
}

const speicherWarnText = 'Dieser Browser speichert deinen Chat-Schlüssel evtl. nicht dauerhaft – dann gehen '
    'die Direktnachrichten auf diesem Gerät verloren. Bitte den Messenger in Chrome, Edge, Firefox oder Safari '
    'öffnen und installieren („Zum Startbildschirm hinzufügen“ bzw. „App installieren“), nicht im In-App- oder '
    'privaten Fenster.';

/// Band oben (nur Web): erscheint, wenn der Browser den Speicher nicht
/// dauerhaft zusagt; „Später“ = 30 Tage Ruhe.
class SpeicherBand extends StatefulWidget {
  const SpeicherBand({super.key});

  @override
  State<SpeicherBand> createState() => _SpeicherBandState();
}

class _SpeicherBandState extends State<SpeicherBand> {
  var _zeigen = false;

  @override
  void initState() {
    super.initState();
    unawaited(_pruefen());
  }

  Future<void> _pruefen() async {
    if (!SpeicherDauer.moeglich) return;
    final ok = await SpeicherDauer.pruefen();
    if (ok != false || await SpeicherDauer._ruhig()) return;
    if (mounted) setState(() => _zeigen = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_zeigen) return const SizedBox.shrink();
    final f = Theme.of(context).colorScheme;
    return Material(
      key: const Key('speicher-band'),
      color: f.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Row(children: [
          Icon(Icons.warning_amber_rounded, color: f.onTertiaryContainer),
          const SizedBox(width: 10),
          Expanded(child: Text(speicherWarnText, style: TextStyle(color: f.onTertiaryContainer))),
          TextButton(
            onPressed: () {
              setState(() => _zeigen = false);
              unawaited(SpeicherDauer.spaeter());
            },
            child: const Text('Später'),
          ),
        ]),
      ),
    );
  }
}
