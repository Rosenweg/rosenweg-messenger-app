// SPDX-License-Identifier: GPL-3.0-or-later
/// Wo der lokale Speicher seine Dateien ablegt. Telefon und Desktop: Ordner
/// `messenger/` im App-Datenordner. Browser: nur im Speicher (die Web-
/// Version ist eine Vorschau; im Browser bleibt die PWA mit IndexedDB).
library;

export 'ablage_basis.dart';
export 'ablage_io.dart' if (dart.library.js_interop) 'ablage_web.dart';
