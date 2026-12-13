// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../messenger/protokoll.dart';
import 'chat_verwaltung.dart' show markierterText;
import 'chats.dart';
import 'darstellung.dart';
import 'gruppen_info.dart';
import 'medien.dart';
import 'nachricht_aktionen.dart';
import 'sms_gespraech.dart' show bestaetigen;

/// Schnelle Reaktionen (wie die PWA).
const schnellReaktionen = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

/// Ein Chat: Verlauf, Haekchen, Reaktionen, Antworten, Bearbeiten, Loeschen,
/// Suche im Chat, Spruenge zu Zitaten, Entwurf, Mehrfachauswahl.
class GespraechsAnsicht extends StatefulWidget {
  const GespraechsAnsicht({super.key, required this.dienst, required this.convId});
  final MessengerDienst dienst;
  final String convId;

  @override
  State<GespraechsAnsicht> createState() => _GespraechsAnsichtState();
}

class _GespraechsAnsichtState extends State<GespraechsAnsicht> {
  final _text = TextEditingController();
  final _fokus = FocusNode();
  final _scroll = ScrollController();

  /// Schluessel je Nachricht, um zu ihr zu scrollen.
  final _schluessel = <String, GlobalKey>{};
  Antwort? _antwort;
  var _laedtAeltere = false;
  var _ziehen = false;
  Timer? _entwurfTimer;

  // Suche im Chat (PWA openChatSearch): Treffer aelteste zuerst
  final _suchText = TextEditingController();
  final _suchFokus = FocusNode();
  var _sucheAn = false;
  var _treffer = <String>[];
  var _trefferNr = -1;

  /// Kurz aufleuchtende Nachricht (PWA scrollToOriginal: `flash`).
  String? _leuchten;
  Timer? _leuchtTimer;

  /// Mehrfachauswahl (clientMsgIds).
  final _auswahl = <String>{};

  MessengerDienst get d => widget.dienst;
  String get _id => widget.convId;

  @override
  void initState() {
    super.initState();
    // Entwurf zurueck (vor dem Zuhoeren: kein „tippt …“ beim Oeffnen)
    _text.text = d.entwurf(_id) ?? '';
    unawaited(d.oeffnen(_id));
    _text.addListener(_getippt);
    d.addListener(_dienstGeaendert);
    WidgetsBinding.instance.addPostFrameCallback((_) => _dienstGeaendert());
  }

  @override
  void dispose() {
    d.removeListener(_dienstGeaendert);
    if (d.aktiv == _id) unawaited(d.oeffnen(null));
    _entwurfTimer?.cancel();
    _leuchtTimer?.cancel();
    d.entwurfSetzen(_id, _text.text, spaeter: true);
    _text.dispose();
    _fokus.dispose();
    _scroll.dispose();
    _suchText.dispose();
    _suchFokus.dispose();
    super.dispose();
  }

  void _getippt() {
    d.tippenSenden(_id, _text.text.isNotEmpty);
    // Entwurf je Chat (Kotlin saveSmsDraft), gedaempft
    _entwurfTimer?.cancel();
    _entwurfTimer = Timer(const Duration(milliseconds: 600), () => d.entwurfSetzen(_id, _text.text));
  }

  /// Sprungziel aus der Volltextsuche der Chatliste.
  void _dienstGeaendert() {
    if (!mounted) return;
    final ziel = d.sprungNehmen(_id);
    if (ziel != null) unawaited(_springen(ziel));
  }

  GlobalKey _schluesselFuer(String cmid) => _schluessel.putIfAbsent(cmid, GlobalKey.new);

  /// Zur Nachricht springen: fehlt sie, aeltere nachladen; dann hinscrollen
  /// und (Zitat, Suche aus der Liste) kurz aufleuchten. false = nicht da.
  Future<bool> _springen(String cmid, {bool leuchten = true}) async {
    await d.speicher.nachrichten(_id);
    var seiten = 0;
    while (!d.nachrichten(_id).any((n) => n.clientMsgId == cmid) && d.hatAeltere(_id) && seiten++ < 30) {
      try {
        await d.aeltereLaden(_id);
      } catch (e) {
        break;
      }
    }
    if (!mounted) return false;
    final liste = d.nachrichten(_id);
    final pos = liste.indexWhere((n) => n.clientMsgId == cmid);
    if (pos < 0) return false;
    if (leuchten) _aufleuchten(cmid);
    setState(() {});
    await _hinScrollen(liste, pos);
    return true;
  }

  void _aufleuchten(String cmid) {
    _leuchtTimer?.cancel();
    setState(() => _leuchten = cmid);
    _leuchtTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _leuchten = null);
    });
  }

  /// Die Liste baut nur Sichtbares: schrittweise in die Richtung des Ziels
  /// springen, bis seine Blase steht, dann mittig zeigen.
  Future<void> _hinScrollen(List<Nachricht> liste, int pos) async {
    final cmid = liste[pos].clientMsgId;
    final ziel = liste.length - 1 - pos; // Index in der umgekehrten Liste
    for (var i = 0; i < 60 && mounted; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final c = _schluessel[cmid]?.currentContext;
      if (c != null && c.mounted) {
        await Scrollable.ensureVisible(c, alignment: 0.5, duration: const Duration(milliseconds: 250));
        return;
      }
      if (!_scroll.hasClients) return;
      var lo = 1 << 30, hi = -1;
      for (var j = 0; j < liste.length; j++) {
        if (_schluessel[liste[j].clientMsgId]?.currentContext != null) {
          final k = liste.length - 1 - j;
          lo = min(lo, k);
          hi = max(hi, k);
        }
      }
      final p = _scroll.position;
      final schritt = hi < 0
          ? p.viewportDimension
          : (ziel < lo ? ziel - lo : ziel - hi) * max(30.0, p.viewportDimension / (hi - lo + 1));
      final neu = (p.pixels + schritt).clamp(p.minScrollExtent, p.maxScrollExtent).toDouble();
      if (neu == p.pixels) return;
      _scroll.jumpTo(neu);
    }
  }

  // ── Suche im Chat ──

  void _sucheOeffnen() {
    setState(() {
      _sucheAn = true;
      _auswahl.clear();
    });
    _suchFokus.requestFocus();
    _suchen();
  }

  void _sucheZu() => setState(() {
        _sucheAn = false;
        _suchText.clear();
        _treffer = [];
        _trefferNr = -1;
      });

  List<String> _finden() {
    final q = _suchText.text.trim().toLowerCase();
    if (q.isEmpty) return [];
    return [
      for (final n in d.nachrichten(_id))
        if (suchText(n)?.toLowerCase().contains(q) ?? false) n.clientMsgId,
    ];
  }

  /// Neu suchen; der neueste Treffer zuerst (wie die PWA).
  void _suchen() {
    final l = _finden();
    setState(() {
      _treffer = l;
      _trefferNr = l.length - 1;
    });
    if (l.isNotEmpty) unawaited(_springen(l.last, leuchten: false));
  }

  /// -1 = aelter (hoch), +1 = neuer. Vor dem aeltesten Treffer: aeltere
  /// Nachrichten nachladen und dort weitersuchen.
  Future<void> _schritt(int r) async {
    if (r < 0 && _trefferNr <= 0 && d.hatAeltere(_id)) {
      final vorher = _treffer.length;
      var seiten = 0;
      setState(() => _laedtAeltere = true);
      try {
        while (d.hatAeltere(_id) && seiten++ < 10) {
          await d.aeltereLaden(_id);
          if (_finden().length > vorher) break;
        }
      } catch (e) {
        if (mounted) zeigeMeldung(context, 'Ältere Nachrichten: $e');
      } finally {
        if (mounted) setState(() => _laedtAeltere = false);
      }
      if (!mounted) return;
      final l = _finden();
      if (l.length > vorher) {
        setState(() {
          _treffer = l;
          _trefferNr = l.length - vorher - 1;
        });
        await _springen(l[_trefferNr], leuchten: false);
        return;
      }
    }
    if (_treffer.isEmpty) return;
    setState(() => _trefferNr = (_trefferNr + r + _treffer.length) % _treffer.length);
    await _springen(_treffer[_trefferNr], leuchten: false);
  }

  // ── Senden ──

  Future<void> _anhang() async {
    final a = _antwort;
    if (await anhangSenden(context, d, _id, text: _text.text, antwort: a) && mounted) {
      _text.clear();
      setState(() => _antwort = null);
    }
  }

  /// Datei senden (Ablegen, Zwischenablage, Tastatur): Text wird Bildtext.
  Future<void> _dateiSenden(DateiDaten f) async {
    final a = _antwort;
    if (await dateiSenden(context, d, _id, f, text: _text.text, antwort: a) && mounted) {
      _text.clear();
      setState(() => _antwort = null);
    }
  }

  /// Strg/Cmd+V: liegt ein Bild in der Zwischenablage, wird es gesendet
  /// (PWA dateiAusZwischenablage); Text fuegt das Feld selbst ein.
  Future<void> _einfuegen() async {
    final f = await zwischenablageBild();
    if (f != null && mounted) await _dateiSenden(f);
  }

  Future<void> _senden() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    final a = _antwort;
    _text.clear();
    setState(() => _antwort = null);
    try {
      await d.senden(_id, t, antwort: a);
    } catch (e) {
      if (mounted) zeigeMeldung(context, '$e');
    }
  }

  Future<void> _entwarnen() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Entwarnung senden?'),
        content: const Text('Alle sehen, dass der Notfall vorbei ist; der Alarm hört auf.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Entwarnung')),
        ],
      ),
    );
    if (ok == true) {
      try {
        await d.senden(_id, 'Entwarnung', entwarnung: true);
      } catch (e) {
        if (mounted) zeigeMeldung(context, '$e');
      }
    }
  }

  Future<void> _aeltere() async {
    setState(() => _laedtAeltere = true);
    try {
      await d.aeltereLaden(_id);
    } catch (e) {
      if (mounted) zeigeMeldung(context, 'Ältere Nachrichten: $e');
    } finally {
      if (mounted) setState(() => _laedtAeltere = false);
    }
  }

  Future<void> _zitat(String cmid) async {
    if (!await _springen(cmid) && mounted) zeigeMeldung(context, 'Die Originalnachricht ist nicht mehr da.');
  }

  // ── Menue und Auswahl ──

  void _waehlen(Nachricht n) => setState(() {
        if (!_auswahl.remove(n.clientMsgId) && !n.geloescht) _auswahl.add(n.clientMsgId);
      });

  Future<void> _menue(Gespraech g, Nachricht n) async {
    if (_auswahl.isNotEmpty) return _waehlen(n);
    if (n.geloescht) return;
    final mein = n.senderId == d.eigeneId;
    final schreiben = g.kannSchreiben(istAdmin: d.istAdmin);
    final text = n.text != null && n.text!.isNotEmpty;
    Widget punkt(String w, IconData i, String t, BuildContext c) =>
        ListTile(key: Key('menue-$w'), leading: Icon(i), title: Text(t), onTap: () => Navigator.pop(c, w));
    final wahl = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                for (final e in schnellReaktionen)
                  IconButton(
                    tooltip: 'Reagieren mit $e',
                    onPressed: () => Navigator.pop(c, 'r:$e'),
                    icon: Text(e, style: const TextStyle(fontSize: 26)),
                  ),
              ]),
            ),
            const Divider(),
            if (schreiben) punkt('antworten', Icons.reply, 'Antworten', c),
            if (n.text != null) punkt('kopieren', Icons.copy, 'Kopieren', c),
            if (text) punkt('auswaehlen', Icons.text_fields, 'Text auswählen', c),
            if (text || n.medien != null) punkt('teilen', Icons.share_outlined, 'Teilen', c),
            if (n.medien != null) punkt('speichern', Icons.download_outlined, 'Anhang speichern', c),
            punkt('mehrere', Icons.checklist, 'Auswählen', c),
            punkt('details', Icons.info_outline, 'Details', c),
            if (d.darfBearbeiten(g, n) && mein) punkt('bearbeiten', Icons.edit_outlined, 'Bearbeiten', c),
            punkt('fuermich', Icons.delete_sweep_outlined, 'Für mich löschen', c),
            if (d.darfLoeschen(g, n))
              ListTile(
                key: const Key('menue-loeschen'),
                leading: Icon(Icons.delete_outline, color: Theme.of(c).colorScheme.error),
                title: const Text('Für alle löschen'),
                onTap: () => Navigator.pop(c, 'loeschen'),
              ),
          ]),
        ),
      ),
    );
    if (wahl == null || !mounted) return;
    try {
      if (wahl.startsWith('r:')) {
        await d.reagieren(g.id, n.clientMsgId, wahl.substring(2));
      } else {
        switch (wahl) {
          case 'antworten':
            setState(() => _antwort = Antwort(clientMsgId: n.clientMsgId, senderId: n.senderId, vorschau: n.vorschau));
            _fokus.requestFocus();
          case 'kopieren':
            await Clipboard.setData(ClipboardData(text: n.text ?? ''));
            if (mounted) zeigeMeldung(context, 'Kopiert');
          case 'auswaehlen':
            await textAuswaehlen(context, n.text ?? '');
          case 'teilen':
            await nachrichtTeilen(context, d, n);
          case 'speichern':
            await medienSpeichern(context, d, n.medien!);
          case 'mehrere':
            _waehlen(n);
          case 'details':
            await showDialog<void>(context: context, builder: (_) => NachrichtenDetails(dienst: d, gespraech: g, nachricht: n));
          case 'bearbeiten':
            final neu = await _bearbeiten(n.text ?? '');
            if (neu != null && neu.trim().isNotEmpty && neu.trim() != n.text) await d.bearbeiten(g.id, n.clientMsgId, neu);
          case 'fuermich':
            await _fuerMichLoeschen([n]);
          case 'loeschen':
            if (await bestaetigen(context, 'Nachricht für alle löschen?')) await d.loeschen(g.id, n.clientMsgId);
        }
      }
    } catch (e) {
      if (mounted) zeigeMeldung(context, '$e');
    }
  }

  Future<void> _fuerMichLoeschen(List<Nachricht> l) async {
    final ja = await bestaetigen(context, l.length == 1 ? 'Nachricht für mich löschen?' : '${l.length} Nachrichten für mich löschen?',
        text: 'Sie verschwinden nur auf diesem Gerät, die anderen sehen sie weiter.');
    if (!ja) return;
    d.fuerMichLoeschen(_id, l.map((n) => n.clientMsgId));
    if (mounted) setState(_auswahl.clear);
  }

  /// Aktion der Auswahlleiste fuer alle gewaehlten Nachrichten.
  Future<void> _mehrere(Gespraech g, String w) async {
    final l = [for (final n in d.nachrichten(_id)) if (_auswahl.contains(n.clientMsgId)) n];
    try {
      switch (w) {
        case 'kopieren':
          await Clipboard.setData(ClipboardData(text: alsText(d, l)));
          if (mounted) zeigeMeldung(context, l.length == 1 ? 'Kopiert' : '${l.length} Nachrichten kopiert');
          setState(_auswahl.clear);
        case 'speichern':
          await anhaengeSpeichern(context, d, l);
        case 'fuermich':
          await _fuerMichLoeschen(l);
        case 'loeschen':
          if (await bestaetigen(context, '${l.length} Nachrichten für alle löschen?')) {
            for (final n in l) {
              await d.loeschen(g.id, n.clientMsgId);
            }
            if (mounted) setState(_auswahl.clear);
          }
      }
    } catch (e) {
      if (mounted) zeigeMeldung(context, '$e');
    }
  }

  Future<String?> _bearbeiten(String alt) {
    final c = TextEditingController(text: alt);
    return showDialog<String>(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text('Nachricht bearbeiten'),
        content: TextField(controller: c, autofocus: true, maxLines: null),
        actions: [
          TextButton(onPressed: () => Navigator.pop(x), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(x, c.text), child: const Text('Speichern')),
        ],
      ),
    ).whenComplete(c.dispose);
  }

  Widget _leiste(Gespraech g, bool breit) {
    if (_auswahl.isNotEmpty) {
      final l = [for (final n in d.nachrichten(_id)) if (_auswahl.contains(n.clientMsgId)) n];
      return _AuswahlLeiste(
        anzahl: _auswahl.length,
        text: l.any((n) => n.text != null),
        anhaenge: l.any((n) => n.medien != null),
        fuerAlle: l.isNotEmpty && l.every((n) => d.darfLoeschen(g, n)),
        aktion: (w) => _mehrere(g, w),
        zu: () => setState(_auswahl.clear),
      );
    }
    if (_sucheAn) {
      return _SuchLeiste(
        text: _suchText,
        fokus: _suchFokus,
        treffer: _treffer.length,
        nr: _trefferNr,
        aeltere: d.hatAeltere(_id),
        laedt: _laedtAeltere,
        suchen: _suchen,
        schritt: _schritt,
        zu: _sucheZu,
      );
    }
    return _Kopf(dienst: d, gespraech: g, mitTitel: breit, suchen: _sucheOeffnen);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: d,
        builder: (context, _) {
          final g = d.speicher.gespraech(_id);
          if (g == null) return const Center(child: Text('Diesen Chat gibt es nicht mehr.'));
          final liste = d.nachrichten(g.id);
          final breit = Fensterklasse.von(context).istBreit;
          final schreiben = g.kannSchreiben(istAdmin: d.istAdmin);
          final q = _sucheAn ? _suchText.text.trim() : '';
          return DropTarget(
            enable: schreiben && (!g.istDm || d.dmMoeglich),
            onDragEntered: (_) => setState(() => _ziehen = true),
            onDragExited: (_) => setState(() => _ziehen = false),
            onDragDone: (e) => _abgelegt(e),
            child: Stack(children: [
              Column(children: [
            _leiste(g, breit),
            const Divider(height: 1),
            Expanded(
              child: liste.isEmpty
                  ? Center(child: Text(g.istDm && !d.dmMoeglich ? '' : 'Noch keine Nachrichten.'))
                  : _Verlauf(
                      dienst: d,
                      gespraech: g,
                      liste: liste,
                      scroll: _scroll,
                      schluessel: _schluesselFuer,
                      aeltere: d.hatAeltere(g.id) ? (_laedtAeltere ? null : _aeltere) : null,
                      laedt: _laedtAeltere,
                      suche: q,
                      treffer: _treffer.toSet(),
                      aktuell: _trefferNr >= 0 && _trefferNr < _treffer.length ? _treffer[_trefferNr] : null,
                      leuchten: _leuchten,
                      auswahl: _auswahl,
                      menue: (n) => _menue(g, n),
                      tippen: _auswahl.isEmpty ? null : _waehlen,
                      zitat: _zitat,
                      reagieren: (n, e) => d.reagieren(g.id, n.clientMsgId, e).catchError((Object x) {
                        if (context.mounted) zeigeMeldung(context, '$x');
                      }),
                    ),
            ),
            if (g.istDm && !d.dmMoeglich)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Hinweis('🔒 Ende-zu-Ende-verschlüsselte Direktnachrichten kommen mit der nächsten Version. '
                    'Bis dahin im Web-Messenger (chat.rosenweg4303.ch) lesen und schreiben.'),
              )
            else if (!schreiben)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  g.istKanal ? 'Nur-Lese-Kanal. Hier schreiben nur bestimmte Personen.' : '🔒 Nur-Lese – nur Admins schreiben in dieser Gruppe.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              )
            else
              _Eingabe(
                text: _text,
                fokus: _fokus,
                antwort: _antwort,
                antwortName: _antwort == null ? null : (_antwort!.senderId == d.eigeneId ? 'Du' : d.name(_antwort!.senderId)),
                antwortWeg: () => setState(() => _antwort = null),
                senden: _senden,
                anhang: _anhang,
                einfuegen: _einfuegen,
                eingefuegt: (f) => _dateiSenden(f),
                entwarnen: g.istNotfallKanal ? _entwarnen : null,
              ),
              ]),
              if (_ziehen)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
                      alignment: Alignment.center,
                      child: const Text('Hier ablegen zum Senden', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
            ]),
          );
        },
      );

  Future<void> _abgelegt(DropDoneDetails e) async {
    setState(() => _ziehen = false);
    for (final f in e.files.take(5)) {
      final daten = DateiDaten(name: f.name, bytes: await f.readAsBytes(), typ: f.mimeType);
      if (!mounted) return;
      await _dateiSenden(daten);
    }
  }
}

/// Suche im offenen Chat: Feld, Trefferzahl, vor/zurueck, schliessen
/// (PWA #chat-search).
class _SuchLeiste extends StatelessWidget {
  const _SuchLeiste({
    required this.text,
    required this.fokus,
    required this.treffer,
    required this.nr,
    required this.aeltere,
    required this.laedt,
    required this.suchen,
    required this.schritt,
    required this.zu,
  });
  final TextEditingController text;
  final FocusNode fokus;
  final int treffer;
  final int nr;
  final bool aeltere;
  final bool laedt;
  final VoidCallback suchen;
  final Future<void> Function(int r) schritt;
  final VoidCallback zu;

  @override
  Widget build(BuildContext context) {
    final zahl = treffer > 0 ? '${nr + 1} / $treffer' : (text.text.trim().isEmpty ? '' : 'kein Treffer');
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
      child: Row(children: [
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): zu,
              const SingleActivator(LogicalKeyboardKey.enter): () => schritt(-1),
              const SingleActivator(LogicalKeyboardKey.enter, shift: true): () => schritt(1),
            },
            child: TextField(
              key: const Key('chat-suche'),
              controller: text,
              focusNode: fokus,
              onChanged: (_) => suchen(),
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(hintText: 'Im Chat suchen …', isDense: true, prefixIcon: Icon(Icons.search), border: OutlineInputBorder()),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Semantics(liveRegion: true, child: Text(zahl, key: const Key('chat-suche-zahl'))),
        if (laedt) const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
        IconButton(
          tooltip: 'Vorheriger Treffer',
          onPressed: treffer > 0 || aeltere ? () => schritt(-1) : null,
          icon: const Icon(Icons.keyboard_arrow_up),
        ),
        IconButton(tooltip: 'Nächster Treffer', onPressed: treffer > 0 ? () => schritt(1) : null, icon: const Icon(Icons.keyboard_arrow_down)),
        IconButton(tooltip: 'Suche schliessen', onPressed: zu, icon: const Icon(Icons.close)),
      ]),
    );
  }
}

/// Leiste der Mehrfachauswahl (Kotlin cab_thread).
class _AuswahlLeiste extends StatelessWidget {
  const _AuswahlLeiste({
    required this.anzahl,
    required this.text,
    required this.anhaenge,
    required this.fuerAlle,
    required this.aktion,
    required this.zu,
  });
  final int anzahl;
  final bool text;
  final bool anhaenge;
  final bool fuerAlle;
  final void Function(String w) aktion;
  final VoidCallback zu;

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(children: [
            IconButton(tooltip: 'Auswahl beenden', onPressed: zu, icon: const Icon(Icons.close)),
            Expanded(child: Text('$anzahl ausgewählt', key: const Key('auswahl-zahl'), style: Theme.of(context).textTheme.titleMedium)),
            if (text) IconButton(tooltip: 'Kopieren', onPressed: () => aktion('kopieren'), icon: const Icon(Icons.copy)),
            if (anhaenge) IconButton(tooltip: 'Anhänge speichern', onPressed: () => aktion('speichern'), icon: const Icon(Icons.download_outlined)),
            IconButton(tooltip: 'Für mich löschen', onPressed: () => aktion('fuermich'), icon: const Icon(Icons.delete_sweep_outlined)),
            if (fuerAlle)
              IconButton(
                tooltip: 'Für alle löschen',
                onPressed: () => aktion('loeschen'),
                icon: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
              ),
          ]),
        ),
      );
}

class _Kopf extends StatelessWidget {
  const _Kopf({required this.dienst, required this.gespraech, required this.mitTitel, required this.suchen});
  final MessengerDienst dienst;
  final Gespraech gespraech;
  final bool mitTitel;
  final VoidCallback suchen;

  String _unter() {
    final g = gespraech;
    final tippen = dienst.tippen[g.id] ?? const <String>{};
    if (tippen.isNotEmpty) {
      if (g.istDm) return 'tippt …';
      return tippen.length == 1 ? '${dienst.name(tippen.first)} tippt …' : 'mehrere tippen …';
    }
    if (g.istDm) {
      final p = dienst.presence[g.partner(dienst.eigeneId ?? '')];
      if (p == null) return 'Direktnachricht';
      return p.online ? 'online' : 'zuletzt online ${zeitKurz(p.zeit)}';
    }
    if (g.istKanal) return 'Ankündigungen';
    return g.mitglieder == null ? 'Gruppe' : 'Gruppe · ${g.mitglieder} Mitglieder';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final unter = Text(_unter(), style: t.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis);
    final info = gespraech.istDm ? 'Kontakt anzeigen' : 'Gruppen-Info anzeigen';
    // Tipp auf den Kopf: Gruppen-Info bzw. Kontakt (wie WhatsApp und die PWA)
    Widget kopf(Widget kind) => Semantics(
          button: true,
          label: info,
          child: InkWell(
            key: const Key('gespraech-kopf'),
            onTap: () => gespraechsInfo(context, dienst, gespraech.id),
            child: kind,
          ),
        );
    final symbol = Icon(Icons.info_outline, size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant);
    // Lupe: Suche im Chat (PWA chat-search-btn)
    final lupe = IconButton(key: const Key('chat-suche-knopf'), tooltip: 'Im Chat suchen', onPressed: suchen, icon: const Icon(Icons.search));
    if (!mitTitel) {
      return Row(children: [
        Expanded(
          child: kopf(Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
            child: Row(children: [Expanded(child: unter), Tooltip(message: info, child: symbol)]),
          )),
        ),
        lupe,
      ]);
    }
    return Row(children: [
      Expanded(child: kopf(Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(children: [
        GespraechsBild(dienst: dienst, gespraech: gespraech, radius: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(dienst.titel(gespraech), style: t.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
            unter,
          ]),
        ),
        Tooltip(message: info, child: symbol),
      ]),
    ))),
      lupe,
      const SizedBox(width: 4),
    ]);
  }
}

class _Verlauf extends StatelessWidget {
  const _Verlauf({
    required this.dienst,
    required this.gespraech,
    required this.liste,
    required this.scroll,
    required this.schluessel,
    required this.aeltere,
    required this.laedt,
    required this.suche,
    required this.treffer,
    required this.aktuell,
    required this.leuchten,
    required this.auswahl,
    required this.menue,
    required this.tippen,
    required this.zitat,
    required this.reagieren,
  });
  final MessengerDienst dienst;
  final Gespraech gespraech;
  final List<Nachricht> liste;
  final ScrollController scroll;
  final GlobalKey Function(String clientMsgId) schluessel;
  final VoidCallback? aeltere;
  final bool laedt;

  /// Suchtext im Chat (leer = keine Suche), Treffer und aktueller Treffer.
  final String suche;
  final Set<String> treffer;
  final String? aktuell;
  final String? leuchten;
  final Set<String> auswahl;
  final void Function(Nachricht n) menue;

  /// Tipp auf eine Blase (Mehrfachauswahl); null = normal.
  final void Function(Nachricht n)? tippen;
  final void Function(String clientMsgId) zitat;
  final void Function(Nachricht n, String emoji) reagieren;

  @override
  Widget build(BuildContext context) {
    // umgekehrt: unten die neueste; am Ende (oben) "Ältere laden"
    final n = liste.length;
    final mehr = aeltere != null || laedt;
    return ListView.builder(
      controller: scroll,
      reverse: true,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      itemCount: n + (mehr ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == n) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: OutlinedButton(onPressed: aeltere, child: Text(laedt ? 'Lade …' : 'Ältere Nachrichten laden')),
            ),
          );
        }
        final x = liste[n - 1 - i];
        final vorher = n - 2 - i >= 0 ? liste[n - 2 - i] : null;
        final neuerTag = vorher == null || !_gleicherTag(vorher.zeit, x.zeit);
        final t = tippen;
        final blase = NachrichtenBlase(
          key: schluessel(x.clientMsgId),
          dienst: dienst,
          gespraech: gespraech,
          nachricht: x,
          mitAbsender: !gespraech.istDm && (vorher == null || vorher.senderId != x.senderId || neuerTag),
          menue: () => menue(x),
          reagieren: (e) => reagieren(x, e),
          suche: treffer.contains(x.clientMsgId) ? suche : '',
          aktuell: aktuell == x.clientMsgId,
          leuchten: leuchten == x.clientMsgId,
          gewaehlt: auswahl.contains(x.clientMsgId),
          tippen: t == null ? null : () => t(x),
          zitat: x.antwort == null ? null : () => zitat(x.antwort!.clientMsgId),
        );
        if (!neuerTag) return blase;
        return Column(children: [_Tag(x.zeit), blase]);
      },
    );
  }

  static bool _gleicherTag(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
}

class _Tag extends StatelessWidget {
  const _Tag(this.z);
  final DateTime z;

  @override
  Widget build(BuildContext context) {
    final n = DateTime.now();
    final d = DateTime(n.year, n.month, n.day).difference(DateTime(z.year, z.month, z.day)).inDays;
    final f = Darstellung.aktuell;
    final text = d == 0 ? f.heute : (d == 1 ? f.gesternGross : f.datum(z));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Chip(label: Text(text), visualDensity: VisualDensity.compact),
    );
  }
}

/// Eine Nachricht als Sprechblase.
class NachrichtenBlase extends StatelessWidget {
  const NachrichtenBlase({
    super.key,
    required this.dienst,
    required this.gespraech,
    required this.nachricht,
    required this.mitAbsender,
    required this.menue,
    required this.reagieren,
    this.suche = '',
    this.aktuell = false,
    this.leuchten = false,
    this.gewaehlt = false,
    this.tippen,
    this.zitat,
  });
  final MessengerDienst dienst;
  final Gespraech gespraech;
  final Nachricht nachricht;
  final bool mitAbsender;
  final VoidCallback menue;
  final void Function(String emoji) reagieren;

  /// Fundstellen markieren (Suche im Chat); leer = keine.
  final String suche;

  /// Aktueller Treffer der Suche (Rahmen).
  final bool aktuell;

  /// Kurz aufleuchten (Sprung zum Zitat oder aus der Suche).
  final bool leuchten;

  /// In der Mehrfachauswahl gewaehlt.
  final bool gewaehlt;

  /// Tipp (Mehrfachauswahl); null = keiner.
  final VoidCallback? tippen;

  /// Tipp aufs Zitat: zur Originalnachricht.
  final VoidCallback? zitat;

  @override
  Widget build(BuildContext context) {
    final n = nachricht;
    final f = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final mein = n.senderId == dienst.eigeneId;
    final notfall = n.alarmiert;
    final grund = notfall ? const Color(0xFFFDE2E2) : (mein ? f.primaryContainer : f.surfaceContainerHigh);
    final vorder = notfall ? const Color(0xFF7F1D1D) : (mein ? f.onPrimaryContainer : f.onSurface);
    final text = n.geloescht
        ? '🚫 Nachricht gelöscht'
        : (dienst.unlesbar(n) ? '🔒 nicht für dieses Gerät entschlüsselbar' : (n.text ?? (n.medien != null ? '' : n.vorschau)));
    final ich = dienst.eigeneId;
    final markierung = f.tertiaryContainer;
    final blase = Align(
      alignment: mein ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: GestureDetector(
            onTap: tippen,
            onLongPress: menue,
            onSecondaryTap: menue,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              decoration: BoxDecoration(
                color: leuchten ? Color.alphaBlend(markierung.withValues(alpha: 0.85), grund) : grund,
                borderRadius: BorderRadius.circular(14),
                border: aktuell ? Border.all(color: f.tertiary, width: 2) : null,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 7, 12, 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  if (mitAbsender && !mein)
                    Text(dienst.name(n.senderId), style: t.labelMedium?.copyWith(color: farbeFuer(dienst.name(n.senderId)), fontWeight: FontWeight.w700)),
                  if (n.antwort != null && !n.geloescht)
                    GestureDetector(
                      key: Key('zitat-${n.clientMsgId}'),
                      onTap: tippen ?? zitat,
                      child: Container(
                      margin: const EdgeInsets.only(top: 4, bottom: 4),
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                      decoration: BoxDecoration(
                        color: vorder.withValues(alpha: 0.07),
                        border: Border(left: BorderSide(color: f.primary, width: 3)),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(n.antwort!.senderId == ich ? 'Du' : dienst.name(n.antwort!.senderId),
                            style: t.labelSmall?.copyWith(fontWeight: FontWeight.w700)),
                        Text(n.antwort!.vorschau, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySmall),
                      ]),
                    ),
                    ),
                  if (n.medien != null && !n.geloescht) MedienAnzeige(dienst: dienst, medien: n.medien!, farbe: vorder),
                  if (text.isNotEmpty)
                    Text.rich(
                      markierterText(
                        text,
                        suche,
                        grund: markierung,
                        stil: t.bodyMedium?.copyWith(
                          color: vorder,
                          fontStyle: n.geloescht ? FontStyle.italic : null,
                          fontWeight: notfall ? FontWeight.w600 : null,
                        ),
                      ),
                    ),
                  if (n.reaktionen.isNotEmpty && !n.geloescht)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(spacing: 4, runSpacing: 4, children: [
                        for (final e in n.reaktionen.entries)
                          if (e.value.isNotEmpty)
                            InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => reagieren(e.key),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: e.value.contains(ich) ? f.primary.withValues(alpha: 0.18) : f.surface,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: f.outlineVariant),
                                ),
                                child: Text('${e.key} ${e.value.length}', style: t.labelSmall),
                              ),
                            ),
                      ]),
                    ),
                  const SizedBox(height: 2),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    if (n.bearbeitet != null && !n.geloescht)
                      Text('(bearbeitet) ', style: t.labelSmall?.copyWith(color: vorder.withValues(alpha: 0.6))),
                    Text(_uhr(n.zeit), style: t.labelSmall?.copyWith(color: vorder.withValues(alpha: 0.6))),
                    if (mein && !n.geloescht) ...[const SizedBox(width: 4), HaekchenAnzeige(nachricht: n)],
                  ]),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
    if (!gewaehlt && tippen == null) return blase;
    // Mehrfachauswahl: ganze Zeile antippbar, gewaehlte hinterlegt
    return Semantics(
      selected: gewaehlt,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tippen,
        child: Container(
          color: gewaehlt ? f.primary.withValues(alpha: 0.14) : null,
          child: Row(children: [
            Icon(gewaehlt ? Icons.check_circle : Icons.radio_button_unchecked, size: 20, color: gewaehlt ? f.primary : f.outline),
            const SizedBox(width: 6),
            Expanded(child: blase),
          ]),
        ),
      ),
    );
  }

  static String _uhr(DateTime z) => Darstellung.aktuell.uhr(z);
}

/// 🕓 unterwegs · ✓ gesendet · ✓✓ grau zugestellt · ✓✓ blau gelesen.
class HaekchenAnzeige extends StatelessWidget {
  const HaekchenAnzeige({super.key, required this.nachricht});
  final Nachricht nachricht;

  @override
  Widget build(BuildContext context) {
    final grau = Theme.of(context).colorScheme.onSurfaceVariant;
    final stufe = nachricht.ausstehend ? Haekchen.unterwegs : (nachricht.quittung?.stufe ?? Haekchen.gesendet);
    final (symbol, farbe, text) = switch (stufe) {
      Haekchen.unterwegs => (Icons.schedule, grau, 'Wird gesendet'),
      Haekchen.gesendet => (Icons.done, grau, 'Gesendet'),
      Haekchen.zugestellt => (Icons.done_all, grau, 'Zugestellt'),
      Haekchen.gelesen => (Icons.done_all, const Color(0xFF34B7F1), 'Gelesen'),
    };
    return Tooltip(message: text, child: Icon(symbol, size: 15, color: farbe, semanticLabel: text));
  }
}

class _Eingabe extends StatelessWidget {
  const _Eingabe({
    required this.text,
    required this.fokus,
    required this.antwort,
    required this.antwortName,
    required this.antwortWeg,
    required this.senden,
    required this.anhang,
    required this.einfuegen,
    required this.eingefuegt,
    required this.entwarnen,
  });
  final TextEditingController text;
  final FocusNode fokus;
  final Antwort? antwort;
  final String? antwortName;
  final VoidCallback antwortWeg;
  final VoidCallback senden;
  final VoidCallback anhang;

  /// Strg/Cmd+V: Bild aus der Zwischenablage pruefen.
  final VoidCallback einfuegen;

  /// Bild von der Tastatur (Android: Bild aus Gboard/Zwischenablage).
  final void Function(DateiDaten f) eingefuegt;
  final VoidCallback? entwarnen;

  @override
  Widget build(BuildContext context) {
    final f = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (antwort != null)
            Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
              decoration: BoxDecoration(
                color: f.surfaceContainerHigh,
                border: Border(left: BorderSide(color: f.primary, width: 3)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Antwort an ${antwortName ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(antwort!.vorschau, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ]),
                ),
                IconButton(tooltip: 'Antwort verwerfen', onPressed: antwortWeg, icon: const Icon(Icons.close)),
              ]),
            ),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (entwarnen != null)
              IconButton(tooltip: 'Entwarnung senden', onPressed: entwarnen, icon: const Icon(Icons.verified_outlined, color: Colors.green)),
            IconButton(tooltip: 'Bild oder Datei', onPressed: anhang, icon: const Icon(Icons.attach_file)),
            Expanded(
              child: Focus(
                // Desktop: Enter sendet, Umschalt+Enter macht eine neue Zeile
                onKeyEvent: (_, e) {
                  final k = HardwareKeyboard.instance;
                  if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.enter && !k.isShiftPressed) {
                    senden();
                    return KeyEventResult.handled;
                  }
                  // Einfuegen: Text macht das Feld, ein Bild sendet die App (wie die PWA)
                  if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.keyV && (k.isControlPressed || k.isMetaPressed)) {
                    einfuegen();
                  }
                  return KeyEventResult.ignored;
                },
                child: TextField(
                  controller: text,
                  focusNode: fokus,
                  minLines: 1,
                  maxLines: 6,
                  keyboardType: TextInputType.multiline,
                  textCapitalization: TextCapitalization.sentences,
                  // Android: Bilder aus Tastatur und Zwischenablage direkt einfuegen
                  contentInsertionConfiguration: ContentInsertionConfiguration(
                    onContentInserted: (c) {
                      final b = c.data;
                      if (b != null && b.isNotEmpty) eingefuegt(bildAusBytes(b, typ: c.mimeType.startsWith('image/') ? c.mimeType : null));
                    },
                  ),
                  decoration: const InputDecoration(hintText: 'Nachricht', border: OutlineInputBorder(), isDense: true),
                ),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filled(tooltip: 'Senden', onPressed: senden, icon: const Icon(Icons.send)),
          ]),
        ]),
      ),
    );
  }
}
