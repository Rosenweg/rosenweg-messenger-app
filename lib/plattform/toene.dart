// SPDX-License-Identifier: GPL-3.0-or-later
/// Eigene Toene in der offenen App, wie die PWA (pwa/app.js: beep, alarmSound,
/// okChime): kurze WAV-Dateien aus assets/toene/ (selbst erzeugt,
/// assets/toene/erzeugen.py). Abgespielt ohne zusaetzliches Paket:
///
/// | Plattform | Weg |
/// |---|---|
/// | Android | MediaPlayer (android/.../meldung/Toene.kt) |
/// | iOS | AudioServices (ios/Runner/AppDelegate.swift) |
/// | macOS | NSSound (macos/Runner/MainFlutterWindow.swift) |
/// | Windows | PlaySoundW aus dem Speicher (winmm.dll ueber dart:ffi) |
/// | Linux | paplay, pw-play oder aplay |
/// | Web | Audio-Element des Browsers |
///
/// Geht es nicht, bleibt es still (der Systemklick als Ersatz).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart' show Protokoll;

import 'toene_io.dart' if (dart.library.js_interop) 'toene_web.dart' as plattform;

enum Ton {
  /// Neue Nachricht in einem anderen Chat, Ankuendigung.
  neu,

  /// Neue Nachricht im offenen Chat (leiser, kuerzer).
  leise,

  /// Notfall in der offenen App (Android: die Sirene in Kotlin).
  alarm,

  /// Bestaetigung, Entwarnung.
  ok;

  String get asset => 'assets/toene/$name.wav';
}

abstract final class Toene {
  /// Fuer Tests: statt abzuspielen nur merken.
  @visibleForTesting
  static List<Ton>? attrappe;

  static Future<void> spielen(Ton t) async {
    final a = attrappe;
    if (a != null) {
      a.add(t);
      return;
    }
    try {
      if (!await plattform.spielen(t.asset)) await SystemSound.play(SystemSoundType.click);
    } catch (e) {
      Protokoll.schreiben('Ton ${t.name}', e);
    }
  }
}
