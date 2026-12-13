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

/// Oeffnet „Meine Geräte“ (Einstellungen → Messenger-Verbindung).
Future<void> geraeteOeffnen(BuildContext context, MessengerDienst d) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => GeraeteSeite(dienst: d)));

/// Datum und Uhrzeit kurz (heute nur die Uhrzeit).
String geraetZeit(DateTime z, {DateTime? jetzt}) {
  final n = jetzt ?? DateTime.now();
  String zwei(int x) => x.toString().padLeft(2, '0');
  final uhr = '${zwei(z.hour)}:${zwei(z.minute)}';
  if (z.year == n.year && z.month == n.month && z.day == n.day) return 'heute $uhr';
  return '${z.day}.${z.month}.${z.year} $uhr';
}

IconData _symbol(GeraetePlattform? p) => switch (p) {
      GeraetePlattform.android || GeraetePlattform.ios => Icons.smartphone,
      GeraetePlattform.mac || GeraetePlattform.windows || GeraetePlattform.linux => Icons.computer,
      GeraetePlattform.browser => Icons.public,
      null => Icons.devices_other,
    };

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
      'Schlüssel ${g.fingerabdruck}',
    ].join(' · ');
    final stand = _stand[g.deviceId];
    final laeuft = _laeuft.contains(g.deviceId);
    return ListTile(
      key: Key('geraet-${g.deviceId}'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(_symbol(p), color: g.diesesGeraet ? f.primary : null),
      title: Text(g.name),
      subtitle: Text(unter),
      trailing: g.diesesGeraet
          ? Text('dieses Gerät', style: TextStyle(color: f.primary))
          : Row(mainAxisSize: MainAxisSize.min, children: [
              if (stand != null && !laeuft)
                Text(stand)
              else
                TextButton(
                  key: Key('uebertragen-${g.deviceId}'),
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
    );
  }
}
