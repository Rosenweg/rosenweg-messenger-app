// SPDX-License-Identifier: GPL-3.0-or-later
/// "Auch ohne Internet erreichbar" (Android): Vordergrund-Dienst, der im WLAN
/// Rosenweg die MQTT-Verbindung haelt, auch bei geschlossener App
/// (android/.../MessengerDienst.kt). Ohne Internet kommt kein FCM an – dann ist
/// das der einzige Weg. In der Krise (`sys/crisis`) schaltet die App ihn von
/// selbst ein und danach wieder aus (wenn die Person ihn nicht selbst will).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart' show AppSpeicher, Protokoll;

class AndroidDienst {
  AndroidDienst._();

  static const kanal = MethodChannel('ch.rosenweg4303.messenger/dienst');
  static const _schluessel = 'ohne_internet';

  static bool get moeglich => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Die Person will ihn (Einstellung); die Krise schaltet zusaetzlich ein.
  static final gewuenscht = ValueNotifier<bool>(false);
  static bool _krise = false;
  static bool _geteilt = false;
  static bool _laeuft = false;
  static bool get laeuft => _laeuft;

  static Future<void> laden({required bool geteilt}) async {
    _geteilt = geteilt;
    if (!moeglich) return;
    final s = await AppSpeicher.app('einstellungen');
    gewuenscht.value = await s.lesen(_schluessel) == true;
    await _abgleichen();
  }

  static Future<void> setzen(bool an) async {
    gewuenscht.value = an;
    final s = await AppSpeicher.app('einstellungen');
    await s.schreiben(_schluessel, an);
    await _abgleichen();
  }

  static Future<void> krise(bool aktiv) async {
    _krise = aktiv;
    await _abgleichen();
  }

  /// Abmelden: aus, auch in der Krise.
  static Future<void> aus() async {
    _krise = false;
    gewuenscht.value = false;
    await _rufen('stoppen');
    _laeuft = false;
  }

  static Future<void> _abgleichen() async {
    if (!moeglich) return;
    final soll = gewuenscht.value || _krise;
    if (soll == _laeuft) return;
    _laeuft = soll ? await _rufen('starten', {'geteilt': _geteilt}) == true : !(await _rufen('stoppen') == true);
  }

  static Future<Object?> _rufen(String m, [Object? a]) async {
    if (!moeglich) return null;
    try {
      return await kanal.invokeMethod<Object?>(m, a);
    } catch (e) {
      Protokoll.schreiben('Vordergrund-Dienst: $m', e);
      return null;
    }
  }

  /// Laeuft der Dienst schon (z. B. nach Neustart des Telefons)?
  static Future<void> stand() async {
    final r = await _rufen('laeuft');
    _laeuft = r == true;
  }
}
