// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';

import 'package:rosenweg_basis/rosenweg_basis.dart' show DesktopMeldungen;
import 'package:tray_manager/tray_manager.dart';

int? _zuletzt;

Future<void> trayUngelesen(String name, int gesamt) async {
  if (!(Platform.isLinux || Platform.isMacOS || Platform.isWindows)) return;
  if (DesktopMeldungen.aktuell?.an.value != true || gesamt == _zuletzt) return;
  _zuletzt = gesamt;
  try {
    await trayManager.setToolTip(gesamt == 0 ? name : '$name – $gesamt ungelesen');
  } catch (_) {}
  if (Platform.isMacOS || Platform.isLinux) {
    try {
      await trayManager.setTitle(gesamt == 0 ? '' : '$gesamt');
    } catch (_) {}
  }
}
