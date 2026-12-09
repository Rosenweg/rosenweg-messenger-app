// SPDX-License-Identifier: GPL-3.0-or-later

/// Benannte Texte lesen und schreiben (eine Datei je Name).
abstract class Ablage {
  Future<String?> lesen(String name);
  Future<void> schreiben(String name, String inhalt);
  Future<void> entfernen(String name);

  /// Alles loeschen (Abmelden, Zugang widerrufen, Personenwechsel).
  Future<void> allesLoeschen();
}

/// Nur im Speicher (Tests, Attrappe, Browser).
class SpeicherAblage implements Ablage {
  final inhalt = <String, String>{};
  @override
  Future<String?> lesen(String name) async => inhalt[name];
  @override
  Future<void> schreiben(String name, String text) async => inhalt[name] = text;
  @override
  Future<void> entfernen(String name) async => inhalt.remove(name);
  @override
  Future<void> allesLoeschen() async => inhalt.clear();
}
