// SPDX-License-Identifier: GPL-3.0-or-later
/// Computer (Windows, macOS, Linux): der Messenger laeuft im Infobereich
/// weiter, wenn das Fenster zu ist, und startet beim Anmelden mit (Baustein
/// der Basis, DesktopMeldungen). Anders als andere Apps fragt er nicht alle
/// 15 Minuten ab: die MQTT-Verbindung bleibt offen, Meldungen kommen sofort.
/// Beim ersten Start ist es an (Einstellung "Meldungen auch bei geschlossener
/// App"); Stationen und Browser haben es nicht.
library;

import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../app.dart';

Future<void> desktopEinrichten(List<String> args) async {
  if (!DesktopMeldungen.moeglich) return;
  // Abfrage leer: der Dienst ist ohnehin verbunden, solange die App laeuft
  final d = await DesktopMeldungen.einrichten(appAngaben, (_) async {}, args: args);
  if (d == null) return;
  try {
    final s = await AppSpeicher.app('desktop');
    if (await s.lesen(DesktopMeldungen.speicherSchluessel) == null) await d.setzen(true);
  } catch (e) {
    Protokoll.schreiben('Desktop: Start beim Anmelden', e);
  }
}
