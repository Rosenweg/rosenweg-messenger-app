// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';
import 'package:rosenweg_messenger_app/plattform/selbst_loeschen.dart';
import 'package:rosenweg_messenger_app/seiten/einstellungen.dart';

void main() {
  setUpAll(() => Protokoll.nurKonsole = true);
  tearDown(SelbstLoeschen.zuruecksetzen);

  test('vorLoeschen und nachLoeschen rufen die angemeldeten Schritte', () async {
    final l = <String>[];
    final weg = SelbstLoeschen.anmelden(vorher: () async => l.add('vor'), nachher: () async => l.add('nach'));
    expect(await SelbstLoeschen.behandeln(const MethodCall('vorLoeschen')), isTrue);
    expect(await SelbstLoeschen.behandeln(const MethodCall('nachLoeschen')), isTrue);
    expect(l, ['vor', 'nach']);
    weg();
    expect(await SelbstLoeschen.behandeln(const MethodCall('vorLoeschen')), isTrue);
    expect(l, ['vor', 'nach'], reason: 'abgemeldet');
  });

  test('Ein Schritt geht schief: die anderen laufen, Antwort false (dann keine Bestaetigung)', () async {
    final l = <String>[];
    SelbstLoeschen.anmelden(vorher: () async => throw StateError('kaputt'));
    SelbstLoeschen.anmelden(vorher: () async => l.add('zweiter'));
    expect(await SelbstLoeschen.behandeln(const MethodCall('vorLoeschen')), isFalse);
    expect(l, ['zweiter']);
  });

  test('Ein Schritt haengt: Frist, Antwort false', () async {
    SelbstLoeschen.anmelden(vorher: () => Completer<void>().future);
    expect(await SelbstLoeschen.behandeln(const MethodCall('vorLoeschen')), isFalse);
  });

  test('Unbekannte Methode', () {
    expect(SelbstLoeschen.behandeln(const MethodCall('anders')), throwsA(isA<MissingPluginException>()));
  });

  test('Einstellungen der Person vergessen, auch im Zwischenspeicher', () async {
    final s = AppSpeicher.imSpeicher();
    final e = MessengerEinstellungen(s);
    await e.laden();
    await e.setzen('toene', false);
    await e.setzen('vibration', false);
    await s.schreiben('ohne_internet', true);
    await s.schreiben('speicher_warnung_bis', 123);
    await e.vergessen();
    expect(e.toene, isTrue);
    expect(e.vibration, isTrue);
    for (final k in MessengerEinstellungen.alleSchluessel) {
      expect(await s.lesen(k), isNull, reason: k);
    }
  });
}
