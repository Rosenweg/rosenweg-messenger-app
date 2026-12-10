// SPDX-License-Identifier: GPL-3.0-or-later
/// Eigene Verbindung (Android): Vordergrund-Dienst, der die MQTT-Verbindung zum
/// Broker der Anlage haelt, auch bei geschlossener App
/// (android/.../MessengerDienst.kt). Wann er laeuft, entscheidet der
/// Zustellweg der Basis (rosenweg_basis `Zustellweg`, README "Zustellweg"):
///
///  - die Person will ihn (Einstellung „Auch ohne Internet erreichbar“, opt-in),
///  - Krise (`sys/crisis`),
///  - automatisch, wenn FCM nicht geht: keine Google-Play-Dienste, FCM-Token
///    nicht zu bekommen oder am Server nicht anzumelden, Netz ohne Internet bei
///    erreichbarem Broker (WLAN Rosenweg in der Krise). Zurueck zu FCM, sobald
///    es wieder geht (entprellt).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart' show AppSpeicher, Protokoll, Zustellweg;

class AndroidDienst {
  AndroidDienst._();

  static const kanal = MethodChannel('ch.rosenweg4303.messenger/dienst');
  static const _schluessel = 'ohne_internet';

  /// Voller Klassenname des Dienstes (Haken fuer den Zustellweg).
  static const dienstKlasse = 'ch.rosenweg4303.messenger.MessengerDienst';

  static bool get moeglich => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Die Person will ihn (Einstellung); Krise und Zustellweg schalten zusaetzlich ein.
  static final gewuenscht = ValueNotifier<bool>(false);

  /// Laeuft der Dienst (eigene Verbindung) gerade? Dann meldet er, nicht die App.
  static bool get laeuft => Zustellweg.stand.value.laeuft;

  static Future<void> laden({required bool geteilt}) async {
    if (!moeglich) return;
    final s = await AppSpeicher.app('einstellungen');
    gewuenscht.value = await s.lesen(_schluessel) == true;
    await _rufen('geteilt', {'geteilt': geteilt});
    await Zustellweg.einrichten(dienst: dienstKlasse);
    await Zustellweg.wunsch(gewuenscht.value);
  }

  static Future<void> setzen(bool an) async {
    gewuenscht.value = an;
    final s = await AppSpeicher.app('einstellungen');
    await s.schreiben(_schluessel, an);
    await Zustellweg.wunsch(an);
  }

  static Future<void> krise(bool aktiv) => Zustellweg.krise(aktiv);

  /// Abmelden: aus, auch in der Krise, nichts mehr automatisch.
  static Future<void> aus() async {
    gewuenscht.value = false;
    await Zustellweg.abmelden();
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

  /// Stand des Zustellwegs holen (z. B. nach Neustart des Telefons).
  static Future<void> stand() => Zustellweg.abfragen();
}
