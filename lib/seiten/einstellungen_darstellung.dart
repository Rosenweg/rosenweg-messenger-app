// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../plattform/geraete_sperre.dart';
import 'darstellung.dart';

/// Abschnitte „Darstellung“ und „App-Sperre“ der Einstellungsseite (Issue
/// #15, Punkt 6; Vorbild Kotlin-App/Fossify: Farben anpassen, Schriftgrösse,
/// Datums- und Zeitformat, Sprache, App-Passwortschutz). Die PWA hat dafuer
/// nichts Eigenes (sie folgt dem Browser).
List<Widget> darstellungsEinstellungen(Darstellung d) => [
      ListenableBuilder(listenable: d, builder: (_, _) => _darstellung(d)),
      AppSperreEinstellungen(darstellung: d),
    ];

/// Beispiel fuer die Formate wie in Fossify (15. Februar 2023, 14:05).
final _beispiel = DateTime(2023, 2, 15, 14, 5);

Widget _darstellung(Darstellung d) => EinstellungsAbschnitt(
      key: const Key('einstellungen-darstellung'),
      titel: 'Darstellung',
      symbol: Icons.palette_outlined,
      erklaerung: 'Gilt für dieses Gerät. Die Farben bleiben die des Rosenwegs (Gruppenfarbe).',
      zeilen: [
        EinstellungsAuswahl<Thema>(
          key: const Key('thema'),
          titel: 'Thema',
          symbol: Icons.brightness_6_outlined,
          wert: d.thema,
          optionen: const {
            Thema.system: 'Wie das System (hell oder dunkel)',
            Thema.hell: 'Hell',
            Thema.dunkel: 'Dunkel',
            Thema.schwarz: 'Schwarz (dunkel, spart Akku bei OLED)',
          },
          onChanged: d.themaSetzen,
        ),
        EinstellungsAuswahl<Schrift>(
          key: const Key('schrift'),
          titel: 'Schriftgrösse',
          untertitel: 'Zusätzlich zur Schriftgrösse des Systems.',
          symbol: Icons.format_size,
          wert: d.schrift,
          optionen: const {
            Schrift.klein: 'Klein',
            Schrift.normal: 'Normal',
            Schrift.gross: 'Gross',
            Schrift.sehrGross: 'Sehr gross',
          },
          onChanged: d.schriftSetzen,
        ),
        EinstellungsAuswahl<String>(
          key: const Key('datumsformat'),
          titel: 'Datumsformat',
          symbol: Icons.calendar_today_outlined,
          wert: d.datumsformat,
          optionen: {
            for (final (i, f) in datumsFormate.indexed)
              f: '${formatieren(f, _beispiel, englisch: d.englisch)}${i == 0 ? ' (Standard)' : ''}',
          },
          onChanged: d.datumsformatSetzen,
        ),
        EinstellungsSchalter(
          key: const Key('uhr24'),
          titel: '24-Stunden-Format',
          untertitel: d.uhr24 ? 'Zum Beispiel 14:05' : 'Zum Beispiel 2:05 PM',
          symbol: Icons.schedule,
          wert: d.uhr24,
          onChanged: d.uhr24Setzen,
        ),
        EinstellungsAuswahl<Sprache>(
          key: const Key('sprache'),
          titel: 'Sprache',
          untertitel: 'Englisch gilt für Datum, Zeit, die App-Sperre und die Texte des Systems '
              '(Kopieren, Einfügen, Datumswahl). Die übrigen Texte sind noch deutsch.',
          symbol: Icons.language,
          wert: d.sprache,
          optionen: const {
            Sprache.deutsch: 'Deutsch',
            Sprache.englisch: 'English',
            Sprache.system: 'Wie das Gerät',
          },
          onChanged: d.spracheSetzen,
        ),
      ],
    );

/// App-Sperre: aus, Geraetesperre (Android) oder eigene PIN; Wartezeit.
class AppSperreEinstellungen extends StatefulWidget {
  const AppSperreEinstellungen({super.key, required this.darstellung});
  final Darstellung darstellung;

  @override
  State<AppSperreEinstellungen> createState() => _AppSperreEinstellungenState();
}

class _AppSperreEinstellungenState extends State<AppSperreEinstellungen> {
  bool _geraetMoeglich = false;

  Darstellung get _d => widget.darstellung;

  @override
  void initState() {
    super.initState();
    unawaited(GeraeteSperre.moeglich().then((m) {
      if (mounted) setState(() => _geraetMoeglich = m);
    }));
  }

  String _artText(SperrArt a) => switch (a) {
        SperrArt.aus => 'Aus',
        SperrArt.geraet => 'Fingerabdruck, Gesicht oder Geräte-PIN',
        SperrArt.pin => 'Eigene PIN',
      };

  String _zeitText(int s) => switch (s) {
        0 => 'Sofort',
        < 60 => 'Nach $s Sekunden',
        60 => 'Nach 1 Minute',
        _ => 'Nach ${s ~/ 60} Minuten',
      };

  /// Bisherige Sperre bestaetigen (wie Fossify: Aendern nur mit dem alten Schutz).
  Future<bool> _bisherigeBestaetigen() async {
    switch (_d.sperre) {
      case SperrArt.aus:
        return true;
      case SperrArt.geraet:
        if (!await GeraeteSperre.moeglich()) return true;
        return GeraeteSperre.pruefen(titel: 'App-Sperre ändern');
      case SperrArt.pin:
        final g = await _d.gespeichertePin();
        if (g == null || !mounted) return g == null;
        final p = await pinDialog(context, titel: 'Bisherige PIN');
        if (p == null) return false;
        if (SperrPin.stimmt(p, g)) return true;
        if (mounted) zeigeMeldung(context, 'Falsche PIN.', fehler: true);
        return false;
    }
  }

  Future<void> _waehlen() async {
    final optionen = [SperrArt.aus, if (_geraetMoeglich || _d.sperre == SperrArt.geraet) SperrArt.geraet, SperrArt.pin];
    final neu = await showDialog<SperrArt>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('App-Sperre'),
        children: [
          for (final a in optionen)
            ListTile(
              key: Key('sperre-${a.name}'),
              title: Text(_artText(a)),
              leading: Icon(a == _d.sperre ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                  color: a == _d.sperre ? Theme.of(c).colorScheme.primary : null),
              onTap: () => Navigator.pop(c, a),
            ),
        ],
      ),
    );
    if (neu == null || !mounted) return;
    if (neu == _d.sperre && neu != SperrArt.pin) return;
    await _setzen(neu);
  }

  Future<void> _setzen(SperrArt neu) async {
    if (!await _bisherigeBestaetigen() || !mounted) return;
    switch (neu) {
      case SperrArt.aus:
        await _d.sperreSetzen(SperrArt.aus);
      case SperrArt.geraet:
        // einmal abfragen: geht es auf diesem Geraet?
        if (!await GeraeteSperre.pruefen(titel: 'App-Sperre einschalten')) return;
        await _d.sperreSetzen(SperrArt.geraet);
        if (mounted) zeigeMeldung(context, 'App-Sperre eingerichtet.');
      case SperrArt.pin:
        final p = await neuePinDialog(context);
        if (p == null) return;
        await _d.sperreSetzen(SperrArt.pin, pin: SperrPin.ableiten(p));
        if (mounted) zeigeMeldung(context, 'App-Sperre mit PIN eingerichtet.');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _d,
        builder: (context, _) => EinstellungsAbschnitt(
          key: const Key('einstellungen-sperre'),
          titel: 'App-Sperre',
          symbol: Icons.lock_outline,
          erklaerung: GeraeteSperre.android
              ? 'Schützt den Messenger, wenn jemand anderes dein Telefon hat. Mit Fingerabdruck, Gesicht oder der '
                  'PIN deines Telefons – oder einer eigenen PIN nur für den Messenger. Meldungen und der Notfall-Alarm kommen trotzdem.'
              : 'Schützt den Messenger mit einer eigenen PIN, z. B. an einem gemeinsam genutzten Computer. '
                  'Meldungen und der Notfall-Alarm kommen trotzdem.',
          zeilen: [
            EinstellungsLink(
              key: const Key('sperre'),
              titel: 'App-Sperre',
              untertitel: _artText(_d.sperre),
              symbol: _d.sperre == SperrArt.aus ? Icons.lock_open_outlined : Icons.lock_outline,
              onTap: () => unawaited(_waehlen()),
            ),
            if (_d.sperre == SperrArt.pin)
              EinstellungsLink(
                key: const Key('pin-aendern'),
                titel: 'PIN ändern',
                symbol: Icons.pin_outlined,
                onTap: () => unawaited(_setzen(SperrArt.pin)),
              ),
            if (_d.sperre != SperrArt.aus)
              EinstellungsAuswahl<int>(
                key: const Key('sperre-zeit'),
                titel: 'Sperren',
                untertitel: 'Wie lange der Messenger im Hintergrund sein darf, bis er wieder gesperrt ist.',
                symbol: Icons.timer_outlined,
                wert: _d.sperrZeit,
                optionen: {for (final s in {...sperrZeiten, _d.sperrZeit}) s: _zeitText(s)},
                onChanged: _d.sperrZeitSetzen,
              ),
          ],
        ),
      );
}

/// Neue PIN zweimal eingeben (4 bis 12 Ziffern); null = abgebrochen.
Future<String?> neuePinDialog(BuildContext context) async {
  final p = await pinDialog(context, titel: 'Neue PIN', hinweis: '4 bis 12 Ziffern', mindestens: 4);
  if (p == null || !context.mounted) return null;
  final w = await pinDialog(context, titel: 'PIN wiederholen');
  if (w == null) return null;
  if (w != p) {
    if (context.mounted) zeigeMeldung(context, 'Die beiden PINs sind verschieden.', fehler: true);
    return null;
  }
  return p;
}

/// Eine PIN eingeben (nur Ziffern, verdeckt).
Future<String?> pinDialog(BuildContext context, {required String titel, String? hinweis, int mindestens = 1}) =>
    showDialog<String>(context: context, builder: (_) => _PinDialog(titel: titel, hinweis: hinweis, mindestens: mindestens));

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.titel, this.hinweis, required this.mindestens});
  final String titel;
  final String? hinweis;
  final int mindestens;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _feld = TextEditingController();

  @override
  void initState() {
    super.initState();
    _feld.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _feld.dispose();
    super.dispose();
  }

  bool get _ok => _feld.text.length >= widget.mindestens;

  void _fertig() {
    if (_ok) Navigator.pop(context, _feld.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.titel),
        content: TextField(
          key: const Key('pin-feld'),
          controller: _feld,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 12,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: 'PIN', helperText: widget.hinweis),
          onSubmitted: (_) => _fertig(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(key: const Key('pin-weiter'), onPressed: _ok ? _fertig : null, child: const Text('OK')),
        ],
      );
}
