// SPDX-License-Identifier: GPL-3.0-or-later
/// Neuer Chat wie in der PWA: Direktnachricht (genau eine Person) oder Gruppe
/// (Name und mindestens eine Person). Personen aus `GET /api/directory`.
library;

import 'package:flutter/material.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../messenger/store_api.dart';
import 'chats.dart';

/// Oeffnet den Dialog; Ergebnis = convId des neuen (oder bestehenden) Chats.
Future<String?> neuerChat(BuildContext context, MessengerDienst d) => showDialog<String>(
      context: context,
      builder: (c) => _NeuerChat(dienst: d),
    );

class _NeuerChat extends StatefulWidget {
  const _NeuerChat({required this.dienst});
  final MessengerDienst dienst;

  @override
  State<_NeuerChat> createState() => _NeuerChatState();
}

class _NeuerChatState extends State<_NeuerChat> {
  var _gruppe = false;
  final _suche = TextEditingController();
  final _titel = TextEditingController();
  final _gewaehlt = <String>{};
  var _laeuft = false;
  String? _fehler;

  @override
  void dispose() {
    _suche.dispose();
    _titel.dispose();
    super.dispose();
  }

  Future<void> _anlegen([String? einzeln]) async {
    final d = widget.dienst;
    final ids = einzeln == null ? _gewaehlt.toList() : [einzeln];
    if (_gruppe && _titel.text.trim().isEmpty) return setState(() => _fehler = 'Bitte einen Gruppennamen eingeben.');
    if (ids.isEmpty) return setState(() => _fehler = 'Bitte mindestens eine Person wählen.');
    setState(() {
      _laeuft = true;
      _fehler = null;
    });
    try {
      final id = await d.neuerChat(personen: ids, titel: _gruppe ? _titel.text.trim() : null);
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      if (mounted) {
        setState(() {
          _laeuft = false;
          _fehler = 'Chat konnte nicht erstellt werden.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.dienst;
    final q = _suche.text.trim().toLowerCase();
    final alle = d.speicher.personen.values.where((p) => p.id != d.eigeneId).toList()..sort((a, b) => a.anzeige.compareTo(b.anzeige));
    final l = q.isEmpty ? alle : alle.where((p) => p.anzeige.toLowerCase().contains(q) || (p.email ?? '').toLowerCase().contains(q)).toList();
    return AlertDialog(
      title: const Text('Neuer Chat'),
      content: SizedBox(
        width: 420,
        height: 480,
        child: Column(children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Direktnachricht'), icon: Icon(Icons.lock_outline)),
              ButtonSegment(value: true, label: Text('Gruppe'), icon: Icon(Icons.groups_outlined)),
            ],
            selected: {_gruppe},
            onSelectionChanged: (s) => setState(() {
              _gruppe = s.first;
              _gewaehlt.clear();
              _fehler = null;
            }),
          ),
          const SizedBox(height: 10),
          if (_gruppe) ...[
            TextField(controller: _titel, decoration: const InputDecoration(labelText: 'Gruppenname', border: OutlineInputBorder(), isDense: true)),
            const SizedBox(height: 8),
          ],
          TextField(
            controller: _suche,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Person suchen', isDense: true, border: OutlineInputBorder()),
          ),
          if (_fehler != null) Padding(padding: const EdgeInsets.only(top: 6), child: Hinweis(_fehler!, art: HinweisArt.fehler)),
          Expanded(
            child: alle.isEmpty
                ? const Center(child: Text('Personen werden geladen …'))
                : ListView(children: [for (final p in l) _zeile(p)]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: _laeuft ? null : () => Navigator.pop(context), child: const Text('Abbrechen')),
        if (_gruppe) FilledButton(onPressed: _laeuft ? null : _anlegen, child: const Text('Gruppe erstellen')),
      ],
    );
  }

  Widget _zeile(Person p) {
    final bild = CircleAvatar(backgroundColor: farbeFuer(p.anzeige), foregroundColor: Colors.white, child: Text(initialen(p.anzeige)));
    final unter = p.stweg == null ? null : Text('Rosenweg ${p.stweg}');
    if (!_gruppe) {
      return ListTile(leading: bild, title: Text(p.anzeige), subtitle: unter, enabled: !_laeuft, onTap: () => _anlegen(p.id));
    }
    return CheckboxListTile(
      secondary: bild,
      title: Text(p.anzeige),
      subtitle: unter,
      value: _gewaehlt.contains(p.id),
      onChanged: _laeuft ? null : (v) => setState(() => v == true ? _gewaehlt.add(p.id) : _gewaehlt.remove(p.id)),
    );
  }
}
