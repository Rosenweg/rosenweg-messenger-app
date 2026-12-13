// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';

import 'package:rosenweg_basis/rosenweg_basis.dart' show DesktopMeldungen;
import 'package:tray_manager/tray_manager.dart';

int? _zuletzt;

Future<void> trayUngelesen(String name, int gesamt) async {
  if (!(Platform.isLinux || Platform.isMacOS || Platform.isWindows)) return;
  if (DesktopMeldungen.aktuell?.an.value != true || gesamt == _zuletzt) return;
  _zuletzt = gesamt;
  // Das Symbol legt rosenweg_basis an (TrayDienst); hier nur Hinweis und Zahl.
  try {
    for (final symbol in TrayManager.instance.getAll()) {
      symbol.setTooltip(gesamt == 0 ? name : '$name – $gesamt ungelesen');
      if (Platform.isMacOS || Platform.isLinux) {
        symbol.setTitle(gesamt == 0 ? '' : '$gesamt');
      }
    }
  } catch (_) {}
}
