// SPDX-License-Identifier: GPL-3.0-or-later
/// Rosenweg-Chats in der Liste verwalten (nur auf diesem Geraet, wie die
/// Kotlin-App/Fossify cab_conversations): Anheften, Archivieren mit eigener
/// Ansicht, lokal Loeschen, als (un)gelesen markieren. Dazu die Volltextsuche
/// ueber alle Nachrichten (Kotlin SearchActivity) und die Markierung von
/// Treffern im Text.
library;

import 'package:material_ui/material_ui.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../messenger/protokoll.dart';
import 'chats.dart';
import 'sms_gespraech.dart' show bestaetigen;

/// Text mit markierten Fundstellen von [q] (Gross/klein egal).
TextSpan markierterText(String text, String q, {TextStyle? stil, required Color grund}) {
  final s = q.trim().toLowerCase();
  if (s.isEmpty) return TextSpan(text: text, style: stil);
  final klein = text.toLowerCase();
  final teile = <TextSpan>[];
  var ab = 0;
  while (true) {
    final i = klein.indexOf(s, ab);
    if (i < 0) break;
    if (i > ab) teile.add(TextSpan(text: text.substring(ab, i)));
    teile.add(TextSpan(text: text.substring(i, i + s.length), style: TextStyle(backgroundColor: grund, fontWeight: FontWeight.w700)));
    ab = i + s.length;
  }
  if (ab < text.length) teile.add(TextSpan(text: text.substring(ab)));
  return TextSpan(style: stil, children: teile);
}

/// Ausschnitt um die erste Fundstelle (lange Nachrichten in der Trefferliste).
String ausschnitt(String text, String q, {int vorher = 30}) {
  final t = text.replaceAll(RegExp(r'\s+'), ' ');
  final i = t.toLowerCase().indexOf(q.trim().toLowerCase());
  if (i <= vorher) return t;
  return '…${t.substring(i - vorher)}';
}

/// Menue eines Rosenweg-Chats (langes Druecken, Rechtsklick).
Future<void> rosenwegChatMenue(BuildContext context, MessengerDienst d, Gespraech g) async {
  final angeheftet = d.angeheftet(g.id);
  final archiviert = d.archiviert(g.id);
  final ungelesen = d.ungelesen(g);
  final ausblenden = d.darfAusblenden(g);
  final w = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(d.titel(g), style: Theme.of(c).textTheme.titleMedium)),
          ListTile(
            key: const Key('chat-anheften'),
            leading: Icon(angeheftet ? Icons.push_pin_outlined : Icons.push_pin),
            title: Text(angeheftet ? 'Lösen' : 'Anheften'),
            onTap: () => Navigator.pop(c, 'anheften'),
          ),
          if (ungelesen)
            ListTile(
              key: const Key('chat-gelesen'),
              leading: const Icon(Icons.mark_email_read_outlined),
              title: const Text('Als gelesen markieren'),
              onTap: () => Navigator.pop(c, 'gelesen'),
            )
          else
            ListTile(
              key: const Key('chat-ungelesen'),
              leading: const Icon(Icons.mark_email_unread_outlined),
              title: const Text('Als ungelesen markieren'),
              onTap: () => Navigator.pop(c, 'ungelesen'),
            ),
          // Notfall-Kanal bleibt immer sichtbar (MessengerDienst.darfAusblenden)
          if (ausblenden) ...[
            ListTile(
              key: const Key('chat-archiv'),
              leading: Icon(archiviert ? Icons.unarchive_outlined : Icons.archive_outlined),
              title: Text(archiviert ? 'Aus dem Archiv holen' : 'Archivieren'),
              onTap: () => Navigator.pop(c, 'archiv'),
            ),
            ListTile(
              key: const Key('chat-loeschen'),
              leading: Icon(Icons.delete_outline, color: Theme.of(c).colorScheme.error),
              title: const Text('Auf diesem Gerät löschen'),
              onTap: () => Navigator.pop(c, 'loeschen'),
            ),
          ] else
            const ListTile(
              leading: Icon(Icons.lock_outline),
              title: Text('Der Notfall-Kanal bleibt immer sichtbar.'),
              subtitle: Text('Er lässt sich weder archivieren noch löschen.'),
            ),
        ]),
      ),
    ),
  );
  if (!context.mounted || w == null) return;
  switch (w) {
    case 'anheften':
      d.anheften(g.id, !angeheftet);
    case 'gelesen':
      await d.alsGelesen(g.id);
    case 'ungelesen':
      d.alsUngelesen(g.id);
    case 'archiv':
      d.archivieren(g.id, !archiviert);
      if (context.mounted) zeigeMeldung(context, archiviert ? 'Aus dem Archiv geholt.' : 'Archiviert.');
    case 'loeschen':
      final ja = await bestaetigen(context, 'Chat auf diesem Gerät löschen?',
          text: 'Die Nachrichten werden nur hier gelöscht, die anderen behalten sie. '
              'Mit der nächsten Nachricht erscheint der Chat wieder.');
      if (ja) await d.lokalLoeschen(g.id);
  }
}

/// Archivierte Rosenweg-Chats. Tipp oeffnet den Chat ([waehlen]).
class ArchivSeite extends StatelessWidget {
  const ArchivSeite({super.key, required this.dienst, required this.waehlen});
  final MessengerDienst dienst;
  final void Function(String convId) waehlen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: dienst,
        builder: (context, _) {
          final l = [for (final g in dienst.gespraeche) if (dienst.archiviert(g.id) && !dienst.speicher.ausgeblendet(g.id)) g];
          return Scaffold(
            appBar: AppBar(title: const Text('Archiv')),
            body: l.isEmpty
                ? const Center(child: Text('Keine archivierten Chats.'))
                : ListView(children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Text('Archivierte Chats bleiben hier, auch wenn neue Nachrichten kommen. Langes Drücken holt sie zurück.'),
                    ),
                    for (final g in l)
                      GespraechsZeile(
                        dienst: dienst,
                        gespraech: g,
                        gewaehlt: false,
                        onTap: () {
                          Navigator.of(context).pop();
                          waehlen(g.id);
                        },
                      ),
                  ]),
          );
        },
      );
}

/// Zeile „Archiviert“ oben in der Chatliste.
class ArchivZeile extends StatelessWidget {
  const ArchivZeile({super.key, required this.anzahl, required this.ungelesen, required this.onTap});
  final int anzahl;
  final int ungelesen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final f = Theme.of(context).colorScheme;
    return ListTile(
      key: const Key('archiv-zeile'),
      leading: CircleAvatar(backgroundColor: f.surfaceContainerHighest, child: Icon(Icons.archive_outlined, color: f.onSurfaceVariant)),
      title: const Text('Archiviert'),
      subtitle: Text(anzahl == 1 ? '1 Chat' : '$anzahl Chats'),
      trailing: ungelesen > 0 ? Badge(label: Text('$ungelesen'), backgroundColor: f.primary) : null,
      onTap: onTap,
    );
  }
}

/// Treffer der Volltextsuche: Chat, Absender, Ausschnitt mit Markierung.
class NachrichtenTreffer extends StatelessWidget {
  const NachrichtenTreffer({super.key, required this.dienst, required this.nachricht, required this.suche, required this.onTap});
  final MessengerDienst dienst;
  final Nachricht nachricht;
  final String suche;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final n = nachricht;
    final g = dienst.speicher.gespraech(n.convId)!;
    final f = Theme.of(context).colorScheme;
    final wer = n.senderId == dienst.eigeneId ? 'Du' : dienst.name(n.senderId);
    final text = n.text ?? '${n.medien?['filename'] ?? ''}';
    return ListTile(
      key: ValueKey('treffer-${n.clientMsgId}'),
      leading: GespraechsBild(dienst: dienst, gespraech: g),
      title: Row(children: [
        Expanded(child: Text(dienst.titel(g), maxLines: 1, overflow: TextOverflow.ellipsis)),
        Text(zeitKurz(n.zeit), style: Theme.of(context).textTheme.labelSmall),
      ]),
      subtitle: Text.rich(
        TextSpan(children: [
          TextSpan(text: '$wer: ', style: const TextStyle(fontWeight: FontWeight.w600)),
          markierterText(ausschnitt(text, suche), suche, grund: f.tertiaryContainer),
        ]),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: onTap,
    );
  }
}
