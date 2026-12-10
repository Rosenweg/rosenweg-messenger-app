// SPDX-License-Identifier: GPL-3.0-or-later
/// Ein SMS/MMS-Gespraech (wie ThreadActivity des Forks): Verlauf mit
/// Anhaengen, Senden mit Zeichenzaehler und SIM-Wahl, Anhaenge mit
/// Bild- und Videoverkleinerung auf das MMS-Limit, Sprachnachricht, Kontakt
/// (vCard), Entwurf, geplante Nachrichten, Mehrfachauswahl, Sprung zur
/// Nachricht (Suche) und die Menues fuer Gespraech und Nachricht.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../sms/sms_dienst.dart';
import '../sms/sms_modell.dart';
import 'chats.dart';
import 'nachricht_aktionen.dart' show textAuswaehlen;
import 'sms_verwaltung.dart';

class SmsGespraechsAnsicht extends StatefulWidget {
  const SmsGespraechsAnsicht({super.key, required this.sms, required this.threadId, this.anhaenge = const [], this.mitKopf = true, this.ziel});
  final SmsDienst sms;
  final int threadId;

  /// Vorgegebene Anhaenge (Teilen, Weiterleiten)
  final List<SmsAnhangDaten> anhaenge;
  final bool mitKopf;

  /// Nachricht, zu der die Ansicht springt (Suche): [SmsNachricht.schluessel].
  final String? ziel;

  @override
  State<SmsGespraechsAnsicht> createState() => _SmsGespraechsAnsichtState();
}

class _SmsGespraechsAnsichtState extends State<SmsGespraechsAnsicht> {
  final _text = TextEditingController();
  final _fokus = FocusNode();
  final _scroll = ScrollController();
  List<SmsNachricht>? _liste;
  late List<SmsAnhangDaten> _anhaenge = [...widget.anhaenge];
  var _laedt = false;
  var _sendet = false;
  Timer? _entwurf;
  int? _spielt;
  StreamSubscription<int>? _ab;

  /// Mehrfachauswahl (cab_thread des Forks): Schluessel der Nachrichten.
  final _auswahl = <String>{};
  final _schluessel = <String, GlobalKey>{};
  String? _leuchten;
  Timer? _leuchtTimer;

  SmsDienst get s => widget.sms;
  int get t => widget.threadId;

  @override
  void initState() {
    super.initState();
    _text.text = s.entwuerfe[t]?.text ?? '';
    _text.addListener(_geaendert);
    s.aenderung.addListener(_laden);
    _ab = s.abgespielt.listen((_) {
      if (mounted) setState(() => _spielt = null);
    });
    unawaited(s.aktiv(t));
    unawaited(_laden(gelesen: true).then((_) {
      if (widget.ziel != null) unawaited(_springen(widget.ziel!));
    }));
  }

  @override
  void dispose() {
    s.aenderung.removeListener(_laden);
    _entwurf?.cancel();
    _leuchtTimer?.cancel();
    unawaited(s.entwurfSetzen(t, _text.text));
    unawaited(s.aktiv(null));
    unawaited(_ab?.cancel());
    if (_spielt != null) unawaited(s.anhalten());
    _text.dispose();
    _fokus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _geaendert() {
    setState(() {});
    _entwurf?.cancel();
    _entwurf = Timer(const Duration(seconds: 1), () => unawaited(s.entwurfSetzen(t, _text.text)));
  }

  Future<void> _laden({bool gelesen = false}) async {
    try {
      final l = await s.nachrichten(t);
      if (!mounted) return;
      setState(() => _liste = l);
      final g = s.gespraech(t);
      if (gelesen || (g != null && g.ungelesen > 0)) await s.gelesen(t);
    } catch (e) {
      if (mounted) zeigeMeldung(context, 'SMS laden: $e');
    }
  }

  GlobalKey _schluesselFuer(String k) => _schluessel.putIfAbsent(k, GlobalKey.new);

  /// Zur Nachricht springen (Suche): fehlt sie, aeltere nachladen; dann
  /// hinscrollen und kurz aufleuchten (wie gespraech.dart).
  Future<bool> _springen(String k) async {
    final l = await s.nachrichtenBis(t, k, schon: _liste);
    if (!mounted) return false;
    if (l == null) {
      zeigeMeldung(context, 'Die Nachricht ist nicht mehr da.');
      return false;
    }
    _leuchtTimer?.cancel();
    setState(() {
      _liste = l;
      _leuchten = k;
    });
    _leuchtTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _leuchten = null);
    });
    await _hinScrollen(l, l.indexWhere((n) => n.schluessel == k));
    return true;
  }

  /// Die Liste baut nur Sichtbares: schrittweise Richtung Ziel springen, bis
  /// seine Blase steht, dann mittig zeigen.
  Future<void> _hinScrollen(List<SmsNachricht> liste, int pos) async {
    if (pos < 0) return;
    final k = liste[pos].schluessel;
    final vorn = s.geplantFuer(t).length;
    final ziel = vorn + liste.length - 1 - pos; // Index in der umgekehrten Liste
    for (var i = 0; i < 60 && mounted; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final c = _schluessel[k]?.currentContext;
      if (c != null && c.mounted) {
        await Scrollable.ensureVisible(c, alignment: 0.5, duration: const Duration(milliseconds: 250));
        return;
      }
      if (!_scroll.hasClients) return;
      var lo = 1 << 30, hi = -1;
      for (var j = 0; j < liste.length; j++) {
        if (_schluessel[liste[j].schluessel]?.currentContext != null) {
          final x = vorn + liste.length - 1 - j;
          lo = min(lo, x);
          hi = max(hi, x);
        }
      }
      final p = _scroll.position;
      final schritt = hi < 0 ? p.viewportDimension : (ziel < lo ? ziel - lo : ziel - hi) * max(30.0, p.viewportDimension / (hi - lo + 1));
      final neu = (p.pixels + schritt).clamp(p.minScrollExtent, p.maxScrollExtent).toDouble();
      if (neu == p.pixels) return;
      _scroll.jumpTo(neu);
    }
  }

  // --- Mehrfachauswahl ---

  void _waehlen(SmsNachricht n) => setState(() {
        if (!_auswahl.remove(n.schluessel)) _auswahl.add(n.schluessel);
      });

  List<SmsNachricht> get _gewaehlt => [for (final n in _liste ?? const <SmsNachricht>[]) if (_auswahl.contains(n.schluessel)) n];

  /// Aktion der Auswahlleiste fuer alle gewaehlten Nachrichten.
  Future<void> _mehrere(String w) async {
    final l = _gewaehlt;
    final g = _g;
    switch (w) {
      case 'alle':
        setState(() => _auswahl.addAll([for (final n in _liste ?? const <SmsNachricht>[]) n.schluessel]));
      case 'kopieren':
        await Clipboard.setData(ClipboardData(text: smsAlsText(s, g, l)));
        if (mounted) zeigeMeldung(context, l.length == 1 ? 'Kopiert.' : '${l.length} Nachrichten kopiert.');
        setState(_auswahl.clear);
      case 'teilen':
        await s.teilenText(smsAlsText(s, g, l));
        setState(_auswahl.clear);
      case 'speichern':
        for (final n in l) {
          for (final a in n.anhaenge) {
            final b = await s.teilLesen(a.teil);
            if (b != null && mounted) await dateiSpeichern(context, DateiDaten(name: a.name.isEmpty ? 'anhang' : a.name, bytes: b, typ: a.typ));
          }
        }
      case 'loeschen':
        final ja = await bestaetigen(context, l.length == 1 ? 'Nachricht löschen?' : '${l.length} Nachrichten löschen?',
            text: s.einstellungen.papierkorb ? 'Sie kommen in den Papierkorb.' : 'Sie werden endgültig gelöscht.');
        if (ja) {
          await s.nachrichtenLoeschen(t, l);
          if (mounted) setState(_auswahl.clear);
        }
    }
  }

  Future<void> _aeltere() async {
    final l = _liste;
    if (l == null || l.isEmpty || _laedt) return;
    setState(() => _laedt = true);
    try {
      final alt = await s.nachrichten(t, vor: l.first.datum);
      if (mounted) setState(() => _liste = [...alt, ...l]);
    } finally {
      if (mounted) setState(() => _laedt = false);
    }
  }

  SmsGespraech? get _g => s.gespraech(t);
  List<String> get _adressen => _g?.adressen ?? const [];

  int? get _sim {
    final w = s.simJeGespraech[t];
    if (w != null && s.sims.any((x) => x.id == w)) return w;
    return null;
  }

  String _ausgehend() => s.einstellungen.einfacheZeichen ? einfacheZeichen(_text.text) : _text.text;

  Future<void> _senden() async {
    final text = _text.text.trim();
    if ((text.isEmpty && _anhaenge.isEmpty) || _sendet) return;
    if (_adressen.isEmpty) return;
    if (!await _gruppeGeklaert()) return;
    setState(() => _sendet = true);
    try {
      await s.senden(_adressen, text, sim: _sim, anhaenge: _anhaenge);
      _text.clear();
      _anhaenge = [];
      await s.entwurfSetzen(t, '');
    } catch (e) {
      if (mounted) zeigeMeldung(context, 'Nicht gesendet: $e');
    } finally {
      if (mounted) setState(() => _sendet = false);
    }
  }

  Future<void> _planen() async {
    final text = _text.text.trim();
    if (text.isEmpty && _anhaenge.isEmpty) {
      zeigeMeldung(context, 'Zuerst eine Nachricht schreiben.');
      return;
    }
    if (!await _gruppeGeklaert()) return;
    if (!mounted) return;
    final z = await zeitWaehlen(context);
    if (z == null) return;
    await s.planen(threadId: t, adressen: _adressen, text: text, zeit: z, sim: _sim, anhaenge: _anhaenge);
    _text.clear();
    setState(() => _anhaenge = []);
    await s.entwurfSetzen(t, '');
  }

  /// Erster Versand an mehrere: Gruppen-MMS oder einzelne SMS fragen
  /// (GroupMessageSendDialog des Forks); false = abgebrochen.
  Future<bool> _gruppeGeklaert() async {
    if (_adressen.length < 2 || s.einstellungen.gruppenMmsEntschieden) return true;
    final w = await gruppenAbfrage(context);
    if (w == null) return false;
    await s.einstellungSetzen('gruppenMms', w);
    return true;
  }

  /// Sprachnachricht aufnehmen und anhaengen.
  Future<void> _sprachnachricht() async {
    final a = await sprachnachrichtAufnehmen(context, s);
    if (a != null && mounted) setState(() => _anhaenge.add(a));
  }

  /// Kontakt waehlen und als vCard anhaengen.
  Future<void> _kontakt() async {
    final k = await kontaktWaehlen(context, s);
    if (k == null || !mounted) return;
    setState(() => _anhaenge.add((name: vcardName(k), typ: 'text/x-vcard', bytes: Uint8List.fromList(utf8.encode(vcardSchreiben(k))))));
  }

  Future<void> _anhang({bool foto = false}) async {
    List<DateiDaten> l;
    if (foto) {
      final f = await fotoAufnehmen(context);
      l = f == null ? const [] : [f];
    } else {
      l = await dateienWaehlen(context, mehrere: true);
    }
    for (final d in l) {
      final gross = d.typ.startsWith('video/') && s.einstellungen.mmsGrenze >= 0 && d.bytes.length > s.einstellungen.mmsGrenze;
      if (gross && mounted) zeigeMeldung(context, '„${d.name}“ wird verkleinert …');
      final a = await mmsTauglich(d, s.einstellungen.mmsGrenze, video: s.videoVerkleinern);
      if (!mounted) return;
      if (a == null) {
        zeigeMeldung(context, '„${d.name}“ ist zu gross für eine MMS (${mmsGrenzen[s.einstellungen.mmsGrenze]}).');
        continue;
      }
      setState(() => _anhaenge.add(a));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final g = _g;
          final liste = _liste;
          final geplant = s.geplantFuer(t);
          final antwortbar = g != null && !g.adressen.every(istKurznummerMitBuchstaben);
          return Column(children: [
            if (_auswahl.isNotEmpty)
              SmsAuswahlLeiste(
                anzahl: _auswahl.length,
                alle: _auswahl.length < (liste?.length ?? 0),
                text: _gewaehlt.any((n) => n.text.isNotEmpty),
                anhaenge: _gewaehlt.any((n) => n.anhaenge.isNotEmpty),
                aktion: _mehrere,
                zu: () => setState(_auswahl.clear),
              )
            else if (widget.mitKopf && g != null) ...[SmsKopf(sms: s, gespraech: g), const Divider(height: 1)],
            Expanded(
              child: liste == null
                  ? const LadeAnzeige(text: 'SMS werden geladen …')
                  : liste.isEmpty && geplant.isEmpty
                      ? const Center(child: Text('Noch keine Nachrichten.'))
                      : ListView.builder(
                          controller: _scroll,
                          reverse: true,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          itemCount: liste.length + geplant.length + 1,
                          itemBuilder: (context, i) {
                            if (i < geplant.length) {
                              return GeplantBlase(sms: s, geplant: geplant[geplant.length - 1 - i]);
                            }
                            final j = i - geplant.length;
                            if (j == liste.length) {
                              return liste.length < 300
                                  ? const SizedBox(height: 4)
                                  : Center(
                                      child: TextButton(onPressed: _laedt ? null : _aeltere, child: Text(_laedt ? 'Lädt …' : 'Ältere laden')),
                                    );
                            }
                            final n = liste[liste.length - 1 - j];
                            final vorher = liste.length - 2 - j >= 0 ? liste[liste.length - 2 - j] : null;
                            final tag = vorher == null || !_gleicherTag(vorher.datum, n.datum);
                            return Column(children: [
                              if (tag) _TagZeile(n.datum),
                              SmsBlase(
                                key: _schluesselFuer(n.schluessel),
                                sms: s,
                                gespraech: g,
                                nachricht: n,
                                gewaehlt: _auswahl.contains(n.schluessel),
                                leuchten: _leuchten == n.schluessel,
                                tippen: _auswahl.isEmpty ? null : () => _waehlen(n),
                                spielt: _spielt,
                                abspielen: (teil) async {
                                  if (_spielt == teil) {
                                    await s.anhalten();
                                    setState(() => _spielt = null);
                                  } else {
                                    await s.abspielen(teil);
                                    setState(() => _spielt = teil);
                                  }
                                },
                                menue: () => _auswahl.isNotEmpty ? _waehlen(n) : nachrichtMenue(context, s, g, n, auswaehlen: () => _waehlen(n)),
                              ),
                            ]);
                          },
                        ),
            ),
            if (!antwortbar && g != null)
              // Tipp erklaert warum (InvalidNumberDialog des Forks)
              InkWell(
                key: const Key('sms-nicht-antwortbar'),
                onTap: () => ungueltigeNummerZeigen(context, kurznummerHinweis),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Flexible(
                      child: Text('Auf diesen Absender kann man nicht antworten.',
                          textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    ),
                    const SizedBox(width: 6),
                    Icon(Icons.info_outline, size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant, semanticLabel: 'Mehr dazu'),
                  ]),
                ),
              )
            else
              _eingabe(context),
          ]);
        },
      );

  static bool _gleicherTag(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  Widget _eingabe(BuildContext context) {
    final f = Theme.of(context).colorScheme;
    final e = s.einstellungen;
    final laenge = smsLaenge(_ausgehend());
    final zeigeZaehler = e.zeichenzaehler && _text.text.isNotEmpty;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_anhaenge.isNotEmpty)
            SizedBox(
              height: 64,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (var i = 0; i < _anhaenge.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InputChip(
                      avatar: Icon(_anhangSymbol(_anhaenge[i].typ)),
                      label: Text('${_anhaenge[i].name} (${(_anhaenge[i].bytes.length / 1024).ceil()} KB)'),
                      onDeleted: () => setState(() => _anhaenge.removeAt(i)),
                    ),
                  ),
              ]),
            ),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            PopupMenuButton<String>(
              tooltip: 'Anhang',
              icon: const Icon(Icons.attach_file),
              onSelected: (w) => switch (w) {
                'foto' => _anhang(foto: true),
                'planen' => _planen(),
                'ton' => _sprachnachricht(),
                'kontakt' => _kontakt(),
                _ => _anhang(),
              },
              itemBuilder: (_) => [
                if (kameraFuerFotos) const PopupMenuItem(value: 'foto', child: ListTile(leading: Icon(Icons.photo_camera_outlined), title: Text('Foto'))),
                const PopupMenuItem(value: 'datei', child: ListTile(leading: Icon(Icons.image_outlined), title: Text('Bild, Video oder Datei'))),
                const PopupMenuItem(value: 'ton', child: ListTile(leading: Icon(Icons.mic_none), title: Text('Sprachnachricht'))),
                const PopupMenuItem(value: 'kontakt', child: ListTile(leading: Icon(Icons.contact_page_outlined), title: Text('Kontakt'))),
                const PopupMenuItem(value: 'planen', child: ListTile(leading: Icon(Icons.schedule_send_outlined), title: Text('Später senden …'))),
              ],
            ),
            if (s.sims.length > 1)
              PopupMenuButton<int>(
                tooltip: 'SIM wählen',
                icon: Badge(
                  label: Text('${s.sims.where((x) => x.id == _sim).firstOrNull?.platz ?? s.sims.first.platz}'),
                  child: const Icon(Icons.sim_card_outlined),
                ),
                onSelected: (id) => s.simSetzen(t, id),
                itemBuilder: (_) => [for (final x in s.sims) PopupMenuItem(value: x.id, child: Text(x.anzeige))],
              ),
            Expanded(
              child: Focus(
                onKeyEvent: (_, ev) {
                  final enter = ev is KeyDownEvent && ev.logicalKey == LogicalKeyboardKey.enter && !HardwareKeyboard.instance.isShiftPressed;
                  // Tastatur am Computer: Enter sendet immer; am Telefon nach Einstellung
                  if (enter && (e.enterSendet || Fensterklasse.von(context).istBreit)) {
                    unawaited(_senden());
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TextField(
                  key: const Key('sms-eingabe'),
                  controller: _text,
                  focusNode: _fokus,
                  minLines: 1,
                  maxLines: 6,
                  keyboardType: TextInputType.multiline,
                  textInputAction: e.enterSendet ? TextInputAction.send : TextInputAction.newline,
                  onSubmitted: e.enterSendet ? (_) => _senden() : null,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: 'SMS',
                    border: const OutlineInputBorder(),
                    isDense: true,
                    counterText: zeigeZaehler ? '${laenge.uebrig}/${laenge.teile}' : null,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filled(
              key: const Key('sms-senden'),
              tooltip: 'Senden',
              onPressed: _sendet ? null : _senden,
              icon: _sendet ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send),
              color: f.onPrimary,
            ),
          ]),
        ]),
      ),
    );
  }
}

IconData _anhangSymbol(String typ) => typ.startsWith('image/')
    ? Icons.image_outlined
    : typ.startsWith('video/')
        ? Icons.movie_outlined
        : typ.startsWith('audio/')
            ? Icons.mic_none
            : typ.contains('vcard')
                ? Icons.contact_page_outlined
                : Icons.attach_file;

/// Mehrere SMS als Text (Kopieren, Teilen): `[10.12.2026 14:05] Name: Text`.
String smsAlsText(SmsDienst sms, SmsGespraech? g, Iterable<SmsNachricht> l) => [
      for (final n in l)
        if (n.text.isNotEmpty) '[${datumZeit(n.datum)}] ${n.eingehend ? _absenderName(g, n) : 'Du'}: ${n.text}',
    ].join('\n');

String _absenderName(SmsGespraech? g, SmsNachricht n) {
  if (g == null) return n.adresse;
  final i = g.adressen.indexWhere((a) => gleicheNummer(a, n.adresse));
  return i >= 0 ? g.anzeige(i) : n.adresse;
}

/// Leiste der Mehrfachauswahl im Gespraech (cab_thread des Forks).
class SmsAuswahlLeiste extends StatelessWidget {
  const SmsAuswahlLeiste({super.key, required this.anzahl, required this.alle, required this.text, required this.anhaenge, required this.aktion, required this.zu});
  final int anzahl;
  final bool alle;
  final bool text;
  final bool anhaenge;
  final void Function(String w) aktion;
  final VoidCallback zu;

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(children: [
            IconButton(tooltip: 'Auswahl beenden', onPressed: zu, icon: const Icon(Icons.close)),
            Expanded(child: Text('$anzahl ausgewählt', key: const Key('sms-auswahl-zahl'), style: Theme.of(context).textTheme.titleMedium)),
            if (alle) IconButton(tooltip: 'Alle auswählen', onPressed: () => aktion('alle'), icon: const Icon(Icons.select_all)),
            if (text) IconButton(tooltip: 'Kopieren', onPressed: () => aktion('kopieren'), icon: const Icon(Icons.copy)),
            if (text) IconButton(tooltip: 'Teilen', onPressed: () => aktion('teilen'), icon: const Icon(Icons.share_outlined)),
            if (anhaenge) IconButton(tooltip: 'Anhänge speichern', onPressed: () => aktion('speichern'), icon: const Icon(Icons.download_outlined)),
            IconButton(tooltip: 'Löschen', onPressed: () => aktion('loeschen'), icon: const Icon(Icons.delete_outline)),
          ]),
        ),
      );
}

/// Gruppen-MMS oder einzelne SMS (GroupMessageSendDialog des Forks); null = abgebrochen.
Future<bool?> gruppenAbfrage(BuildContext context) => showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Nachricht an mehrere'),
        content: const Text('Eine Gruppen-MMS hält alle Antworten in einem Gespräch, der Anbieter kann dafür aber etwas verlangen. '
            'Einzeln senden schickt jeder Person eine eigene SMS. Das lässt sich später in den Einstellungen ändern.'),
        actions: [
          TextButton(key: const Key('gruppe-einzeln'), onPressed: () => Navigator.pop(c, false), child: const Text('Einzeln senden')),
          FilledButton(key: const Key('gruppe-mms'), onPressed: () => Navigator.pop(c, true), child: const Text('Gruppen-MMS')),
        ],
      ),
    );

/// Hinweis zu einer Nummer, auf die man nicht senden kann (InvalidNumberDialog des Forks).
Future<void> ungueltigeNummerZeigen(BuildContext context, String text) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Ungültige Nummer'),
        content: Text(text),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ),
    );

/// Sprachnachricht aufnehmen (Kotlin Aufnahme.kt): Fenster mit laufender Zeit,
/// "Anhängen" beendet, "Verwerfen" bricht ab. Die MMS-Grenze beendet von selbst.
Future<SmsAnhangDaten?> sprachnachrichtAufnehmen(BuildContext context, SmsDienst sms) async {
  bool ok;
  try {
    ok = await sms.aufnahmeStarten();
  } catch (e) {
    if (context.mounted) zeigeMeldung(context, 'Aufnahme geht nicht: $e', fehler: true);
    return null;
  }
  if (!context.mounted) return null;
  if (!ok) {
    zeigeMeldung(context, 'Ohne Zugriff auf das Mikrofon gibt es keine Sprachnachricht.');
    return null;
  }
  final start = DateTime.now();
  final fertig = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (c) => _AufnahmeFenster(sms: sms, start: start),
  );
  if (fertig != true) {
    await sms.aufnahmeVerwerfen();
    return null;
  }
  final a = await sms.aufnahmeBeenden();
  if (a == null && context.mounted) zeigeMeldung(context, 'Die Aufnahme ist leer.');
  return a;
}

class _AufnahmeFenster extends StatefulWidget {
  const _AufnahmeFenster({required this.sms, required this.start});
  final SmsDienst sms;
  final DateTime start;
  @override
  State<_AufnahmeFenster> createState() => _AufnahmeFensterState();
}

class _AufnahmeFensterState extends State<_AufnahmeFenster> {
  late final Timer _uhr;
  StreamSubscription<void>? _voll;
  var _istVoll = false;

  @override
  void initState() {
    super.initState();
    _uhr = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted && !_istVoll) setState(() {});
    });
    _voll = widget.sms.aufnahmeVoll.listen((_) {
      if (mounted) setState(() => _istVoll = true);
    });
  }

  @override
  void dispose() {
    _uhr.cancel();
    unawaited(_voll?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = DateTime.now().difference(widget.start);
    final zeit = '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
    return AlertDialog(
      title: const Text('Sprachnachricht'),
      content: Row(children: [
        Icon(_istVoll ? Icons.mic_off : Icons.mic, color: _istVoll ? null : Theme.of(context).colorScheme.error),
        const SizedBox(width: 12),
        Expanded(child: Text(_istVoll ? 'MMS-Grösse erreicht, Aufnahme beendet.' : 'Aufnahme läuft $zeit')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Verwerfen')),
        FilledButton(key: const Key('aufnahme-fertig'), onPressed: () => Navigator.pop(context, true), child: const Text('Anhängen')),
      ],
    );
  }
}

/// Kontakt fuer die vCard waehlen (Kontakte von Android, mit Suche).
Future<SmsKontakt?> kontaktWaehlen(BuildContext context, SmsDienst sms) async {
  List<SmsKontakt> l;
  try {
    l = await sms.kontakte();
  } catch (_) {
    l = const [];
  }
  if (!context.mounted) return null;
  if (l.isEmpty) {
    zeigeMeldung(context, 'Keine Kontakte (oder kein Zugriff darauf).');
    return null;
  }
  final q = ValueNotifier('');
  final w = await showDialog<SmsKontakt>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Kontakt senden'),
      content: SizedBox(
        width: 420,
        height: 480,
        child: Column(children: [
          TextField(
            autofocus: true,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Name oder Nummer', isDense: true),
            onChanged: (t) => q.value = t.trim().toLowerCase(),
          ),
          Expanded(
            child: ValueListenableBuilder<String>(
              valueListenable: q,
              builder: (c, s, _) {
                final t = [for (final k in l) if (s.isEmpty || k.name.toLowerCase().contains(s) || k.nummern.any((n) => n.contains(s))) k];
                return ListView.builder(
                  itemCount: t.length,
                  itemBuilder: (c, i) => ListTile(
                    leading: SmsBild(titel: t[i].name, sms: sms, nummer: t[i].nummern.firstOrNull),
                    title: Text(t[i].name),
                    subtitle: Text(t[i].nummern.join(', ')),
                    onTap: () => Navigator.pop(c, t[i]),
                  ),
                );
              },
            ),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Abbrechen'))],
    ),
  );
  q.dispose();
  return w;
}

class _TagZeile extends StatelessWidget {
  const _TagZeile(this.z);
  final DateTime z;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Text('${z.day}.${z.month}.${z.year}', style: Theme.of(context).textTheme.labelSmall),
        ),
      );
}

/// Bilder: bis zum Limit verkleinern (kleinere Kante, weniger Qualitaet);
/// Videos mit [video] (Android neu kodiert, VideoVerkleinern.kt) als MP4;
/// andere Dateien nur, wenn sie passen. null = zu gross.
Future<SmsAnhangDaten?> mmsTauglich(DateiDaten d, int grenze, {Future<Uint8List?> Function(Uint8List bytes, int grenze)? video}) async {
  if (grenze < 0 || d.bytes.length <= grenze) return (name: d.name, typ: d.typ, bytes: d.bytes);
  if (d.typ.startsWith('video/')) {
    final b = video == null ? null : await video(d.bytes, grenze);
    if (b == null || b.length > grenze) return null;
    final punkt = d.name.lastIndexOf('.');
    return (name: '${punkt > 0 ? d.name.substring(0, punkt) : d.name}.mp4', typ: 'video/mp4', bytes: b);
  }
  if (!d.typ.startsWith('image/') || d.typ == 'image/gif') return null;
  for (final (kante, q) in const [(1600, 80), (1280, 75), (1024, 70), (800, 65), (640, 60), (480, 50), (320, 45)]) {
    final v = await bildVerkleinern(d, maxKante: kante, qualitaet: q);
    if (v.bytes.length <= grenze) return (name: v.name, typ: v.typ, bytes: v.bytes);
  }
  return null;
}

/// Datum und Zeit fuer "Später senden" (mindestens eine Minute in der Zukunft).
Future<DateTime?> zeitWaehlen(BuildContext context, {DateTime? start}) async {
  final jetzt = DateTime.now();
  final anfang = start ?? jetzt.add(const Duration(hours: 1));
  final tag = await showDatePicker(context: context, initialDate: anfang, firstDate: jetzt, lastDate: jetzt.add(const Duration(days: 365 * 2)));
  if (tag == null || !context.mounted) return null;
  final uhr = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(anfang));
  if (uhr == null) return null;
  final z = DateTime(tag.year, tag.month, tag.day, uhr.hour, uhr.minute);
  if (z.isBefore(DateTime.now().add(const Duration(minutes: 1)))) {
    if (context.mounted) zeigeMeldung(context, 'Die Zeit muss in der Zukunft liegen.');
    return null;
  }
  return z;
}

String uhrzeit(DateTime z) => '${z.hour.toString().padLeft(2, '0')}:${z.minute.toString().padLeft(2, '0')}';
String datumZeit(DateTime z) => '${z.day}.${z.month}.${z.year} ${uhrzeit(z)}';

/// Kopf des Gespraechs (breit: neben der Liste) mit dem Menue des Gespraechs.
class SmsKopf extends StatelessWidget {
  const SmsKopf({super.key, required this.sms, required this.gespraech});
  final SmsDienst sms;
  final SmsGespraech gespraech;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Row(children: [
          SmsBild(titel: sms.titel(gespraech), gruppe: gespraech.istGruppe, radius: 18, sms: sms, nummer: gespraech.adressen.firstOrNull),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(sms.titel(gespraech), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
              Text(gespraech.adressen.join(', '), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
          if (!gespraech.istGruppe)
            IconButton(tooltip: 'Anrufen', icon: const Icon(Icons.call_outlined), onPressed: () => sms.waehlen(gespraech.adressen.first)),
          GespraechMenueKnopf(sms: sms, gespraech: gespraech, imGespraech: true),
        ]),
      );
}

/// Rundes Bild eines SMS-Gespraechs: Kontaktfoto (mit [sms] und [nummer],
/// Baustein RundBild aus bilder.dart), sonst Initialen; Gruppen ein Symbol.
class SmsBild extends StatelessWidget {
  const SmsBild({super.key, required this.titel, this.gruppe = false, this.radius = 22, this.sms, this.nummer});
  final String titel;
  final bool gruppe;
  final double radius;
  final SmsDienst? sms;
  final String? nummer;

  @override
  Widget build(BuildContext context) {
    if (gruppe) {
      final f = Theme.of(context).colorScheme;
      return CircleAvatar(radius: radius, backgroundColor: f.secondaryContainer, child: Icon(Icons.group_outlined, color: f.onSecondaryContainer));
    }
    final nur = RegExp(r'^[+\d\s\-()]+$').hasMatch(titel);
    final ini = CircleAvatar(
      radius: radius,
      backgroundColor: farbeFuer(titel),
      child: nur ? const Icon(Icons.person_outline, color: Colors.white) : Text(initialen(titel), style: const TextStyle(color: Colors.white)),
    );
    final s = sms, nr = nummer;
    if (s == null || nr == null || nr.isEmpty) return ini;
    return FutureBuilder<Uint8List?>(
      future: s.kontaktFoto(nr),
      builder: (context, sn) {
        final b = sn.data;
        return b == null ? ini : RundBild(key: const Key('sms-kontaktfoto'), bild: MemoryImage(b), ersatz: ini, radius: radius);
      },
    );
  }
}

/// Eine SMS/MMS in der Blase: Absender (Gruppe), Anhaenge, Text, Zeit, Status.
class SmsBlase extends StatelessWidget {
  const SmsBlase({
    super.key,
    required this.sms,
    required this.gespraech,
    required this.nachricht,
    required this.menue,
    this.spielt,
    this.abspielen,
    this.gewaehlt = false,
    this.leuchten = false,
    this.tippen,
  });
  final SmsDienst sms;
  final SmsGespraech? gespraech;
  final SmsNachricht nachricht;
  final VoidCallback menue;
  final int? spielt;
  final void Function(int teil)? abspielen;

  /// In der Mehrfachauswahl markiert.
  final bool gewaehlt;

  /// Kurz hervorgehoben (Sprung aus der Suche).
  final bool leuchten;

  /// Tipp waehrend der Mehrfachauswahl.
  final VoidCallback? tippen;

  @override
  Widget build(BuildContext context) {
    final n = nachricht;
    final f = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final mein = !n.eingehend;
    final grund = n.fehlgeschlagen ? f.errorContainer : (mein ? f.primaryContainer : f.surfaceContainerHigh);
    final vorder = n.fehlgeschlagen ? f.onErrorContainer : (mein ? f.onPrimaryContainer : f.onSurface);
    String? absender;
    if (!mein && (gespraech?.istGruppe ?? false)) {
      final g = gespraech!;
      final i = g.adressen.indexWhere((a) => gleicheNummer(a, n.adresse));
      absender = i >= 0 ? g.anzeige(i) : n.adresse;
    }
    final blase = Align(
      alignment: mein ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: GestureDetector(
            onLongPress: tippen ?? menue,
            onSecondaryTap: tippen ?? menue,
            onTap: tippen ?? (n.fehlgeschlagen ? menue : null),
            child: Material(
              color: grund,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 7, 12, 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  if (absender != null) Text(absender, style: tt.labelMedium?.copyWith(color: farbeFuer(absender), fontWeight: FontWeight.w700)),
                  if (n.betreff.isNotEmpty) Text(n.betreff, style: tt.labelLarge?.copyWith(color: vorder, fontWeight: FontWeight.w700)),
                  for (final a in n.anhaenge)
                    SmsAnhangAnzeige(sms: sms, anhang: a, farbe: vorder, spielt: spielt == a.teil, abspielen: abspielen),
                  if (n.text.isNotEmpty) Text(n.text, style: tt.bodyMedium?.copyWith(color: vorder)),
                  if (sms.fehlerText(n) case final grund?)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(grund, key: const Key('sms-sendefehler'), style: tt.labelSmall?.copyWith(color: vorder)),
                    ),
                  const SizedBox(height: 2),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    if (n.mms) Text('MMS · ', style: tt.labelSmall?.copyWith(color: vorder.withValues(alpha: 0.6))),
                    if (sms.sims.length > 1 && n.sim >= 0)
                      Text('SIM ${sms.sims.where((x) => x.id == n.sim).firstOrNull?.platz ?? '?'} · ',
                          style: tt.labelSmall?.copyWith(color: vorder.withValues(alpha: 0.6))),
                    Text(uhrzeit(n.datum), style: tt.labelSmall?.copyWith(color: vorder.withValues(alpha: 0.6))),
                    if (mein) ...[const SizedBox(width: 4), _Status(n, vorder.withValues(alpha: 0.7))],
                  ]),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
    if (!gewaehlt && !leuchten) return blase;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      decoration: BoxDecoration(
        color: (gewaehlt ? f.primary : f.tertiary).withValues(alpha: gewaehlt ? 0.18 : 0.25),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(children: [
        if (gewaehlt) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.check_circle, size: 20, color: f.primary, semanticLabel: 'Ausgewählt')),
        Expanded(child: blase),
      ]),
    );
  }
}

class _Status extends StatelessWidget {
  const _Status(this.n, this.farbe);
  final SmsNachricht n;
  final Color farbe;
  @override
  Widget build(BuildContext context) {
    final (symbol, text) = n.fehlgeschlagen
        ? (Icons.error_outline, 'Nicht gesendet – antippen')
        : n.unterwegs
            ? (Icons.schedule, 'Wird gesendet')
            : n.zugestellt
                ? (Icons.done_all, 'Zugestellt')
                : (Icons.done, 'Gesendet');
    return Tooltip(message: text, child: Icon(symbol, size: 15, color: farbe, semanticLabel: text));
  }
}

/// Anhang einer MMS: Bild, Sprachnachricht, Kontakt (vCard), sonst Datei.
class SmsAnhangAnzeige extends StatelessWidget {
  const SmsAnhangAnzeige({super.key, required this.sms, required this.anhang, required this.farbe, this.spielt = false, this.abspielen});
  final SmsDienst sms;
  final SmsAnhang anhang;
  final Color farbe;
  final bool spielt;
  final void Function(int teil)? abspielen;

  Future<DateiDaten?> _datei() async {
    final b = await sms.teilLesen(anhang.teil);
    if (b == null) return null;
    return DateiDaten(name: anhang.name.isEmpty ? 'anhang' : anhang.name, bytes: b, typ: anhang.typ);
  }

  @override
  Widget build(BuildContext context) {
    final a = anhang;
    if (a.istBild) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: FutureBuilder<Uint8List?>(
          future: sms.teilLesen(a.teil),
          builder: (context, sn) {
            if (!sn.hasData) {
              return SizedBox(
                width: 200,
                height: 140,
                child: Center(child: sn.connectionState == ConnectionState.done ? Text('🖼️', style: TextStyle(color: farbe)) : const CircularProgressIndicator(strokeWidth: 2)),
              );
            }
            return GestureDetector(
              onTap: () => bildZeigen(context, sn.data!, titel: a.name.isEmpty ? 'Bild' : a.name),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 300, maxHeight: 300),
                  child: Image.memory(sn.data!, fit: BoxFit.cover, errorBuilder: (_, _, _) => Text('🖼️ Bild nicht lesbar', style: TextStyle(color: farbe))),
                ),
              ),
            );
          },
        ),
      );
    }
    final (symbol, titel, tap) = a.istTon
        ? (spielt ? Icons.stop_circle_outlined : Icons.play_circle_outline, 'Sprachnachricht', () => abspielen?.call(a.teil))
        : a.istVcard
            ? (Icons.contact_page_outlined, 'Kontakt ansehen', () => _vcard(context))
            : (a.istVideo ? Icons.movie_outlined : Icons.insert_drive_file_outlined, a.name.isEmpty ? a.typ : a.name, () => _oeffnen(context));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: tap,
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(border: Border.all(color: farbe.withValues(alpha: 0.25)), borderRadius: BorderRadius.circular(10)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(symbol, color: farbe),
            const SizedBox(width: 8),
            Flexible(child: Text(titel, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: farbe, fontWeight: FontWeight.w600))),
          ]),
        ),
      ),
    );
  }

  Future<void> _oeffnen(BuildContext context) async {
    final d = await _datei();
    if (d != null && context.mounted) await dateiOeffnen(context, d);
  }

  Future<void> _vcard(BuildContext context) async {
    final d = await _datei();
    if (d == null || !context.mounted) return;
    final karten = vcardLesen(utf8.decode(d.bytes, allowMalformed: true));
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Kontakt'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final k in karten) ...[
              Text(k.name, style: Theme.of(c).textTheme.titleMedium),
              if (k.firma.isNotEmpty) Text(k.firma),
              for (final nr in k.telefon)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.phone_outlined),
                  title: Text(nr),
                  trailing: IconButton(tooltip: 'Zum Kontakt hinzufügen', icon: const Icon(Icons.person_add_alt), onPressed: () => sms.kontaktHinzufuegen(nr)),
                  onTap: () => sms.waehlen(nr),
                ),
              for (final m in k.mail) ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.mail_outline), title: Text(m)),
              const SizedBox(height: 8),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => dateiOeffnen(c, d), child: const Text('Öffnen')),
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Schliessen')),
        ],
      ),
    );
  }
}

/// Geplante Nachricht im Verlauf (gestrichelt, mit Uhr).
class GeplantBlase extends StatelessWidget {
  const GeplantBlase({super.key, required this.sms, required this.geplant});
  final SmsDienst sms;
  final GeplanteSms geplant;

  @override
  Widget build(BuildContext context) {
    final f = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => geplantMenue(context, sms, geplant),
          onLongPress: () => geplantMenue(context, sms, geplant),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 560),
            padding: const EdgeInsets.fromLTRB(12, 7, 12, 6),
            decoration: BoxDecoration(border: Border.all(color: f.primary), borderRadius: BorderRadius.circular(14)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
              if (geplant.anhaenge.isNotEmpty) Text('📎 ${geplant.anhaenge.join(', ')}'),
              if (geplant.text.isNotEmpty) Text(geplant.text),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.schedule_send_outlined, size: 15, color: f.primary),
                const SizedBox(width: 4),
                Text('geplant ${datumZeit(geplant.zeit)}', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: f.primary)),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

Future<void> geplantMenue(BuildContext context, SmsDienst sms, GeplanteSms g) async {
  final w = await showModalBottomSheet<String>(
    context: context,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.send), title: const Text('Jetzt senden'), onTap: () => Navigator.pop(c, 'jetzt')),
        ListTile(leading: const Icon(Icons.edit_calendar_outlined), title: const Text('Zeit ändern'), onTap: () => Navigator.pop(c, 'zeit')),
        ListTile(leading: const Icon(Icons.delete_outline), title: const Text('Löschen'), onTap: () => Navigator.pop(c, 'weg')),
      ]),
    ),
  );
  if (!context.mounted) return;
  switch (w) {
    case 'jetzt':
      await sms.planJetzt(g.id);
    case 'zeit':
      final z = await zeitWaehlen(context, start: g.zeit);
      if (z != null) {
        // gleiche ID: Anhaenge bleiben in der Datei, Kotlin stellt den Wecker neu
        await sms.planen(id: g.id, threadId: g.threadId, adressen: g.adressen, text: g.text, zeit: z, sim: g.sim < 0 ? null : g.sim);
      }
    case 'weg':
      await sms.planLoeschen(g.id);
  }
}

/// Menue einer Nachricht: Kopieren, Text auswählen, Teilen, Weiterleiten,
/// Speichern, Details, Erneut senden, Löschen (wie cab_thread des Forks).
Future<void> nachrichtMenue(BuildContext context, SmsDienst sms, SmsGespraech? g, SmsNachricht n, {VoidCallback? auswaehlen}) async {
  final w = await showModalBottomSheet<String>(
    context: context,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (n.fehlgeschlagen) ListTile(leading: const Icon(Icons.refresh), title: const Text('Erneut senden'), onTap: () => Navigator.pop(c, 'erneut')),
          if (n.text.isNotEmpty) ...[
            ListTile(leading: const Icon(Icons.copy), title: const Text('Kopieren'), onTap: () => Navigator.pop(c, 'kopieren')),
            ListTile(leading: const Icon(Icons.text_fields), title: const Text('Text auswählen'), onTap: () => Navigator.pop(c, 'auswaehlen')),
            ListTile(leading: const Icon(Icons.share_outlined), title: const Text('Teilen'), onTap: () => Navigator.pop(c, 'teilen')),
          ],
          ListTile(leading: const Icon(Icons.forward_outlined), title: const Text('Weiterleiten'), onTap: () => Navigator.pop(c, 'weiter')),
          if (n.anhaenge.isNotEmpty) ListTile(leading: const Icon(Icons.download_outlined), title: const Text('Anhang speichern'), onTap: () => Navigator.pop(c, 'speichern')),
          if (auswaehlen != null)
            ListTile(key: const Key('sms-menue-mehrere'), leading: const Icon(Icons.checklist), title: const Text('Auswählen'), onTap: () => Navigator.pop(c, 'mehrere')),
          ListTile(leading: const Icon(Icons.info_outline), title: const Text('Eigenschaften'), onTap: () => Navigator.pop(c, 'details')),
          ListTile(leading: const Icon(Icons.delete_outline), title: const Text('Löschen'), onTap: () => Navigator.pop(c, 'loeschen')),
        ]),
      ),
    ),
  );
  if (!context.mounted || w == null) return;
  switch (w) {
    case 'erneut':
      if (g != null) await sms.senden(g.adressen, n.text, sim: n.sim >= 0 ? n.sim : null, alt: n);
    case 'kopieren':
      await Clipboard.setData(ClipboardData(text: n.text));
      if (context.mounted) zeigeMeldung(context, 'Kopiert.');
    case 'auswaehlen':
      await textAuswaehlen(context, n.text);
    case 'teilen':
      await sms.teilenText(n.text);
    case 'weiter':
      final anh = <SmsAnhangDaten>[];
      for (final a in n.anhaenge) {
        final b = await sms.teilLesen(a.teil);
        if (b != null) anh.add((name: a.name.isEmpty ? 'anhang' : a.name, typ: a.typ, bytes: b));
      }
      if (context.mounted) await neueSmsOeffnen(context, sms, text: n.text, anhaenge: anh);
    case 'speichern':
      for (final a in n.anhaenge) {
        final b = await sms.teilLesen(a.teil);
        if (b != null && context.mounted) await dateiSpeichern(context, DateiDaten(name: a.name.isEmpty ? 'anhang' : a.name, bytes: b, typ: a.typ));
      }
    case 'mehrere':
      auswaehlen?.call();
    case 'details':
      await showDialog<void>(context: context, builder: (c) => NachrichtDetails(sms: sms, gespraech: g, nachricht: n));
    case 'loeschen':
      final ja = await bestaetigen(context, 'Nachricht löschen?',
          text: sms.einstellungen.papierkorb ? 'Sie kommt in den Papierkorb.' : 'Sie wird endgültig gelöscht.');
      if (ja) await sms.nachrichtenLoeschen(n.threadId, [n]);
  }
}

/// Eigenschaften einer Nachricht (wie MessageDetailsDialog des Forks).
class NachrichtDetails extends StatelessWidget {
  const NachrichtDetails({super.key, required this.sms, required this.gespraech, required this.nachricht});
  final SmsDienst sms;
  final SmsGespraech? gespraech;
  final SmsNachricht nachricht;

  @override
  Widget build(BuildContext context) {
    final n = nachricht;
    final sim = sms.sims.where((x) => x.id == n.sim).firstOrNull;
    final zeilen = <(String, String)>[
      ('Art', n.mms ? 'MMS' : 'SMS'),
      if (n.eingehend) ('Von', n.adresse) else ('An', gespraech?.adressen.join(', ') ?? ''),
      if (n.eingehend) ('Empfangen', datumZeit(n.datum)) else ('Gesendet', datumZeit(n.datum)),
      if (n.eingehend && n.gesendetAm != null) ('Abgeschickt', datumZeit(n.gesendetAm!)),
      if (!n.eingehend && n.zugestellt && n.gesendetAm != null) ('Zugestellt', datumZeit(n.gesendetAm!)),
      if (!n.eingehend)
        ('Status', n.fehlgeschlagen ? 'Nicht gesendet' : (n.unterwegs ? 'Wird gesendet' : (n.zugestellt ? 'Zugestellt' : 'Gesendet'))),
      if (sms.fehlerText(n) case final grund?) ('Fehler', grund),
      if (sim != null) ('SIM', sim.anzeige),
      if (n.anhaenge.isNotEmpty) ('Anhänge', n.anhaenge.map((a) => a.name.isEmpty ? a.typ : a.name).join(', ')),
      if (!n.mms) ('Länge', '${n.text.length} Zeichen, ${smsLaenge(n.text).teile} SMS'),
    ];
    return AlertDialog(
      title: const Text('Eigenschaften'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (k, v) in zeilen)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 100, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w600))),
              Expanded(child: SelectableText(v)),
            ]),
          ),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Schliessen'))],
    );
  }
}

Future<bool> bestaetigen(BuildContext context, String titel, {String? text, String ja = 'Löschen'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(titel),
        content: text == null ? null : Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ja)),
        ],
      ),
    ) ==
    true;
