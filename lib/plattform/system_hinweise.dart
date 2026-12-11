// SPDX-License-Identifier: GPL-3.0-or-later
/// Hinweise mit Meldungen des Systems (Stufe 1c): ist die App nicht im
/// Vordergrund, kommt eine Systemmeldung (je Chat eine; Notfall als Alarm).
/// Im Vordergrund klingt es nur ([innen], Ton und Vibration). Der Notfall
/// meldet sich immer, bis er bestaetigt ist. Ungelesen und Krise gehen an
/// Rueckrufe (Infobereich am Computer, Vordergrund-Dienst auf Android).
library;

import 'dart:async';

import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/erweiterungen.dart';
import '../messenger/protokoll.dart';
import '../messenger/push_inhalt.dart';
import 'meldung_system.dart';
import 'notfall_android.dart';

class SystemHinweise implements Hinweise {
  SystemHinweise({
    required this.app,
    required this.innen,
    required this.vordergrund,
    this.beiKrise,
    this.beiUngelesen,
    this.meldung = meldungZeigen,
    this.notfallNativ,
    this.konto,
  });

  final RosenwegApp app;
  final Hinweise innen;

  /// Sieht die Person die App gerade? (Lebenszyklus bzw. Fenster)
  final bool Function() vordergrund;
  final void Function(bool aktiv)? beiKrise;
  final void Function(int gesamt)? beiUngelesen;

  /// Zum Testen ersetzbar.
  final Future<void> Function(RosenwegApp app, PushMeldung m) meldung;

  /// Android: Alarm in Kotlin (Sirene, Vollbild, Wiederholung) statt Systemmeldung.
  final NotfallNativ? notfallNativ;

  /// Angemeldete Person (Knoepfe der Meldung gelten nur fuer sie).
  final String? Function()? konto;

  static String _kurz(String s, int n) => s.length <= n ? s : '${s.substring(0, n - 1)}…';

  void _zeigen(PushMeldung m) => unawaited(meldung(app, m).catchError((Object e) => Protokoll.schreiben('Systemmeldung', e)));

  String _titel(Gespraech g, String absender) => g.istDm || g.titel == null ? absender : '$absender · ${g.titel}';

  /// Meldung zu einer Nachricht; mit Absender, Chat und Kennung fuer die
  /// Meldung im Nachrichtenstil (Android, Knoepfe „Antworten“/„gelesen“).
  PushMeldung _nachricht(Gespraech g, Nachricht n, String absender) => PushMeldung(
        convId: g.id,
        titel: _kurz(_titel(g, absender), 80),
        text: _kurz(n.vorschau, 140),
        absender: absender,
        chat: g.istDm ? null : g.titel,
        nachricht: n.clientMsgId,
        zeit: n.zeit,
        // Kanaele: nur bestimmte Personen schreiben – dort kein „Antworten“
        antworten: !g.istKanal,
        konto: konto?.call(),
      );

  @override
  void neueNachricht(Gespraech g, Nachricht n, String absender, {required bool imOffenenChat}) {
    innen.neueNachricht(g, n, absender, imOffenenChat: imOffenenChat);
    if (vordergrund() || g.istKanal) return; // Kanaele: ankuendigung()
    _zeigen(_nachricht(g, n, absender));
  }

  @override
  void ankuendigung(Gespraech g, Nachricht n, String absender) {
    innen.ankuendigung(g, n, absender);
    if (vordergrund()) return;
    _zeigen(_nachricht(g, n, absender));
  }

  @override
  void notfall(Gespraech g, Nachricht n, String absender) {
    innen.notfall(g, n, absender);
    final nativ = notfallNativ;
    if (nativ != null) {
      unawaited(nativ.ausloesen(g, n, absender).catchError((Object e) {
        Protokoll.schreiben('Notfall-Alarm', e);
        return false;
      }));
      return;
    }
    // immer, auch im Vordergrund: auf dem Sperrbildschirm und im Verlauf sichtbar
    _zeigen(PushMeldung(convId: g.id, titel: _kurz('🚨 NOTFALL · $absender', 80), text: _kurz(n.vorschau, 140), notfall: true));
  }

  @override
  void entwarnung() {
    innen.entwarnung();
    final nativ = notfallNativ;
    if (nativ != null) {
      unawaited(nativ.entwarnung().catchError((Object e) => Protokoll.schreiben('Entwarnung', e)));
      return;
    }
    _zeigen(const PushMeldung(convId: notfallKanal, titel: 'Entwarnung', text: 'Der Notfall ist aufgehoben.', entwarnung: true));
  }

  @override
  void notfallBestaetigt(String convId) {
    innen.notfallBestaetigt(convId);
    unawaited(meldungWeg(convId));
    unawaited(notfallNativ?.quittiert(convId));
  }

  @override
  void krise(bool aktiv) {
    innen.krise(aktiv);
    beiKrise?.call(aktiv);
  }

  @override
  void ungelesen(int gesamt) {
    innen.ungelesen(gesamt);
    beiUngelesen?.call(gesamt);
  }
}
