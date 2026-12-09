// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../app.dart';
import '../messenger/aufbau.dart';
import '../messenger/dienst.dart';
import 'chats.dart';
import 'einstellungen.dart';
import 'meldungen.dart';

/// Die App nach der Anmeldung: Gerüst der Basis (Konto-Menü mit
/// Einstellungen, Über, Abmelden), darunter die Chats. Handy: Liste, ein Tipp
/// öffnet den Chat als eigene Seite. Desktop (ab 840 px): Liste links, Chat
/// rechts – wie der Web-Messenger.
class Haupt extends StatefulWidget {
  const Haupt({super.key, required this.sitzung, this.dienst, this.einstellungen});
  final RosenwegSitzung sitzung;

  /// Fuer Tests; sonst baut die Seite den Dienst selbst.
  final MessengerDienst? dienst;
  final MessengerEinstellungen? einstellungen;

  @override
  State<Haupt> createState() => _HauptState();
}

class _HauptState extends State<Haupt> with WidgetsBindingObserver {
  late final MessengerEinstellungen _e = widget.einstellungen ?? MessengerEinstellungen();
  late final MessengerDienst _d = widget.dienst ??
      (attrappe ? messengerAttrappe(hinweise: AppHinweise(_e)) : messengerFuer(widget.sitzung, hinweise: AppHinweise(_e)));
  void Function()? _austragen;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.einstellungen == null) unawaited(_e.laden());
    // Abmelden in der Basis: vorher offline melden, Zugang loeschen, Daten weg
    _austragen = widget.sitzung.vorAbmelden(_d.abmelden);
    unawaited(_d.starten());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) => _d.sichtbar(s == AppLifecycleState.resumed);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _austragen?.call();
    if (widget.dienst == null) _d.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.sitzung.app;
    return ListenableBuilder(
      listenable: _d,
      builder: (context, _) => RosenwegGeruest(
        titel: Text(app.name),
        logo: Padding(padding: const EdgeInsets.all(10), child: FarbLogo(sitzung: widget.sitzung, klein: true)),
        sitzung: widget.sitzung,
        einstellungen: (_) => messengerEinstellungen(_e, _d),
        maxBreite: null,
        band: _baender(),
        inhalt: MeldungsWache(dienst: _d, einstellungen: _e, child: ChatsSeite(dienst: _d)),
      ),
    );
  }

  Widget? _baender() {
    final l = [
      if (_d.krise) const KrisenBand(),
      if (_d.stand != DienstStand.live && _d.stand != DienstStand.start) VerbindungsBand(dienst: _d),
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
            child: Text(verbindungsText(dienst),
                style: TextStyle(color: verbinde ? f.onSurfaceVariant : f.onErrorContainer)),
          ),
          if (!verbinde && dienst.stand != DienstStand.widerrufen)
            TextButton(onPressed: () => dienst.neuVerbinden(erzwingen: true), child: const Text('Neu verbinden')),
        ]),
      ),
    );
  }
}
