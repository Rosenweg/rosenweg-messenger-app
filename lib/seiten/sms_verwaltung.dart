// SPDX-License-Identifier: GPL-3.0-or-later
/// SMS rund um die Gespraeche (wie die Activities des Forks): Zeile in der
/// Liste, Menue eines Gespraechs, neue SMS, Archiv, Papierkorb, Sperren
/// (Nummern und Stichwoerter mit Import/Export), geplante Nachrichten, Suche,
/// Details, Export/Import und die Einstellungen.
library;

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../sms/sms_dienst.dart';
import '../sms/sms_modell.dart';
import 'chats.dart';
import 'sms_gespraech.dart';

/// Seite mit Titelleiste (Handy) fuer ein SMS-Gespraech.
/// [ziel]: zu dieser Nachricht springen (Suche).
Future<void> smsGespraechSeite(BuildContext context, SmsDienst sms, int threadId, {List<SmsAnhangDaten> anhaenge = const [], String? ziel}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (c) => ListenableBuilder(
        listenable: sms,
        builder: (c, _) {
          final g = sms.gespraech(threadId);
          return Scaffold(
            appBar: AppBar(
              title: Text(g == null ? 'SMS' : sms.titel(g)),
              actions: [
                if (g != null && !g.istGruppe)
                  IconButton(tooltip: 'Anrufen', icon: const Icon(Icons.call_outlined), onPressed: () => sms.waehlen(g.adressen.first)),
                if (g != null) GespraechMenueKnopf(sms: sms, gespraech: g, imGespraech: true),
              ],
            ),
            body: SmsGespraechsAnsicht(sms: sms, threadId: threadId, anhaenge: anhaenge, mitKopf: false, ziel: ziel),
          );
        },
      ),
    ));

/// Zeile eines SMS-Gespraechs in der gemeinsamen Liste.
class SmsZeile extends StatelessWidget {
  const SmsZeile({
    super.key,
    required this.sms,
    required this.gespraech,
    required this.gewaehlt,
    required this.onTap,
    this.papierkorb = false,
    this.markiert,
    this.auswaehlen,
  });
  final SmsDienst sms;
  final SmsGespraech gespraech;
  final bool gewaehlt;
  final VoidCallback onTap;
  final bool papierkorb;

  /// Mehrfachauswahl: null = aus, sonst ob diese Zeile markiert ist (Tipp schaltet um).
  final bool? markiert;

  /// Mehrfachauswahl mit dieser Zeile beginnen (Eintrag "Auswählen" im Menue).
  final VoidCallback? auswaehlen;

  @override
  Widget build(BuildContext context) {
    final g = gespraech;
    final f = Theme.of(context).colorScheme;
    final entwurf = sms.entwuerfe[g.id];
    final angeheftet = sms.angeheftet.contains(g.id);
    final auswahl = markiert != null;
    final menue = auswahl
        ? onTap
        : papierkorb
            ? () => papierkorbMenue(context, sms, g)
            : () => gespraechMenue(context, sms, g, auswaehlen: auswaehlen);
    final bild = SmsBild(titel: sms.titel(g), gruppe: g.istGruppe, sms: sms, nummer: g.istGruppe ? null : g.adressen.firstOrNull);
    return GestureDetector(
      onSecondaryTap: menue,
      child: ListTile(
        key: ValueKey('sms-zeile-${g.id}'),
        selected: gewaehlt || markiert == true,
        selectedTileColor: f.secondaryContainer.withValues(alpha: 0.5),
        leading: markiert == true
            ? CircleAvatar(radius: 22, backgroundColor: f.primary, child: Icon(Icons.check, color: f.onPrimary, semanticLabel: 'Ausgewählt'))
            : bild,
        title: Row(children: [
          Expanded(
            child: Text(sms.titel(g),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: g.ungelesen > 0 ? FontWeight.w700 : FontWeight.w500)),
          ),
          if (angeheftet) Icon(Icons.push_pin, size: 14, color: f.onSurfaceVariant, semanticLabel: 'Angeheftet'),
        ]),
        subtitle: Text(
          entwurf != null ? 'Entwurf: ${entwurf.text}' : 'SMS · ${g.snippet}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: entwurf != null ? TextStyle(color: f.error, fontStyle: FontStyle.italic) : null,
        ),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(zeitKurz(sms.zeit(g)), style: Theme.of(context).textTheme.labelSmall),
          if (g.ungelesen > 0) ...[const SizedBox(height: 4), Badge(label: Text('${g.ungelesen}'), backgroundColor: f.primary)],
        ]),
        onTap: onTap,
        onLongPress: menue,
      ),
    );
  }
}

/// Leiste der Mehrfachauswahl in der Liste (cab_conversations des Forks):
/// Alle auswählen, gelesen/ungelesen, anheften/lösen, archivieren, sperren,
/// löschen – jeweils für alle markierten SMS-Gespräche.
class SmsListenAuswahlLeiste extends StatelessWidget {
  const SmsListenAuswahlLeiste({super.key, required this.sms, required this.auswahl, required this.alle, required this.fertig, required this.geaendert});
  final SmsDienst sms;
  final Set<int> auswahl;
  final List<int> alle;
  final VoidCallback fertig;
  final VoidCallback geaendert;

  @override
  Widget build(BuildContext context) {
    final l = [for (final id in auswahl) ?sms.gespraech(id)];
    final alleAngeheftet = l.every((g) => sms.angeheftet.contains(g.id));
    final ungelesen = l.any((g) => g.ungelesen > 0);
    final einzeln = [for (final g in l) if (!g.istGruppe) g.adressen.first];
    return Material(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(children: [
          IconButton(tooltip: 'Auswahl beenden', onPressed: fertig, icon: const Icon(Icons.close)),
          Expanded(child: Text('${auswahl.length} ausgewählt', key: const Key('sms-liste-auswahl-zahl'), style: Theme.of(context).textTheme.titleMedium)),
          if (auswahl.length < alle.length)
            IconButton(
              tooltip: 'Alle auswählen',
              onPressed: () {
                auswahl.addAll(alle);
                geaendert();
              },
              icon: const Icon(Icons.select_all),
            ),
          IconButton(
            tooltip: ungelesen ? 'Als gelesen markieren' : 'Als ungelesen markieren',
            onPressed: () async {
              for (final g in l) {
                await sms.gelesen(g.id, ja: ungelesen);
              }
              fertig();
            },
            icon: Icon(ungelesen ? Icons.mark_email_read_outlined : Icons.mark_email_unread_outlined),
          ),
          IconButton(
            tooltip: alleAngeheftet ? 'Lösen' : 'Anheften',
            onPressed: () async {
              await sms.anheften(auswahl, !alleAngeheftet);
              fertig();
            },
            icon: Icon(alleAngeheftet ? Icons.push_pin_outlined : Icons.push_pin),
          ),
          PopupMenuButton<String>(
            key: const Key('sms-liste-auswahl-mehr'),
            tooltip: 'Mehr',
            onSelected: (w) async {
              switch (w) {
                case 'archiv':
                  await sms.archivieren(auswahl, true);
                  fertig();
                case 'sperren':
                  if (await bestaetigen(context, '${einzeln.length} Nummern sperren?',
                      text: 'SMS und MMS von diesen Nummern kommen nicht mehr an.', ja: 'Sperren')) {
                    for (final nr in einzeln) {
                      await sms.nummerSperren(nr);
                    }
                    fertig();
                  }
                case 'loeschen':
                  if (await bestaetigen(context, '${auswahl.length} Gespräche löschen?',
                      text: sms.einstellungen.papierkorb ? 'Alle Nachrichten kommen in den Papierkorb.' : 'Alle Nachrichten werden endgültig gelöscht.')) {
                    await sms.gespraecheLoeschen(auswahl.toList());
                    fertig();
                  }
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'archiv', child: ListTile(leading: Icon(Icons.archive_outlined), title: Text('Archivieren'))),
              if (einzeln.isNotEmpty) const PopupMenuItem(value: 'sperren', child: ListTile(leading: Icon(Icons.block), title: Text('Nummern sperren'))),
              const PopupMenuItem(value: 'loeschen', child: ListTile(leading: Icon(Icons.delete_outline), title: Text('Löschen'))),
            ],
          ),
        ]),
      ),
    );
  }
}

/// ⋮ mit dem Menue eines Gespraechs.
class GespraechMenueKnopf extends StatelessWidget {
  const GespraechMenueKnopf({super.key, required this.sms, required this.gespraech, this.imGespraech = false});
  final SmsDienst sms;
  final SmsGespraech gespraech;
  final bool imGespraech;
  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Mehr',
        icon: const Icon(Icons.more_vert),
        onPressed: () => gespraechMenue(context, sms, gespraech, imGespraech: imGespraech),
      );
}

/// Menue eines Gespraechs (cab_conversations und menu_thread des Forks).
Future<void> gespraechMenue(BuildContext context, SmsDienst sms, SmsGespraech g, {bool imGespraech = false, VoidCallback? auswaehlen}) async {
  final einzeln = !g.istGruppe;
  final nr = g.adressen.first;
  final archiviert = sms.archiv.contains(g.id);
  final angeheftet = sms.angeheftet.contains(g.id);
  final w = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(sms.titel(g), style: Theme.of(c).textTheme.titleMedium), subtitle: Text(g.adressen.join(', '))),
          if (auswaehlen != null)
            ListTile(key: const Key('sms-gespraech-mehrere'), leading: const Icon(Icons.checklist), title: const Text('Auswählen'), onTap: () => Navigator.pop(c, 'mehrere')),
          if (!imGespraech)
            ListTile(
              leading: Icon(angeheftet ? Icons.push_pin_outlined : Icons.push_pin),
              title: Text(angeheftet ? 'Lösen' : 'Anheften'),
              onTap: () => Navigator.pop(c, 'anheften'),
            ),
          if (g.ungelesen > 0)
            ListTile(leading: const Icon(Icons.mark_email_read_outlined), title: const Text('Als gelesen markieren'), onTap: () => Navigator.pop(c, 'gelesen'))
          else
            ListTile(leading: const Icon(Icons.mark_email_unread_outlined), title: const Text('Als ungelesen markieren'), onTap: () => Navigator.pop(c, 'ungelesen')),
          if (einzeln) ...[
            ListTile(leading: const Icon(Icons.call_outlined), title: const Text('Nummer wählen'), onTap: () => Navigator.pop(c, 'waehlen')),
            ListTile(leading: const Icon(Icons.copy), title: const Text('Nummer kopieren'), onTap: () => Navigator.pop(c, 'kopieren')),
            if (g.namen.firstOrNull == null)
              ListTile(leading: const Icon(Icons.person_add_alt), title: const Text('Zum Kontakt hinzufügen'), onTap: () => Navigator.pop(c, 'kontakt')),
          ],
          ListTile(leading: const Icon(Icons.group_add_outlined), title: const Text('Personen verwalten'), onTap: () => Navigator.pop(c, 'personen')),
          ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Umbenennen'), onTap: () => Navigator.pop(c, 'umbenennen')),
          ListTile(leading: const Icon(Icons.info_outline), title: const Text('Details'), onTap: () => Navigator.pop(c, 'details')),
          ListTile(
            leading: Icon(archiviert ? Icons.unarchive_outlined : Icons.archive_outlined),
            title: Text(archiviert ? 'Aus dem Archiv holen' : 'Archivieren'),
            onTap: () => Navigator.pop(c, 'archiv'),
          ),
          if (einzeln) ListTile(leading: const Icon(Icons.block), title: const Text('Nummer sperren'), onTap: () => Navigator.pop(c, 'sperren')),
          ListTile(leading: const Icon(Icons.delete_outline), title: const Text('Löschen'), onTap: () => Navigator.pop(c, 'loeschen')),
        ]),
      ),
    ),
  );
  if (!context.mounted || w == null) return;
  switch (w) {
    case 'mehrere':
      auswaehlen?.call();
    case 'anheften':
      await sms.anheften([g.id], !angeheftet);
    case 'gelesen':
      await sms.gelesen(g.id);
    case 'ungelesen':
      await sms.gelesen(g.id, ja: false);
    case 'waehlen':
      await sms.waehlen(nr);
    case 'kopieren':
      await Clipboard.setData(ClipboardData(text: nr));
      if (context.mounted) zeigeMeldung(context, 'Nummer kopiert.');
    case 'kontakt':
      await sms.kontaktHinzufuegen(nr);
    case 'personen':
      await neueSmsOeffnen(context, sms, adressen: g.adressen);
    case 'umbenennen':
      await umbenennen(context, sms, g);
    case 'details':
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => GespraechDetails(sms: sms, gespraech: g)));
    case 'archiv':
      await sms.archivieren([g.id], !archiviert);
      if (imGespraech && !archiviert && context.mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
    case 'sperren':
      if (await bestaetigen(context, '$nr sperren?', text: 'SMS und MMS von dieser Nummer kommen nicht mehr an.', ja: 'Sperren')) {
        await sms.nummerSperren(nr);
      }
    case 'loeschen':
      final ja = await bestaetigen(context, 'Gespräch löschen?',
          text: sms.einstellungen.papierkorb ? 'Alle Nachrichten kommen in den Papierkorb.' : 'Alle Nachrichten werden endgültig gelöscht.');
      if (ja) {
        await sms.gespraecheLoeschen([g.id]);
        if (imGespraech && context.mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
      }
  }
}

Future<void> umbenennen(BuildContext context, SmsDienst sms, SmsGespraech g) async {
  final c = TextEditingController(text: sms.namen[g.id] ?? '');
  final n = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Gespräch umbenennen'),
      content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: g.titel)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, ''), child: const Text('Name entfernen')),
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Abbrechen')),
        FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Speichern')),
      ],
    ),
  );
  c.dispose();
  if (n != null) await sms.umbenennen(g.id, n);
}

/// Details eines Gespraechs (ConversationDetailsActivity): Personen, Name,
/// eigene Benachrichtigung.
class GespraechDetails extends StatelessWidget {
  const GespraechDetails({super.key, required this.sms, required this.gespraech});
  final SmsDienst sms;
  final SmsGespraech gespraech;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Details')),
        body: ListenableBuilder(
          listenable: sms,
          builder: (context, _) {
            final g = gespraech;
            return ListView(padding: const EdgeInsets.all(12), children: [
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(sms.titel(g)),
                subtitle: const Text('Name des Gesprächs'),
                onTap: () => umbenennen(context, sms, g),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.notifications_outlined),
                title: const Text('Eigene Benachrichtigung'),
                subtitle: const Text('Eigener Ton und eigene Vibration für dieses Gespräch (in den Systemeinstellungen).'),
                value: sms.eigeneMeldung.contains(g.id),
                onChanged: (v) => sms.eigeneMeldungSetzen(g, v),
              ),
              const Divider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text('Personen (${g.adressen.length})', style: Theme.of(context).textTheme.titleSmall),
              ),
              for (var i = 0; i < g.adressen.length; i++)
                ListTile(
                  leading: SmsBild(titel: g.anzeige(i), sms: sms, nummer: g.adressen[i]),
                  title: Text(g.anzeige(i)),
                  subtitle: Text(g.adressen[i]),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(tooltip: 'Anrufen', icon: const Icon(Icons.call_outlined), onPressed: () => sms.waehlen(g.adressen[i])),
                    if (g.namen.elementAtOrNull(i) == null)
                      IconButton(tooltip: 'Zum Kontakt hinzufügen', icon: const Icon(Icons.person_add_alt), onPressed: () => sms.kontaktHinzufuegen(g.adressen[i])),
                  ]),
                ),
              ListTile(
                leading: const Icon(Icons.group_add_outlined),
                title: const Text('Personen verwalten'),
                onTap: () => neueSmsOeffnen(context, sms, adressen: g.adressen),
              ),
            ]);
          },
        ),
      );
}

// --- Neue SMS ---

/// Neue SMS: Empfaenger waehlen, dann das Gespraech oeffnen (mit Text/Anhaengen).
Future<void> neueSmsOeffnen(BuildContext context, SmsDienst sms, {List<String> adressen = const [], String text = '', List<SmsAnhangDaten> anhaenge = const []}) async {
  final gewaehlt = await Navigator.of(context).push<List<String>>(MaterialPageRoute(builder: (_) => NeueSmsSeite(sms: sms, adressen: adressen)));
  if (gewaehlt == null || gewaehlt.isEmpty || !context.mounted) return;
  final tid = await sms.threadId(gewaehlt);
  if (tid <= 0) {
    if (context.mounted) zeigeMeldung(context, 'Gespräch konnte nicht angelegt werden.');
    return;
  }
  if (text.isNotEmpty) await sms.entwurfSetzen(tid, text);
  await sms.neuLaden();
  if (context.mounted) await smsGespraechSeite(context, sms, tid, anhaenge: anhaenge);
}

class NeueSmsSeite extends StatefulWidget {
  const NeueSmsSeite({super.key, required this.sms, this.adressen = const []});
  final SmsDienst sms;
  final List<String> adressen;

  @override
  State<NeueSmsSeite> createState() => _NeueSmsSeiteState();
}

class _NeueSmsSeiteState extends State<NeueSmsSeite> {
  late final List<String> _gewaehlt = [...widget.adressen];
  final _suche = TextEditingController();
  List<SmsKontakt>? _kontakte;

  @override
  void initState() {
    super.initState();
    _suche.addListener(() => setState(() {}));
    unawaited(widget.sms.kontakte().then((k) {
      if (mounted) setState(() => _kontakte = k);
    }, onError: (_) {
      if (mounted) setState(() => _kontakte = const []);
    }));
  }

  @override
  void dispose() {
    _suche.dispose();
    super.dispose();
  }

  void _dazu(String nr) {
    final n = nummerNormal(nr);
    if (n.isEmpty || _gewaehlt.any((x) => gleicheNummer(x, n))) return;
    final fehler = ungueltigeNummer(n);
    if (fehler != null) {
      unawaited(ungueltigeNummerZeigen(context, fehler));
      return;
    }
    setState(() => _gewaehlt.add(n));
    _suche.clear();
  }

  @override
  Widget build(BuildContext context) {
    final q = _suche.text.trim().toLowerCase();
    final k = _kontakte;
    final treffer = k == null
        ? const <SmsKontakt>[]
        : (q.isEmpty
            ? k
            : k.where((x) => x.name.toLowerCase().contains(q) || x.nummern.any((n) => nummerNormal(n).contains(nummerNormal(q)))).toList());
    final eingabeIstNummer = RegExp(r'^[+\d][\d\s\-()]{2,}$').hasMatch(_suche.text.trim());
    return Scaffold(
      appBar: AppBar(
        title: const Text('Neue SMS'),
        actions: [
          TextButton(
            key: const Key('sms-neu-weiter'),
            onPressed: _gewaehlt.isEmpty ? null : () => Navigator.pop(context, _gewaehlt),
            child: const Text('Weiter'),
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_gewaehlt.isNotEmpty)
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final a in _gewaehlt) InputChip(label: Text(a), onDeleted: () => setState(() => _gewaehlt.remove(a))),
              ]),
            const SizedBox(height: 8),
            TextField(
              key: const Key('sms-neu-nummer'),
              controller: _suche,
              autofocus: true,
              keyboardType: TextInputType.text,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Name oder Nummer',
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: eingabeIstNummer
                    ? IconButton(tooltip: 'Nummer hinzufügen', icon: const Icon(Icons.add), onPressed: () => _dazu(_suche.text))
                    : null,
              ),
              onSubmitted: (t) {
                for (final n in empfaengerAus(t)) {
                  _dazu(n);
                }
              },
            ),
          ]),
        ),
        Expanded(
          child: k == null
              ? const LadeAnzeige(text: 'Kontakte werden geladen …')
              : k.isEmpty && !widget.sms.modus.kontakte
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          const Text('Ohne Zugriff auf die Kontakte: Nummer oben eintippen.', textAlign: TextAlign.center),
                          TextButton(
                            onPressed: () async {
                              await widget.sms.rechteAnfragen();
                              final l = await widget.sms.kontakte(neu: true);
                              if (mounted) setState(() => _kontakte = l);
                            },
                            child: const Text('Kontakte erlauben'),
                          ),
                        ]),
                      ),
                    )
                  : ListView.builder(
                      itemCount: treffer.length,
                      itemBuilder: (context, i) {
                        final x = treffer[i];
                        return ListTile(
                          leading: SmsBild(titel: x.name, sms: widget.sms, nummer: x.nummern.firstOrNull),
                          title: Text(x.name),
                          subtitle: Text(x.nummern.join(', ')),
                          onTap: () async {
                            var nr = x.nummern.first;
                            if (x.nummern.length > 1) {
                              final w = await showDialog<String>(
                                context: context,
                                builder: (c) => SimpleDialog(title: Text(x.name), children: [
                                  for (final n in x.nummern) SimpleDialogOption(onPressed: () => Navigator.pop(c, n), child: Text(n)),
                                ]),
                              );
                              if (w == null) return;
                              nr = w;
                            }
                            _dazu(nr);
                          },
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}

// --- Archiv, Papierkorb ---

class SmsArchivSeite extends StatelessWidget {
  const SmsArchivSeite({super.key, required this.sms});
  final SmsDienst sms;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: sms,
        builder: (context, _) {
          final l = sms.archiviert;
          return Scaffold(
            appBar: AppBar(title: const Text('Archiv'), actions: [
              if (l.isNotEmpty)
                IconButton(
                  tooltip: 'Archiv leeren',
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: () async {
                    if (await bestaetigen(context, 'Archiv leeren?', text: 'Alle archivierten Gespräche werden gelöscht.', ja: 'Leeren')) {
                      await sms.archivLeeren();
                    }
                  },
                ),
            ]),
            body: Column(children: [
              SwitchListTile(
                title: const Text('Archiviert lassen'),
                subtitle: const Text('Neue Nachrichten holen ein Gespräch nicht aus dem Archiv.'),
                value: sms.einstellungen.archivBehalten,
                onChanged: (v) => sms.einstellungSetzen('archivBehalten', v),
              ),
              const Divider(height: 1),
              Expanded(
                child: l.isEmpty
                    ? const Center(child: Text('Keine archivierten Gespräche.'))
                    : ListView(children: [
                        for (final g in l) SmsZeile(sms: sms, gespraech: g, gewaehlt: false, onTap: () => smsGespraechSeite(context, sms, g.id)),
                      ]),
              ),
            ]),
          );
        },
      );
}

Future<void> papierkorbMenue(BuildContext context, SmsDienst sms, SmsGespraech g) async {
  final w = await showModalBottomSheet<String>(
    context: context,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.restore), title: const Text('Wiederherstellen'), onTap: () => Navigator.pop(c, 'zurueck')),
        ListTile(leading: const Icon(Icons.delete_forever_outlined), title: const Text('Endgültig löschen'), onTap: () => Navigator.pop(c, 'weg')),
      ]),
    ),
  );
  if (!context.mounted) return;
  if (w == 'zurueck') await sms.wiederherstellen(g.id);
  if (w == 'weg' && context.mounted && await bestaetigen(context, 'Endgültig löschen?')) await sms.papierkorbLeeren(g.id);
}

class SmsPapierkorbSeite extends StatelessWidget {
  const SmsPapierkorbSeite({super.key, required this.sms});
  final SmsDienst sms;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: sms,
        builder: (context, _) {
          final l = sms.imPapierkorb;
          return Scaffold(
            appBar: AppBar(title: const Text('Papierkorb'), actions: [
              if (l.isNotEmpty)
                IconButton(
                  tooltip: 'Papierkorb leeren',
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: () async {
                    if (await bestaetigen(context, 'Papierkorb leeren?', text: 'Alle Nachrichten darin werden endgültig gelöscht.', ja: 'Leeren')) {
                      await sms.papierkorbLeeren();
                    }
                  },
                ),
            ]),
            body: l.isEmpty
                ? const Center(child: Text('Der Papierkorb ist leer.'))
                : ListView(children: [
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('Nachrichten bleiben $papierkorbTage Tage im Papierkorb, dann werden sie gelöscht.'),
                    ),
                    for (final g in l)
                      SmsZeile(
                        sms: sms,
                        gespraech: g,
                        gewaehlt: false,
                        papierkorb: true,
                        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _PapierkorbGespraech(sms: sms, gespraech: g))),
                      ),
                  ]),
          );
        },
      );
}

class _PapierkorbGespraech extends StatefulWidget {
  const _PapierkorbGespraech({required this.sms, required this.gespraech});
  final SmsDienst sms;
  final SmsGespraech gespraech;
  @override
  State<_PapierkorbGespraech> createState() => _PapierkorbGespraechState();
}

class _PapierkorbGespraechState extends State<_PapierkorbGespraech> {
  late Future<List<SmsNachricht>> _l = widget.sms.papierkorbNachrichten(widget.gespraech.id);

  void _neu() => setState(() => _l = widget.sms.papierkorbNachrichten(widget.gespraech.id));

  @override
  Widget build(BuildContext context) {
    final s = widget.sms;
    final g = widget.gespraech;
    return Scaffold(
      appBar: AppBar(title: Text(s.titel(g)), actions: [
        IconButton(
          tooltip: 'Alle wiederherstellen',
          icon: const Icon(Icons.restore),
          onPressed: () async {
            await s.wiederherstellen(g.id);
            if (context.mounted) Navigator.pop(context);
          },
        ),
      ]),
      body: FutureBuilder<List<SmsNachricht>>(
        future: _l,
        builder: (context, sn) {
          final l = sn.data;
          if (l == null) return const LadeAnzeige();
          if (l.isEmpty) return const Center(child: Text('Nichts mehr im Papierkorb.'));
          return ListView(padding: const EdgeInsets.all(10), children: [
            for (final n in l)
              SmsBlase(
                sms: s,
                gespraech: g,
                nachricht: n,
                menue: () async {
                  final w = await showModalBottomSheet<String>(
                    context: context,
                    builder: (c) => SafeArea(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        ListTile(leading: const Icon(Icons.restore), title: const Text('Wiederherstellen'), onTap: () => Navigator.pop(c, 'zurueck')),
                        ListTile(leading: const Icon(Icons.delete_forever_outlined), title: const Text('Endgültig löschen'), onTap: () => Navigator.pop(c, 'weg')),
                      ]),
                    ),
                  );
                  if (w == 'zurueck') await s.wiederherstellen(g.id, [n]);
                  if (w == 'weg') await s.endgueltigLoeschen(['${g.id}/${n.schluessel}']);
                  _neu();
                },
              ),
          ]);
        },
      ),
    );
  }
}

// --- Sperren ---

class SmsGesperrtSeite extends StatefulWidget {
  const SmsGesperrtSeite({super.key, required this.sms});
  final SmsDienst sms;
  @override
  State<SmsGesperrtSeite> createState() => _SmsGesperrtSeiteState();
}

class _SmsGesperrtSeiteState extends State<SmsGesperrtSeite> {
  late Future<List<String>> _nummern = widget.sms.gesperrteNummern();

  SmsDienst get s => widget.sms;

  Future<String?> _eingabe(String titel, String hinweis) async {
    final c = TextEditingController();
    final r = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(titel),
        content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: hinweis)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Sperren')),
        ],
      ),
    );
    c.dispose();
    return r == null || r.isEmpty ? null : r;
  }

  Future<void> _importieren() async {
    final l = await dateienWaehlen(context, titel: 'Stichwörter (Textdatei, eines je Zeile)');
    if (l.isEmpty) return;
    final n = await s.stichwoerterImport(utf8.decode(l.first.bytes, allowMalformed: true));
    if (mounted) zeigeMeldung(context, '$n Stichwörter eingelesen.');
  }

  Future<void> _exportieren() async {
    await dateiSpeichern(context, DateiDaten(name: 'gesperrte-stichwoerter.txt', bytes: utf8.encode(s.stichwoerterExport()), typ: 'text/plain'));
  }

  /// Gesperrte Nummern einlesen (Textdatei, mit Komma oder je Zeile, wie der Export des Forks).
  Future<void> _nummernImportieren() async {
    final l = await dateienWaehlen(context, titel: 'Gesperrte Nummern (Textdatei)');
    if (l.isEmpty) return;
    final n = await s.nummernImport(utf8.decode(l.first.bytes, allowMalformed: true));
    if (!mounted) return;
    setState(() => _nummern = s.gesperrteNummern());
    zeigeMeldung(context, '$n Nummern gesperrt.');
  }

  Future<void> _nummernExportieren() async {
    final t = await s.nummernExport();
    if (!mounted) return;
    await dateiSpeichern(context, DateiDaten(name: 'gesperrte-nummern.txt', bytes: utf8.encode(t), typ: 'text/plain'));
  }

  Future<void> _nummerDazu() async {
    final n = await _eingabe('Nummer sperren', '+41 79 …');
    if (n != null) {
      await s.nummerSperren(nummerNormal(n));
      setState(() => _nummern = s.gesperrteNummern());
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: s,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: const Text('Gesperrt')),
          body: ListView(children: [
            SwitchListTile(
              title: const Text('Unbekannte Nummern sperren'),
              subtitle: const Text('Nur Nummern aus den Kontakten kommen durch.'),
              value: s.einstellungen.unbekannteSperren,
              onChanged: (v) => s.einstellungSetzen('unbekannteSperren', v),
            ),
            ListTile(
              title: Text('Gesperrte Nummern', style: Theme.of(context).textTheme.titleSmall),
              subtitle: const Text('Gilt für das ganze Telefon (auch Anrufe).'),
              trailing: PopupMenuButton<String>(
                key: const Key('sms-nummern-menue'),
                onSelected: (w) async {
                  switch (w) {
                    case 'neu':
                      await _nummerDazu();
                    case 'import':
                      await _nummernImportieren();
                    case 'export':
                      await _nummernExportieren();
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'neu', child: Text('Nummer sperren')),
                  PopupMenuItem(value: 'import', child: Text('Importieren …')),
                  PopupMenuItem(value: 'export', child: Text('Exportieren …')),
                ],
              ),
            ),
            FutureBuilder<List<String>>(
              future: _nummern,
              builder: (context, sn) => Column(children: [
                if ((sn.data ?? const []).isEmpty) const ListTile(dense: true, title: Text('Keine.')),
                for (final n in sn.data ?? const <String>[])
                  ListTile(
                    leading: const Icon(Icons.block),
                    title: Text(n),
                    trailing: IconButton(
                      tooltip: 'Freigeben',
                      icon: const Icon(Icons.close),
                      onPressed: () async {
                        await s.nummerSperren(n, ja: false);
                        setState(() => _nummern = s.gesperrteNummern());
                      },
                    ),
                  ),
              ]),
            ),
            const Divider(),
            ListTile(
              title: Text('Gesperrte Stichwörter', style: Theme.of(context).textTheme.titleSmall),
              subtitle: const Text('SMS und MMS mit diesen Wörtern kommen nicht an.'),
              trailing: PopupMenuButton<String>(
                onSelected: (w) async {
                  switch (w) {
                    case 'neu':
                      final n = await _eingabe('Stichwort sperren', 'z. B. Gewinnspiel');
                      if (n != null) await s.stichwoerterSetzen([...s.stichwoerter, n]);
                    case 'import':
                      await _importieren();
                    case 'export':
                      await _exportieren();
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'neu', child: Text('Stichwort hinzufügen')),
                  PopupMenuItem(value: 'import', child: Text('Importieren …')),
                  PopupMenuItem(value: 'export', child: Text('Exportieren …')),
                ],
              ),
            ),
            if (s.stichwoerter.isEmpty) const ListTile(dense: true, title: Text('Keine.')),
            for (final w in s.stichwoerter)
              ListTile(
                leading: const Icon(Icons.label_off_outlined),
                title: Text(w),
                onLongPress: () async {
                  await Clipboard.setData(ClipboardData(text: w));
                  if (context.mounted) zeigeMeldung(context, 'Kopiert.');
                },
                trailing: IconButton(
                  tooltip: 'Entfernen',
                  icon: const Icon(Icons.close),
                  onPressed: () => s.stichwoerterSetzen([...s.stichwoerter]..remove(w)),
                ),
              ),
          ]),
        ),
      );
}

// --- Geplant ---

class SmsGeplantSeite extends StatelessWidget {
  const SmsGeplantSeite({super.key, required this.sms});
  final SmsDienst sms;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: sms,
        builder: (context, _) {
          final l = [...sms.geplant]..sort((a, b) => a.zeit.compareTo(b.zeit));
          return Scaffold(
            appBar: AppBar(title: const Text('Geplante Nachrichten')),
            body: l.isEmpty
                ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Keine geplanten Nachrichten. Im Gespräch: 📎 → „Später senden“.')))
                : ListView(children: [
                    for (final g in l)
                      ListTile(
                        leading: const Icon(Icons.schedule_send_outlined),
                        title: Text(g.text.isEmpty ? '📎 ${g.anhaenge.join(', ')}' : g.text, maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${datumZeit(g.zeit)} · an ${g.adressen.join(', ')}'),
                        onTap: () => geplantMenue(context, sms, g),
                      ),
                  ]),
          );
        },
      );
}

// --- Suche ---

class SmsSucheSeite extends StatefulWidget {
  const SmsSucheSeite({super.key, required this.sms});
  final SmsDienst sms;
  @override
  State<SmsSucheSeite> createState() => _SmsSucheSeiteState();
}

class _SmsSucheSeiteState extends State<SmsSucheSeite> {
  final _q = TextEditingController();
  Timer? _warte;
  List<SmsNachricht> _treffer = const [];

  @override
  void dispose() {
    _warte?.cancel();
    _q.dispose();
    super.dispose();
  }

  void _suchen(String q) {
    _warte?.cancel();
    _warte = Timer(const Duration(milliseconds: 300), () async {
      final l = await widget.sms.suchen(q);
      if (mounted) setState(() => _treffer = l);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: TextField(
            controller: _q,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'In SMS suchen', border: InputBorder.none),
            onChanged: _suchen,
          ),
        ),
        body: ListView(children: [
          for (final n in _treffer)
            Builder(builder: (context) {
              final g = widget.sms.gespraech(n.threadId);
              return ListTile(
                leading: SmsBild(titel: g == null ? n.adresse : widget.sms.titel(g), gruppe: g?.istGruppe ?? false, sms: widget.sms, nummer: n.adresse),
                title: Text(g == null ? n.adresse : widget.sms.titel(g), maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(n.text, maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: Text(zeitKurz(n.datum), style: Theme.of(context).textTheme.labelSmall),
                // springt zur Nachricht (wie die Suche der Rosenweg-Chats)
                onTap: () => smsGespraechSeite(context, widget.sms, n.threadId, ziel: n.schluessel),
              );
            }),
        ]),
      );
}

// --- Export/Import ---

Future<void> smsExportieren(BuildContext context, SmsDienst sms) async {
  final art = await _artWaehlen(context, 'SMS exportieren');
  if (art == null || !context.mounted) return;
  final json = await sms.exportieren(sms: art.$1, mms: art.$2);
  final z = DateTime.now();
  if (!context.mounted) return;
  await dateiSpeichern(
    context,
    DateiDaten(name: 'nachrichten-${z.year}-${z.month.toString().padLeft(2, '0')}-${z.day.toString().padLeft(2, '0')}.json', bytes: utf8.encode(json), typ: 'application/json'),
  );
}

Future<void> smsImportieren(BuildContext context, SmsDienst sms) async {
  final l = await dateienWaehlen(context, titel: 'Nachrichten (JSON wie Fossify Messages oder XML wie SMS Backup & Restore)');
  if (l.isEmpty || !context.mounted) return;
  final art = await _artWaehlen(context, 'SMS importieren');
  if (art == null) return;
  try {
    final n = await sms.importieren(utf8.decode(l.first.bytes, allowMalformed: true), sms: art.$1, mms: art.$2);
    if (context.mounted) zeigeMeldung(context, '$n Nachrichten eingelesen.');
  } catch (e) {
    if (context.mounted) zeigeMeldung(context, 'Import fehlgeschlagen: $e', fehler: true);
  }
}

Future<(bool, bool)?> _artWaehlen(BuildContext context, String titel) async {
  var s = true, m = true;
  return showDialog<(bool, bool)>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setze) => AlertDialog(
        title: Text(titel),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          CheckboxListTile(title: const Text('SMS'), value: s, onChanged: (v) => setze(() => s = v ?? false)),
          CheckboxListTile(title: const Text('MMS'), value: m, onChanged: (v) => setze(() => m = v ?? false)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Abbrechen')),
          FilledButton(onPressed: s || m ? () => Navigator.pop(c, (s, m)) : null, child: const Text('Weiter')),
        ],
      ),
    ),
  );
}

// --- Menue der Liste und Einstellungen ---

/// Eintraege fuer das Menue ueber der Liste.
List<PopupMenuEntry<String>> smsListenMenue(SmsDienst sms) => [
      const PopupMenuItem(value: 'sms-neu', child: ListTile(leading: Icon(Icons.sms_outlined), title: Text('Neue SMS'))),
      const PopupMenuItem(value: 'sms-suche', child: ListTile(leading: Icon(Icons.manage_search), title: Text('In SMS suchen'))),
      const PopupMenuItem(value: 'sms-archiv', child: ListTile(leading: Icon(Icons.archive_outlined), title: Text('Archiv'))),
      if (sms.einstellungen.papierkorb)
        const PopupMenuItem(value: 'sms-papierkorb', child: ListTile(leading: Icon(Icons.delete_outline), title: Text('Papierkorb'))),
      const PopupMenuItem(value: 'sms-geplant', child: ListTile(leading: Icon(Icons.schedule_send_outlined), title: Text('Geplante Nachrichten'))),
      const PopupMenuItem(value: 'sms-gesperrt', child: ListTile(leading: Icon(Icons.block), title: Text('Gesperrt'))),
    ];

Future<void> smsListenAktion(BuildContext context, SmsDienst sms, String w) async {
  Future<void> seite(Widget s) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => s));
  switch (w) {
    case 'sms-neu':
      await neueSmsOeffnen(context, sms);
    case 'sms-suche':
      await seite(SmsSucheSeite(sms: sms));
    case 'sms-archiv':
      await seite(SmsArchivSeite(sms: sms));
    case 'sms-papierkorb':
      await seite(SmsPapierkorbSeite(sms: sms));
    case 'sms-geplant':
      await seite(SmsGeplantSeite(sms: sms));
    case 'sms-gesperrt':
      await seite(SmsGesperrtSeite(sms: sms));
  }
}

/// Abschnitt "SMS und MMS" auf der Einstellungsseite (wie SettingsActivity des Forks).
Widget smsEinstellungen(SmsDienst sms) => ListenableBuilder(
      listenable: sms,
      builder: (context, _) {
        final e = sms.einstellungen;
        if (!sms.an) {
          return EinstellungsAbschnitt(
            titel: 'SMS und MMS',
            symbol: Icons.sms_outlined,
            erklaerung: sms.modus.geteilt
                ? 'Auf diesem geteilten Rosenweg-Telefon kann der Messenger auch die SMS-App sein.'
                : 'SMS gibt es nur auf den geteilten Rosenweg-Telefonen. Hier bleiben SMS in der gewohnten App.',
            zeilen: [
              if (sms.modus.einrichten)
                EinstellungsLink(titel: 'Als SMS-App einrichten', symbol: Icons.sms_outlined, onTap: () => sms.rolleAnfragen()),
              if (sms.modus.rolleAbgeben)
                EinstellungsLink(titel: 'Gewohnte SMS-App wieder einstellen', symbol: Icons.settings_outlined, onTap: () => sms.standardAppsOeffnen()),
            ],
          );
        }
        Widget schalter(String k, String titel, bool wert, [String? unter]) =>
            EinstellungsSchalter(titel: titel, untertitel: unter, wert: wert, onChanged: (v) => sms.einstellungSetzen(k, v));
        return EinstellungsAbschnitt(
          titel: 'SMS und MMS',
          symbol: Icons.sms_outlined,
          erklaerung: 'Gilt für SMS und MMS auf diesem Telefon. Rosenweg-Chats sind davon nicht betroffen.',
          zeilen: [
            schalter('zeichenzaehler', 'Zeichenzähler', e.zeichenzaehler, 'Zeigt beim Schreiben die übrigen Zeichen und die Zahl der SMS.'),
            schalter('einfacheZeichen', 'Einfache Zeichen', e.einfacheZeichen, 'Akzente weglassen (é → e), damit mehr in eine SMS passt.'),
            schalter('enterSendet', 'Enter sendet', e.enterSendet),
            schalter('zustellberichte', 'Zustellberichte', e.zustellberichte, 'Zeigt ✓✓, sobald die SMS angekommen ist.'),
            schalter('langAlsMms', 'Lange Nachricht als MMS', e.langAlsMms, 'Statt mehrerer SMS eine MMS senden.'),
            schalter('gruppenMms', 'Gruppen-MMS', e.gruppenMms, 'An mehrere Empfänger als eine Gruppen-MMS (sonst einzelne SMS).'),
            EinstellungsAuswahl<int>(
              titel: 'MMS-Grösse',
              untertitel: 'Bilder und Videos werden bis zu dieser Grösse verkleinert.',
              wert: e.mmsGrenze,
              optionen: mmsGrenzen,
              onChanged: (v) => sms.einstellungSetzen('mmsGrenze', v),
            ),
            EinstellungsAuswahl<int>(
              titel: 'Auf dem Sperrbildschirm',
              wert: e.sperrbildschirm,
              optionen: sperrbildschirmText,
              onChanged: (v) => sms.einstellungSetzen('sperrbildschirm', v),
            ),
            schalter('papierkorb', 'Papierkorb', e.papierkorb, 'Gelöschte Nachrichten $papierkorbTage Tage aufbewahren.'),
            EinstellungsLink(titel: 'Gesperrte Nummern und Stichwörter', symbol: Icons.block, onTap: () => smsListenAktion(context, sms, 'sms-gesperrt')),
            EinstellungsLink(titel: 'SMS exportieren', symbol: Icons.upload_file_outlined, onTap: () => smsExportieren(context, sms)),
            EinstellungsLink(titel: 'SMS importieren', symbol: Icons.download_outlined, onTap: () => smsImportieren(context, sms)),
          ],
        );
      },
    );
