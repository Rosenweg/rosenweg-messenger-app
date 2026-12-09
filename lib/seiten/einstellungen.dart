// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../messenger/e2e/dm.dart';
import '../messenger/erweiterungen.dart';
import '../messenger/protokoll.dart';
import '../plattform/android_dienst.dart';

/// Einstellungen der App (im [AppSpeicher], nicht geheim).
class MessengerEinstellungen extends ChangeNotifier {
  MessengerEinstellungen([this._speicher]);

  AppSpeicher? _speicher;
  bool toene = true;
  bool vibration = true;

  /// Ankuendigungen als Fenster (wie die PWA); aus = nur in der Liste.
  bool ankuendigungFenster = true;

  Future<void> laden() async {
    final s = _speicher ??= await AppSpeicher.app('einstellungen');
    toene = await s.lesen('toene') != false;
    vibration = await s.lesen('vibration') != false;
    ankuendigungFenster = await s.lesen('ankuendigung_fenster') != false;
    notifyListeners();
  }

  Future<void> setzen(String schluessel, bool wert) async {
    switch (schluessel) {
      case 'toene':
        toene = wert;
      case 'vibration':
        vibration = wert;
      case 'ankuendigung_fenster':
        ankuendigungFenster = wert;
    }
    notifyListeners();
    await _speicher?.schreiben(schluessel, wert);
  }
}

/// Hinweise in der offenen App: Ton und Vibration nach den Einstellungen.
/// Notfall klingt und vibriert immer. Systemmeldungen ausserhalb der App:
/// SystemHinweise (lib/plattform).
class AppHinweise implements Hinweise {
  AppHinweise(this.e);
  final MessengerEinstellungen e;

  void _ton() {
    if (e.toene) unawaited(SystemSound.play(SystemSoundType.click));
  }

  void _vibrieren() {
    if (e.vibration) unawaited(HapticFeedback.mediumImpact());
  }

  @override
  void neueNachricht(Gespraech g, Nachricht n, String absender, {required bool imOffenenChat}) {
    if (imOffenenChat || g.istKanal) return; // Kanaele: eigenes Fenster
    _ton();
    _vibrieren();
  }

  @override
  void ankuendigung(Gespraech g, Nachricht n, String absender) {
    _ton();
    _vibrieren();
  }

  @override
  void notfallBestaetigt(String convId) {}

  @override
  void notfall(Gespraech g, Nachricht n, String absender) {
    // immer, unabhaengig von den Einstellungen
    for (var i = 0; i < 4; i++) {
      Timer(Duration(milliseconds: 450 * i), () {
        unawaited(SystemSound.play(SystemSoundType.click));
        unawaited(HapticFeedback.heavyImpact());
      });
    }
  }

  @override
  void entwarnung() => _ton();

  @override
  void krise(bool aktiv) {}

  @override
  void ungelesen(int gesamt) {}
}

/// Abschnitte der App auf der Einstellungsseite der Basis.
List<Widget> messengerEinstellungen(MessengerEinstellungen e, MessengerDienst d) => [
      ListenableBuilder(
        listenable: e,
        builder: (_, _) => EinstellungsAbschnitt(
          titel: 'Töne und Hinweise',
          symbol: Icons.notifications_active_outlined,
          erklaerung: 'Gilt, solange der Messenger offen ist. Ein Notfall klingt und vibriert immer.',
          zeilen: [
            EinstellungsSchalter(
              titel: 'Töne',
              untertitel: 'Bei neuen Nachrichten in anderen Chats.',
              wert: e.toene,
              onChanged: (v) => e.setzen('toene', v),
            ),
            EinstellungsSchalter(
              titel: 'Vibration',
              wert: e.vibration,
              onChanged: (v) => e.setzen('vibration', v),
            ),
            EinstellungsSchalter(
              titel: 'Ankündigungen als Fenster',
              untertitel: 'Neue Ankündigungen erscheinen gross über dem Chat.',
              wert: e.ankuendigungFenster,
              onChanged: (v) => e.setzen('ankuendigung_fenster', v),
            ),
          ],
        ),
      ),
      if (AndroidDienst.moeglich || DesktopMeldungen.aktuell != null)
        EinstellungsAbschnitt(
          titel: 'Erreichbarkeit',
          symbol: Icons.wifi_tethering,
          erklaerung: 'Meldungen kommen auch bei geschlossener App. Ein Notfall meldet sich alle 2 Minuten, bis du ihn bestätigst.',
          zeilen: [
            if (AndroidDienst.moeglich)
              ValueListenableBuilder<bool>(
                valueListenable: AndroidDienst.gewuenscht,
                builder: (_, an, _) => EinstellungsSchalter(
                  key: const Key('ohne-internet'),
                  titel: 'Auch ohne Internet erreichbar',
                  untertitel: 'Hält im WLAN Rosenweg eine eigene Verbindung offen (dauerhafte Meldung, etwas mehr Akku). '
                      'Sonst kommen Meldungen über Google (FCM). Im Notfall-/Offline-Modus schaltet es sich von selbst ein.',
                  wert: an,
                  onChanged: AndroidDienst.setzen,
                ),
              ),
            if (DesktopMeldungen.aktuell != null) const DesktopMeldungenSchalter(),
          ],
        ),
      ListenableBuilder(
        listenable: d,
        builder: (_, _) => EinstellungsAbschnitt(
          titel: 'Messenger-Verbindung',
          symbol: Icons.lan_outlined,
          zeilen: [
            EinstellungsWert(titel: 'Stand', wert: verbindungsText(d)),
            EinstellungsWert(
              titel: 'Zugang',
              wert: d.zugang.geteilt ? 'Geteiltes Rosenweg-Telefon (über Rosenweg Gerät)' : 'Eigenes Gerät (Zugang an der Website)',
            ),
            if (d.dm is E2eDm && (d.dm as E2eDm).eigenerFingerabdruck != null)
              EinstellungsWert(
                titel: 'Schlüssel dieses Geräts',
                wert: '${(d.dm as E2eDm).eigenerFingerabdruck} (Direktnachrichten Ende-zu-Ende)',
              ),
            EinstellungsLink(
              titel: 'Neu verbinden',
              symbol: Icons.refresh,
              onTap: () => d.neuVerbinden(erzwingen: true),
            ),
          ],
        ),
      ),
    ];

String verbindungsText(MessengerDienst d) => switch (d.stand) {
      DienstStand.start || DienstStand.verbinde => 'Verbinde …',
      DienstStand.live => 'Verbunden',
      DienstStand.getrennt => d.grund ?? 'Keine Verbindung',
      DienstStand.abgelehnt => d.grund ?? 'Abgelehnt',
      DienstStand.keinZugang => d.grund ?? 'Kein Zugang',
      DienstStand.widerrufen => d.grund ?? 'Abgemeldet',
    };
