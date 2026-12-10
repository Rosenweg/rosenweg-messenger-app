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
import '../plattform/notfall_android.dart';
import '../plattform/toene.dart';

/// Einstellungen der App (im [AppSpeicher], nicht geheim).
class MessengerEinstellungen extends ChangeNotifier {
  MessengerEinstellungen([this._speicher]);

  AppSpeicher? _speicher;
  bool toene = true;

  /// Leiser Ton bei neuen Nachrichten im offenen Chat.
  bool tonOffenerChat = true;
  bool vibration = true;

  /// Ankuendigungen als Fenster (wie die PWA); aus = nur in der Liste.
  bool ankuendigungFenster = true;

  Future<void> laden() async {
    final s = _speicher ??= await AppSpeicher.app('einstellungen');
    toene = await s.lesen('toene') != false;
    tonOffenerChat = await s.lesen('ton_offener_chat') != false;
    vibration = await s.lesen('vibration') != false;
    ankuendigungFenster = await s.lesen('ankuendigung_fenster') != false;
    notifyListeners();
  }

  Future<void> setzen(String schluessel, bool wert) async {
    switch (schluessel) {
      case 'toene':
        toene = wert;
      case 'ton_offener_chat':
        tonOffenerChat = wert;
      case 'vibration':
        vibration = wert;
      case 'ankuendigung_fenster':
        ankuendigungFenster = wert;
    }
    notifyListeners();
    await _speicher?.schreiben(schluessel, wert);
  }
}

/// Hinweise in der offenen App: eigene Toene (wie die PWA, lib/plattform/
/// toene.dart) und Vibration nach den Einstellungen. Notfall und Entwarnung
/// klingen immer. Systemmeldungen ausserhalb der App: SystemHinweise (lib/plattform).
class AppHinweise implements Hinweise {
  AppHinweise(this.e, {bool? sireneNativ}) : sireneNativ = sireneNativ ?? NotfallAndroid.moeglich;
  final MessengerEinstellungen e;

  /// Android: die Sirene kommt aus Kotlin (auch in der offenen App) – kein zweiter Alarm.
  final bool sireneNativ;

  void _vibrieren() {
    if (e.vibration) unawaited(HapticFeedback.mediumImpact());
  }

  @override
  void neueNachricht(Gespraech g, Nachricht n, String absender, {required bool imOffenenChat}) {
    if (g.istKanal) return; // Kanaele: eigenes Fenster
    if (imOffenenChat) {
      if (e.tonOffenerChat) unawaited(Toene.spielen(Ton.leise));
      return;
    }
    if (e.toene) unawaited(Toene.spielen(Ton.neu));
    _vibrieren();
  }

  @override
  void ankuendigung(Gespraech g, Nachricht n, String absender) {
    if (e.toene) unawaited(Toene.spielen(Ton.neu));
    _vibrieren();
  }

  @override
  void notfallBestaetigt(String convId) {
    if (e.toene) unawaited(Toene.spielen(Ton.ok));
  }

  @override
  void notfall(Gespraech g, Nachricht n, String absender) {
    // immer, unabhaengig von den Einstellungen
    if (!sireneNativ) unawaited(Toene.spielen(Ton.alarm));
    for (var i = 0; i < 4; i++) {
      Timer(Duration(milliseconds: 450 * i), () => unawaited(HapticFeedback.heavyImpact()));
    }
  }

  // sanft und klar anders als der Alarm; immer, wer den Alarm hoerte, soll auch das hoeren
  @override
  void entwarnung() => unawaited(Toene.spielen(Ton.ok));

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
          erklaerung: 'Gilt, solange der Messenger offen ist. Ein Notfall und die Entwarnung klingen immer.',
          zeilen: [
            EinstellungsSchalter(
              key: const Key('toene'),
              titel: 'Töne',
              untertitel: 'Bei neuen Nachrichten in anderen Chats, Ankündigungen und nach „Verstanden“.',
              wert: e.toene,
              onChanged: (v) => e.setzen('toene', v),
            ),
            EinstellungsSchalter(
              key: const Key('ton-offener-chat'),
              titel: 'Ton im offenen Chat',
              untertitel: 'Leiser, kurzer Ton bei neuen Nachrichten im Chat, den du gerade liest.',
              wert: e.tonOffenerChat,
              onChanged: (v) => e.setzen('ton_offener_chat', v),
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
          erklaerung: 'Meldungen kommen auch bei geschlossener App, normal über Google (FCM). Geht das nicht '
              '(keine Google-Dienste, kein Internet im WLAN Rosenweg), wechselt der Messenger von selbst auf die eigene '
              'Verbindung und zurück, sobald es wieder geht.',
          zeilen: [
            if (AndroidDienst.moeglich)
              ValueListenableBuilder<bool>(
                valueListenable: AndroidDienst.gewuenscht,
                builder: (_, an, _) => EinstellungsSchalter(
                  key: const Key('ohne-internet'),
                  titel: 'Auch ohne Internet erreichbar',
                  untertitel: 'Hält immer eine eigene Verbindung offen (dauerhafte Meldung, etwas mehr Akku). '
                      'Ohne diese Einstellung nur, wenn Google-Meldungen nicht gehen oder im Krisenmodus.',
                  wert: an,
                  onChanged: AndroidDienst.setzen,
                ),
              ),
            if (AndroidDienst.moeglich)
              ValueListenableBuilder<ZustellStand>(
                valueListenable: Zustellweg.stand,
                builder: (_, z, _) => EinstellungsWert(
                  key: const Key('zustellung'),
                  titel: z.eigen ? 'Zustellung: eigene Verbindung' : 'Zustellung: FCM',
                  wert: _zustellText(z),
                ),
              ),
            if (AndroidDienst.moeglich)
              EinstellungsLink(
                titel: 'Akku-Optimierung',
                untertitel: 'Für den Wechsel auf die eigene Verbindung bei geschlossener App: den Messenger '
                    'in der Liste auf „Nicht optimieren“ stellen. Sonst fragt eine Meldung nach.',
                symbol: Icons.battery_saver_outlined,
                onTap: () => unawaited(NotfallAndroid.rechtOeffnen('akku')),
              ),
            if (DesktopMeldungen.aktuell != null) const DesktopMeldungenSchalter(),
          ],
        ),
      if (NotfallAndroid.moeglich) const NotfallFreigaben(),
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

String _zustellText(ZustellStand z) {
  if (!z.eigen) return 'Meldungen kommen über Google (FCM).';
  final g = switch (z.grund) {
    ZustellGrund.wunsch => 'Eingeschaltet („Auch ohne Internet erreichbar“).',
    ZustellGrund.krise => 'Krisenmodus der Anlage.',
    ZustellGrund.keinePlayDienste => 'Automatisch: keine Google-Dienste auf diesem Gerät.',
    ZustellGrund.fcmFehlt => 'Automatisch: Meldungen über Google gehen gerade nicht.',
    ZustellGrund.ohneInternet => 'Automatisch (offline): kein Internet, aber das WLAN Rosenweg ist da.',
    null => 'Eingeschaltet.',
  };
  return z.laeuft ? g : '$g Startet gleich …';
}

/// Freigaben fuer den Notfall-Alarm (Android): je Zeile erteilt oder ein Tipp
/// in die Systemeinstellungen. Ohne Freigabe geht der Alarm trotzdem, nur
/// schwaecher (Banner statt Vollbild, ungenaue Wiederholung, still bei „Nicht stören“).
class NotfallFreigaben extends StatefulWidget {
  const NotfallFreigaben({super.key});

  @override
  State<NotfallFreigaben> createState() => _NotfallFreigabenState();
}

class _NotfallFreigabenState extends State<NotfallFreigaben> with WidgetsBindingObserver {
  Map<String, bool> _r = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_laden());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // zurueck aus den Systemeinstellungen: neu lesen
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) unawaited(_laden());
  }

  Future<void> _laden() async {
    final r = await NotfallAndroid.rechte();
    if (mounted) setState(() => _r = r);
  }

  Widget _zeile(String recht, String titel, String erteilt, String fehlt, IconData symbol) {
    final ok = _r[recht];
    return EinstellungsLink(
      key: Key('notfall-$recht'),
      titel: titel,
      untertitel: ok == null ? '…' : (ok ? '✓ $erteilt' : fehlt),
      symbol: ok == true ? Icons.check_circle_outline : symbol,
      onTap: () => unawaited(NotfallAndroid.rechtOeffnen(recht)),
    );
  }

  @override
  Widget build(BuildContext context) => EinstellungsAbschnitt(
        titel: 'Notfall-Alarm',
        symbol: Icons.emergency_outlined,
        erklaerung: 'Ein Notfall klingelt mit Sirene und rotem Bildschirm, auch bei geschlossener App, '
            'und alle 2 Minuten wieder, bis du „Verstanden“ tippst (höchstens 1 Stunde). '
            'Damit das zuverlässig geht, braucht der Messenger diese Freigaben:',
        zeilen: [
          _zeile('meldungen', 'Meldungen', 'Erlaubt.', 'Aus – ohne Meldungen kein Alarm. Tippen zum Einschalten.',
              Icons.notifications_off_outlined),
          _zeile('nichtStoeren', '„Nicht stören“ durchbrechen', 'Erlaubt: der Alarm klingt auch bei „Nicht stören“ und lautlos.',
              'Nicht erlaubt: bei „Nicht stören“ bleibt die Sirene evtl. still. Tippen und den Messenger freigeben.',
              Icons.do_not_disturb_on_outlined),
          _zeile('vollbild', 'Alarm auf dem ganzen Bildschirm', 'Erlaubt: roter Bildschirm auch auf dem Sperrbildschirm.',
              'Nicht erlaubt (Android 14+): nur ein Banner oben. Tippen und erlauben.', Icons.fullscreen),
          _zeile('wecker', 'Genaue Wecker', 'Erlaubt: die Wiederholung kommt pünktlich alle 2 Minuten.',
              'Nicht erlaubt: die Wiederholung kann sich im Ruhezustand verspäten. Tippen und erlauben.', Icons.alarm_off_outlined),
        ],
      );
}

String verbindungsText(MessengerDienst d) => switch (d.stand) {
      DienstStand.start || DienstStand.verbinde => 'Verbinde …',
      DienstStand.live => 'Verbunden',
      DienstStand.getrennt => d.grund ?? 'Keine Verbindung',
      DienstStand.abgelehnt => d.grund ?? 'Abgelehnt',
      DienstStand.keinZugang => d.grund ?? 'Kein Zugang',
      DienstStand.widerrufen => d.grund ?? 'Abgemeldet',
    };
