// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart' show Protokoll;

import 'ablage_basis.dart';

/// Ordner `messenger/` im App-Datenordner; geht er nicht, im Speicher.
Future<Ablage> standardAblage({String unterordner = 'messenger'}) async {
  try {
    final d = await getApplicationSupportDirectory();
    return OrdnerAblage(Directory('${d.path}${Platform.pathSeparator}$unterordner'));
  } catch (e) {
    Protokoll.schreiben('Messenger: kein App-Ordner, Verlauf nur im Speicher', e);
    return SpeicherAblage();
  }
}

/// Eine JSON-Datei je Name; geschrieben wird erst in eine Zwischendatei, dann
/// umbenannt (kein halber Verlauf nach einem Absturz).
class OrdnerAblage implements Ablage {
  OrdnerAblage(this.ordner);
  final Directory ordner;

  File _datei(String name) => File('${ordner.path}${Platform.pathSeparator}$name.json');

  @override
  Future<String?> lesen(String name) async {
    final f = _datei(name);
    try {
      return await f.exists() ? await f.readAsString() : null;
    } catch (e) {
      Protokoll.schreiben('Messenger: $name nicht lesbar', e);
      return null;
    }
  }

  @override
  Future<void> schreiben(String name, String inhalt) async {
    await ordner.create(recursive: true);
    final f = _datei(name);
    final tmp = File('${f.path}.neu');
    await tmp.writeAsString(inhalt, flush: true);
    await tmp.rename(f.path);
  }

  @override
  Future<void> entfernen(String name) async {
    final f = _datei(name);
    if (await f.exists()) await f.delete();
  }

  @override
  Future<void> allesLoeschen() async {
    if (await ordner.exists()) await ordner.delete(recursive: true);
  }
}
