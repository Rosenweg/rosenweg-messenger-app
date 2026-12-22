// SPDX-License-Identifier: GPL-3.0-or-later
/// Wiederherstellungscode im Messenger: erzeugen (anzeigen, als PDF sichern,
/// zur Kontrolle zwei Gruppen abtippen, erst dann hinterlegen) und eintippen
/// (ein nicht bestätigtes Gerät bestätigen). Darstellung und Blatt wie in
/// Rosenweg Passwort. Kein neues Passwort, keine PIN: der Code steht nur auf
/// dem Ausdruck.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../messenger/e2e/dm.dart';
import '../messenger/e2e/geraete.dart' show geraetZeit;
import '../messenger/e2e/wiederherstellung.dart';

/// Blatt zum Ausdrucken (gleicher Aufbau wie in Rosenweg Passwort).
Future<Uint8List> codeBlatt({required String code, required String name, required DateTime datum}) {
  final doc = pw.Document(title: 'Rosenweg Messenger – Wiederherstellungscode', author: 'Rosenweg Messenger');
  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(56),
    build: (c) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text('Rosenweg Messenger', style: pw.TextStyle(fontSize: 26, fontWeight: pw.FontWeight.bold, color: PdfColor.fromInt(0xFFD62828))),
      pw.SizedBox(height: 4),
      pw.Text('Wiederherstellungscode', style: const pw.TextStyle(fontSize: 18)),
      pw.SizedBox(height: 24),
      pw.Text('Für: $name'),
      pw.Text('Erstellt: ${geraetZeit(datum, jetzt: DateTime(0))}'),
      pw.SizedBox(height: 28),
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(vertical: 20, horizontal: 16),
        decoration: pw.BoxDecoration(border: pw.Border.all(width: 2), borderRadius: pw.BorderRadius.circular(8)),
        // zwei Zeilen zu 4 und 3 Gruppen: nie mitten in einer Gruppe umbrechen
        child: pw.Center(
          child: pw.Column(children: [
            for (final zeile in [code.split('-').take(4).join('-'), code.split('-').skip(4).join('-')])
              pw.Text(zeile, style: pw.TextStyle(font: pw.Font.courierBold(), fontSize: 24, letterSpacing: 1)),
          ]),
        ),
      ),
      pw.SizedBox(height: 28),
      pw.Text('Wozu?', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
      pw.Bullet(text: 'Mit diesem Code bestätigst du ein neues Gerät im Messenger, wenn du kein bestätigtes Gerät mehr hast.'),
      pw.Bullet(text: 'Merken musst du ihn nicht. Bewahre dieses Blatt sicher auf, z. B. bei wichtigen Dokumenten.'),
      pw.Bullet(text: 'Wer den Code und dein Rosenweg-Konto hat, kann deine Einzelchats lesen. Gib ihn niemandem.'),
      pw.Bullet(text: 'Der Code gilt nur für den Messenger. Rosenweg Passwort hat einen eigenen.'),
      pw.Bullet(text: 'Erstellst du einen neuen Code, gilt dieser hier nicht mehr.'),
    ]),
  ));
  return doc.save();
}

/// Welche zwei Gruppen (0-basiert) zur Kontrolle abgetippt werden.
const kontrollGruppen = [2, 5];

bool _gleich(String a, String b) {
  String n(String s) => s.replaceAll(RegExp(r'[\s\-]'), '').toUpperCase().replaceAll('O', '0').replaceAll(RegExp('[IL]'), '1');
  return n(a) == n(b);
}

/// Code erzeugen. [pflicht]: nach dem Update auf einem bestätigten Gerät –
/// die Seite lässt sich erst verlassen, wenn der Code hinterlegt ist (oder der
/// Server nicht mitmacht: dann «Später», niemand wird ausgesperrt).
class CodeErzeugenSeite extends StatefulWidget {
  const CodeErzeugenSeite({super.key, required this.dienst, required this.e2e, this.pflicht = false, this.krypto = kryptoLaden});
  final MessengerDienst dienst;
  final E2eDm e2e;
  final bool pflicht;
  final Future<Krypto> Function() krypto;

  @override
  State<CodeErzeugenSeite> createState() => _CodeErzeugenState();
}

class _CodeErzeugenState extends State<CodeErzeugenSeite> {
  NeuerCode? _code;
  Krypto? _k;
  var _schritt = 0; // 0 erklaeren, 1 zeigen, 2 kontrollieren, 3 fertig
  var _laeuft = false;
  var _gesichert = false;
  var _fehlgeschlagen = false;
  String? _fehler;
  final _a = TextEditingController();
  final _b = TextEditingController();

  bool get _ersetzt => widget.e2e.codeStand?.vorhanden == true;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  Future<void> _erzeugen() async {
    setState(() {
      _laeuft = true;
      _fehler = null;
    });
    try {
      final k = _k ??= await widget.krypto();
      if (!mounted) return;
      setState(() {
        _code = neuerCode(k);
        _schritt = 1;
      });
    } catch (x) {
      Protokoll.schreiben('Messenger: Wiederherstellungscode erzeugen', x);
      if (mounted) {
        setState(() {
          _fehler = 'Der Code konnte auf diesem Gerät nicht erzeugt werden. ${fehlerText(x)}';
          _fehlgeschlagen = true;
        });
      }
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  Future<void> _pdf() async {
    final c = _code!;
    final pdf = await codeBlatt(code: c.text, name: widget.dienst.konto?.name ?? 'mich', datum: DateTime.now());
    if (!mounted) return;
    await dateiSpeichern(context, DateiDaten(name: 'Rosenweg-Messenger-Wiederherstellungscode.pdf', bytes: pdf));
    if (mounted) setState(() => _gesichert = true);
  }

  Future<void> _hinterlegen() async {
    final c = _code!;
    if (!_gleich(_a.text, c.gruppen[kontrollGruppen[0]]) || !_gleich(_b.text, c.gruppen[kontrollGruppen[1]])) {
      setState(() => _fehler = 'Das stimmt nicht mit dem Code überein. Bitte vom Ausdruck oder deiner Abschrift abtippen.');
      return;
    }
    setState(() {
      _laeuft = true;
      _fehler = null;
    });
    try {
      await widget.e2e.codeHinterlegen(_k!, c);
      if (mounted) setState(() => _schritt = 3);
    } catch (x) {
      if (x is! CodeFehler) Protokoll.schreiben('Messenger: Wiederherstellungscode hinterlegen', x);
      if (mounted) {
        setState(() {
          _fehler = x is CodeFehler ? x.text : 'Der Code konnte nicht hinterlegt werden. ${fehlerText(x)}';
          _fehlgeschlagen = true;
        });
      }
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  /// Verlassen: immer, wenn es keine Pflicht ist oder der Code steht; in der
  /// Pflicht sonst nur nach einem Fehler («Später»), damit ein Ausfall des
  /// Servers niemanden aussperrt.
  bool get _darfWeg => !widget.pflicht || _schritt == 3 || _fehlgeschlagen;

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _darfWeg,
        child: Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: _darfWeg,
            title: const Text('Wiederherstellungscode'),
          ),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(padding: const EdgeInsets.all(16), children: [
                ...switch (_schritt) { 0 => _erklaeren(), 1 => _zeigen(), 2 => _kontrolle(), _ => _fertig() },
                if (_fehler != null) ...[
                  const SizedBox(height: 12),
                  Hinweis(_fehler!, key: const Key('code-fehler'), art: HinweisArt.fehler),
                ],
                if (widget.pflicht && _fehlgeschlagen && _schritt != 3) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      key: const Key('code-spaeter'),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Später nochmals versuchen'),
                    ),
                  ),
                ],
              ]),
            ),
          ),
        ),
      );

  List<Widget> _erklaeren() => [
        Hinweis(
          widget.pflicht
              ? 'Der Messenger braucht jetzt einen Wiederherstellungscode. Das dauert eine Minute und ist nur einmal nötig.'
              : _ersetzt
                  ? 'Du erzeugst einen neuen Code. Der bisherige gilt danach nicht mehr.'
                  : 'Du hast noch keinen Wiederherstellungscode.',
          art: _ersetzt && !widget.pflicht ? HinweisArt.warnung : HinweisArt.info,
        ),
        const SizedBox(height: 12),
        const Text('Wozu?', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        const Text('Ein neues Gerät bekommt deine alten Einzelchats erst, wenn du es auf einem bestätigten Gerät bestätigst. '
            'Hast du kein bestätigtes Gerät mehr (neues Telefon, App neu installiert), bestätigst du das neue Gerät mit diesem Code.'),
        const SizedBox(height: 8),
        const Text('Du musst dir nichts merken: Der Code wird ausgedruckt oder abgeschrieben und sicher aufbewahrt. '
            'Er gilt nur für den Messenger.'),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            key: const Key('code-erzeugen'),
            onPressed: _laeuft ? null : _erzeugen,
            child: Text(_laeuft ? 'Erzeuge …' : 'Code erzeugen'),
          ),
        ),
      ];

  List<Widget> _zeigen() {
    final c = _code!;
    return [
      const Text('Dein Wiederherstellungscode', style: TextStyle(fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      Semantics(
        label: 'Wiederherstellungscode: ${c.text}',
        child: ExcludeSemantics(
          // eine Zeile, auf schmalen Schirmen verkleinert: nie mitten in einer Gruppe umbrechen
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: SelectableText(c.text,
                key: const Key('neuer-code'), maxLines: 1, style: const TextStyle(fontFamily: 'monospace', fontSize: 20, fontWeight: FontWeight.bold)),
          ),
        ),
      ),
      const SizedBox(height: 12),
      const Hinweis('Drucke das Blatt aus oder schreibe den Code ab und bewahre ihn sicher auf, z. B. bei wichtigen Dokumenten. '
          'Speichere ihn nicht auf diesem Gerät. Die App zeigt ihn später nicht mehr an.'),
      const SizedBox(height: 12),
      Wrap(spacing: 12, runSpacing: 8, children: [
        OutlinedButton.icon(
          key: const Key('code-pdf'),
          onPressed: _pdf,
          icon: const Icon(Icons.picture_as_pdf_outlined),
          label: Text(_gesichert ? 'Blatt nochmals sichern' : 'Blatt als PDF zum Ausdrucken'),
        ),
        FilledButton(
          key: const Key('code-weiter'),
          onPressed: () => setState(() {
            _schritt = 2;
            _fehler = null;
          }),
          child: const Text('Ich habe ihn aufbewahrt'),
        ),
      ]),
    ];
  }

  List<Widget> _kontrolle() => [
        const Text('Zur Kontrolle', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text('Tippe von deinem Ausdruck oder deiner Abschrift die ${kontrollGruppen[0] + 1}. und die ${kontrollGruppen[1] + 1}. Vierergruppe ab. '
            'So ist sicher, dass du den Code wirklich hast.'),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: TextField(
              key: const Key('code-gruppe-a'),
              controller: _a,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(labelText: '${kontrollGruppen[0] + 1}. Gruppe', border: const OutlineInputBorder()),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              key: const Key('code-gruppe-b'),
              controller: _b,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(labelText: '${kontrollGruppen[1] + 1}. Gruppe', border: const OutlineInputBorder()),
              onSubmitted: (_) => _laeuft ? null : _hinterlegen(),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 12, runSpacing: 8, children: [
          TextButton(
            onPressed: _laeuft
                ? null
                : () => setState(() {
                      _schritt = 1;
                      _fehler = null;
                    }),
            child: const Text('Code nochmals zeigen'),
          ),
          FilledButton(
            key: const Key('code-hinterlegen'),
            onPressed: _laeuft ? null : _hinterlegen,
            child: Text(_laeuft ? 'Speichere …' : 'Fertig'),
          ),
        ]),
      ];

  List<Widget> _fertig() => [
        const Hinweis('Dein Wiederherstellungscode ist eingerichtet. Bewahre das Blatt gut auf.', key: Key('code-fertig'), art: HinweisArt.gut),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Schliessen')),
        ),
      ];
}

/// Code eintippen: dieses (nicht bestätigte) Gerät bestätigen.
class CodeEingebenSeite extends StatefulWidget {
  const CodeEingebenSeite({super.key, required this.e2e, this.krypto = kryptoLaden});
  final E2eDm e2e;
  final Future<Krypto> Function() krypto;

  @override
  State<CodeEingebenSeite> createState() => _CodeEingebenState();
}

class _CodeEingebenState extends State<CodeEingebenSeite> {
  final _feld = TextEditingController();
  var _laeuft = false;
  var _fertig = false;
  String? _fehler;

  @override
  void dispose() {
    _feld.dispose();
    super.dispose();
  }

  Future<void> _bestaetigen() async {
    setState(() {
      _laeuft = true;
      _fehler = null;
    });
    try {
      await widget.e2e.mitCodeBestaetigen(await widget.krypto(), _feld.text);
      if (mounted) setState(() => _fertig = true);
    } catch (x) {
      if (x is! CodeFehler) Protokoll.schreiben('Messenger: mit Wiederherstellungscode bestätigen', x);
      if (mounted) setState(() => _fehler = x is CodeFehler ? x.text : 'Bestätigen ging nicht. ${fehlerText(x)}');
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Wiederherstellungscode eingeben')),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(padding: const EdgeInsets.all(16), children: [
              if (_fertig) ...[
                const Hinweis('Dieses Gerät ist jetzt bestätigt. Dein Verlauf wird übertragen, soweit er noch vorhanden ist.',
                    key: Key('code-bestaetigt'), art: HinweisArt.gut),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Schliessen')),
                ),
              ] else ...[
                const Text('Tippe den Code von deinem Blatt «Rosenweg Messenger – Wiederherstellungscode» ab. '
                    'Gross- und Kleinschreibung, Striche und Leerzeichen spielen keine Rolle.'),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('code-eingabe'),
                  controller: _feld,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  style: const TextStyle(fontFamily: 'monospace'),
                  decoration: const InputDecoration(labelText: 'Code', hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX', border: OutlineInputBorder()),
                  onSubmitted: (_) => _laeuft ? null : _bestaetigen(),
                ),
                if (_fehler != null) ...[
                  const SizedBox(height: 12),
                  Hinweis(_fehler!, key: const Key('code-fehler'), art: HinweisArt.fehler),
                ],
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton(
                    key: const Key('code-bestaetigen'),
                    onPressed: _laeuft ? null : _bestaetigen,
                    child: Text(_laeuft ? 'Prüfe …' : 'Dieses Gerät bestätigen'),
                  ),
                ),
              ],
            ]),
          ),
        ),
      );
}
