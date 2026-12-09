// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:flutter/material.dart';

import '../messenger/dienst.dart';
import 'einstellungen.dart';

/// Zeigt Notfall (rot, nicht wegklickbar, bis „Verstanden“) und Ankuendigung
/// (Fenster mit „OK“) nach dem Stand des [MessengerDienst].
class MeldungsWache extends StatefulWidget {
  const MeldungsWache({super.key, required this.dienst, required this.einstellungen, required this.child});
  final MessengerDienst dienst;
  final MessengerEinstellungen einstellungen;
  final Widget child;

  @override
  State<MeldungsWache> createState() => _MeldungsWacheState();
}

class _MeldungsWacheState extends State<MeldungsWache> {
  Meldung? _gezeigt;

  @override
  void initState() {
    super.initState();
    widget.dienst.addListener(_pruefen);
    WidgetsBinding.instance.addPostFrameCallback((_) => _pruefen());
  }

  @override
  void dispose() {
    widget.dienst.removeListener(_pruefen);
    super.dispose();
  }

  void _pruefen() {
    if (!mounted || _gezeigt != null) return;
    final d = widget.dienst;
    final n = d.notfall;
    if (n != null) {
      _gezeigt = n;
      WidgetsBinding.instance.addPostFrameCallback((_) => _notfall(n));
      return;
    }
    final a = d.ankuendigung;
    if (a != null) {
      if (!widget.einstellungen.ankuendigungFenster) {
        d.ankuendigungGesehen();
        return;
      }
      _gezeigt = a;
      WidgetsBinding.instance.addPostFrameCallback((_) => _ankuendigung(a));
    }
  }

  Future<void> _notfall(Meldung m) async {
    if (!mounted) return;
    final d = widget.dienst;
    void weg() {
      // Entwarnung: Fenster schliesst sich selbst
      if (d.notfall == null && mounted) Navigator.of(context, rootNavigator: true).maybePop();
    }

    d.addListener(weg);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (c) => NotfallFenster(meldung: m, verstanden: () {
        d.notfallBestaetigen();
        Navigator.of(c).pop();
      }),
    );
    d.removeListener(weg);
    _gezeigt = null;
    _pruefen();
  }

  Future<void> _ankuendigung(Meldung m) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.campaign_outlined),
        title: const Text('Ankündigung'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${widget.dienst.titel(m.gespraech)} · ${m.absender}', style: Theme.of(c).textTheme.labelLarge),
          const SizedBox(height: 8),
          Text(m.nachricht.vorschau),
        ]),
        actions: [FilledButton(onPressed: () => Navigator.of(c).pop(), child: const Text('OK'))],
      ),
    );
    widget.dienst.ankuendigungGesehen();
    _gezeigt = null;
    _pruefen();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Rotes Notfall-Fenster.
class NotfallFenster extends StatelessWidget {
  const NotfallFenster({super.key, required this.meldung, required this.verstanden});
  final Meldung meldung;
  final VoidCallback verstanden;

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        child: AlertDialog(
          backgroundColor: const Color(0xFFB91C1C),
          icon: const Icon(Icons.warning_amber_rounded, color: Colors.white, size: 48),
          title: const Text('🚨 NOTFALL', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${meldung.gespraech.titel ?? 'Notfall'} · ${meldung.absender}',
                style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            Text(meldung.nachricht.vorschau, style: const TextStyle(color: Colors.white, fontSize: 18)),
          ]),
          actions: [
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFFB91C1C)),
              onPressed: verstanden,
              child: const Text('Verstanden'),
            ),
          ],
        ),
      );
}
