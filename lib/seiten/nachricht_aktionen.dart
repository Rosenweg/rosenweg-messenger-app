// SPDX-License-Identifier: GPL-3.0-or-later
/// Aktionen einer Nachricht ueber Reagieren/Antworten/Bearbeiten hinaus, wie
/// cab_thread der Kotlin-App (ThreadAdapter): Teilen, Text auswählen,
/// Details, mehrere kopieren, Anhaenge speichern, Bild aus der Zwischenablage.
library;


import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:share_plus/share_plus.dart';

import '../messenger/dienst.dart';
import '../messenger/protokoll.dart';
import 'medien.dart';
import 'sms_gespraech.dart' show datumZeit;

/// Durchsuchbarer Text einer Nachricht (Text, sonst Dateiname).
String? suchText(Nachricht n) => n.geloescht ? null : (n.text ?? n.medien?['filename'] as String?);

/// Mehrere Nachrichten als Text (Kopieren): `[10.12.2026 14:05] Name: Text`.
String alsText(MessengerDienst d, Iterable<Nachricht> l) => [
      for (final n in l)
        if (!n.geloescht && n.vorschau.isNotEmpty) '[${datumZeit(n.zeit)}] ${d.name(n.senderId)}: ${n.text ?? n.vorschau}',
    ].join('\n');

/// Teilen-Menue des Systems: Anhang (mit Text) oder nur Text. Wo es kein
/// Teilen gibt, landet der Text in der Zwischenablage.
Future<void> nachrichtTeilen(BuildContext context, MessengerDienst d, Nachricht n) async {
  final m = n.medien;
  if (m != null) {
    try {
      final bytes = await d.medienLaden(m);
      if (!context.mounted) return;
      await dateiTeilen(context, DateiDaten(name: '${m['filename'] ?? 'datei'}', bytes: bytes, typ: m['mime'] as String?),
          text: (n.text ?? '').isEmpty ? null : n.text);
    } catch (e) {
      if (context.mounted) zeigeMeldung(context, 'Anhang nicht ladbar: $e', fehler: true);
    }
    return;
  }
  final t = n.text ?? '';
  if (t.isEmpty) return;
  final box = context.findRenderObject() as RenderBox?;
  try {
    await SharePlus.instance.share(ShareParams(
      text: t,
      sharePositionOrigin: box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size,
    ));
  } catch (e) {
    Protokoll.schreiben('Teilen', e);
    await Clipboard.setData(ClipboardData(text: t));
    if (context.mounted) zeigeMeldung(context, 'Teilen geht hier nicht – der Text ist kopiert.');
  }
}

/// Text in einem Fenster zum Markieren (Teile kopieren).
Future<void> textAuswaehlen(BuildContext context, String text) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Text auswählen'),
        content: SingleChildScrollView(child: SelectableText(text, key: const Key('text-auswahl'))),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Schliessen'))],
      ),
    );

/// Anhaenge mehrerer Nachrichten nacheinander speichern.
Future<void> anhaengeSpeichern(BuildContext context, MessengerDienst d, Iterable<Nachricht> l) async {
  for (final n in l) {
    final m = n.medien;
    if (m == null || n.geloescht || !context.mounted) continue;
    await medienSpeichern(context, d, m);
  }
}

/// Details einer Nachricht (Kotlin cab_properties): Zeiten und Lesestand,
/// soweit bekannt. Wer gelesen hat, weiss die App nur von live eingetroffenen
/// Bestaetigungen; aus dem Verlauf kennt sie nur die Zahlen.
class NachrichtenDetails extends StatelessWidget {
  const NachrichtenDetails({super.key, required this.dienst, required this.gespraech, required this.nachricht});
  final MessengerDienst dienst;
  final Gespraech gespraech;
  final Nachricht nachricht;

  @override
  Widget build(BuildContext context) {
    final n = nachricht;
    final d = dienst;
    final mein = n.senderId == d.eigeneId;
    final q = n.quittung;
    String namen(Set<String> ids) => ids.map(d.name).join(', ');
    final stufe = n.ausstehend ? Haekchen.unterwegs : (q?.stufe ?? Haekchen.gesendet);
    final von = q?.von ?? gespraech.andere;
    final zeilen = <(String, String)>[
      ('Chat', d.titel(gespraech)),
      ('Von', mein ? 'Du' : d.name(n.senderId)),
      ('Gesendet', datumZeit(n.zeit)),
      if (!mein && n.empfangen != null) ('Empfangen', '${datumZeit(n.empfangen!)} (dieses Gerät)'),
      if (n.bearbeitet != null) ('Bearbeitet', datumZeit(n.bearbeitet!)),
      if (n.medien != null) ('Anhang', '${n.medien!['filename'] ?? 'Datei'} · ${groesseKurz(n.medien!['size'])}'),
      if (gespraech.istDm) ('Verschlüsselung', 'Ende-zu-Ende'),
      if (mein) ...[
        ('Status', switch (stufe) {
          Haekchen.unterwegs => 'Wird gesendet',
          Haekchen.gesendet => 'Gesendet',
          Haekchen.zugestellt => 'Zugestellt',
          Haekchen.gelesen => 'Gelesen',
        }),
        if (q != null && !n.ausstehend) ...[
          ('Zugestellt', von == null ? '${q.zugestellt}' : '${q.zugestellt} von $von'),
          ('Gelesen', von == null ? '${q.gelesen}' : '${q.gelesen} von $von'),
          if (q.gelesenVon.isNotEmpty) ('Gelesen von', namen(q.gelesenVon)),
          if (q.zugestelltVon.difference(q.gelesenVon).isNotEmpty) ('Zugestellt an', namen(q.zugestelltVon.difference(q.gelesenVon))),
        ],
      ],
    ];
    return AlertDialog(
      title: const Text('Details'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (k, v) in zeilen)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 110, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w600))),
                Expanded(child: SelectableText(v)),
              ]),
            ),
          if (mein && q != null && q.gelesenVon.isEmpty && q.gelesen > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Wer genau gelesen hat, weiss diese App nur von Bestätigungen, die eintreffen, während sie läuft.',
                  style: Theme.of(context).textTheme.bodySmall),
            ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Schliessen'))],
    );
  }
}

// ── Zwischenablage ──

/// Bildart aus den ersten Bytes (die Zwischenablage liefert keinen Namen).
String bildTyp(Uint8List b) {
  bool ab(List<int> k, [int o = 0]) => b.length >= o + k.length && List.generate(k.length, (i) => b[o + i] == k[i]).every((x) => x);
  if (ab(const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (ab(const [0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  if (ab(const [0x52, 0x49, 0x46, 0x46]) && ab(const [0x57, 0x45, 0x42, 0x50], 8)) return 'image/webp';
  if (ab(const [0x42, 0x4D])) return 'image/bmp';
  return 'image/png';
}

/// Bild als Datei zum Senden (Name nach Zeit, wie Screenshots).
DateiDaten bildAusBytes(Uint8List bytes, {String? typ}) {
  final t = typ ?? bildTyp(bytes);
  final z = DateTime.now();
  String zwei(int x) => x.toString().padLeft(2, '0');
  final endung = switch (t) { 'image/jpeg' => 'jpg', 'image/gif' => 'gif', 'image/webp' => 'webp', 'image/bmp' => 'bmp', _ => 'png' };
  return DateiDaten(name: 'bild-${z.year}${zwei(z.month)}${zwei(z.day)}-${zwei(z.hour)}${zwei(z.minute)}${zwei(z.second)}.$endung', bytes: bytes, typ: t);
}

/// Bild aus der Zwischenablage (pasteboard: Android, iOS, Desktop, Web);
/// null = keins. Fuer Tests austauschbar.
Future<DateiDaten?> Function() zwischenablageBild = _ausPasteboard;

Future<DateiDaten?> _ausPasteboard() async {
  try {
    final b = await Pasteboard.image;
    if (b == null || b.isEmpty) return null;
    return bildAusBytes(b);
  } catch (e) {
    // Plattform ohne Bild-Zwischenablage oder Zugriff verweigert (Browser)
    Protokoll.schreiben('Zwischenablage', e);
    return null;
  }
}
