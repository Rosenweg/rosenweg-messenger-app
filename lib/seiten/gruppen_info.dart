// SPDX-License-Identifier: GPL-3.0-or-later
/// Gruppen-Info und Kontakt wie im Web-Messenger (PWA openGroupInfo /
/// openContactInfo, Kotlin RosenwegGruppeActivity): Tipp auf den Kopf eines
/// Chats. Gruppen: Bild, Titel, Mitglieder mit Rollen; Admins fuegen hinzu,
/// entfernen, vergeben Rollen, benennen um und setzen das Gruppenbild.
/// Kanaele nur lesend. Direktnachrichten: Kontakt mit Rosenweg-Nr. und Status.
/// Beide zeigen die geteilten Medien und Dateien (geteilte_medien.dart).
library;

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../messenger/protokoll.dart';
import '../messenger/store_api.dart';
import 'chats.dart';
import 'geteilte_medien.dart';

/// Oeffnet zu [convId] die Gruppen-Info bzw. bei einer DM den Kontakt.
Future<void> gespraechsInfo(BuildContext context, MessengerDienst d, String convId) {
  final g = d.speicher.gespraech(convId);
  if (g == null) return Future.value();
  return Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => g.istDm ? KontaktSeite(dienst: d, convId: convId) : GruppenInfoSeite(dienst: d, convId: convId),
  ));
}

/// Anzeige einer Rolle (wie GROUP_ROLE_LABELS der PWA, dazu `publisher` der Kanaele).
String rollenText(String rolle) => switch (rolle) {
      'admin' => 'Admin',
      'member' => 'Mitglied',
      'readonly' => 'Nur-Lesen',
      'publisher' => 'Sender',
      _ => rolle,
    };

StatusArt _rollenArt(String rolle) => switch (rolle) {
      'admin' => StatusArt.info,
      'publisher' => StatusArt.gut,
      'readonly' => StatusArt.warn,
      _ => StatusArt.grau,
    };

/// Hoechstlaenge der data:-URL fuer das Gruppenbild (message-store: 400 000).
const gruppenBildHoechstens = 400000;

class GruppenInfoSeite extends StatefulWidget {
  const GruppenInfoSeite({super.key, required this.dienst, required this.convId});
  final MessengerDienst dienst;
  final String convId;

  @override
  State<GruppenInfoSeite> createState() => _GruppenInfoSeiteState();
}

class _GruppenInfoSeiteState extends State<GruppenInfoSeite> {
  List<Mitglied>? _liste;
  String? _fehler;
  var _laeuft = false;

  MessengerDienst get d => widget.dienst;

  @override
  void initState() {
    super.initState();
    unawaited(_laden());
  }

  Future<void> _laden() async {
    try {
      final l = await d.mitglieder(widget.convId);
      if (mounted) {
        setState(() {
          _liste = l;
          _fehler = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _fehler = 'Mitglieder konnten nicht geladen werden. ${fehlerText(e)}');
    }
  }

  /// Fuehrt eine Aenderung aus, laedt danach die Mitglieder neu.
  Future<void> _aendern(Future<void> Function() aktion, String fehler) async {
    setState(() => _laeuft = true);
    try {
      await aktion();
      await _laden();
    } catch (e) {
      if (mounted) zeigeMeldung(context, '$fehler ${fehlerText(e)}', fehler: true);
      await _laden();
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  Future<void> _umbenennen(Gespraech g) async {
    final neu = await showDialog<String>(context: context, builder: (_) => _NamenDialog(alt: g.titel ?? ''));
    final t = neu?.trim() ?? '';
    if (t.isEmpty || t == g.titel || !mounted) return;
    await _aendern(() => d.umbenennen(g.id, t), 'Name konnte nicht geändert werden.');
  }

  Future<void> _bildWaehlen(Gespraech g) async {
    // Handy: Galerie, Computer: Datei; verkleinert auf 256 px (wie die PWA)
    final f = await fotoAufnehmen(context, maxKante: 256, qualitaet: 80, ausGalerie: true);
    if (f == null || !mounted) return;
    if (!f.typ.startsWith('image/')) {
      zeigeMeldung(context, 'Bitte ein Bild wählen.', fehler: true);
      return;
    }
    final url = 'data:${f.typ};base64,${base64Encode(f.bytes)}';
    if (url.length > gruppenBildHoechstens) {
      zeigeMeldung(context, 'Das Bild ist zu gross.', fehler: true);
      return;
    }
    await _aendern(() => d.gruppenBildSetzen(g.id, url), 'Bild konnte nicht gesetzt werden.');
  }

  Future<void> _bildEntfernen(Gespraech g) async {
    if (!await frage(context, 'Gruppenbild entfernen?', 'Die Gruppe zeigt danach wieder das Symbol.', ja: 'Entfernen')) return;
    await _aendern(() => d.gruppenBildSetzen(g.id, null), 'Bild konnte nicht entfernt werden.');
  }

  Future<void> _hinzufuegen(Gespraech g) async {
    final schon = {for (final m in _liste ?? const <Mitglied>[]) m.userId};
    final ids = await showDialog<List<String>>(context: context, builder: (_) => _PersonenWahl(dienst: d, ausser: schon));
    if (ids == null || ids.isEmpty || !mounted) return;
    await _aendern(() => d.mitgliederHinzufuegen(g.id, ids), 'Mitglieder konnten nicht hinzugefügt werden.');
  }

  Future<void> _mitglied(Gespraech g, Mitglied m, String wahl) async {
    final name = d.name(m.userId);
    if (wahl == 'entfernen') {
      if (!await frage(context, 'Mitglied entfernen?', '$name aus «${d.titel(g)}» entfernen?', ja: 'Entfernen', gefaehrlich: true)) return;
      await _aendern(() => d.mitgliedEntfernen(g.id, m.userId), 'Mitglied konnte nicht entfernt werden.');
    } else if (wahl.startsWith('rolle:')) {
      await _aendern(() => d.rolleSetzen(g.id, m.userId, wahl.substring(6)), 'Rolle konnte nicht geändert werden.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Gruppen-Info')),
        body: ListenableBuilder(
          listenable: d,
          builder: (context, _) {
            final g = d.speicher.gespraech(widget.convId);
            if (g == null) return const Center(child: Text('Diesen Chat gibt es nicht mehr.'));
            return _inhalt(context, g);
          },
        ),
      );

  Widget _inhalt(BuildContext context, Gespraech g) {
    final t = Theme.of(context).textTheme;
    final f = Theme.of(context).colorScheme;
    final liste = _liste;
    final admin = d.darfVerwalten(g, liste);
    final aktiv = admin && !_laeuft;
    final anzahl = liste?.length ?? g.mitglieder;
    final hatBild = g.metadata['avatar'] is String;
    final ich = d.eigeneId;
    final sortiert = [...?liste]..sort((a, b) {
        final r = (a.rolle == 'admin' ? 0 : 1).compareTo(b.rolle == 'admin' ? 0 : 1);
        return r != 0 ? r : d.name(a.userId).toLowerCase().compareTo(d.name(b.userId).toLowerCase());
      });
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Center(child: GespraechsBild(dienst: d, gespraech: g, radius: 48)),
          if (admin)
            Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
              TextButton.icon(
                onPressed: aktiv ? () => _bildWaehlen(g) : null,
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(hatBild ? 'Bild ändern' : 'Bild hinzufügen'),
              ),
              if (hatBild)
                TextButton.icon(onPressed: aktiv ? () => _bildEntfernen(g) : null, icon: const Icon(Icons.delete_outline), label: const Text('Bild entfernen')),
            ]),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Flexible(child: Text(d.titel(g), style: t.headlineSmall, textAlign: TextAlign.center)),
            if (admin)
              IconButton(tooltip: 'Gruppe umbenennen', onPressed: aktiv ? () => _umbenennen(g) : null, icon: const Icon(Icons.edit_outlined)),
          ]),
          Text(
            '${g.istKanal ? 'Ankündigungskanal' : 'Gruppe'}${anzahl == null ? '' : ' · $anzahl Mitglieder'}',
            textAlign: TextAlign.center,
            style: t.bodyMedium?.copyWith(color: f.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          if (g.istKanal) ...[
            const Hinweis('Wer in diesem Kanal ist, ergibt sich aus den Rosenweg-Gruppen. Mitglieder werden hier nicht verwaltet.'),
            const SizedBox(height: 12),
          ],
          if (_laeuft) const LinearProgressIndicator(),
          Abschnitt(
            titel: 'Mitglieder',
            symbol: Icons.group_outlined,
            aktion: admin
                ? TextButton.icon(onPressed: aktiv && liste != null ? () => _hinzufuegen(g) : null, icon: const Icon(Icons.person_add_alt), label: const Text('Hinzufügen'))
                : null,
            kind: _fehler != null
                ? Hinweis(_fehler!, art: HinweisArt.fehler)
                : liste == null
                    ? const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()))
                    : liste.isEmpty
                        ? const Text('Keine Mitglieder.')
                        : Column(children: [
                            for (final m in sortiert) _zeile(g, m, ich: m.userId == ich, verwalten: admin && m.userId != ich),
                          ]),
          ),
          const SizedBox(height: 12),
          MedienAbschnitt(dienst: d, convId: g.id),
        ]),
      ),
    );
  }

  Widget _zeile(Gespraech g, Mitglied m, {required bool ich, required bool verwalten}) {
    final p = d.speicher.personen[m.userId];
    final name = d.name(m.userId);
    return ListTile(
      key: ValueKey('mitglied-${m.userId}'),
      contentPadding: EdgeInsets.zero,
      leading: PersonenBild(name: name, avatar: p?.avatar),
      title: Text(ich ? '$name (du)' : name),
      subtitle: p?.stweg == null ? null : Text('Rosenweg ${p!.stweg}'),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        StatusSchild(rollenText(m.rolle), art: _rollenArt(m.rolle)),
        if (verwalten)
          PopupMenuButton<String>(
            tooltip: 'Mitglied verwalten',
            enabled: !_laeuft,
            onSelected: (w) => _mitglied(g, m, w),
            itemBuilder: (c) => [
              for (final r in gruppenRollen)
                if (r != m.rolle)
                  PopupMenuItem(
                    value: 'rolle:$r',
                    child: Text(switch (r) {
                      'admin' => 'Zum Admin machen',
                      'readonly' => 'Auf Nur-Lesen setzen',
                      _ => 'Zum Mitglied machen',
                    }),
                  ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'entfernen',
                child: Text('Aus der Gruppe entfernen', style: TextStyle(color: Theme.of(c).colorScheme.error)),
              ),
            ],
          ),
      ]),
    );
  }
}

/// Neuer Gruppenname (eigener State: der Controller lebt bis der Dialog weg ist).
class _NamenDialog extends StatefulWidget {
  const _NamenDialog({required this.alt});
  final String alt;

  @override
  State<_NamenDialog> createState() => _NamenDialogState();
}

class _NamenDialogState extends State<_NamenDialog> {
  late final _c = TextEditingController(text: widget.alt);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Gruppe umbenennen'),
        content: TextField(
          controller: _c,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Gruppenname', border: OutlineInputBorder()),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, _c.text), child: const Text('Speichern')),
        ],
      );
}

/// Personen fuer eine Gruppe waehlen (wie neuer_chat.dart, ohne [ausser]).
class _PersonenWahl extends StatefulWidget {
  const _PersonenWahl({required this.dienst, required this.ausser});
  final MessengerDienst dienst;
  final Set<String> ausser;

  @override
  State<_PersonenWahl> createState() => _PersonenWahlState();
}

class _PersonenWahlState extends State<_PersonenWahl> {
  final _suche = TextEditingController();
  final _gewaehlt = <String>{};
  String? _fehler;

  @override
  void dispose() {
    _suche.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.dienst;
    final q = _suche.text.trim().toLowerCase();
    final alle = d.speicher.personen.values.where((p) => p.id != d.eigeneId && !widget.ausser.contains(p.id)).toList()
      ..sort((a, b) => a.anzeige.compareTo(b.anzeige));
    final l = q.isEmpty ? alle : alle.where((p) => p.anzeige.toLowerCase().contains(q) || (p.email ?? '').toLowerCase().contains(q)).toList();
    return AlertDialog(
      title: const Text('Mitglieder hinzufügen'),
      content: SizedBox(
        width: 420,
        height: 440,
        child: Column(children: [
          TextField(
            controller: _suche,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Person suchen', isDense: true, border: OutlineInputBorder()),
          ),
          if (_fehler != null) Padding(padding: const EdgeInsets.only(top: 6), child: Hinweis(_fehler!, art: HinweisArt.fehler)),
          Expanded(
            child: d.speicher.personen.isEmpty
                ? const Center(child: Text('Personen werden geladen …'))
                : alle.isEmpty
                    ? const Center(child: Text('Keine weiteren Personen verfügbar.'))
                    : ListView(children: [
                        for (final p in l)
                          CheckboxListTile(
                            secondary: PersonenBild(name: p.anzeige, avatar: p.avatar),
                            title: Text(p.anzeige),
                            subtitle: p.stweg == null ? null : Text('Rosenweg ${p.stweg}'),
                            value: _gewaehlt.contains(p.id),
                            onChanged: (v) => setState(() {
                              v == true ? _gewaehlt.add(p.id) : _gewaehlt.remove(p.id);
                              _fehler = null;
                            }),
                          ),
                      ]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(
          onPressed: () => _gewaehlt.isEmpty
              ? setState(() => _fehler = 'Bitte mindestens eine Person wählen.')
              : Navigator.pop(context, _gewaehlt.toList()),
          child: const Text('Hinzufügen'),
        ),
      ],
    );
  }
}

/// Kontakt einer Direktnachricht (wie openContactInfo der PWA).
class KontaktSeite extends StatelessWidget {
  const KontaktSeite({super.key, required this.dienst, required this.convId});
  final MessengerDienst dienst;
  final String convId;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Kontakt')),
        body: ListenableBuilder(
          listenable: dienst,
          builder: (context, _) {
            final g = dienst.speicher.gespraech(convId);
            if (g == null) return const Center(child: Text('Diesen Chat gibt es nicht mehr.'));
            final t = Theme.of(context).textTheme;
            final f = Theme.of(context).colorScheme;
            final uid = g.partner(dienst.eigeneId ?? '');
            final p = uid == null ? null : dienst.speicher.personen[uid];
            final name = dienst.titel(g);
            final da = uid == null ? null : dienst.presence[uid];
            final status = da == null ? 'Direktnachricht' : (da.online ? 'online' : 'zuletzt online ${zeitKurz(da.zeit)}');
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(padding: const EdgeInsets.all(16), children: [
                  Center(child: PersonenBild(name: name, avatar: p?.avatar, radius: 48)),
                  const SizedBox(height: 12),
                  Text(name, textAlign: TextAlign.center, style: t.headlineSmall),
                  if (p?.stweg != null) Text('Rosenweg ${p!.stweg}', textAlign: TextAlign.center, style: t.bodyLarge),
                  const SizedBox(height: 4),
                  Text(
                    status,
                    textAlign: TextAlign.center,
                    style: t.bodyMedium?.copyWith(color: da?.online == true ? RosenwegFarben.gut : f.onSurfaceVariant),
                  ),
                  const SizedBox(height: 20),
                  const Hinweis('🔒 Ende-zu-Ende verschlüsselt. Nachrichten und Dateien in diesem Chat können nur ihr beide lesen, '
                      'auch der Rosenweg-Server nicht.'),
                  const SizedBox(height: 12),
                  MedienAbschnitt(dienst: dienst, convId: convId),
                ]),
              ),
            );
          },
        ),
      );
}
