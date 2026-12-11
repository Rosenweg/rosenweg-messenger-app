// SPDX-License-Identifier: GPL-3.0-or-later
/// Browser-Teil (Web-Fassung): Web-Push ueber den eigenen Service Worker
/// `web/push_sw.js` und dauerhafter Speicher (`navigator.storage`). Nur
/// dart:js_interop, kein weiteres Paket.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'web_push.dart';

// ── Bindungen ──

@JS('navigator')
external _Navigator get _navigator;

extension type _Navigator._(JSObject _) implements JSObject {
  external _SwContainer? get serviceWorker;
  external _Speicher? get storage;
}

extension type _Speicher._(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> persisted();
  external JSPromise<JSBoolean> persist();
}

extension type _SwContainer._(JSObject _) implements JSObject {
  external JSPromise<_Registrierung> register(String url, _RegOptionen optionen);
  external void addEventListener(String typ, JSFunction f);
  external void startMessages();
}

extension type _RegOptionen._(JSObject _) implements JSObject {
  external factory _RegOptionen({String scope});
}

extension type _Registrierung._(JSObject _) implements JSObject {
  external JSObject? get active;
  external _PushManager get pushManager;
}

extension type _PushManager._(JSObject _) implements JSObject {
  external JSPromise<_Abo?> getSubscription();
  external JSPromise<_Abo> subscribe(_AboOptionen optionen);
}

extension type _AboOptionen._(JSObject _) implements JSObject {
  external factory _AboOptionen({bool userVisibleOnly, JSUint8Array applicationServerKey});
}

extension type _Abo._(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> unsubscribe();
}

@JS('Notification')
extension type _Meldung._(JSObject _) implements JSObject {
  external static String get permission;
  external static JSPromise<JSString> requestPermission();
}

@JS('JSON.stringify')
external String _alsJson(JSAny? o);

// ── Dauerhafter Speicher ──

Future<bool?> speicherDauerhaft({required bool erbitten}) async {
  final s = _navigator.storage;
  if (s == null || !s.has('persist')) return null;
  var ok = (await s.persisted().toDart).toDart;
  if (!ok && erbitten) ok = (await s.persist().toDart).toDart;
  return ok;
}

// ── Web-Push ──

BrowserPush browserPush() => _BrowserPush();

/// VAPID-Schluessel (base64url) → Bytes fuer `applicationServerKey`.
Uint8List _schluesselBytes(String b64url) {
  final s = b64url.replaceAll('-', '+').replaceAll('_', '/');
  return base64.decode(s.padRight((s.length + 3) ~/ 4 * 4, '='));
}

class _BrowserPush implements BrowserPush {
  _BrowserPush() {
    final c = _navigator.serviceWorker;
    if (c == null) return;
    // Tipp auf eine Meldung bei offenem Tab: der Service Worker schickt {typ: 'chat', convId}
    c.addEventListener(
      'message',
      ((JSObject ev) {
        try {
          final d = jsonDecode(_alsJson(ev.getProperty('data'.toJS)));
          if (d is Map && d['typ'] == 'chat' && d['convId'] is String) _getippt.add(d['convId'] as String);
        } catch (_) {}
      }).toJS,
    );
    c.startMessages();
  }

  final _getippt = StreamController<String>.broadcast();
  Future<_Registrierung>? _reg;

  @override
  bool get moeglich => _navigator.serviceWorker != null && globalContext.has('PushManager') && globalContext.has('Notification');

  @override
  PushErlaubnis get erlaubnis {
    if (!globalContext.has('Notification')) return PushErlaubnis.gesperrt;
    return switch (_Meldung.permission) {
      'granted' => PushErlaubnis.erlaubt,
      'denied' => PushErlaubnis.gesperrt,
      _ => PushErlaubnis.offen,
    };
  }

  @override
  Future<PushErlaubnis> erlaubnisFragen() async {
    await _Meldung.requestPermission().toDart;
    return erlaubnis;
  }

  /// Eigener Bereich `push/`: der Service Worker von Flutter (Bereich der
  /// App) bleibt unberuehrt; Push-Ereignisse kommen trotzdem an. Pfade
  /// relativ zur Basis der Seite (`<base href>` = `/app/<kurzname>/`).
  Future<_Registrierung> _registrierung() async {
    final f = _reg ??= _registrieren();
    try {
      return await f;
    } catch (_) {
      // missglueckt: beim naechsten Mal neu versuchen
      if (identical(_reg, f)) _reg = null;
      rethrow;
    }
  }

  Future<_Registrierung> _registrieren() async {
    final r = await _navigator.serviceWorker!.register('push_sw.js', _RegOptionen(scope: 'push/')).toDart;
    // `ready` gilt nur fuer den Bereich der Seite – also selbst auf „aktiv“ warten
    for (var i = 0; i < 100 && r.active == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (r.active == null) throw StateError('Der Service Worker für Meldungen startet nicht.');
    return r;
  }

  @override
  Future<Map<String, dynamic>?> abo({String? vapidSchluessel}) async {
    final pm = (await _registrierung()).pushManager;
    var a = await pm.getSubscription().toDart;
    if (a == null && vapidSchluessel != null) {
      a = await pm.subscribe(_AboOptionen(userVisibleOnly: true, applicationServerKey: _schluesselBytes(vapidSchluessel).toJS)).toDart;
    }
    if (a == null) return null;
    return Map<String, dynamic>.from(jsonDecode(_alsJson(a)) as Map);
  }

  @override
  Future<bool> abbestellen() async {
    if (_navigator.serviceWorker == null) return false;
    final a = await (await _registrierung()).pushManager.getSubscription().toDart;
    if (a == null) return false;
    return (await a.unsubscribe().toDart).toDart;
  }

  @override
  Stream<String> get chatGetippt => _getippt.stream;

  @override
  String? get startChat {
    final c = Uri.base.queryParameters['chat'];
    return c == null || c.isEmpty ? null : c;
  }
}
