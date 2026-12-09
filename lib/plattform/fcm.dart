// SPDX-License-Identifier: GPL-3.0-or-later
/// FCM (Android, iOS): das Geraete-Token beim message-store anmelden
/// (`POST /api/push/fcm`), Datennachrichten im Hintergrund zu Meldungen machen.
/// Der Server schickt nur Kennungen; Text und Absender holt die App selbst
/// (DMs entschluesselt sie auf dem Geraet). Ohne Firebase-Angaben (Fork ohne
/// google-services.json) oder ohne Schluessel am Server ist FCM still aus.
library;

import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../app.dart';
import '../messenger/aufbau.dart';
import '../messenger/erweiterungen.dart';
import '../messenger/store_api.dart';
import 'meldung_system.dart';

bool get fcmMoeglich => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

Future<bool>? _firebase;

/// Firebase einmal starten; false = FCM aus (keine Angaben, Fehler).
Future<bool> firebaseBereit() => _firebase ??= () async {
      if (!fcmMoeglich) return false;
      try {
        if (Firebase.apps.isEmpty) await Firebase.initializeApp();
        return true;
      } catch (e) {
        Protokoll.schreiben('FCM: Firebase nicht eingerichtet', e);
        return false;
      }
    }();

/// Beim Start (vor runApp): Hintergrund-Empfang anmelden.
Future<void> fcmEinrichten() async {
  if (!fcmMoeglich) return;
  try {
    FirebaseMessaging.onBackgroundMessage(fcmImHintergrund);
  } catch (e) {
    Protokoll.schreiben('FCM: Hintergrund', e);
  }
}

/// Geteiltes Telefon? (fuer den Hintergrund ohne Sitzung gemerkt)
Future<void> geteiltMerken(bool geteilt) async => (await AppSpeicher.app('messenger')).schreiben('geteilt', geteilt);

Future<bool> _geteilt() async => (await (await AppSpeicher.app('messenger')).lesen('geteilt')) == true;

/// Datennachricht, waehrend die App nicht im Vordergrund ist (eigener Isolate).
@pragma('vm:entry-point')
Future<void> fcmImHintergrund(RemoteMessage r) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  try {
    await firebaseBereit();
    final m = await pushAuswerten(appAngaben, r.data, geteilt: await _geteilt()).timeout(const Duration(seconds: 20));
    if (m != null) await meldungZeigen(appAngaben, m);
  } catch (e) {
    Protokoll.schreiben('FCM: Meldung im Hintergrund', e);
  }
}

class FcmZustellung implements Zustellung {
  FcmZustellung({this.beiNachricht});

  /// Datennachricht bei offener App (z. B. neu verbinden, wenn getrennt).
  final void Function(Map<String, dynamic> daten)? beiNachricht;

  String? _token;
  String? _geraet;
  StoreApi? _api;
  StreamSubscription<String>? _neu;
  StreamSubscription<RemoteMessage>? _vorn;
  var _erlaubnis = false;

  @override
  Future<void> verbunden(StoreApi api, String geraetId) async {
    _api = api;
    _geraet = geraetId;
    if (!await firebaseBereit()) return;
    final fm = FirebaseMessaging.instance;
    if (!_erlaubnis) {
      _erlaubnis = true;
      await fm.requestPermission();
    }
    // Klassisches Registrierungs-Token: der message-store schickt ueber die
    // HTTP-v1-API an `token` (register()/FID waere ein anderes Verfahren).
    // ignore: deprecated_member_use
    final t = await fm.getToken();
    if (t != null) await _anmelden(t);
    // ignore: deprecated_member_use
    _neu ??= fm.onTokenRefresh.listen((t) => unawaited(_anmelden(t)));
    _vorn ??= FirebaseMessaging.onMessage.listen((m) => beiNachricht?.call(m.data));
  }

  Future<void> _anmelden(String token) async {
    final api = _api;
    if (api == null) return;
    try {
      await api.json('POST', '/api/push/fcm', {'app': appAngaben.kennung, 'token': token, 'deviceId': _geraet, 'geraet': geraetName()});
      _token = token;
    } catch (e) {
      // 503: am Server noch kein Schluessel fuer diese App – dann eben ohne FCM
      Protokoll.schreiben('FCM: Token anmelden', e);
    }
  }

  @override
  Future<void> abmelden(StoreApi api) async {
    final t = _token;
    _token = null;
    await _neu?.cancel();
    await _vorn?.cancel();
    _neu = null;
    _vorn = null;
    if (t != null) {
      await api.json('DELETE', '/api/push/fcm', {'app': appAngaben.kennung, 'token': t});
    }
    // ignore: deprecated_member_use
    if (await firebaseBereit()) await FirebaseMessaging.instance.deleteToken();
  }
}
