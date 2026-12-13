// SPDX-License-Identifier: GPL-3.0-or-later
/// Bilder und Dateien im Chat: anzeigen, waehlen, oeffnen, speichern, teilen.
/// Waehlen/Speichern/Teilen kommen aus der Basis (alle Plattformen gleich).
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../messenger/protokoll.dart';
import 'nachricht_aktionen.dart' show zwischenablageBild;

/// Groesse lesbar (wie `fmtSize` der PWA).
String groesseKurz(Object? n) {
  final b = n is num ? n.toInt() : int.tryParse('$n') ?? 0;
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
  return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
}

/// Bild oder Datei? (`mtype` bzw. MIME-Typ)
bool istBildMedien(Map<String, dynamic> m) => m['mtype'] == 'image' || '${m['mime']}'.startsWith('image/');

DateiDaten _datei(Map<String, dynamic> m, Uint8List bytes) =>
    DateiDaten(name: '${m['filename'] ?? 'datei'}', bytes: bytes, typ: m['mime'] as String?);

/// Anhang in der Blase: Bild (antippen = gross) oder Dateikarte (antippen = oeffnen).
class MedienAnzeige extends StatelessWidget {
  const MedienAnzeige({super.key, required this.dienst, required this.medien, required this.farbe});
  final MessengerDienst dienst;
  final Map<String, dynamic> medien;
  final Color farbe;

  bool get istBild => istBildMedien(medien);

  @override
  Widget build(BuildContext context) {
    if (istBild) {
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 4),
        child: FutureBuilder<Uint8List>(
          future: dienst.medienLaden(medien),
          builder: (context, s) {
            if (s.hasError) return Text('🖼️ Bild nicht ladbar', style: TextStyle(color: farbe));
            if (!s.hasData) {
              return const SizedBox(width: 220, height: 160, child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
            }
            return GestureDetector(
              onTap: () => bildGross(context, medien, s.data!),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320, maxWidth: 320),
                  child: Image.memory(s.data!, fit: BoxFit.cover, semanticLabel: '${medien['filename'] ?? 'Bild'}',
                      errorBuilder: (_, _, _) => Text('🖼️ Bild nicht lesbar', style: TextStyle(color: farbe))),
                ),
              ),
            );
          },
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _oeffnen(context),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(border: Border.all(color: farbe.withValues(alpha: 0.25)), borderRadius: BorderRadius.circular(10)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.insert_drive_file_outlined, color: farbe),
            const SizedBox(width: 8),
            Flexible(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text('${medien['filename'] ?? 'Datei'}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: farbe, fontWeight: FontWeight.w600)),
                Text(groesseKurz(medien['size']), style: TextStyle(color: farbe.withValues(alpha: 0.7), fontSize: 12)),
              ]),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Speichern',
              icon: Icon(Icons.download_outlined, color: farbe),
              onPressed: () => _speichern(context),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _oeffnen(BuildContext context) => medienOeffnen(context, dienst, medien);

  Future<void> _speichern(BuildContext context) => medienSpeichern(context, dienst, medien);
}

Future<DateiDaten?> _laden(BuildContext context, MessengerDienst dienst, Map<String, dynamic> medien) async {
  try {
    return _datei(medien, await dienst.medienLaden(medien));
  } catch (e) {
    if (context.mounted) zeigeMeldung(context, 'Datei nicht ladbar: $e', fehler: true);
    return null;
  }
}

/// Anhang oeffnen: Bild gross, sonst die Datei mit dem System oeffnen.
Future<void> medienOeffnen(BuildContext context, MessengerDienst dienst, Map<String, dynamic> medien) async {
  final d = await _laden(context, dienst, medien);
  if (d == null || !context.mounted) return;
  if (istBildMedien(medien)) return bildGross(context, medien, d.bytes);
  await dateiOeffnen(context, d);
}

/// Anhang speichern.
Future<void> medienSpeichern(BuildContext context, MessengerDienst dienst, Map<String, dynamic> medien) async {
  final d = await _laden(context, dienst, medien);
  if (d != null && context.mounted) await dateiSpeichern(context, d);
}

/// Bild gross mit Zoom, Speichern und Teilen.
Future<void> bildGross(BuildContext context, Map<String, dynamic> m, Uint8List bytes) => showDialog<void>(
      context: context,
      builder: (c) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(children: [
          Positioned.fill(child: InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(bytes)))),
          Positioned(
            top: 8,
            right: 8,
            child: SafeArea(
              child: Row(children: [
                IconButton(
                  tooltip: 'Speichern',
                  color: Colors.white,
                  icon: const Icon(Icons.download_outlined),
                  onPressed: () => dateiSpeichern(c, _datei(m, bytes)),
                ),
                IconButton(
                  tooltip: 'Teilen',
                  color: Colors.white,
                  icon: const Icon(Icons.share_outlined),
                  onPressed: () => dateiTeilen(c, _datei(m, bytes)),
                ),
                IconButton(tooltip: 'Schliessen', color: Colors.white, icon: const Icon(Icons.close), onPressed: () => Navigator.pop(c)),
              ]),
            ),
          ),
        ]),
      ),
    );

/// Anhang waehlen (Foto, Bild, Datei) und senden. Der Text im Eingabefeld
/// wird Bildtext. true = gesendet.
Future<bool> anhangSenden(BuildContext context, MessengerDienst d, String convId, {required String text, Antwort? antwort}) async {
  final wahl = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (kameraFuerFotos)
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Foto aufnehmen'), onTap: () => Navigator.pop(c, 'foto')),
        ListTile(leading: const Icon(Icons.image_outlined), title: const Text('Bild wählen'), onTap: () => Navigator.pop(c, 'bild')),
        ListTile(leading: const Icon(Icons.attach_file), title: const Text('Datei wählen'), onTap: () => Navigator.pop(c, 'datei')),
        ListTile(
          key: const Key('anhang-zwischenablage'),
          leading: const Icon(Icons.content_paste),
          title: const Text('Bild aus der Zwischenablage'),
          onTap: () => Navigator.pop(c, 'ablage'),
        ),
      ]),
    ),
  );
  if (wahl == null || !context.mounted) return false;
  DateiDaten? f;
  if (wahl == 'foto') {
    f = await fotoAufnehmen(context);
  } else if (wahl == 'ablage') {
    f = await zwischenablageBild();
    if (f == null && context.mounted) zeigeMeldung(context, 'In der Zwischenablage liegt kein Bild.');
  } else {
    final l = await dateienWaehlen(context,
        arten: wahl == 'bild' ? const [DateiArt.bilder] : const [], hoechstens: MessengerDienst.medienHoechstens);
    f = l.isEmpty ? null : l.first;
  }
  if (f == null || !context.mounted) return false;
  return dateiSenden(context, d, convId, f, text: text, antwort: antwort);
}

/// Eine schon gelesene Datei senden (auch Ziehen und Ablegen).
Future<bool> dateiSenden(BuildContext context, MessengerDienst d, String convId, DateiDaten f, {String text = '', Antwort? antwort}) async {
  if (f.groesse > MessengerDienst.medienHoechstens) {
    zeigeMeldung(context, 'Datei zu gross (höchstens 25 MB).', fehler: true);
    return false;
  }
  try {
    await mitFortschritt(context, 'Wird gesendet …', (_) => d.medienSenden(convId, name: f.name, bytes: f.bytes, typ: f.typ, text: text, antwort: antwort));
    return true;
  } catch (e) {
    if (context.mounted) zeigeMeldung(context, 'Senden fehlgeschlagen: $e', fehler: true);
    return false;
  }
}
