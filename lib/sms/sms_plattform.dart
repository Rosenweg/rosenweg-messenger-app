// SPDX-License-Identifier: GPL-3.0-or-later
/// Weg zur SMS-Technik von Android (android/.../sms/SmsKanal.kt). Auf allen
/// anderen Plattformen gibt es kein SMS: [SmsPlattform.moeglich] ist false und
/// nichts wird gerufen. Tests setzen eine Attrappe ein.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract class SmsPlattform {
  /// Ein Aufruf; Fehler kommen als Ausnahme.
  Future<Object?> rufen(String methode, [Map<String, Object?>? argumente]);

  /// Ereignisse: {art: neu|geaendert|fehler|modus|eingang|abgespielt, …}
  Stream<Map<Object?, Object?>> get ereignisse;

  /// Nur Android kann SMS.
  static bool get moeglich => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
}

class KanalSmsPlattform implements SmsPlattform {
  static const _methoden = MethodChannel('ch.rosenweg4303.messenger/sms');
  static const _ereignisse = EventChannel('ch.rosenweg4303.messenger/sms_ereignisse');

  Stream<Map<Object?, Object?>>? _strom;

  @override
  Future<Object?> rufen(String methode, [Map<String, Object?>? argumente]) => _methoden.invokeMethod<Object?>(methode, argumente);

  @override
  Stream<Map<Object?, Object?>> get ereignisse =>
      _strom ??= _ereignisse.receiveBroadcastStream().where((e) => e is Map).map((e) => e as Map<Object?, Object?>).asBroadcastStream();
}
