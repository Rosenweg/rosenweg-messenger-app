// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../messenger/protokoll.dart';
import '../sms/sms_dienst.dart';
import 'gespraech.dart';
import 'neuer_chat.dart';
import 'sms_gespraech.dart';
import 'sms_verwaltung.dart';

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

  @override
  void dispose() {
    _suche.dispose();
    super.dispose();
  }

  /// Rosenweg-Chats und SMS in einer Liste, neueste oben; angeheftete SMS zuerst.
  List<({String id, DateTime zeit, Widget Function(bool gewaehlt) zeile})> _eintraege(String q) {
    final d = widget.dienst;
    final sms = widget.sms;
    final l = <({String id, DateTime zeit, Widget Function(bool gewaehlt) zeile})>[];
    final rw = d.gespraeche.where((g) => q.isEmpty || d.titel(g).toLowerCase().contains(q)).toList();
    for (var i = 0; i < rw.length; i++) {
      final g = rw[i];
      l.add((
        id: g.id,
        zeit: d.speicher.letzte(g.id)?.zeit ?? DateTime.fromMillisecondsSinceEpoch(0),
        zeile: (w) => GespraechsZeile(dienst: d, gespraech: g, gewaehlt: w, onTap: () => widget.waehlen(g.id)),
      ));
    }
    if (sms != null && sms.an) {
      for (final g in sms.gespraeche) {
        if (q.isNotEmpty && !sms.titel(g).toLowerCase().contains(q) && !g.adressen.any((a) => a.contains(q))) continue;
        final angeheftet = sms.angeheftet.contains(g.id);
        l.add((
          id: g.listenId,
          // angeheftete ganz oben (wie im Fork)
          zeit: angeheftet ? DateTime(9999).add(Duration(milliseconds: sms.zeit(g).millisecondsSinceEpoch ~/ 1000)) : sms.zeit(g),
          zeile: (w) => SmsZeile(sms: sms, gespraech: g, gewaehlt: w, onTap: () => widget.waehlen(g.listenId)),
        ));
      }
      l.sort((a, b) => b.zeit.compareTo(a.zeit));
    }
    return l;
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
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 6),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _suche,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Chat suchen',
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
                  : l.isEmpty
                      ? const Center(child: Text('Kein Chat gefunden.'))
                      : ListView.builder(
                          itemCount: l.length,
                          itemBuilder: (context, i) => l[i].zeile(l[i].id == widget.gewaehlt),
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
    final partner = g.istDm ? g.partner(dienst.eigeneId ?? '') : null;
    final online = partner != null && (dienst.presence[partner]?.online ?? false);
    return ListTile(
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
      title: Text(dienst.titel(g), maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontWeight: g.ungelesen > 0 ? FontWeight.w700 : FontWeight.w500)),
      subtitle: Text(unter, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
        if (letzte != null) Text(zeitKurz(letzte.zeit), style: Theme.of(context).textTheme.labelSmall),
        if (g.ungelesen > 0) ...[
          const SizedBox(height: 4),
          Badge(label: Text('${g.ungelesen}'), backgroundColor: g.istNotfallKanal ? Colors.red : f.primary),
        ],
      ]),
      onTap: onTap,
    );
  }
}

/// Rundes Bild: Notfall rot, Kanal Megafon, Gruppe, DM mit Initialen.
class GespraechsBild extends StatelessWidget {
  const GespraechsBild({super.key, required this.dienst, required this.gespraech, this.radius = 22});
  final MessengerDienst dienst;
  final Gespraech gespraech;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final g = gespraech;
    final f = Theme.of(context).colorScheme;
    // eigenes Gruppenbild (metadata.avatar) bzw. Bild der Person einer DM
    final bild = datenBild(g.istDm ? dienst.speicher.personen[g.partner(dienst.eigeneId ?? '')]?.avatar : g.metadata['avatar']);
    if (bild != null) return CircleAvatar(radius: radius, backgroundImage: bild);
    if (g.istNotfallKanal) {
      return CircleAvatar(radius: radius, backgroundColor: const Color(0xFFB91C1C), child: const Icon(Icons.warning_amber_rounded, color: Colors.white));
    }
    if (g.istKanal) {
      return CircleAvatar(radius: radius, backgroundColor: f.tertiaryContainer, child: Icon(Icons.campaign_outlined, color: f.onTertiaryContainer));
    }
    if (g.istGruppe) {
      return CircleAvatar(radius: radius, backgroundColor: f.secondaryContainer, child: Icon(Icons.groups_outlined, color: f.onSecondaryContainer));
    }
    final name = dienst.titel(g);
    return CircleAvatar(radius: radius, backgroundColor: farbeFuer(name), child: Text(initialen(name), style: const TextStyle(color: Colors.white)));
  }
}

/// Bild aus einer data:-URL (Gruppenbild, Personenbild); null = keins oder unlesbar.
/// Gemerkt je URL, damit das Bild beim Neuzeichnen nicht neu dekodiert wird.
ImageProvider? datenBild(Object? dataUrl) {
  if (dataUrl is! String || !dataUrl.startsWith('data:image/')) return null;
  final schon = _datenBilder.remove(dataUrl);
  if (schon != null) return _datenBilder[dataUrl] = schon;
  MemoryImage? neu;
  try {
    final b = UriData.parse(dataUrl).contentAsBytes();
    if (b.isNotEmpty) neu = MemoryImage(b);
  } catch (_) {}
  if (neu == null) return null;
  if (_datenBilder.length >= 64) _datenBilder.remove(_datenBilder.keys.first);
  return _datenBilder[dataUrl] = neu;
}

final _datenBilder = <String, MemoryImage>{};

/// Rundes Bild einer Person: eigenes Bild aus dem Verzeichnis, sonst Initialen.
class PersonenBild extends StatelessWidget {
  const PersonenBild({super.key, required this.name, this.avatar, this.radius = 20});
  final String name;
  final String? avatar;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final bild = datenBild(avatar);
    if (bild != null) return CircleAvatar(radius: radius, backgroundImage: bild);
    return CircleAvatar(
      radius: radius,
      backgroundColor: farbeFuer(name),
      foregroundColor: Colors.white,
      child: Text(initialen(name), style: TextStyle(fontSize: radius * 0.8)),
    );
  }
}

String initialen(String name) {
  final t = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (t.isEmpty) return '?';
  return (t.first[0] + (t.length > 1 ? t.last[0] : '')).toUpperCase();
}

/// Gleichbleibende Farbe je Name (wie hueFromString der PWA).
Color farbeFuer(String s) {
  var h = 0;
  for (final c in s.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return HSLColor.fromAHSL(1, (h % 360).toDouble(), 0.45, 0.45).toColor();
}

/// "14:05", "gestern", "Mo", "3.12."
String zeitKurz(DateTime z, {DateTime? jetzt}) {
  final n = jetzt ?? DateTime.now();
  final heute = DateTime(n.year, n.month, n.day);
  final tag = DateTime(z.year, z.month, z.day);
  final d = heute.difference(tag).inDays;
  if (d == 0) return '${z.hour.toString().padLeft(2, '0')}:${z.minute.toString().padLeft(2, '0')}';
  if (d == 1) return 'gestern';
  if (d < 7) return const ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'][z.weekday - 1];
  return '${z.day}.${z.month}.';
}
