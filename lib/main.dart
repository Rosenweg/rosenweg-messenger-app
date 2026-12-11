// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import 'app.dart';
import 'attrappe.dart';
import 'messenger/aufbau.dart';
import 'messenger/dienst.dart';
import 'messenger/e2e/dm.dart';
import 'messenger/erweiterungen.dart';
import 'plattform/android_dienst.dart';
import 'plattform/desktop.dart';
import 'plattform/fcm.dart';
import 'plattform/meldung_android.dart';
import 'plattform/meldung_system.dart';
import 'plattform/notfall_android.dart';
import 'plattform/notfall_hintergrund.dart';
import 'plattform/selbst_loeschen.dart';
import 'plattform/system_hinweise.dart';
import 'seiten/haupt.dart';
import 'seiten/rahmen.dart';
import 'seiten/vorfuehrung.dart';

/// messengerStarten (lib/seiten/rahmen.dart, wie rosenwegStarten der Basis,
/// dazu Darstellung und App-Sperre): Logdatei, Fehlerfang, Anmeldung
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
    // Abmelden am geteilten Telefon: Kotlin loescht selbst, die offene App hilft mit
    SelbstLoeschen.einrichten();
  }
  // wie rosenwegStarten, dazu Darstellung (Thema, Schrift, Sprache) und App-Sperre
  messengerStarten(
    appAngaben,
    (sitzung) => Haupt(sitzung: sitzung),
    sitzung: attrappe ? RosenwegSitzung(appAngaben, transport: Attrappe()) : null,
    // Play-Fassung: Startseite mit "Anmelden" und "Vorführung ansehen" (ohne Konto)
    ohneAnmeldung: rosenwegPlayBuild ? (sitzung) => StartOhneAnmeldung(sitzung: sitzung) : null,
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
    const nativ = NotfallAndroid();
    late final MessengerDienst d;
    d = MessengerTeile(appAngaben, geteilt: geteilt, unterordner: 'messenger-dienst').dienst(
      kennungVorsilbe: 'svc',
      hinweise: SystemHinweise(
        app: appAngaben,
        innen: const StilleHinweise(),
        vordergrund: () => appSichtbar,
        // Krise auch bei geschlossener App an den Zustellweg (Ende der Krise: Dienst darf wieder aus)
        beiKrise: (a) => unawaited(Zustellweg.krise(a)),
        // Notfall aus MQTT: Alarm in Kotlin, auch wenn die App zu ist (Kotlin fasst FCM und MQTT zusammen)
        notfallNativ: nativ,
        konto: () => d.eigeneId,
      ),
      notfallSelbstWiederholen: false,
      notfallBekannt: nativ.istBekannt,
    );
    d.sichtbar(false); // nie "gelesen" melden: das tut nur die App (ausser „Verstanden“ und Knopf in der Meldung)
    NotfallBruecke(d).anmelden();
    // Knoepfe der Meldungen (Antworten, gelesen, Verlauf) und FCM, wenn die eigene Verbindung fehlt
    MeldungBruecke(d, push: (p) async {
      final m = await pushAuswerten(appAngaben, p, geteilt: geteilt);
      if (m != null) await meldungZeigen(appAngaben, m);
    }).anmelden();
    VerlaufsMelder(d.dm as E2eDm, vordergrund: () => appSichtbar, zeigen: (m) => meldungZeigen(appAngaben, m)).anmelden();
    await d.starten();
  } on PlatformException catch (e) {
    Protokoll.schreiben('Vordergrund-Dienst: Start', e);
  } catch (e) {
    Protokoll.schreiben('Vordergrund-Dienst: Start', e);
  }
}

/// Einstieg der kurzen Engine ohne Fenster fuer den Notfall-Alarm (Android,
/// android/.../notfall/NotfallKanal.kt): Text einer Notfall-Nachricht aus FCM
/// holen und Lesebestaetigungen nach „Verstanden“ senden, wenn weder App noch
/// Vordergrund-Dienst laufen (lib/plattform/notfall_hintergrund.dart).
@pragma('vm:entry-point')
Future<void> notfallHintergrund() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  Protokoll.einrichten(appAngaben.ordner);
  try {
    await notfallImHintergrund(appAngaben, geteilt: await geteiltGemerkt());
  } catch (e) {
    Protokoll.schreiben('Notfall: Hintergrund', e);
  } finally {
    await NotfallAndroid.fertig();
  }
}

/// Einstieg der kurzen Engine ohne Fenster fuer die Meldungen (Android,
/// android/.../meldung/MeldungKanal.kt): FCM-Datennachrichten zu Meldungen mit
/// Knoepfen machen und gedrueckte Knoepfe ausfuehren (Antworten, gelesen,
/// Verlaufsanfrage), wenn weder App noch Vordergrund-Dienst laeuft
/// (lib/plattform/meldung_android.dart).
@pragma('vm:entry-point')
Future<void> meldungHintergrund() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  Protokoll.einrichten(appAngaben.ordner);
  try {
    await Benachrichtigung.einrichten(appAngaben);
    await meldungImHintergrund(appAngaben, geteilt: await geteiltGemerkt());
  } catch (e) {
    Protokoll.schreiben('Meldung: Hintergrund', e);
    await MeldungAndroid.fertig();
  }
}
