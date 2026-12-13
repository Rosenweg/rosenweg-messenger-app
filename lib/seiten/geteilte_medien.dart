// SPDX-License-Identifier: GPL-3.0-or-later
/// Medien und Dateien eines Chats (PWA renderSharedMedia "Geteilte Medien",
/// Kotlin RosenwegGruppeActivity.zeigeMedien): Raster der Bilder, Liste der
/// Dateien, neueste zuerst. Quelle sind die Nachrichten auf dem Geraet; aeltere
/// laesst sich wie im Chat nachladen. DMs: Schluessel bleiben auf dem Geraet.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../messenger/protokoll.dart';
import 'darstellung.dart';
import 'medien.dart';

/// Anhaenge eines Chats, neueste zuerst, je Medium nur einmal (wie collectConvMedia).
({List<Nachricht> bilder, List<Nachricht> dateien}) geteilteMedien(Iterable<Nachricht> liste) {
  final schon = <String>{};
  final bilder = <Nachricht>[];
  final dateien = <Nachricht>[];
  final l = liste.where((n) => !n.geloescht && n.medien?['mediaId'] != null).toList()..sort((a, b) => b.zeit.compareTo(a.zeit));
  for (final n in l) {
    if (!schon.add('${n.medien!['mediaId']}')) continue;
    (istBildMedien(n.medien!) ? bilder : dateien).add(n);
  }
  return (bilder: bilder, dateien: dateien);
}

/// Abschnitt in Gruppen-Info und Kontakt: Zahl, die neuesten Bilder, Tipp → [GeteilteMedienSeite].
class MedienAbschnitt extends StatefulWidget {
  const MedienAbschnitt({super.key, required this.dienst, required this.convId});
  final MessengerDienst dienst;
  final String convId;

  @override
  State<MedienAbschnitt> createState() => _MedienAbschnittState();
}

class _MedienAbschnittState extends State<MedienAbschnitt> {
  @override
  void initState() {
    super.initState();
    // gespeicherte Nachrichten des Chats laden (die Liste kennt sonst nur die letzte)
    unawaited(widget.dienst.speicher.nachrichten(widget.convId).then((_) {
      if (mounted) setState(() {});
    }));
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.dienst;
    final m = geteilteMedien(d.nachrichten(widget.convId));
    final anzahl = m.bilder.length + m.dateien.length;
    final teile = [
      if (m.bilder.isNotEmpty) '${m.bilder.length} ${m.bilder.length == 1 ? 'Bild' : 'Bilder'}',
      if (m.dateien.isNotEmpty) '${m.dateien.length} ${m.dateien.length == 1 ? 'Datei' : 'Dateien'}',
    ];
    return Abschnitt(
      titel: 'Medien und Dateien',
      symbol: Icons.photo_library_outlined,
      kind: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          key: const Key('medien-oeffnen'),
          contentPadding: EdgeInsets.zero,
          title: Text(anzahl == 0 ? 'Noch keine geteilten Medien' : teile.join(' · ')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => GeteilteMedienSeite(dienst: d, convId: widget.convId))),
        ),
        if (m.bilder.isNotEmpty)
          SizedBox(
            height: 72,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final n in m.bilder.take(8))
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: SizedBox.square(dimension: 72, child: MedienKachel(dienst: d, medien: n.medien!)),
                ),
            ]),
          ),
      ]),
    );
  }
}

/// Alle Bilder (Raster) und Dateien (Liste) eines Chats.
class GeteilteMedienSeite extends StatefulWidget {
  const GeteilteMedienSeite({super.key, required this.dienst, required this.convId});
  final MessengerDienst dienst;
  final String convId;

  @override
  State<GeteilteMedienSeite> createState() => _GeteilteMedienSeiteState();
}

class _GeteilteMedienSeiteState extends State<GeteilteMedienSeite> {
  var _laedt = false;

  MessengerDienst get d => widget.dienst;

  @override
  void initState() {
    super.initState();
    unawaited(d.speicher.nachrichten(widget.convId).then((_) {
      if (mounted) setState(() {});
    }));
  }

  Future<void> _aeltere() async {
    setState(() => _laedt = true);
    try {
      await d.aeltereLaden(widget.convId);
    } catch (e) {
      if (mounted) zeigeMeldung(context, 'Ältere Nachrichten nicht ladbar. ${fehlerText(e)}', fehler: true);
    } finally {
      if (mounted) setState(() => _laedt = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Medien und Dateien')),
        body: ListenableBuilder(
          listenable: d,
          builder: (context, _) {
            final t = Theme.of(context).textTheme;
            final m = geteilteMedien(d.nachrichten(widget.convId));
            final mehr = d.hatAeltere(widget.convId) && d.stand == DienstStand.live;
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: CustomScrollView(slivers: [
                  if (m.bilder.isEmpty && m.dateien.isEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Noch keine geteilten Medien.'))),
                    ),
                  if (m.bilder.isNotEmpty) ...[
                    SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text('Bilder', style: t.titleMedium))),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: SliverGrid(
                        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 140, mainAxisSpacing: 4, crossAxisSpacing: 4),
                        delegate: SliverChildBuilderDelegate(
                          (context, i) => MedienKachel(dienst: d, medien: m.bilder[i].medien!),
                          childCount: m.bilder.length,
                        ),
                      ),
                    ),
                  ],
                  if (m.dateien.isNotEmpty) ...[
                    SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 0), child: Text('Dateien', style: t.titleMedium))),
                    SliverList.builder(
                      itemCount: m.dateien.length,
                      itemBuilder: (context, i) {
                        final n = m.dateien[i];
                        final md = n.medien!;
                        return ListTile(
                          leading: const Icon(Icons.insert_drive_file_outlined),
                          title: Text('${md['filename'] ?? 'Datei'}', maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text('${groesseKurz(md['size'])} · ${d.name(n.senderId)} · ${_datum(n.zeit)}'),
                          trailing: IconButton(
                            tooltip: 'Speichern',
                            icon: const Icon(Icons.download_outlined),
                            onPressed: () => medienSpeichern(context, d, md),
                          ),
                          onTap: () => medienOeffnen(context, d, md),
                        );
                      },
                    ),
                  ],
                  if (mehr)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Center(
                          child: _laedt
                              ? const CircularProgressIndicator()
                              : OutlinedButton.icon(
                                  onPressed: _aeltere,
                                  icon: const Icon(Icons.history),
                                  label: const Text('Ältere Nachrichten durchsuchen'),
                                ),
                        ),
                      ),
                    ),
                ]),
              ),
            );
          },
        ),
      );
}

String _datum(DateTime z) => Darstellung.aktuell.datum(z);

/// Quadratisches Vorschaubild; Tipp oeffnet es gross (wie im Chat).
class MedienKachel extends StatefulWidget {
  const MedienKachel({super.key, required this.dienst, required this.medien});
  final MessengerDienst dienst;
  final Map<String, dynamic> medien;

  @override
  State<MedienKachel> createState() => _MedienKachelState();
}

class _MedienKachelState extends State<MedienKachel> {
  late Future<Uint8List> _bytes = widget.dienst.medienLaden(widget.medien);

  @override
  void didUpdateWidget(MedienKachel alt) {
    super.didUpdateWidget(alt);
    if (alt.medien['mediaId'] != widget.medien['mediaId']) _bytes = widget.dienst.medienLaden(widget.medien);
  }

  @override
  Widget build(BuildContext context) {
    final f = Theme.of(context).colorScheme;
    final name = '${widget.medien['filename'] ?? 'Bild'}';
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: ColoredBox(
        color: f.surfaceContainerHighest,
        child: FutureBuilder<Uint8List>(
          future: _bytes,
          builder: (context, s) {
            if (s.hasError) return Center(child: Icon(Icons.broken_image_outlined, color: f.onSurfaceVariant, semanticLabel: 'Bild nicht ladbar'));
            if (!s.hasData) return const Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)));
            return InkWell(
              onTap: () => bildGross(context, widget.medien, s.data!),
              child: Image.memory(s.data!, fit: BoxFit.cover, semanticLabel: name,
                  errorBuilder: (_, _, _) => Center(child: Icon(Icons.broken_image_outlined, color: f.onSurfaceVariant))),
            );
          },
        ),
      ),
    );
  }
}
