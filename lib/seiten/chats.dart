// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../messenger/protokoll.dart';
import '../sms/sms_dienst.dart';
import 'bilder.dart';
import 'chat_verwaltung.dart';
import 'darstellung.dart';
import 'gespraech.dart';
import 'neuer_chat.dart';
import 'sms_gespraech.dart';
import 'sms_verwaltung.dart';

// Bilder (Personen, Gruppen) liegen in bilder.dart; hier weitergereicht,
// damit die Seiten wie bisher nur chats.dart einbinden.
export 'bilder.dart';

/// Kennung eines SMS-Gespraechs in der gemeinsamen Liste (`sms:<thread>`).
int? smsThread(String id) => id.startsWith('sms:') ? int.tryParse(id.substring(4)) : null;

/// Liste links, Chat rechts (ab 840 px), sonst Liste → Chat als Seite.
/// [oeffnen]: Chat von aussen oeffnen (Tipp auf eine Systemmeldung).
/// [sms]: SMS/MMS (Android, geteiltes Telefon) – in derselben Liste.
class ChatsSeite extends StatefulWidget {
  const ChatsSeite({super.key, required this.dienst, this.oeffnen, this.sms});
  final MessengerDienst dienst;
  final Stream<String>? oeffnen;
  final SmsDienst? sms;

  @override
  State<ChatsSeite> createState() => _ChatsSeiteState();
}

class _ChatsSeiteState extends State<ChatsSeite> {
  StreamSubscription<String>? _ab;
  String? _start;
  var _stand = 0;

  MessengerDienst get dienst => widget.dienst;

  @override
  void initState() {
    super.initState();
    _ab = widget.oeffnen?.listen(_oeffnen);
  }

  @override
  void dispose() {
    unawaited(_ab?.cancel());
    super.dispose();
  }

  String _titel(String id) {
    final t = smsThread(id);
    if (t != null) {
      final g = widget.sms?.gespraech(t);
      return g == null ? 'SMS' : widget.sms!.titel(g);
    }
    final g = dienst.speicher.gespraech(id);
    return g == null ? '' : dienst.titel(g);
  }

  void _oeffnen(String id) {
    if (!mounted) return;
    final nav = Navigator.of(context);
    nav.popUntil((r) => r.isFirst);
    if (Fensterklasse.ausBreite(MediaQuery.sizeOf(context).width).istBreit) {
      setState(() {
        _start = id;
        _stand++;
      });
    } else if (smsThread(id) != null && widget.sms != null) {
      unawaited(smsGespraechSeite(context, widget.sms!, smsThread(id)!));
    } else {
      unawaited(nav.push(MaterialPageRoute<void>(
        builder: (c) => Scaffold(
          // Titel folgt dem Dienst (Gruppe umbenannt)
          appBar: AppBar(title: ListenableBuilder(listenable: dienst, builder: (_, _) => Text(_titel(id)))),
          body: GespraechsAnsicht(dienst: dienst, convId: id),
        ),
      )));
    }
  }

  @override
  Widget build(BuildContext context) => RosenwegMasterDetail<String>(
        key: ValueKey(_stand),
        gewaehlt: _start,
        listeBreite: 380,
        maxBreite: 1400,
        leerText: 'Chat auswählen',
        liste: (context, gewaehlt, waehlen) => GespraechsListe(dienst: dienst, sms: widget.sms, gewaehlt: gewaehlt, waehlen: waehlen),
        detail: (context, id) => smsThread(id) != null && widget.sms != null
            ? SmsGespraechsAnsicht(key: ValueKey(id), sms: widget.sms!, threadId: smsThread(id)!)
            : GespraechsAnsicht(dienst: dienst, convId: id),
        detailTitel: _titel,
      );
}

class GespraechsListe extends StatefulWidget {
  const GespraechsListe({super.key, required this.dienst, required this.gewaehlt, required this.waehlen, this.sms});
  final MessengerDienst dienst;
  final SmsDienst? sms;
  final String? gewaehlt;
  final void Function(String convId) waehlen;

  @override
  State<GespraechsListe> createState() => _GespraechsListeState();
}

class _GespraechsListeState extends State<GespraechsListe> {
  final _suche = TextEditingController();

  /// Mehrfachauswahl der SMS-Gespraeche (cab_conversations des Forks).
  final _smsAuswahl = <int>{};

  void _smsWaehlen(int id) => setState(() {
        if (!_smsAuswahl.remove(id)) _smsAuswahl.add(id);
      });

  @override
  void dispose() {
    _suche.dispose();
    super.dispose();
  }

  /// Rosenweg-Chats und SMS in einer Liste, neueste oben; angeheftete zuerst.
  /// Archivierte und lokal geloeschte Rosenweg-Chats fehlen (Suche: archivierte
  /// erscheinen, damit man sie findet).
  List<({String id, DateTime zeit, Widget Function(bool gewaehlt) zeile})> _eintraege(String q) {
    final d = widget.dienst;
    final sms = widget.sms;
    final l = <({String id, DateTime zeit, Widget Function(bool gewaehlt) zeile})>[];
    // angeheftete ganz oben (wie im Fork)
    DateTime oben(DateTime z) => DateTime(9999).add(Duration(milliseconds: z.millisecondsSinceEpoch ~/ 1000));
    for (final g in d.gespraeche) {
      if (d.speicher.ausgeblendet(g.id)) continue;
      if (q.isEmpty ? d.archiviert(g.id) : !d.titel(g).toLowerCase().contains(q)) continue;
      final lz = d.speicher.letzte(g.id)?.zeit;
      final zeit = lz != null && lz.isAfter(g.aktualisiert) ? lz : g.aktualisiert;
      l.add((
        id: g.id,
        zeit: d.angeheftet(g.id) ? oben(zeit) : zeit,
        zeile: (w) => GespraechsZeile(dienst: d, gespraech: g, gewaehlt: w, onTap: () => widget.waehlen(g.id)),
      ));
    }
    if (sms != null && sms.an) {
      for (final g in sms.gespraeche) {
        if (q.isNotEmpty && !sms.titel(g).toLowerCase().contains(q) && !g.adressen.any((a) => a.contains(q))) continue;
        final angeheftet = sms.angeheftet.contains(g.id);
        l.add((
          id: g.listenId,
          zeit: angeheftet ? oben(sms.zeit(g)) : sms.zeit(g),
          zeile: (w) => SmsZeile(
            sms: sms,
            gespraech: g,
            gewaehlt: w,
            markiert: _smsAuswahl.isEmpty ? null : _smsAuswahl.contains(g.id),
            onTap: () => _smsAuswahl.isEmpty ? widget.waehlen(g.listenId) : _smsWaehlen(g.id),
            auswaehlen: () => _smsWaehlen(g.id),
          ),
        ));
      }
    }
    l.sort((a, b) => b.zeit.compareTo(a.zeit));
    return l;
  }

  void _archivOeffnen() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArchivSeite(dienst: widget.dienst, waehlen: widget.waehlen)));

  /// Treffer der Volltextsuche oeffnen: Chat waehlen, die Ansicht springt hin.
  void _trefferOeffnen(Nachricht n) {
    widget.dienst.springen(n.convId, n.clientMsgId);
    widget.waehlen(n.convId);
  }

  Future<void> _neu(String w) async {
    final d = widget.dienst;
    if (w == 'rw') {
      final id = await neuerChat(context, d);
      if (id != null) widget.waehlen(id);
    } else if (widget.sms != null && mounted) {
      await smsListenAktion(context, widget.sms!, w);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([widget.dienst, _suche, ?widget.sms]),
        builder: (context, _) {
          final d = widget.dienst;
          final sms = widget.sms;
          final smsAn = sms != null && sms.an;
          final q = _suche.text.trim().toLowerCase();
          final leer = d.gespraeche.isEmpty && !(smsAn && sms.gespraeche.isNotEmpty);
          final l = _eintraege(q);
          // Volltextsuche ueber die Nachrichten (ab 2 Zeichen)
          final treffer = q.length >= 2 ? d.suchen(q) : const <Nachricht>[];
          final archiv = [for (final g in d.gespraeche) if (d.archiviert(g.id) && !d.speicher.ausgeblendet(g.id)) g];
          final mitArchiv = q.isEmpty && archiv.isNotEmpty;
          final zeilen = l.length + (mitArchiv ? 1 : 0) + (treffer.isEmpty ? 0 : treffer.length + 1);
          _smsAuswahl.removeWhere((id) => sms?.gespraech(id) == null);
          return Column(children: [
            if (smsAn && _smsAuswahl.isNotEmpty)
              SmsListenAuswahlLeiste(
                sms: sms,
                auswahl: _smsAuswahl,
                alle: [for (final g in sms.gespraeche) g.id],
                fertig: () => setState(_smsAuswahl.clear),
                geaendert: () => setState(() {}),
              )
            else
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 6),
              child: Row(children: [
                // eigenes Bild wie meAva der PWA (Name beim Darueberfahren)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Tooltip(message: eigenerName(d), child: EigenesBild(key: const Key('eigenes-bild'), dienst: d)),
                ),
                Expanded(
                  child: TextField(
                    controller: _suche,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Chats und Nachrichten suchen',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                if (smsAn)
                  PopupMenuButton<String>(
                    key: const Key('neu-menue'),
                    tooltip: 'Neuer Chat',
                    icon: const Icon(Icons.add_comment_outlined),
                    onSelected: _neu,
                    itemBuilder: (_) => [
                      if (d.dmMoeglich)
                        const PopupMenuItem(value: 'rw', child: ListTile(leading: Icon(Icons.forum_outlined), title: Text('Neuer Rosenweg-Chat'))),
                      ...smsListenMenue(sms),
                    ],
                  )
                else if (d.dmMoeglich)
                  IconButton(
                    tooltip: 'Neuer Chat',
                    icon: const Icon(Icons.add_comment_outlined),
                    onPressed: () => _neu('rw'),
                  ),
              ]),
            ),
            Expanded(
              child: leer
                  ? (d.stand == DienstStand.verbinde || d.stand == DienstStand.start
                      ? const LadeAnzeige(text: 'Chats werden geladen …')
                      : const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Noch keine Chats.'))))
                  : zeilen == 0
                      ? Center(child: Text(q.isEmpty ? 'Alle Chats sind archiviert.' : 'Nichts gefunden.'))
                      : ListView.builder(
                          itemCount: zeilen,
                          itemBuilder: (context, i) {
                            if (mitArchiv) {
                              if (i == 0) {
                                return ArchivZeile(
                                  anzahl: archiv.length,
                                  ungelesen: archiv.where(d.ungelesen).length,
                                  onTap: _archivOeffnen,
                                );
                              }
                              i--;
                            }
                            if (i < l.length) return l[i].zeile(l[i].id == widget.gewaehlt);
                            i -= l.length;
                            if (i == 0) {
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                                child: Text('Nachrichten (${treffer.length})', style: Theme.of(context).textTheme.titleSmall),
                              );
                            }
                            final n = treffer[i - 1];
                            return NachrichtenTreffer(dienst: d, nachricht: n, suche: q, onTap: () => _trefferOeffnen(n));
                          },
                        ),
            ),
          ]);
        },
      );
}

class GespraechsZeile extends StatelessWidget {
  const GespraechsZeile({super.key, required this.dienst, required this.gespraech, required this.gewaehlt, required this.onTap});
  final MessengerDienst dienst;
  final Gespraech gespraech;
  final bool gewaehlt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final g = gespraech;
    final f = Theme.of(context).colorScheme;
    final letzte = dienst.speicher.letzte(g.id);
    final art = g.istKanal ? 'Ankündigungen' : (g.istDm ? '🔒 Direktnachricht' : 'Gruppe');
    String unter = art;
    if (letzte != null && letzte.vorschau.isNotEmpty) {
      final wer = letzte.senderId == dienst.eigeneId ? 'Du' : dienst.name(letzte.senderId).split(' ').first;
      unter = g.istDm ? letzte.vorschau : '$wer: ${letzte.vorschau}';
    }
    // angefangener Text (wie die SMS-Zeile und Fossify)
    final entwurf = dienst.entwurf(g.id);
    if (entwurf != null) unter = 'Entwurf: ${entwurf.replaceAll('\n', ' ')}';
    final ungelesen = dienst.ungelesen(g);
    final angeheftet = dienst.angeheftet(g.id);
    void menue() => rosenwegChatMenue(context, dienst, g);
    final partner = g.istDm ? g.partner(dienst.eigeneId ?? '') : null;
    final online = partner != null && (dienst.presence[partner]?.online ?? false);
    return GestureDetector(
      onSecondaryTap: menue,
      child: ListTile(
      key: ValueKey('chat-${g.id}'),
      selected: gewaehlt,
      selectedTileColor: f.secondaryContainer.withValues(alpha: 0.5),
      leading: Stack(children: [
        GespraechsBild(dienst: dienst, gespraech: g),
        if (online)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(color: Colors.green, shape: BoxShape.circle, border: Border.all(color: f.surface, width: 2)),
            ),
          ),
      ]),
      title: Row(children: [
        Expanded(
          child: Text(dienst.titel(g), maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: ungelesen ? FontWeight.w700 : FontWeight.w500)),
        ),
        if (angeheftet) Icon(Icons.push_pin, size: 14, color: f.onSurfaceVariant, semanticLabel: 'Angeheftet'),
      ]),
      subtitle: Text(
        unter,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: entwurf != null ? TextStyle(color: f.error, fontStyle: FontStyle.italic) : null,
      ),
      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
        if (letzte != null) Text(zeitKurz(letzte.zeit), style: Theme.of(context).textTheme.labelSmall),
        if (g.ungelesen > 0) ...[
          const SizedBox(height: 4),
          Badge(label: Text('${g.ungelesen}'), backgroundColor: g.istNotfallKanal ? Colors.red : f.primary),
        ] else if (ungelesen) ...[
          // von Hand als ungelesen markiert: Punkt ohne Zahl
          const SizedBox(height: 4),
          Badge(key: const Key('ungelesen-punkt'), smallSize: 10, backgroundColor: f.primary),
        ],
      ]),
      onTap: onTap,
      onLongPress: menue,
      ),
    );
  }
}

/// "14:05", "gestern", "Mo", "3.12."
String zeitKurz(DateTime z, {DateTime? jetzt}) {
  final n = jetzt ?? DateTime.now();
  final heute = DateTime(n.year, n.month, n.day);
  final tag = DateTime(z.year, z.month, z.day);
  final d = heute.difference(tag).inDays;
  // Formate und Sprache aus den Einstellungen (Darstellung)
  final f = Darstellung.aktuell;
  if (d == 0) return f.uhr(z);
  if (d == 1) return f.gestern;
  if (d < 7) return f.wochentag(z.weekday);
  return f.datumKurz(z);
}
