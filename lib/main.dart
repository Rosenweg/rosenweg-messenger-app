// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import 'app.dart';
import 'attrappe.dart';
import 'messenger/aufbau.dart';
import 'messenger/erweiterungen.dart';
import 'plattform/android_dienst.dart';
import 'plattform/desktop.dart';
import 'plattform/fcm.dart';
import 'plattform/system_hinweise.dart';
import 'seiten/haupt.dart';

/// rosenwegStarten (rosenweg_basis): Logdatei, Fehlerfang, Anmeldung
/// (Anmeldeschirm mit Karte, QR, Konto; an Stationen still per Kerberos;
/// auf geteilten Telefonen ueber Rosenweg Geraet) und der Updater
/// (aus auf Rosenweg-Stationen, Android, iOS). Erst danach kommt [Haupt].
///
/// Davor: Systemmeldungen, FCM (Android, iOS) und am Computer Infobereich und
/// Start beim Anmelden (`--hintergrund`: ohne Fenster).
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!attrappe) {
    await Benachrichtigung.einrichten(appAngaben);
    await fcmEinrichten();
    await desktopEinrichten(args);
  }
  rosenwegStarten(
    appAngaben,
    (sitzung) => Haupt(sitzung: sitzung),
    sitzung: attrappe ? RosenwegSitzung(appAngaben, transport: Attrappe()) : null,
  );
}

/// Einstieg des Vordergrund-Dienstes auf Android ("Auch ohne Internet
/// erreichbar", android/.../MessengerDienst.kt): eigene Engine ohne Fenster,
/// eigene MQTT-Verbindung (Client-ID `svc…`), eigener Ablage-Ordner. Er meldet
/// nur, solange die App nicht sichtbar ist – sonst macht das die App selbst.
@pragma('vm:entry-point')
Future<void> messengerHintergrund() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  Protokoll.einrichten(appAngaben.ordner);
  const kanal = AndroidDienst.kanal;
  var appSichtbar = false;
  kanal.setMethodCallHandler((c) async {
    if (c.method == 'sichtbar') appSichtbar = c.arguments == true;
    return null;
  });
  try {
    appSichtbar = await kanal.invokeMethod<bool>('sichtbar') ?? false;
    final geteilt = await kanal.invokeMethod<bool>('geteilt') ?? false;
    await Benachrichtigung.einrichten(appAngaben);
    final d = MessengerTeile(appAngaben, geteilt: geteilt, unterordner: 'messenger-dienst').dienst(
      kennungVorsilbe: 'svc',
      hinweise: SystemHinweise(app: appAngaben, innen: const StilleHinweise(), vordergrund: () => appSichtbar),
    );
    d.sichtbar(false); // nie "gelesen" melden: das tut nur die App
    await d.starten();
  } on PlatformException catch (e) {
    Protokoll.schreiben('Vordergrund-Dienst: Start', e);
  } catch (e) {
    Protokoll.schreiben('Vordergrund-Dienst: Start', e);
  }
}
