// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../app.dart';
import '../attrappe.dart';
import '../messenger/aufbau.dart';
import '../messenger/dienst.dart';
import 'einstellungen.dart';
import 'haupt.dart';

/// Play-Fassung: Startseite vor der Anmeldung (`rosenwegStarten(…,
/// ohneAnmeldung: …)`). Bewohnerinnen und Bewohner melden sich an; wer kein
/// Rosenweg-Konto hat (z. B. die Pruefung von Google Play), sieht eine
/// Vorfuehrung mit erfundenen Daten, ohne Server und ohne echte Personen
/// (Entscheid Stefan 10.12.2026, statt eines Pruefkontos).
class StartOhneAnmeldung extends StatelessWidget {
  const StartOhneAnmeldung({super.key, required this.sitzung});
  final RosenwegSitzung sitzung;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: FarbLogo(sitzung: sitzung, groesse: 96)),
                  const SizedBox(height: 20),
                  Text(sitzung.app.name, textAlign: TextAlign.center, style: t.textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  Text(sitzung.app.beschreibung, textAlign: TextAlign.center, style: t.textTheme.bodyMedium),
                  const SizedBox(height: 28),
                  FilledButton.icon(
                    key: const Key('start-anmelden'),
                    onPressed: () => unawaited(sitzung.anmeldungZeigen()),
                    icon: const Icon(Icons.login),
                    label: const Text('Anmelden'),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Für Bewohnerinnen und Bewohner der Siedlung Rosenweg mit Rosenweg-Konto.',
                    textAlign: TextAlign.center,
                    style: t.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 24),
                  OutlinedButton.icon(
                    key: const Key('start-vorfuehrung'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const Vorfuehrung()),
                    ),
                    icon: const Icon(Icons.play_circle_outline),
                    label: const Text('Vorführung ansehen'),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Ohne Konto: Beispiel-Chats mit erfundenen Personen, nichts wird gesendet.',
                    textAlign: TextAlign.center,
                    style: t.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Die App mit erfundenen Daten (wie `--dart-define=RW_ATTRAPPE=1`): eigene
/// Sitzung mit [Attrappe], Messenger-Dienst ohne Server. Abmelden oder
/// Zurueck fuehrt zur Startseite.
class Vorfuehrung extends StatefulWidget {
  const Vorfuehrung({super.key});

  @override
  State<Vorfuehrung> createState() => _VorfuehrungState();
}

class _VorfuehrungState extends State<Vorfuehrung> {
  final _sitzung = RosenwegSitzung(appAngaben, transport: Attrappe());
  late final MessengerDienst _dienst = messengerAttrappe();
  // Einstellungen nur im Speicher: die Vorfuehrung aendert nichts am Geraet
  final _einstellungen = MessengerEinstellungen(AppSpeicher.imSpeicher());

  @override
  void initState() {
    super.initState();
    _sitzung.addListener(_pruefen);
    unawaited(_sitzung.starten());
  }

  void _pruefen() {
    if ((_sitzung.phase == Phase.abgemeldet || _sitzung.phase == Phase.fehler) && mounted) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  void dispose() {
    _sitzung.removeListener(_pruefen);
    _dienst.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _sitzung,
        builder: (context, _) => _sitzung.phase == Phase.bereit
            ? Haupt(sitzung: _sitzung, dienst: _dienst, einstellungen: _einstellungen)
            : const Scaffold(body: LadeAnzeige()),
      );
}
