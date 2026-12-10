// SPDX-License-Identifier: GPL-3.0-or-later
/// Abmelden am geteilten Telefon (Android): Rosenweg Geraet schickt
/// `ch.rosenweg4303.ABGEMELDET`, Kotlin loescht die Daten der Person selbst
/// (android/.../abmeldung/SelbstLoeschen.kt), auch ohne laufende App. Laeuft
/// die App, ruft Kotlin vorher und nachher diesen Kanal:
///
///  - `vorLoeschen`: Verbindung zu, Nachrichten, Schluessel und Einstellungen
///    im Speicher vergessen - sonst schriebe Dart nach dem Loeschen Altes
///    zurueck (z. B. `speicher.sichern()` beim Schliessen).
///  - `nachLoeschen`: die App baut sich neu auf und zeigt „abgemeldet“.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart' show Protokoll;

class SelbstLoeschen {
  SelbstLoeschen._();

  static const kanal = MethodChannel('ch.rosenweg4303.messenger/loeschen');

  /// Frist je Schritt; Kotlin wartet hoechstens 4 s auf die Antwort.
  static const frist = Duration(seconds: 3);

  static final _vorher = <Future<void> Function()>[];
  static final _nachher = <Future<void> Function()>[];

  static bool get moeglich => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Einmal beim Start der App-Engine.
  static void einrichten() {
    if (moeglich) kanal.setMethodCallHandler(behandeln);
  }

  /// [vorher] vor dem Loeschen, [nachher] danach; Rueckgabe meldet beide ab.
  static void Function() anmelden({Future<void> Function()? vorher, Future<void> Function()? nachher}) {
    if (vorher != null) _vorher.add(vorher);
    if (nachher != null) _nachher.add(nachher);
    return () {
      if (vorher != null) _vorher.remove(vorher);
      if (nachher != null) _nachher.remove(nachher);
    };
  }

  @visibleForTesting
  static Future<Object?> behandeln(MethodCall c) async {
    switch (c.method) {
      // false: ein Schritt ging schief - Kotlin bestaetigt dann nicht, Rosenweg Geraet loescht alles
      case 'vorLoeschen':
        return _alle('vorLoeschen', _vorher);
      case 'nachLoeschen':
        return _alle('nachLoeschen', _nachher);
    }
    throw MissingPluginException(c.method);
  }

  /// Jeder Schritt allein abgesichert und mit Frist: das Loeschen haengt nie an Dart.
  /// true = alle Schritte fertig.
  static Future<bool> _alle(String name, List<Future<void> Function()> l) async {
    Protokoll.schreiben('Abmelden am Telefon: $name');
    var ok = true;
    for (final f in List.of(l)) {
      try {
        await f().timeout(frist);
      } catch (e) {
        ok = false;
        Protokoll.schreiben('Abmelden am Telefon: $name', e);
      }
    }
    return ok;
  }

  @visibleForTesting
  static void zuruecksetzen() {
    _vorher.clear();
    _nachher.clear();
  }
}
