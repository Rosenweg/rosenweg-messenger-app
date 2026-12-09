// SPDX-License-Identifier: GPL-3.0-or-later
/// Ungelesen im Infobereich (Computer): Hinweistext und – wo es geht (macOS,
/// Linux) – die Zahl neben dem Symbol. Das Symbol selbst richtet die Basis ein
/// (DesktopMeldungen); im Web und auf Telefonen passiert nichts.
library;

export 'tray_zaehler_stub.dart' if (dart.library.ffi) 'tray_zaehler_io.dart';
