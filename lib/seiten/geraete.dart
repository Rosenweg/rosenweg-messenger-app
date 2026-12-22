// SPDX-License-Identifier: GPL-3.0-or-later
/// „Meine Geräte“ wie der Web-Messenger (PWA `openDevices`, Knopf 📱): die
/// eigenen angemeldeten Geräte mit Name, Plattform und zuletzt aktiv, dieses
/// Gerät markiert. Bei jedem anderen Gerät „Verlauf übertragen“: der hier
/// lesbare DM-Verlauf wird für dieses Gerät neu verschlüsselt (Ende-zu-Ende,
/// der Server sieht nur Chiffrat). „Gerät entfernen“ (`DELETE /api/devices/:id`)
/// meldet ein anderes eigenes Gerät ab: es bekommt keine Direktnachrichten und
/// keine Push-Meldungen mehr. Dieses Gerät entfernt man durch Abmelden.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../messenger/e2e/dm.dart';
import '../messenger/e2e/geraete.dart';

import '../messenger/e2e/wiederherstellung.dart' show CodeStand;
import 'wiederherstellung.dart';

export '../messenger/e2e/geraete.dart' show geraetZeit;

/// Oeffnet „Meine Geräte“ (Einstellungen → Messenger-Verbindung).
Future<void> geraeteOeffnen(BuildContext context, MessengerDienst d) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => GeraeteSeite(dienst: d)));

IconData _symbol(GeraetePlattform? p) => switch (p) {
      GeraetePlattform.android || GeraetePlattform.ios => Icons.smartphone,
      GeraetePlattform.mac || GeraetePlattform.windows || GeraetePlattform.linux => Icons.computer,
      GeraetePlattform.browser => Icons.public,
      null => Icons.devices_other,
    };

/// Hinweis oben in „Meine Geräte“, wenn DIESES Gerät nicht bestätigt ist:
/// was das heisst, ob die Anfrage wartet oder niemand bestätigen kann, und wo
/// bestätigt werden muss. null = bestätigt oder unbekannt (alter Server).
String? vertrauensHinweis(List<EigenesGeraet> liste, E2eDm e, {DateTime? jetzt}) {
  final ich = liste.where((g) => g.diesesGeraet).firstOrNull;
  final vertraut = ich?.vertraut ?? e.vertraut;
  if (vertraut != false) {
    // bestätigt, aber ohne Signaturschlüssel: bekommt Verlauf, darf nicht bestätigen
    if (ich?.vertraut == true && ich?.kannBestaetigen == false) {
      return 'Dieses Gerät ist bestätigt, darf aber keine anderen Geräte bestätigen (beim Server ist kein Signaturschlüssel hinterlegt).';
    }
    return null;
  }
  final was = 'Dieses Gerät ist noch nicht bestätigt: es bekommt deinen alten Verlauf nicht und darf keine anderen Geräte bestätigen. '
      'Neue Nachrichten funktionieren.${e.codeEingebbar ? ' Hast du deinen Wiederherstellungscode, gib ihn unten ein.' : ''}';
  final wo = bestaetigerText(e.bestaetiger, jetzt: jetzt);
  if (e.eigeneAnfrage == EigeneAnfrage.wartet || wo.isNotEmpty) {
    final bis = e.eigeneAnfrageBis;
    final lauf = bis == null
        ? 'Die Anfrage wartet'
        : bis.isAfter(jetzt ?? DateTime.now())
            ? 'Die Anfrage wartet (bis ${geraetZeit(bis, jetzt: jetzt)}, danach fragt dieses Gerät von selbst erneut)'
            : 'Die letzte Anfrage ist abgelaufen (dieses Gerät fragt von selbst erneut)';
    return '$was $lauf. ${wo.isEmpty ? 'Bestätige auf einem deiner bestätigten Geräte.' : 'Öffne den Messenger auf $wo und bestätige dort.'}';
  }
  final alte = liste.where((g) => !g.diesesGeraet && g.kannBestaetigen == true).toList();
  if (alte.isNotEmpty) {
    return '$was Im Moment kann niemand bestätigen: keines deiner bestätigten Geräte war in den letzten 45 Tagen aktiv. '
        'Hast du eines davon noch (${alte.take(3).map((g) => '«${g.name}»').join(', ')}), öffne dort den Messenger – danach kann es dieses Gerät bestätigen.';
  }
  return '$was Im Moment kann niemand bestätigen: du hast kein anderes bestätigtes Gerät.';
}

class GeraeteSeite extends StatefulWidget {
  const GeraeteSeite({super.key, required this.dienst});
  final MessengerDienst dienst;

  @override
  State<GeraeteSeite> createState() => _GeraeteSeiteState();
}

class _GeraeteSeiteState extends State<GeraeteSeite> {
  List<EigenesGeraet>? _liste;
  String? _fehler;

  /// Stand der Uebertragung je Geraet (Text im Knopf).
  final _stand = <String, String>{};
  final _laeuft = <String>{};

  E2eDm? get _e2e => widget.dienst.dm is E2eDm ? widget.dienst.dm as E2eDm : null;

  @override
  void initState() {
    super.initState();
    unawaited(_laden());
  }

  Future<void> _laden() async {
    final e = _e2e;
    if (e == null) {
      setState(() => _fehler = 'Direktnachrichten sind auf diesem Gerät nicht verschlüsselt eingerichtet.');
      return;
    }
    setState(() {
      _fehler = null;
      _stand.clear();
    });
    try {
      final l = await e.eigeneGeraete();
      if (mounted) setState(() => _liste = l);
      // Stand der eigenen Anfrage auffrischen (wartet / niemand kann bestätigen)
      if (l.any((g) => g.diesesGeraet && g.vertraut == false)) {
        await e.abgleichen();
      } else {
        await e.codeStandLaden();
      }
      if (mounted) setState(() {});
    } catch (x) {
      if (mounted) setState(() => _fehler = 'Geräte konnten nicht geladen werden. ${fehlerText(x)}');
    }
  }

  Future<void> _uebertragen(EigenesGeraet g) async {
    final e = _e2e;
    if (e == null || _laeuft.contains(g.deviceId)) return;
    setState(() {
      _laeuft.add(g.deviceId);
      _stand[g.deviceId] = 'Sammle …';
    });
    try {
      final n = await e.verlaufUebertragen(g);
      if (mounted) setState(() => _stand[g.deviceId] = n == 0 ? 'Nichts zu übertragen' : '✓ $n Nachrichten übertragen');
    } catch (x) {
      if (!mounted) return;
      setState(() => _stand.remove(g.deviceId));
      zeigeMeldung(context, x is UebertragungAbgelehnt ? x.text : 'Übertragung fehlgeschlagen. ${fehlerText(x)}', fehler: true);
    } finally {
      if (mounted) setState(() => _laeuft.remove(g.deviceId));
    }
  }

  Future<void> _entfernen(EigenesGeraet g) async {
    final e = _e2e;
    if (e == null || _laeuft.contains(g.deviceId)) return;
    final ok = await frage(
      context,
      'Gerät entfernen?',
      '«${g.name}» wird vom Messenger abgemeldet. Es bekommt keine Direktnachrichten und keine Meldungen mehr. '
          'Wer es wieder nutzen will, meldet sich dort neu an und bestätigt es von hier aus.',
      ja: 'Entfernen',
      gefaehrlich: true,
    );
    if (!ok || !mounted) return;
    setState(() => _laeuft.add(g.deviceId));
    try {
      await e.geraetEntfernen(g);
      if (!mounted) return;
      zeigeMeldung(context, '«${g.name}» ist entfernt.');
      setState(() => _liste = _liste?.where((x) => x.deviceId != g.deviceId).toList());
    } catch (x) {
      if (mounted) {
        zeigeMeldung(context, x is UebertragungAbgelehnt ? x.text : 'Entfernen ging nicht. ${fehlerText(x)}', fehler: true);
      }
    } finally {
      if (mounted) setState(() => _laeuft.remove(g.deviceId));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Meine Geräte'),
          actions: [IconButton(tooltip: 'Neu laden', onPressed: _laden, icon: const Icon(Icons.refresh))],
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(padding: const EdgeInsets.all(16), children: [
              const Hinweis('Hier sind alle Geräte, auf denen du im Messenger angemeldet bist. Ein neues Gerät bekommt '
                  'deinen bisherigen Verlauf der Direktnachrichten automatisch, sobald du es bestätigt hast. Fehlt dort '
                  'etwas, kannst du den Verlauf von diesem Gerät aus von Hand übertragen.'),
              if (_e2e?.entfernt == true) ...[
                const SizedBox(height: 12),
                const Hinweis('Dieses Gerät wurde auf einem anderen Gerät entfernt. Direktnachrichten kommen hier nicht mehr an.',
                    art: HinweisArt.fehler),
              ],
              if (_liste != null && _e2e != null)
                if (vertrauensHinweis(_liste!, _e2e!) case final h?) ...[
                  const SizedBox(height: 12),
                  Hinweis(h, key: const Key('vertrauen-hinweis'), art: HinweisArt.warnung),
                ],
              // vor der Geraeteliste: bei vielen Geraeten laege der Abschnitt sonst weit unten
              if (_e2e?.codeStand case final c?) ...[
                const SizedBox(height: 12),
                Abschnitt(
                  titel: 'Wiederherstellungscode',
                  symbol: Icons.key_outlined,
                  erklaerung: 'Ein Code zum Ausdrucken. Mit ihm bestätigst du ein neues Gerät, wenn du kein bestätigtes mehr hast.',
                  kind: _code(context, c),
                ),
              ],
              const SizedBox(height: 12),
              Abschnitt(
                titel: 'Geräte',
                symbol: Icons.devices_outlined,
                kind: _inhalt(context),
              ),
            ]),
          ),
        ),
      );

  Widget _code(BuildContext context, CodeStand c) {
    final e = _e2e!;
    final stand = c.vorhanden
        ? 'Eingerichtet${c.erstellt == null ? '' : ' am ${geraetZeit(c.erstellt!)}'}'
            '${c.benutzt == null ? '' : ' · zuletzt benutzt ${geraetZeit(c.benutzt!)}'}'
        : 'Noch kein Code eingerichtet.';
    Future<void> oeffnen(Widget seite) async {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => seite));
      if (mounted) unawaited(_laden());
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(stand, key: const Key('code-stand')),
      const SizedBox(height: 8),
      Wrap(spacing: 12, runSpacing: 8, children: [
        if (e.codeEingebbar)
          FilledButton(
            key: const Key('code-eingeben'),
            onPressed: () => oeffnen(CodeEingebenSeite(e2e: e)),
            child: const Text('Code eingeben und dieses Gerät bestätigen'),
          ),
        if (c.kannErzeugen)
          OutlinedButton(
            key: const Key('code-neu'),
            onPressed: () => oeffnen(CodeErzeugenSeite(dienst: widget.dienst, e2e: e)),
            child: Text(c.vorhanden ? 'Neuen Code erzeugen' : 'Code erzeugen'),
          ),
      ]),
      if (!c.kannErzeugen && !c.vorhanden) ...[
        const SizedBox(height: 4),
        const Text('Einen Code erzeugen kann nur ein bestätigtes Gerät.'),
      ],
    ]);
  }

  Widget _inhalt(BuildContext context) {
    if (_fehler != null) return Hinweis(_fehler!, art: HinweisArt.fehler);
    final l = _liste;
    if (l == null) return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()));
    if (l.isEmpty) return const Text('Keine Geräte gefunden.');
    return Column(children: [for (final g in l) _zeile(context, g)]);
  }

  Widget _zeile(BuildContext context, EigenesGeraet g) {
    final f = Theme.of(context).colorScheme;
    final p = g.plattform;
    final unter = [
      if (p != null) p.text,
      if (g.zuletzt != null) 'zuletzt aktiv ${geraetZeit(g.zuletzt!)}' else if (g.hinzugefuegt != null) 'hinzugefügt ${geraetZeit(g.hinzugefuegt!)}',
      if (g.vertraut == true) 'bestätigt' else if (g.vertraut == false) 'nicht bestätigt',
      'Schlüssel ${g.fingerabdruck}',
    ].join(' · ');
    final stand = _stand[g.deviceId];
    final laeuft = _laeuft.contains(g.deviceId);
    return ListTile(
      key: Key('geraet-${g.deviceId}'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(_symbol(p), color: g.diesesGeraet ? f.primary : null),
      title: Text(g.name),
      // Knoepfe UNTER dem Text, nicht daneben: auf dem Handy blieb dem Text sonst nur eine
      // Spalte von wenigen Buchstaben Breite (jede Zeile wurde bildschirmhoch).
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(unter),
        if (g.diesesGeraet)
          Padding(padding: const EdgeInsets.only(top: 4), child: Text('dieses Gerät', style: TextStyle(color: f.primary)))
        else
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
            if (stand != null && !laeuft)
              Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(stand))
            else
              TextButton(
                key: Key('uebertragen-${g.deviceId}'),
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
                onPressed: laeuft ? null : () => _uebertragen(g),
                child: Text(stand ?? 'Verlauf übertragen'),
              ),
            if (!g.verlaufPostfach)
              IconButton(
                key: Key('entfernen-${g.deviceId}'),
                tooltip: 'Gerät entfernen',
                onPressed: laeuft ? null : () => _entfernen(g),
                icon: const Icon(Icons.delete_outline),
              ),
          ]),
      ]),
    );
  }
}
