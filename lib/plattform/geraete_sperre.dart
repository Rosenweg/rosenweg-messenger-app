// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pointycastle/export.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

/// Bildschirmsperre des Geraets fuer die App-Sperre (nur Android):
/// Fingerabdruck, Gesicht oder Geraete-PIN/-Muster/-Passwort, je nachdem,
/// was eingerichtet ist (android/.../sperre/GeraeteSperre.kt). Ohne Paket:
/// BiometricPrompt des Systems (Android 10+), darunter die Abfrage der
/// Bildschirmsperre (KeyguardManager).
class GeraeteSperre {
  static const kanal = MethodChannel('ch.rosenweg4303.messenger/sperre');

  /// Fuer Tests: statt des Kanals.
  @visibleForTesting
  static Future<bool> Function()? testMoeglich;
  @visibleForTesting
  static Future<bool> Function()? testPruefen;

  static bool get android => !kIsWeb && RosenwegPlattform.istAndroid;

  /// Laeuft gerade eine Abfrage? Sie schiebt die App kurz in den Hintergrund;
  /// die App-Sperre soll das nicht als „weg“ zaehlen.
  static bool laeuft = false;

  /// Ist auf dem Geraet eine Bildschirmsperre eingerichtet?
  static Future<bool> moeglich() async {
    if (testMoeglich case final t?) return t();
    if (!android) return false;
    try {
      return await kanal.invokeMethod<bool>('moeglich') ?? false;
    } catch (e) {
      Protokoll.schreiben('App-Sperre: Geraetesperre', e);
      return false;
    }
  }

  /// Fragt Fingerabdruck/Gesicht/Geraete-PIN ab; true = bestaetigt.
  static Future<bool> pruefen({required String titel, String text = ''}) async {
    if (testPruefen case final t?) return t();
    if (!android) return false;
    laeuft = true;
    try {
      return await kanal.invokeMethod<bool>('pruefen', {'titel': titel, 'text': text}) ?? false;
    } catch (e) {
      Protokoll.schreiben('App-Sperre: pruefen', e);
      return false;
    } finally {
      laeuft = false;
    }
  }
}

/// Eigene PIN des Messengers: gespeichert wird nur Salz und PBKDF2-SHA256
/// (nie die PIN), im App-Speicher wie in Fossify (dort ein Hash in den
/// Einstellungen).
class SperrPin {
  static const runden = 20000;

  static Map<String, String> ableiten(String pin, [Uint8List? salz]) {
    final s = salz ?? Uint8List.fromList(List.generate(16, (_) => Random.secure().nextInt(256)));
    return {'salz': base64Encode(s), 'wert': base64Encode(_pbkdf2(pin, s)), 'runden': '$runden'};
  }

  static bool stimmt(String pin, Map<String, String> gespeichert) {
    final s = gespeichert['salz'];
    final w = gespeichert['wert'];
    if (s == null || w == null) return false;
    final r = int.tryParse(gespeichert['runden'] ?? '') ?? runden;
    final ist = _pbkdf2(pin, base64Decode(s), r);
    final soll = base64Decode(w);
    if (ist.length != soll.length) return false;
    var d = 0;
    for (var i = 0; i < ist.length; i++) {
      d |= ist[i] ^ soll[i];
    }
    return d == 0;
  }

  static Uint8List _pbkdf2(String pin, Uint8List salz, [int r = runden]) =>
      (PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))..init(Pbkdf2Parameters(salz, r, 32))).process(Uint8List.fromList(utf8.encode(pin)));
}
