// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart' show FrameCallback;
import 'dart:async';

import 'package:rosenweg_basis/rosenweg_basis.dart' show fehlerText, zeigeMeldung;

import '../messenger/dienst.dart';
import '../messenger/e2e/dm.dart';
import '../messenger/e2e/geraete.dart' show EntscheidFehler, WartendesGeraet;
import 'darstellung.dart';
import 'einstellungen.dart';
import 'geraete.dart' show GeraeteSeite;
import 'wiederherstellung.dart';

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
  Object? _gezeigt;

  /// Die Pflicht-Seite «Wiederherstellungscode» ist offen bzw. wurde in
  /// diesem Lauf schon gezeigt (nach «Später» erst beim nächsten Start wieder).
  var _codeSeite = false;

  /// Nach dem naechsten Bild – und dafuer sorgen, dass eins kommt (sonst
  /// wartet das Fenster, bis zufaellig etwas neu gezeichnet wird).
  void _nachFrame(FrameCallback f) {
    WidgetsBinding.instance
      ..addPostFrameCallback(f)
      ..scheduleFrame();
  }

  E2eDm? get _e2e => widget.dienst.dm is E2eDm ? widget.dienst.dm as E2eDm : null;

  @override
  void initState() {
    super.initState();
    widget.dienst.addListener(_pruefen);
    _e2e?.addListener(_pruefen);
    _nachFrame((_) => _pruefen());
  }

  @override
  void dispose() {
    widget.dienst.removeListener(_pruefen);
    _e2e?.removeListener(_pruefen);
    super.dispose();
  }

  /// Pflicht nach dem Update: bestaetigtes persoenliches Geraet ohne Code.
  /// Als Seite, nicht als Fenster ueber [_gezeigt]: Notfall und Ankuendigung
  /// erscheinen weiterhin darueber.
  void _codePflicht() {
    final e = _e2e;
    if (_codeSeite || e == null || !e.codeFehlt || !mounted) return;
    _codeSeite = true;
    _nachFrame((_) {
      if (!mounted) return;
      unawaited(Navigator.of(context, rootNavigator: true)
          .push(MaterialPageRoute<void>(builder: (_) => CodeErzeugenSeite(dienst: widget.dienst, e2e: e, pflicht: true))));
    });
  }

  void _pruefen() {
    if (!mounted) return;
    _codePflicht();
    if (_gezeigt != null) return;
    final d = widget.dienst;
    final n = d.notfall;
    if (n != null) {
      _gezeigt = n;
      _nachFrame((_) => _notfall(n));
      return;
    }
    final a = d.ankuendigung;
    if (a != null) {
      if (!widget.einstellungen.ankuendigungFenster) {
        d.ankuendigungGesehen();
        return;
      }
      _gezeigt = a;
      _nachFrame((_) => _ankuendigung(a));
      return;
    }
    final e = _e2e;
    if (e == null) return;
    final h = e.hinweis;
    if (h != null) {
      e.hinweisWeg();
      _nachFrame((_) {
        if (mounted) zeigeMeldung(context, h);
      });
    }
    if (e.anfragen.isNotEmpty) {
      final q = e.anfragen.first;
      _gezeigt = q;
      _nachFrame((_) => _verlaufsanfrage(e, q));
      return;
    }
    // Dieses Geraet darf nicht bestaetigen: erklaeren statt schweigen
    final w = e.unerklaert;
    if (w != null) {
      e.erklaert(w);
      _gezeigt = w;
      _nachFrame((_) => _nichtBestaetigen(e, w));
    }
  }

  /// Ein anderes eigenes Geraet wartet, aber dieses darf nicht bestaetigen
  /// (selbst nicht bestaetigt): sagen warum und wo es geht.
  Future<void> _nichtBestaetigen(E2eDm e, WartendesGeraet w) async {
    if (!mounted) return;
    final liste = await showDialog<Object>(
      context: context,
      useRootNavigator: true,
      builder: (c) => AlertDialog(
        key: const Key('nicht-bestaetigen'),
        icon: const Icon(Icons.gpp_maybe_outlined),
        title: const Text('Hier kannst du nicht bestätigen'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('«${w.name}» möchte deinen Verlauf und wartet auf Bestätigung.'),
          const SizedBox(height: 12),
          Text(e.nichtBestaetigenHinweis),
        ]),
        actions: [
          if (e.codeEingebbar)
            TextButton(key: const Key('fenster-code'), onPressed: () => Navigator.pop(c, 'code'), child: const Text('Wiederherstellungscode eingeben')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Meine Geräte')),
          FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('OK')),
        ],
      ),
    );
    _gezeigt = null;
    if (liste == 'code' && mounted) {
      unawaited(Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => CodeEingebenSeite(e2e: e))));
    }
    if (liste == true && mounted) {
      unawaited(Navigator.of(context, rootNavigator: true)
          .push(MaterialPageRoute<void>(builder: (_) => GeraeteSeite(dienst: widget.dienst))));
    }
    _pruefen();
  }

  /// Neues eigenes Geraet will den Verlauf (wie `pruefeVerlaufsanfragen`).
  Future<void> _verlaufsanfrage(E2eDm e, Verlaufsanfrage q) async {
    if (!mounted) return;
    final z = q.zeit;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.devices_other_outlined),
        title: const Text('Neues Gerät will deinen Verlauf'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Nur bestätigen, wenn du dich gerade selbst auf einem neuen Gerät angemeldet hast.'),
          const SizedBox(height: 12),
          Text('Gerät: ${q.name}'),
          if (z != null) Text('Zeit: ${Darstellung.aktuell.uhr(z)}'),
          SelectableText('Schlüssel: ${q.fingerabdruck}', style: const TextStyle(fontFamily: 'monospace')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Ablehnen')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Bestätigen')),
        ],
      ),
    );
    try {
      await e.entscheiden(q, ok ?? false);
      if (mounted) zeigeMeldung(context, ok == true ? 'Bestätigt: der Verlauf wird übertragen.' : 'Abgelehnt.');
    } catch (x) {
      if (mounted) zeigeMeldung(context, x is EntscheidFehler ? x.text : 'Entscheid ging nicht. ${fehlerText(x)}', fehler: true);
    }
    _gezeigt = null;
    _pruefen();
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
