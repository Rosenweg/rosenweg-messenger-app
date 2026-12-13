// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../app.dart';
import '../messenger/aufbau.dart';
import '../messenger/dienst.dart';
import '../messenger/e2e/dm.dart';
import '../plattform/android_dienst.dart';
import '../plattform/fcm.dart';
import '../plattform/meldung_android.dart';
import '../plattform/meldung_system.dart';
import '../plattform/notfall_android.dart';
import '../plattform/selbst_loeschen.dart';
import '../plattform/speicher_dauer.dart';
import '../plattform/system_hinweise.dart';
import '../plattform/tray_zaehler.dart';
import '../plattform/web_push.dart';
import '../sms/sms_dienst.dart';
import '../sms/sms_plattform.dart';
import 'chats.dart';
import 'darstellung.dart';
import 'einstellungen.dart';
import 'einstellungen_darstellung.dart';
import 'meldungen.dart';
import 'sms_eingang.dart';
import 'sms_verwaltung.dart';

/// Die App nach der Anmeldung: Gerüst der Basis (Konto-Menü mit
/// Einstellungen, Über, Abmelden), darunter die Chats. Handy: Liste, ein Tipp
/// öffnet den Chat als eigene Seite. Desktop (ab 840 px): Liste links, Chat
/// rechts – wie der Web-Messenger.
class Haupt extends StatefulWidget {
  const Haupt({super.key, required this.sitzung, this.dienst, this.einstellungen, this.sms});
  final RosenwegSitzung sitzung;

  /// SMS/MMS (Stufe 2); fuer Tests, sonst baut die Seite ihn (nur Android).
  final SmsDienst? sms;

  /// Fuer Tests; sonst baut die Seite den Dienst selbst.
  final MessengerDienst? dienst;
  final MessengerEinstellungen? einstellungen;

  @override
  State<Haupt> createState() => _HauptState();
}

class _HauptState extends State<Haupt> with WidgetsBindingObserver {
  late final MessengerEinstellungen _e = widget.einstellungen ?? MessengerEinstellungen();
  late final MessengerDienst _d = widget.dienst ?? (attrappe ? messengerAttrappe(hinweise: AppHinweise(_e)) : _echt());
  late final SmsDienst _sms = widget.sms ?? (attrappe || widget.dienst != null ? SmsDienst(_KeinSms(), moeglich: false) : SmsDienst.fuerPlattform());
  StreamSubscription<SmsEingang>? _smsEingang;
  StreamSubscription<String>? _smsFehler;
  void Function()? _austragen;
  void Function()? _selbstLoeschen;
  NotfallBruecke? _bruecke;
  MeldungBruecke? _meldungen;
  VerlaufsMelder? _verlauf;
  final _oeffnen = StreamController<String>.broadcast();
  StreamSubscription<String>? _getippt;
  StreamSubscription<String>? _webGetippt;
  var _vorn = WidgetsBinding.instance.lifecycleState == null || WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  /// Systemmeldungen ausserhalb des Vordergrunds; FCM; Krise schaltet den
  /// Vordergrund-Dienst (Android) ein; Ungelesen in den Infobereich.
  MessengerDienst _echt() {
    final app = widget.sitzung.app;
    // Android: Notfall-Alarm in Kotlin (Sirene, Vollbild, Wiederholung per AlarmManager)
    const nativ = NotfallAndroid();
    final android = NotfallAndroid.moeglich;
    return messengerFuer(
      widget.sitzung,
      notfallSelbstWiederholen: !android,
      notfallBekannt: android ? nativ.istBekannt : null,
      hinweise: SystemHinweise(
        app: app,
        innen: AppHinweise(_e),
        // laeuft der Dienst, meldet er (eigene Verbindung) – sonst doppelt
        vordergrund: () => _vorn || AndroidDienst.laeuft,
        beiKrise: (a) => unawaited(AndroidDienst.krise(a)),
        beiUngelesen: (n) => unawaited(trayUngelesen(app.name, n)),
        notfallNativ: android ? nativ : null,
        konto: () => _d.eigeneId,
      ),
      zustellung: [
        FcmZustellung(beiNachricht: (_) {
          if (_d.stand != DienstStand.live) unawaited(_d.neuVerbinden());
        }),
        // Web: Meldungen bei geschlossenem Tab (Einstellung „Meldungen im Browser“)
        if (kIsWeb) WebPushZustellung(gewuenscht: MessengerEinstellungen.browserMeldungenGemerkt),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.einstellungen == null) unawaited(_e.laden());
    // Abmelden in der Basis: vorher offline melden, Zugang loeschen, Daten weg
    _austragen = widget.sitzung.vorAbmelden(() async {
      await AndroidDienst.aus();
      await NotfallAndroid.abmelden();
      await MeldungAndroid.abmelden();
      await _d.abmelden();
    });
    // Abmelden am geteilten Telefon, Kotlin loescht selbst (abmeldung/SelbstLoeschen.kt):
    // vorher nichts mehr schreiben und alles vergessen, danach neu aufbauen („abgemeldet“)
    _selbstLoeschen = SelbstLoeschen.anmelden(
      vorher: () async {
        await _d.lokalBeenden();
        await _e.vergessen();
      },
      nachher: () async {
        await _d.lokalBeenden();
        widget.sitzung.personGewechselt();
      },
    );
    if (widget.dienst == null && !attrappe) {
      unawaited(_plattform());
      // „Verstanden“ auf dem Android-Vollbild: Bestaetigung ueber diesen Dienst senden
      _bruecke = NotfallBruecke(_d)..anmelden();
      // Knoepfe der Meldungen (Antworten, gelesen, Verlauf) und FCM-Meldungen ohne Verbindung (Android)
      _meldungen = MeldungBruecke(_d, app: true, push: (p) async {
        final m = await pushAuswerten(widget.sitzung.app, p, geteilt: widget.sitzung.geteiltesTelefon);
        if (m != null) await meldungZeigen(widget.sitzung.app, m);
      })
        ..anmelden();
      final e2e = _d.dm;
      if (MeldungAndroid.moeglich && e2e is E2eDm) {
        _verlauf = VerlaufsMelder(e2e, vordergrund: () => _vorn, zeigen: (m) => meldungZeigen(widget.sitzung.app, m))..anmelden();
      }
    }
    unawaited(_d.starten());
    _smsEingang = _sms.eingaenge.listen(_eingang);
    _smsFehler = _sms.fehler.listen((t) {
      if (mounted) zeigeMeldung(context, t, fehler: true);
    });
    unawaited(_sms.starten());
  }

  /// sms:-Link, Teilen, Tipp auf eine SMS-Meldung oder Verknuepfung.
  Future<void> _eingang(SmsEingang e) async {
    switch (e) {
      case EingangZiel(:final ziel):
        _ziel(ziel);
      case EingangSms() || EingangTeilen():
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        final id = await smsEingangBehandeln(context, e, dienst: _d, sms: _sms);
        if (id != null) _oeffnen.add(id);
    }
  }

  Future<void> _plattform() async {
    final geteilt = widget.sitzung.geteiltesTelefon;
    _getippt = Benachrichtigung.angetippt.listen(_ziel);
    // Web: Tipp auf eine Meldung des Service Workers (offener Tab bzw. neuer Tab mit ?chat=)
    if (WebPushZustellung.aktuell case final w? when kIsWeb) {
      _webGetippt = w.browser.chatGetippt.listen(_oeffnen.add);
      if (w.browser.startChat case final c?) _oeffnen.add(c);
    }
    try {
      await geteiltMerken(geteilt);
      await AndroidDienst.stand();
      await AndroidDienst.laden(geteilt: geteilt);
      await Benachrichtigung.erlaubnisFragen();
      _ziel(await Benachrichtigung.startZiel());
    } catch (e) {
      Protokoll.schreiben('Start: Meldungen', e);
    }
  }

  void _ziel(String? ziel) {
    if (ziel != null && ziel.startsWith('sms:')) {
      _oeffnen.add(ziel);
      return;
    }
    final id = chatAusZiel(ziel);
    if (id != null) _oeffnen.add(id);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    _vorn = s == AppLifecycleState.resumed;
    _d.sichtbar(_vorn);
    // zurueck aus den Systemeinstellungen (Standard-Apps): Rolle neu pruefen
    if (_vorn) unawaited(_sms.modusLaden());
    // Zustellweg (FCM oder eigene Verbindung) beim Zurueckkommen neu pruefen
    if (_vorn && widget.dienst == null && !attrappe) unawaited(Zustellweg.pruefen());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _austragen?.call();
    _selbstLoeschen?.call();
    _bruecke?.abmelden();
    _meldungen?.abmelden();
    _verlauf?.abmelden();
    unawaited(_getippt?.cancel());
    unawaited(_webGetippt?.cancel());
    unawaited(_oeffnen.close());
    unawaited(_smsEingang?.cancel());
    unawaited(_smsFehler?.cancel());
    if (widget.sms == null) _sms.dispose();
    if (widget.dienst == null) _d.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.sitzung.app;
    return ListenableBuilder(
      listenable: Listenable.merge([_d, _sms]),
      builder: (context, _) => RosenwegGeruest(
        titel: Text(app.name),
        logo: Padding(padding: const EdgeInsets.all(10), child: FarbLogo(sitzung: widget.sitzung, klein: true)),
        sitzung: widget.sitzung,
        einstellungen: (_) => [
          ...messengerEinstellungen(_e, _d),
          // Darstellung und App-Sperre (Issue #15, Punkt 6)
          ...darstellungsEinstellungen(Darstellung.aktuell),
          if (_sms.moeglich) smsEinstellungen(_sms),
        ],
        maxBreite: null,
        band: _baender(),
        inhalt: MeldungsWache(
          dienst: _d,
          einstellungen: _e,
          child: ChatsSeite(dienst: _d, oeffnen: _oeffnen.stream, sms: _sms),
        ),
      ),
    );
  }

  Widget? _baender() {
    final l = [
      if (_d.krise) const KrisenBand(),
      if (SpeicherDauer.moeglich) const SpeicherBand(),
      if (_d.stand != DienstStand.live && _d.stand != DienstStand.start) VerbindungsBand(dienst: _d),
      if (_sms.moeglich && (_sms.modus.einrichten || _sms.modus.rolleAbgeben)) SmsRolleBand(sms: _sms),
    ];
    if (l.isEmpty) return null;
    return Column(mainAxisSize: MainAxisSize.min, children: l);
  }
}

/// Krisenmodus (`sys/crisis`): fest sichtbar, Text wie die PWA.
class KrisenBand extends StatelessWidget {
  const KrisenBand({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Container(
          width: double.infinity,
          color: const Color(0xFFB45309),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: const Text(
            '⚠ Notfall-/Offline-Modus aktiv – Benachrichtigungen nur bei geöffneter App. Bitte App geöffnet lassen.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
          ),
        ),
      );
}

/// Verbindung fehlt oder abgelehnt: Satz und „Neu verbinden“. Lesen geht weiter.
/// Ohne Verbindung ein Hinweis fuer den Internetausfall: der Messenger laeuft
/// dann im WLAN Rosenweg weiter (Server im Rosenweg). Bewusst keine Frage
/// „Bist du im WLAN?“ wie die PWA – unterwegs ist das meist nicht die Ursache
/// (Entscheid Stefan 10.12.2026).
class VerbindungsBand extends StatelessWidget {
  const VerbindungsBand({super.key, required this.dienst});
  final MessengerDienst dienst;

  @override
  Widget build(BuildContext context) {
    final f = Theme.of(context).colorScheme;
    final verbinde = dienst.stand == DienstStand.verbinde;
    return Material(
      color: verbinde ? f.surfaceContainerHighest : f.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(children: [
          Icon(verbinde ? Icons.sync : Icons.wifi_off, size: 18, color: verbinde ? f.onSurfaceVariant : f.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(verbindungsText(dienst), style: TextStyle(color: verbinde ? f.onSurfaceVariant : f.onErrorContainer)),
              if (dienst.stand == DienstStand.getrennt)
                Text.rich(
                  key: const Key('wlan-hinweis'),
                  TextSpan(children: [
                    const TextSpan(text: 'Wenn das Internet ausgefallen ist: Im WLAN '),
                    const TextSpan(text: 'Rosenweg', style: TextStyle(fontWeight: FontWeight.w700)),
                    const TextSpan(text: ' geht der Messenger trotzdem.'),
                  ]),
                  style: TextStyle(color: f.onErrorContainer, fontSize: 12.5),
                ),
            ]),
          ),
          if (!verbinde && dienst.stand != DienstStand.widerrufen)
            TextButton(onPressed: () => dienst.neuVerbinden(erzwingen: true), child: const Text('Neu verbinden')),
        ]),
      ),
    );
  }
}

/// Kein SMS (Tests, Attrappe): ruft nie etwas.
class _KeinSms implements SmsPlattform {
  @override
  Stream<Map<Object?, Object?>> get ereignisse => const Stream.empty();
  @override
  Future<Object?> rufen(String methode, [Map<String, Object?>? argumente]) async => null;
}

/// Geteiltes Telefon, noch nicht SMS-App: einrichten. Privat und noch
/// SMS-App: Weg zu den Standard-Apps (wie der Hinweis im Fork).
class SmsRolleBand extends StatelessWidget {
  const SmsRolleBand({super.key, required this.sms});
  final SmsDienst sms;

  @override
  Widget build(BuildContext context) {
    final f = Theme.of(context).colorScheme;
    final abgeben = sms.modus.rolleAbgeben;
    return Material(
      color: abgeben ? f.errorContainer : f.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(children: [
          Icon(Icons.sms_outlined, size: 18, color: abgeben ? f.onErrorContainer : f.onSecondaryContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              abgeben
                  ? 'Der Messenger ist noch Standard-SMS-App, nimmt hier aber keine SMS an. Bitte die gewohnte SMS-App wählen.'
                  : 'Auf diesem geteilten Telefon kann der Messenger auch SMS und MMS.',
              style: TextStyle(color: abgeben ? f.onErrorContainer : f.onSecondaryContainer),
            ),
          ),
          TextButton(
            onPressed: abgeben ? sms.standardAppsOeffnen : sms.rolleAnfragen,
            child: Text(abgeben ? 'Standard-Apps öffnen' : 'Als SMS-App einrichten'),
          ),
        ]),
      ),
    );
  }
}
