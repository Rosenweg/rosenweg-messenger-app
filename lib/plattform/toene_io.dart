// SPDX-License-Identifier: GPL-3.0-or-later
/// Toene auf Geraeten mit dart:io (siehe toene.dart).
library;

import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _kanal = MethodChannel('ch.rosenweg4303.messenger/toene');

final _dateien = <String, Future<String>>{};
final _speicher = <String, Pointer<Uint8>>{};

Future<Uint8List> _bytes(String asset) async {
  final b = await rootBundle.load(asset);
  return b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes);
}

/// Asset einmal in den Cache schreiben (die Spieler brauchen eine Datei).
Future<String> _datei(String asset) => _dateien[asset] ??= () async {
      final d = Directory('${(await getTemporaryDirectory()).path}/toene');
      await d.create(recursive: true);
      final f = File('${d.path}/${asset.split('/').last}');
      await f.writeAsBytes(await _bytes(asset), flush: true);
      return f.path;
    }();

/// true = spielt (oder spielt gleich).
Future<bool> spielen(String asset) async {
  // in Tests nie einen Spieler starten
  if (Platform.environment.containsKey('FLUTTER_TEST')) return true;
  if (Platform.isWindows) return _windows(asset);
  if (Platform.isLinux) return _linux(await _datei(asset));
  try {
    return await _kanal.invokeMethod<bool>('spielen', {'pfad': await _datei(asset)}) ?? false;
  } on MissingPluginException {
    return false;
  }
}

Future<bool> _linux(String pfad) async {
  for (final (befehl, argumente) in [('paplay', <String>[]), ('pw-play', <String>[]), ('aplay', ['-q'])]) {
    try {
      await Process.start(befehl, [...argumente, pfad], mode: ProcessStartMode.detached);
      return true;
    } on ProcessException {
      // nicht installiert: naechster
    }
  }
  return false;
}

typedef _PlaySoundC = Int32 Function(Pointer<Uint8> ton, IntPtr modul, Uint32 art);
typedef _PlaySoundD = int Function(Pointer<Uint8> ton, int modul, int art);
typedef _GlobalAllocC = Pointer<Uint8> Function(Uint32 art, IntPtr groesse);
typedef _GlobalAllocD = Pointer<Uint8> Function(int art, int groesse);

/// PlaySoundW mit SND_MEMORY: die WAV-Daten bleiben fuer immer im Speicher
/// (vier kleine Dateien), sonst endet ein asynchroner Ton mitten drin.
Future<bool> _windows(String asset) async {
  var p = _speicher[asset];
  if (p == null) {
    final b = await _bytes(asset);
    final alloc = DynamicLibrary.open('kernel32.dll').lookupFunction<_GlobalAllocC, _GlobalAllocD>('GlobalAlloc');
    final neu = alloc(0 /* GMEM_FIXED */, b.length);
    if (neu == nullptr) return false;
    neu.asTypedList(b.length).setAll(0, b);
    _speicher[asset] = p = neu;
  }
  final play = DynamicLibrary.open('winmm.dll').lookupFunction<_PlaySoundC, _PlaySoundD>('PlaySoundW');
  // SND_ASYNC | SND_NODEFAULT | SND_MEMORY
  return play(p, 0, 0x0001 | 0x0002 | 0x0004) != 0;
}
