// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../messenger/e2e/dm.dart';
import '../messenger/erweiterungen.dart';
import '../messenger/protokoll.dart';
import '../plattform/android_dienst.dart';
import '../plattform/notfall_android.dart';
import '../plattform/speicher_dauer.dart';
import '../plattform/toene.dart';
import '../plattform/web_push.dart';
import 'bilder.dart';
import 'geraete.dart';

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

  /// Web: Meldungen bei geschlossenem Tab (Web-Push); aus, bis die Person es einschaltet.
  bool browserMeldungen = false;

  /// „Meldungen im Browser“ ohne geladene Einstellungen (Web-Push beim Verbinden).
  static Future<bool> browserMeldungenGemerkt() async => await (await AppSpeicher.app('einstellungen')).lesen('browser_meldungen') == true;

  Future<void> laden() async {
    final s = _speicher ??= await AppSpeicher.app('einstellungen');
    toene = await s.lesen('toene') != false;
    tonOffenerChat = await s.lesen('ton_offener_chat') != false;
    vibration = await s.lesen('vibration') != false;
    ankuendigungFenster = await s.lesen('ankuendigung_fenster') != false;
    browserMeldungen = await s.lesen('browser_meldungen') == true;
    notifyListeners();
  }

  /// Alle Schluessel der Datei `einstellungen` (auch AndroidDienst „ohne_internet“
  /// und SpeicherDauer „speicher_warnung_bis“).
  static const alleSchluessel = [
    'toene',
    'ton_offener_chat',
    'vibration',
    'ankuendigung_fenster',
    'browser_meldungen',
    'ohne_internet',
    'speicher_warnung_bis',
  ];

  /// Abmelden am geteilten Telefon (lib/plattform/selbst_loeschen.dart): Werte der
  /// Person vergessen, auch im Zwischenspeicher von AppSpeicher, bevor Kotlin die
  /// Datei loescht - sonst kaemen sie beim naechsten Schreiben zurueck.
  Future<void> vergessen() async {
    toene = tonOffenerChat = vibration = ankuendigungFenster = true;
    browserMeldungen = false;
    notifyListeners();
    final s = _speicher ??= await AppSpeicher.app('einstellungen');
    for (final k in alleSchluessel) {
      await s.schreiben(k, null);
    }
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
      case 'browser_meldungen':
        browserMeldungen = wert;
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
      // eigenes Profil: Name und Bild aus dem Rosenweg-Verzeichnis (wie die anderen es sehen)
      ListenableBuilder(
        listenable: d,
        builder: (_, _) {
          final p = d.speicher.personen[d.eigeneId];
          return EinstellungsAbschnitt(
            titel: 'Mein Profil',
            symbol: Icons.account_circle_outlined,
            erklaerung: 'So sehen dich die anderen im Messenger. Name und Bild kommen aus dem Rosenweg-Verzeichnis.',
            zeilen: [
              ListTile(
                key: const Key('mein-profil'),
                leading: EigenesBild(dienst: d, radius: 28),
                title: Text(eigenerName(d)),
                subtitle: p?.stweg == null ? null : Text('Rosenweg ${p!.stweg}'),
              ),
            ],
          );
        },
      ),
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
      if (WebPushZustellung.aktuell case final w?) BrowserMeldungen(e: e, push: w),
      if (SpeicherDauer.moeglich) const SpeicherEinstellung(),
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
            if (d.dm is E2eDm)
              Builder(
                builder: (context) => EinstellungsLink(
                  key: const Key('meine-geraete'),
                  titel: 'Meine Geräte',
                  untertitel: 'Wo du angemeldet bist; Verlauf der Direktnachrichten an ein Gerät übertragen.',
                  symbol: Icons.devices_outlined,
                  onTap: () => unawaited(geraeteOeffnen(context, d)),
                ),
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

/// Web: Meldungen bei geschlossenem Tab (Web-Push). Die Erlaubnis fragt der
/// Browser erst nach dem Einschalten hier.
class BrowserMeldungen extends StatefulWidget {
  const BrowserMeldungen({super.key, required this.e, required this.push});
  final MessengerEinstellungen e;
  final WebPushZustellung push;

  @override
  State<BrowserMeldungen> createState() => _BrowserMeldungenState();
}

class _BrowserMeldungenState extends State<BrowserMeldungen> {
  /// Neuer Schalter nach einem Fehler (springt auf „aus“ zurueck).
  var _runde = 0;

  MessengerEinstellungen get e => widget.e;
  WebPushZustellung get push => widget.push;

  Future<void> _setzen(bool an) async {
    if (!an) {
      await e.setzen('browser_meldungen', false);
      await push.ausschalten();
      return;
    }
    final fehler = await push.einschalten();
    if (!mounted) return;
    if (fehler != null) {
      zeigeMeldung(context, fehler, fehler: true);
      setState(() => _runde++);
      return;
    }
    await e.setzen('browser_meldungen', true);
  }

  String _untertitel() {
    if (!push.moeglich) return 'Dieser Browser kann das nicht (z. B. privates Fenster oder iPhone ohne installierte App).';
    if (push.browser.erlaubnis == PushErlaubnis.gesperrt) {
      return 'Im Browser gesperrt. Zum Erlauben: Schloss-Symbol neben der Adresse → Benachrichtigungen.';
    }
    if (!e.browserMeldungen) return 'Auch wenn dieser Tab geschlossen ist. Der Browser fragt nach der Erlaubnis.';
    return push.angemeldet.value
        ? 'Eingeschaltet. Direktnachrichten zeigen nur „Neue verschlüsselte Nachricht“, nie den Text.'
        : 'Eingeschaltet, wird beim Verbinden angemeldet.';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([e, push.angemeldet]),
        builder: (context, _) => EinstellungsAbschnitt(
          titel: 'Meldungen im Browser',
          symbol: Icons.notifications_outlined,
          erklaerung: 'Neue Nachrichten, Ankündigungen und Notfälle auch bei geschlossenem Tab, solange der Browser '
              'läuft und Internet hat (Web-Push, wie der Web-Messenger).',
          zeilen: [
            EinstellungsSchalter(
              key: ValueKey('browser-meldungen-$_runde'),
              titel: 'Meldungen im Browser',
              untertitel: _untertitel(),
              wert: e.browserMeldungen && push.moeglich,
              onChanged: push.moeglich ? _setzen : null,
            ),
          ],
        ),
      );
}

/// Web: haelt der Browser den Speicher (Chat-Schluessel) dauerhaft?
class SpeicherEinstellung extends StatefulWidget {
  const SpeicherEinstellung({super.key});

  @override
  State<SpeicherEinstellung> createState() => _SpeicherEinstellungState();
}

class _SpeicherEinstellungState extends State<SpeicherEinstellung> {
  @override
  void initState() {
    super.initState();
    if (SpeicherDauer.stand.value == null) unawaited(SpeicherDauer.pruefen(erbitten: false));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool?>(
        valueListenable: SpeicherDauer.stand,
        builder: (context, ok, _) => EinstellungsAbschnitt(
          titel: 'Speicher im Browser',
          symbol: Icons.storage_outlined,
          zeilen: [
            if (ok == false)
              const Padding(
                key: Key('speicher-warnung'),
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Hinweis(speicherWarnText, art: HinweisArt.warnung),
              ),
            EinstellungsWert(
              titel: 'Dauerhaft gespeichert',
              wert: switch (ok) {
                true => 'Ja – der Browser behält den Chat-Schlüssel.',
                false => 'Nein – der Browser darf den Speicher wegräumen.',
                null => 'Unbekannt (dieser Browser sagt es nicht).',
              },
            ),
            if (ok == false)
              EinstellungsLink(
                key: const Key('speicher-erbitten'),
                titel: 'Erneut beim Browser erbitten',
                symbol: Icons.lock_outline,
                onTap: () => unawaited(SpeicherDauer.pruefen()),
              ),
          ],
        ),
      );
}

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
