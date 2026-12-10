// SPDX-License-Identifier: GPL-3.0-or-later
/// Toene im Browser (siehe toene.dart): Audio-Element. Vor dem ersten Tippen
/// sperrt der Browser den Ton – dann bleibt es still (wie die PWA).
library;

import 'dart:js_interop';

@JS('Audio')
extension type _Audio._(JSObject _) implements JSObject {
  external factory _Audio(String src);
  external JSPromise<JSAny?> play();
}

Future<bool> spielen(String asset) async {
  try {
    // Flutter Web legt Assets unter assets/<Schluessel> ab
    await _Audio('assets/$asset').play().toDart;
    return true;
  } catch (_) {
    return true; // gesperrt: kein Ersatzklick
  }
}
