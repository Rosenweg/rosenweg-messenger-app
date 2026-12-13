// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../plattform/geraete_sperre.dart';
import 'darstellung.dart';

/// App-Sperre (wie Fossify, AppLockManager): beim Start und wenn die App
/// laenger als [Darstellung.sperrZeit] im Hintergrund war, liegt der
/// Sperrschirm ueber allem (auch ueber geoeffneten Seiten und Dialogen).
/// Die App darunter laeuft weiter (Verbindung, Meldungen, Notfall-Alarm),
/// ist aber unsichtbar, nicht bedienbar und ohne Tastaturfokus.
///
/// Entsperren: [SperrArt.geraet] mit Fingerabdruck, Gesicht oder
/// Geraete-PIN (Android), [SperrArt.pin] mit der eigenen PIN.
class AppSperre extends StatefulWidget {
  const AppSperre({super.key, required this.darstellung, required this.app, this.sitzung, required this.child, this.jetzt});
  final Darstellung darstellung;
  final RosenwegApp app;

  /// Fuer „PIN vergessen? Abmelden“.
  final RosenwegSitzung? sitzung;
  final Widget child;

  /// Uhr (Tests).
  final DateTime Function()? jetzt;

  @override
  State<AppSperre> createState() => AppSperreState();
}

class AppSperreState extends State<AppSperre> with WidgetsBindingObserver {
  late bool _gesperrt = widget.darstellung.sperre != SperrArt.aus;
  DateTime? _weg;
  bool _pruefe = false;

  bool get gesperrt => _gesperrt;
  Darstellung get _d => widget.darstellung;
  DateTime _jetzt() => (widget.jetzt ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _d.addListener(_geaendert);
    if (_gesperrt && _d.sperre == SperrArt.geraet) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(geraetPruefen()));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _d.removeListener(_geaendert);
    super.dispose();
  }

  // Sperre in den Einstellungen ausgeschaltet: sofort offen. Eingeschaltet
  // wird sie erst beim naechsten Start bzw. nach dem Hintergrund.
  void _geaendert() {
    if (_d.sperre == SperrArt.aus && _gesperrt && mounted) setState(() => _gesperrt = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final s = state;
    // die Abfrage des Systems schiebt die App selbst kurz weg
    if (_pruefe || GeraeteSperre.laeuft || _d.sperre == SperrArt.aus) return;
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      if (_gesperrt) return;
      _weg ??= _jetzt();
      if (_d.sperrZeit == 0) sperren(); // „sofort“: auch die App-Übersicht zeigt nichts mehr
    } else if (s == AppLifecycleState.resumed) {
      final w = _weg;
      _weg = null;
      if (!_gesperrt && w != null && _jetzt().difference(w).inSeconds >= _d.sperrZeit) sperren();
      if (_gesperrt && _d.sperre == SperrArt.geraet) unawaited(geraetPruefen());
    }
  }

  void sperren() {
    if (_d.sperre == SperrArt.aus || !mounted) return;
    setState(() => _gesperrt = true);
  }

  void _entsperren() {
    _weg = null;
    if (mounted) setState(() => _gesperrt = false);
  }

  /// Fingerabdruck/Gesicht/Geraete-PIN abfragen.
  Future<void> geraetPruefen() async {
    if (_pruefe || !_gesperrt) return;
    _pruefe = true;
    try {
      // Bildschirmsperre am Geraet entfernt: dafuer brauchte es schon die
      // alte Sperre, also kein Umgehen – die App-Sperre faellt weg.
      if (!await GeraeteSperre.moeglich()) {
        await _d.sperreSetzen(SperrArt.aus);
        _entsperren();
        return;
      }
      if (await GeraeteSperre.pruefen(titel: widget.app.name, text: 'Entsperren')) _entsperren();
    } finally {
      _pruefe = false;
    }
  }

  /// „PIN vergessen?“: Abmelden loescht die Nachrichten auf dem Geraet
  /// (vorAbmelden in Haupt); erst danach faellt die Sperre weg. Im Browser
  /// verlaesst die Abmeldung die Seite, darum dort vorher.
  Future<void> _abmelden() async {
    final s = widget.sitzung;
    if (s == null || s.geteiltesTelefon) return;
    if (kIsWeb) await _d.sperreSetzen(SperrArt.aus);
    try {
      await s.abmelden();
    } catch (e) {
      Protokoll.schreiben('App-Sperre: abmelden', e);
      return;
    }
    if (s.phase == Phase.bereit) return;
    await _d.sperreSetzen(SperrArt.aus);
    _entsperren();
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned.fill(
          child: ExcludeFocus(
            excluding: _gesperrt,
            child: Offstage(offstage: _gesperrt, child: TickerMode(enabled: !_gesperrt, child: widget.child)),
          ),
        ),
        if (_gesperrt)
          Positioned.fill(
            child: SperrSchirm(
              key: const Key('app-sperre'),
              darstellung: _d,
              app: widget.app,
              geraet: geraetPruefen,
              offen: _entsperren,
              // geteiltes Telefon: Abmelden nur ueber Rosenweg Geraet
              abmelden: widget.sitzung == null || widget.sitzung!.geteiltesTelefon ? null : _abmelden,
              jetzt: _jetzt,
            ),
          ),
      ]);
}

/// Der Sperrschirm im Rosenweg-Design: Logo, Name, Entsperren.
class SperrSchirm extends StatefulWidget {
  const SperrSchirm({
    super.key,
    required this.darstellung,
    required this.app,
    required this.geraet,
    required this.offen,
    this.abmelden,
    required this.jetzt,
  });
  final Darstellung darstellung;
  final RosenwegApp app;
  final Future<void> Function() geraet;
  final VoidCallback offen;
  final Future<void> Function()? abmelden;
  final DateTime Function() jetzt;

  @override
  State<SperrSchirm> createState() => _SperrSchirmState();
}

class _SperrSchirmState extends State<SperrSchirm> {
  static const _maxVersuche = 5;
  static const _warten = Duration(seconds: 30);

  String _pin = '';
  String? _fehler;
  int _versuche = 0;
  DateTime? _gesperrtBis;
  bool _abmeldenFragen = false;
  Timer? _uhr;
  final _fokus = FocusNode();

  bool get _pinArt => widget.darstellung.sperre == SperrArt.pin;

  @override
  void dispose() {
    _uhr?.cancel();
    _fokus.dispose();
    super.dispose();
  }

  bool get _wartet {
    final b = _gesperrtBis;
    return b != null && widget.jetzt().isBefore(b);
  }

  void _taste(String z) {
    if (_wartet) return;
    if (_pin.length >= 12) return;
    setState(() {
      _pin += z;
      _fehler = null;
    });
  }

  void _loeschen() {
    if (_pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _pruefen() async {
    if (_wartet || _pin.isEmpty) return;
    final gespeichert = await widget.darstellung.gespeichertePin();
    if (gespeichert != null && SperrPin.stimmt(_pin, gespeichert)) {
      widget.offen();
      return;
    }
    _versuche++;
    setState(() {
      _pin = '';
      if (_versuche >= _maxVersuche) {
        _versuche = 0;
        _gesperrtBis = widget.jetzt().add(_warten);
        _fehler = widget.darstellung.englisch
            ? 'Too many attempts. Please wait ${_warten.inSeconds} seconds.'
            : 'Zu viele Versuche. Bitte ${_warten.inSeconds} Sekunden warten.';
        _uhr?.cancel();
        _uhr = Timer(_warten, () {
          if (mounted) setState(() => _fehler = null);
        });
      } else {
        _fehler = widget.darstellung.englisch ? 'Wrong PIN.' : 'Falsche PIN.';
      }
    });
  }

  KeyEventResult _tastatur(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final z = e.character;
    if (z != null && RegExp(r'^[0-9]$').hasMatch(z)) {
      _taste(z);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.backspace) {
      _loeschen();
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) {
      unawaited(_pruefen());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _knopf(String z) => Padding(
        padding: const EdgeInsets.all(6),
        child: SizedBox(
          width: 68,
          height: 68,
          child: OutlinedButton(
            key: Key('pin-$z'),
            style: OutlinedButton.styleFrom(shape: const CircleBorder(), padding: EdgeInsets.zero),
            onPressed: () => _taste(z),
            child: Text(z, style: const TextStyle(fontSize: 24)),
          ),
        ),
      );

  Widget _feld(Widget kind) => Padding(padding: const EdgeInsets.all(6), child: SizedBox(width: 68, height: 68, child: kind));

  @override
  Widget build(BuildContext context) {
    final f = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final englisch = widget.darstellung.englisch;
    return Material(
      color: f.surface,
      child: SafeArea(
        child: Focus(
          focusNode: _fokus,
          autofocus: true,
          onKeyEvent: _pinArt ? _tastatur : null,
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                RosenwegLogo(widget.app, groesse: 88),
                const SizedBox(height: 16),
                Text(widget.app.name, style: t.headlineSmall),
                const SizedBox(height: 4),
                Text(englisch ? 'Locked' : 'Gesperrt', style: t.bodyLarge?.copyWith(color: f.onSurfaceVariant)),
                const SizedBox(height: 24),
                if (_pinArt) ..._pinTeil(f, t, englisch) else ..._geraetTeil(englisch),
                if (widget.abmelden != null && _pinArt) ...[
                  const SizedBox(height: 16),
                  if (!_abmeldenFragen)
                    TextButton(
                      key: const Key('pin-vergessen'),
                      onPressed: () => setState(() => _abmeldenFragen = true),
                      child: Text(englisch ? 'Forgot PIN?' : 'PIN vergessen?'),
                    )
                  else ...[
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: Text(
                        englisch
                            ? 'Sign out: the messages on this device are deleted and the app lock is removed. '
                                'After signing in again, the history comes back from your other devices.'
                            : 'Abmelden: Die Nachrichten auf diesem Gerät werden gelöscht und die App-Sperre aufgehoben. '
                                'Nach dem Anmelden kommt der Verlauf von deinen anderen Geräten zurück.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, children: [
                      TextButton(onPressed: () => setState(() => _abmeldenFragen = false), child: Text(englisch ? 'Cancel' : 'Abbrechen')),
                      FilledButton.tonal(
                        key: const Key('pin-abmelden'),
                        onPressed: () => unawaited(widget.abmelden!()),
                        child: Text(englisch ? 'Sign out' : 'Abmelden'),
                      ),
                    ]),
                  ],
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _geraetTeil(bool englisch) => [
        FilledButton.icon(
          key: const Key('sperre-geraet'),
          onPressed: () => unawaited(widget.geraet()),
          icon: const Icon(Icons.fingerprint),
          label: Text(englisch ? 'Unlock' : 'Entsperren'),
        ),
        const SizedBox(height: 8),
        Text(englisch ? 'Fingerprint, face or device PIN' : 'Fingerabdruck, Gesicht oder Geräte-PIN'),
      ];

  List<Widget> _pinTeil(ColorScheme f, TextTheme t, bool englisch) => [
        Text(englisch ? 'Enter PIN' : 'PIN eingeben', style: t.titleMedium),
        const SizedBox(height: 12),
        Semantics(
          label: englisch ? '${_pin.length} digits entered' : '${_pin.length} Ziffern eingegeben',
          child: SizedBox(
            height: 20,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < (_pin.length < 4 ? 4 : _pin.length); i++)
                Container(
                  width: 14,
                  height: 14,
                  margin: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < _pin.length ? f.primary : null,
                    border: Border.all(color: f.primary, width: 1.5),
                  ),
                ),
            ]),
          ),
        ),
        SizedBox(
          height: 40,
          child: Center(
            child: _fehler == null
                ? null
                : Text(_fehler!, key: const Key('pin-fehler'), style: TextStyle(color: f.error), textAlign: TextAlign.center),
          ),
        ),
        for (final reihe in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Row(mainAxisSize: MainAxisSize.min, children: [for (final z in reihe) _knopf(z)]),
        Row(mainAxisSize: MainAxisSize.min, children: [
          _feld(IconButton(
            key: const Key('pin-loeschen'),
            onPressed: _loeschen,
            icon: const Icon(Icons.backspace_outlined),
          )),
          _knopf('0'),
          _feld(IconButton.filled(
            key: const Key('pin-ok'),
            onPressed: _wartet ? null : () => unawaited(_pruefen()),
            icon: const Icon(Icons.check),
          )),
        ]),
      ];
}
