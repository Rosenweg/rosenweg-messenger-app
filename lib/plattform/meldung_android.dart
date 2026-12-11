// SPDX-License-Identifier: GPL-3.0-or-later
/// Meldungen zu Rosenweg-Chats auf Android mit Knoepfen (Kotlin:
/// android/.../meldung/): im Nachrichtenstil, „Antworten“ (Direktantwort) und
/// „Als gelesen markieren“, Verknuepfung je Chat; die Verlaufsanfrage eines
/// neuen eigenen Geraets mit „Bestätigen“/„Ablehnen“. Wie die Kotlin-App
/// (DirectReplyReceiver, MarkAsReadReceiver, MessengerVerbindung).
///
/// Ein Knopf legt in Kotlin einen Auftrag in eine Warteschlange. Ausgefuehrt
/// wird er in Dart ueber den bestehenden Weg (MessengerDienst: senden,
/// Lesebestaetigung, Entscheid mit Besitzbeweis) – von der App oder dem
/// Vordergrund-Dienst ([MeldungBruecke]), sonst von einer kurzen Engine ohne
/// Fenster ([meldungImHintergrund], Einstieg `meldungHintergrund` in main.dart).
///
/// FCM-Datennachrichten fuer Chats nimmt auf Android Kotlin direkt an
/// (notfall/NotfallFcm.kt) und gibt sie hierher: die Engine von
/// firebase_messaging kennt die Kanaele der App nicht.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart' show Protokoll, RosenwegApp, ServerNichtErreichbar;

import '../messenger/aufbau.dart';
import '../messenger/dienst.dart';
import '../messenger/e2e/dm.dart';
import '../messenger/push_inhalt.dart';
import 'meldung_system.dart';

/// Ein Knopf aus einer Meldung (Kotlin `Auftrag`).
class MeldungAuftrag {
  const MeldungAuftrag({
    required this.schluessel,
    required this.art,
    this.convId = '',
    this.text = '',
    this.clientMsgId = '',
    this.anfrage = '',
    this.ok = false,
    this.fingerabdruck = '',
    this.konto = '',
  });

  factory MeldungAuftrag.aus(Map<Object?, Object?> m) => MeldungAuftrag(
        schluessel: '${m['schluessel'] ?? ''}',
        art: '${m['art'] ?? ''}',
        convId: '${m['convId'] ?? ''}',
        text: '${m['text'] ?? ''}',
        clientMsgId: '${m['clientMsgId'] ?? ''}',
        anfrage: '${m['anfrage'] ?? ''}',
        ok: m['ok'] == true,
        fingerabdruck: '${m['fingerabdruck'] ?? ''}',
        konto: '${m['konto'] ?? ''}',
      );

  static const antworten = 'antworten';
  static const gelesen = 'gelesen';
  static const verlauf = 'verlauf';

  final String schluessel;

  /// [antworten], [gelesen] oder [verlauf].
  final String art;
  final String convId;
  final String text;

  /// Fest (in Kotlin erzeugt): doppelt ausgefuehrt bleibt es eine Nachricht.
  final String clientMsgId;
  final String anfrage;
  final bool ok;

  /// Was die Person in der Meldung gesehen hat; nur dann wird entschieden.
  final String fingerabdruck;

  /// Person, fuer die die Meldung galt; nur fuer sie wird ausgefuehrt.
  final String konto;
}

/// [verworfen]: gehoert einer anderen Person – still weg (keine Fehlermeldung,
/// die zeigte der neuen Person Text der alten).
enum AuftragsStand { erledigt, spaeter, fehler, verworfen }

typedef AuftragsErgebnis = ({AuftragsStand stand, String? text});

const AuftragsErgebnis _erledigt = (stand: AuftragsStand.erledigt, text: null);
const AuftragsErgebnis _spaeter = (stand: AuftragsStand.spaeter, text: null);
const AuftragsErgebnis _verworfen = (stand: AuftragsStand.verworfen, text: null);
AuftragsErgebnis _fehler(String t) => (stand: AuftragsStand.fehler, text: t);

/// Einen Knopf mit dem [MessengerDienst] ausfuehren (verbunden).
Future<AuftragsErgebnis> auftragAusfuehren(MessengerDienst d, MeldungAuftrag a, {Duration warten = const Duration(seconds: 15)}) async {
  if (d.stand != DienstStand.live) return _spaeter;
  // nach Abmelden oder Personenwechsel nie unter einer anderen Person ausfuehren
  if (a.konto.isEmpty || a.konto != d.eigeneId) return _verworfen;
  try {
    switch (a.art) {
      case MeldungAuftrag.antworten:
        if (d.speicher.gespraech(a.convId) == null) return _fehler('Den Chat gibt es nicht mehr.');
        await d.senden(a.convId, a.text, clientMsgId: a.clientMsgId.isEmpty ? null : a.clientMsgId);
        // wer antwortet, hat gelesen (wie die Kotlin-App)
        await d.gelesenMarkieren(a.convId);
        return _erledigt;
      case MeldungAuftrag.gelesen:
        return await d.gelesenMarkieren(a.convId) ? _erledigt : _spaeter;
      case MeldungAuftrag.verlauf:
        final e = d.dm;
        if (e is! E2eDm) return _fehler('Verschlüsselung nicht bereit.');
        final bis = DateTime.now().add(warten);
        while (!e.kannEntscheiden) {
          if (DateTime.now().isAfter(bis)) return _spaeter;
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        final q = await e.offeneAnfrage(a.anfrage);
        if (q == null) return _fehler('Die Anfrage ist nicht mehr offen.');
        // Schluessel seit der Meldung geaendert: nichts entscheiden, die Person soll pruefen
        if (a.fingerabdruck.isNotEmpty && q.fingerabdruck != a.fingerabdruck) {
          return _fehler('Der Schlüssel des neuen Geräts stimmt nicht mehr mit der Meldung überein – nichts entschieden. '
              'Bitte im Messenger prüfen.');
        }
        await e.entscheiden(q, a.ok, abwarten: true);
        return _erledigt;
    }
    return _fehler('Unbekannter Knopf.');
  } on ServerNichtErreichbar {
    return _spaeter;
  } on StateError catch (e) {
    return _fehler(e.message);
  } catch (e) {
    Protokoll.schreiben('Meldung: Knopf ${a.art}', e);
    return _fehler('$e');
  }
}

/// Kanal zu android/.../meldung/MeldungKanal.kt.
class MeldungAndroid {
  MeldungAndroid._();

  static const kanal = MethodChannel('ch.rosenweg4303.messenger/meldung');

  static bool get moeglich => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<T?> _rufen<T>(String m, [Object? a]) async {
    if (!moeglich) return null;
    try {
      return await kanal.invokeMethod<T>(m, a);
    } on MissingPluginException {
      return null;
    } catch (e) {
      Protokoll.schreiben('Meldung: $m', e);
      return null;
    }
  }

  /// Meldung zeigen; false = geht hier nicht (dann die einfache Meldung der Basis).
  static Future<bool> zeigen(int id, PushMeldung m) async {
    final a = m.anfrage;
    if (a != null) {
      return await _rufen<bool>('anfrage', {
            'anfrage': a.id,
            'name': a.name,
            'zeit': a.zeit?.millisecondsSinceEpoch ?? 0,
            'fingerabdruck': a.fingerabdruck,
            'konto': m.konto ?? '',
          }) ??
          false;
    }
    if (m.convId.isEmpty) return false;
    return await _rufen<bool>('zeigen', {
          'id': id,
          'convId': m.convId,
          'titel': m.titel,
          'absender': m.absender,
          'chat': m.chat ?? '',
          'text': m.text,
          'nachricht': m.nachricht ?? '',
          'zeit': m.zeit?.millisecondsSinceEpoch ?? 0,
          'antworten': m.antworten,
          'konto': m.konto ?? '',
        }) ??
        false;
  }

  static Future<void> weg(int id) => _rufen<bool>('weg', {'id': id});
  static Future<void> anfrageWeg(String anfrage) => _rufen<bool>('anfrageWeg', {'anfrage': anfrage});
  static Future<void> verknuepfung(String convId, String titel) => _rufen<bool>('verknuepfung', {'convId': convId, 'titel': titel});

  /// Diese Engine fuehrt Knoepfe aus (MessengerDienst laeuft) bzw. nicht mehr.
  static Future<void> bereit(bool ja) => _rufen<bool>(ja ? 'bereit' : 'nichtBereit');

  /// Offene Auftraege von [konto] nehmen (gehoeren dann dieser Engine, bis
  /// erledigt/zurueck); die anderer Personen verwirft Kotlin.
  static Future<List<MeldungAuftrag>> nehmen(String konto) async => [
        for (final m in await _rufen<List<Object?>>('nehmen', {'konto': konto}) ?? const <Object?>[])
          if (m is Map) MeldungAuftrag.aus(m),
      ];

  static Future<void> erledigt(String schluessel) => _rufen<bool>('erledigt', {'schluessel': schluessel});
  static Future<void> zurueck(String schluessel) => _rufen<bool>('zurueck', {'schluessel': schluessel});

  /// Ging nicht: Auftrag weg, Kotlin zeigt den Grund als Meldung.
  static Future<void> fehlgeschlagen(String schluessel, String text) =>
      _rufen<bool>('fehlgeschlagen', {'schluessel': schluessel, 'text': text});

  /// Kurze Engine: FCM-Nachrichten zum Zeigen, offene Auftraege?
  static Future<({List<Map<String, dynamic>> pushes, bool auftraege})> auftrag() async {
    final m = await _rufen<Map<Object?, Object?>>('auftrag');
    return (
      pushes: [
        for (final p in (m?['pushes'] as List<Object?>?) ?? const <Object?>[])
          if (p is Map) {for (final e in p.entries) '${e.key}': e.value},
      ],
      auftraege: m?['auftraege'] == true,
    );
  }

  /// Kurze Engine: fertig? false = inzwischen kam Neues.
  static Future<bool> fertig() async => await _rufen<bool>('fertig') ?? true;

  /// Abmelden: Warteschlange leer, Verknuepfungen der Chats weg.
  static Future<void> abmelden() => _rufen<bool>('abmelden');
}

/// Offene Auftraege mit [d] abarbeiten (verbunden).
Future<void> auftraegeAbarbeiten(MessengerDienst d) async {
  final ich = d.eigeneId;
  if (d.stand != DienstStand.live || ich == null) return;
  for (final a in await MeldungAndroid.nehmen(ich)) {
    final r = await auftragAusfuehren(d, a);
    switch (r.stand) {
      case AuftragsStand.erledigt || AuftragsStand.verworfen:
        await MeldungAndroid.erledigt(a.schluessel);
      case AuftragsStand.spaeter:
        await MeldungAndroid.zurueck(a.schluessel);
      case AuftragsStand.fehler:
        await MeldungAndroid.fehlgeschlagen(a.schluessel, r.text ?? 'Fehler.');
    }
  }
}

/// Verbindet einen [MessengerDienst] (App oder Vordergrund-Dienst) mit den
/// Meldungen in Kotlin: fuehrt Knoepfe aus, sobald Kotlin bittet oder der
/// Dienst (wieder) verbunden ist; zeigt FCM-Meldungen, wenn die eigene
/// Verbindung gerade fehlt ([push]). In der App ([app]): Meldung des
/// geoeffneten Chats weg, Verknuepfung nach vorn.
class MeldungBruecke {
  MeldungBruecke(this.dienst, {this.push, this.app = false});
  final MessengerDienst dienst;

  /// FCM-Datennachricht zu einer Meldung machen (wie `fcmImHintergrund`).
  final Future<void> Function(Map<String, dynamic> daten)? push;
  final bool app;
  var _live = false;
  var _arbeitet = false;
  var _nochmals = false;
  String? _aktiv;

  void anmelden() {
    if (!MeldungAndroid.moeglich) return;
    MeldungAndroid.kanal.setMethodCallHandler(behandeln);
    dienst.addListener(_stand);
    unawaited(MeldungAndroid.bereit(true));
    _stand();
  }

  void abmelden() {
    if (!MeldungAndroid.moeglich) return;
    dienst.removeListener(_stand);
    MeldungAndroid.kanal.setMethodCallHandler(null);
    unawaited(MeldungAndroid.bereit(false));
  }

  @visibleForTesting
  Future<Object?> behandeln(MethodCall c) async {
    switch (c.method) {
      case 'auftraege':
        unawaited(ausfuehren());
      case 'push':
        final a = c.arguments;
        // verbunden: die Nachricht kommt ueber MQTT (Hinweise zeigen sie)
        if (a is Map && dienst.stand != DienstStand.live) {
          unawaited(push?.call({for (final e in a.entries) '${e.key}': e.value}).catchError((Object e) => Protokoll.schreiben('Meldung: FCM', e)));
        }
    }
    return null;
  }

  void _stand() {
    final live = dienst.stand == DienstStand.live;
    if (live && !_live) unawaited(ausfuehren());
    _live = live;
    if (!app) return;
    final id = dienst.aktiv;
    if (id != _aktiv) {
      _aktiv = id;
      final g = id == null ? null : dienst.speicher.gespraech(id);
      if (id != null && g != null) {
        unawaited(meldungWeg(id));
        unawaited(MeldungAndroid.verknuepfung(id, dienst.titel(g)));
      }
    }
  }

  Future<void> ausfuehren() async {
    if (dienst.stand != DienstStand.live) return;
    if (_arbeitet) {
      _nochmals = true; // waehrenddessen gedrueckt: gleich danach nochmals nehmen
      return;
    }
    _arbeitet = true;
    try {
      do {
        _nochmals = false;
        await auftraegeAbarbeiten(dienst);
      } while (_nochmals && dienst.stand == DienstStand.live);
    } catch (e) {
      Protokoll.schreiben('Meldung: Knöpfe', e);
    } finally {
      _arbeitet = false;
    }
  }
}

/// Zeigt Verlaufsanfragen als Meldung mit Knoepfen, solange die App nicht zu
/// sehen ist (in der offenen App fragt das Fenster der MeldungsWache).
class VerlaufsMelder {
  VerlaufsMelder(this.e2e, {required this.vordergrund, required this.zeigen, this.weg = MeldungAndroid.anfrageWeg});
  final E2eDm e2e;
  final bool Function() vordergrund;
  final Future<void> Function(PushMeldung m) zeigen;
  final Future<void> Function(String anfrage) weg;
  final _gezeigt = <String>{};

  void anmelden() {
    e2e.addListener(pruefen);
    pruefen();
  }

  void abmelden() => e2e.removeListener(pruefen);

  @visibleForTesting
  void pruefen() {
    final offen = {for (final a in e2e.anfragen) a.id};
    // anderswo entschieden: Meldung weg
    for (final id in _gezeigt.difference(offen).toList()) {
      _gezeigt.remove(id);
      unawaited(weg(id));
    }
    if (vordergrund()) return;
    for (final a in e2e.anfragen) {
      if (_gezeigt.add(a.id)) {
        unawaited(zeigen(anfrageMeldung(a, konto: e2e.eigeneId)).catchError((Object e) => Protokoll.schreiben('Meldung: Verlaufsanfrage', e)));
      }
    }
  }
}

/// Kurze Engine ohne Fenster (Einstieg `meldungHintergrund`, gestartet von
/// MeldungKanal.kt), wenn weder App noch Vordergrund-Dienst laeuft: FCM-
/// Meldungen zeigen und Knoepfe ausfuehren – mit einem eigenen MessengerDienst
/// (Client-ID `akt_<geraet>`, damit die App-Verbindung nicht verdraengt wird).
/// Was nicht hinausgeht, bleibt in der Warteschlange fuer die naechste Engine.
Future<void> meldungImHintergrund(RosenwegApp app, {required bool geteilt}) async {
  MessengerDienst? d;
  var ohneVerbindung = false;
  var weiter = true;
  while (weiter) {
    final a = await MeldungAndroid.auftrag();
    for (final p in a.pushes) {
      try {
        final m = await pushAuswerten(app, p, geteilt: geteilt).timeout(const Duration(seconds: 20));
        if (m != null) await meldungZeigen(app, m);
      } catch (e) {
        Protokoll.schreiben('Meldung: FCM im Hintergrund', e);
      }
    }
    if (a.auftraege && !ohneVerbindung) {
      try {
        d ??= await _dienstStarten(app, geteilt);
        if (d.stand == DienstStand.live) {
          await auftraegeAbarbeiten(d).timeout(const Duration(seconds: 45));
        } else {
          ohneVerbindung = true; // bleibt in der Warteschlange
        }
      } catch (e) {
        Protokoll.schreiben('Meldung: Knöpfe im Hintergrund', e);
      }
    }
    if (d != null) {
      // QoS 1: kurz warten, damit der Broker alles hat; dann sauber trennen
      await Future<void>.delayed(const Duration(seconds: 2));
      d.dispose();
      d = null;
    }
    weiter = !await MeldungAndroid.fertig();
  }
}

Future<MessengerDienst> _dienstStarten(RosenwegApp app, bool geteilt) async {
  final d = MessengerTeile(app, geteilt: geteilt).dienst(kennungVorsilbe: 'akt', notfallSelbstWiederholen: false);
  d.sichtbar(false); // „gelesen“ nur, wenn die Person es will (Knopf)
  await d.starten();
  if (d.stand != DienstStand.live) {
    final ok = Completer<void>();
    void horchen() {
      if (d.stand == DienstStand.live && !ok.isCompleted) ok.complete();
    }

    d.addListener(horchen);
    try {
      await ok.future.timeout(const Duration(seconds: 20));
    } catch (_) {
    } finally {
      d.removeListener(horchen);
    }
  }
  return d;
}
