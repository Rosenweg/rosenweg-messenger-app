// SPDX-License-Identifier: GPL-3.0-or-later
/// Meldungen im Browser bei geschlossenem Tab (Web-Fassung): Web-Push mit
/// VAPID wie die PWA (`subscribeWebPush`, pwa/sw.js). Der message-store hat
/// beides – Web-Push (`/api/push/vapid`, `/api/push/subscribe`) und FCM-Tokens
/// (`/api/push/fcm`). FCM im Browser ginge nur mit einer Web-App im
/// Firebase-Projekt, und der Server schickt FCM nur als Datennachricht ohne
/// Anzeige (der Service Worker koennte ohne Anmeldung keinen Text holen).
/// Web-Push dagegen bringt Titel und Text schon mit – bei Direktnachrichten
/// nur „Neue verschlüsselte Nachricht“, nie den Klartext – und laeuft heute
/// ohne Aenderung am Server.
///
/// Ablauf: Einstellung „Meldungen im Browser“ (aus, bis die Person sie
/// einschaltet; die Erlaubnis fragt der Browser nur nach diesem Klick) →
/// eigener Service Worker `web/push_sw.js` (Bereich `push/`, stoert den von
/// Flutter nicht) → Abo mit dem VAPID-Schluessel des Servers →
/// `POST /api/push/subscribe {subscription, deviceId}`. Nach jeder Verbindung
/// wird das Abo erneut gemeldet. Ausschalten oder Abmelden meldet das Abo beim
/// Server ab (`DELETE /api/push/subscribe {endpoint}`) und kuendigt es im
/// Browser. Aeltere Server ohne diesen Endpunkt loeschen es beim naechsten
/// Senden (410 Gone).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart' show Protokoll, fehlerText;

import '../messenger/erweiterungen.dart';
import '../messenger/store_api.dart';
import 'browser_stub.dart' if (dart.library.js_interop) 'browser_web.dart' as plattform;

/// Erlaubnis des Browsers fuer Meldungen (`Notification.permission`).
enum PushErlaubnis { erlaubt, gesperrt, offen }

/// Der Browser-Teil (Service Worker, Push-API, Erlaubnis); fuer Tests ersetzbar.
abstract class BrowserPush {
  /// Service Worker, PushManager und Meldungen vorhanden (sicherer Kontext).
  bool get moeglich;

  PushErlaubnis get erlaubnis;

  /// Fragt den Browser (nur nach einem Klick aufrufen).
  Future<PushErlaubnis> erlaubnisFragen();

  /// Bestehendes Abo; ohne eines und mit [vapidSchluessel] ein neues.
  /// JSON wie `PushSubscription.toJSON()` ({endpoint, keys: {p256dh, auth}}).
  Future<Map<String, dynamic>?> abo({String? vapidSchluessel});

  /// Abo im Browser kuendigen (false = es gab keines).
  Future<bool> abbestellen();

  /// Tipp auf eine Meldung bei offenem Tab: Kennung des Chats.
  Stream<String> get chatGetippt;

  /// Tipp auf eine Meldung ohne offenen Tab: Chat aus der Startadresse (`?chat=`).
  String? get startChat;
}

/// Der Browser dieser Plattform (ausserhalb des Webs: nichts moeglich).
BrowserPush browserPush() => plattform.browserPush();

class WebPushZustellung implements Zustellung {
  WebPushZustellung({required this.gewuenscht, BrowserPush? browser}) : browser = browser ?? browserPush() {
    aktuell = this;
  }

  /// Fuer die Einstellungen (wie `DesktopMeldungen.aktuell` der Basis).
  static WebPushZustellung? aktuell;

  final BrowserPush browser;

  /// Einstellung „Meldungen im Browser“.
  final Future<bool> Function() gewuenscht;

  /// Abo am Server gemeldet (fuer die Einstellungen).
  final angemeldet = ValueNotifier<bool>(false);

  StoreApi? _api;
  String? _geraet;

  bool get moeglich => browser.moeglich;

  @override
  Future<void> verbunden(StoreApi api, String geraetId) async {
    _api = api;
    _geraet = geraetId;
    if (!browser.moeglich || browser.erlaubnis != PushErlaubnis.erlaubt || !await gewuenscht()) return;
    await _abonnieren();
  }

  /// Einschalten nach dem Klick: Erlaubnis fragen, abonnieren (oder bei der
  /// naechsten Verbindung). -> null = gut, sonst Text fuer die Person.
  Future<String?> einschalten() async {
    if (!browser.moeglich) return 'Dieser Browser kann keine Meldungen bei geschlossenem Tab zeigen.';
    var e = browser.erlaubnis;
    if (e == PushErlaubnis.offen) e = await browser.erlaubnisFragen();
    if (e == PushErlaubnis.gesperrt) {
      return 'Meldungen sind für diese Seite im Browser gesperrt. Bitte in den Website-Einstellungen des Browsers erlauben.';
    }
    if (e != PushErlaubnis.erlaubt) return 'Ohne Erlaubnis des Browsers geht es nicht.';
    if (_api == null) return null; // nach dem Verbinden
    try {
      await _abonnieren(werfen: true);
      return null;
    } catch (x) {
      return 'Anmelden der Meldungen ging nicht. ${fehlerText(x)}';
    }
  }

  /// Ausschalten: Abo beim Server abmelden (`DELETE /api/push/subscribe`)
  /// und im Browser kuendigen.
  Future<void> ausschalten() => _kuendigen(_api);

  Future<void> _kuendigen(StoreApi? api) async {
    angemeldet.value = false;
    if (api != null) {
      try {
        final e = (await browser.abo())?['endpoint'];
        if (e is String && e.isNotEmpty) await api.json('DELETE', '/api/push/subscribe', {'endpoint': e});
      } catch (e) {
        // aeltere Server ohne Endpunkt: das Abo verschwindet dort beim naechsten Senden (410)
        Protokoll.schreiben('Web-Push: beim Server abmelden', e);
      }
    }
    try {
      await browser.abbestellen();
    } catch (e) {
      Protokoll.schreiben('Web-Push: abbestellen', e);
    }
  }

  Future<void> _abonnieren({bool werfen = false}) async {
    final api = _api;
    if (api == null) return;
    try {
      var abo = await browser.abo();
      if (abo == null) {
        final r = await api.json('GET', '/api/push/vapid');
        final k = r is Map ? r['vapidPublicKey'] : null;
        if (k is! String || k.isEmpty) throw StateError('Der Server hat keinen Web-Push-Schlüssel.');
        abo = await browser.abo(vapidSchluessel: k);
      }
      if (abo == null) throw StateError('Der Browser gibt kein Abo heraus.');
      await api.json('POST', '/api/push/subscribe', {'subscription': abo, 'deviceId': _geraet});
      angemeldet.value = true;
    } catch (e) {
      // 503: am Server kein VAPID-Schluessel – dann eben nur bei offenem Tab
      Protokoll.schreiben('Web-Push: anmelden', e);
      angemeldet.value = false;
      if (werfen) rethrow;
    }
  }

  @override
  Future<void> abmelden(StoreApi api) async {
    _api = null;
    await _kuendigen(api);
  }
}
