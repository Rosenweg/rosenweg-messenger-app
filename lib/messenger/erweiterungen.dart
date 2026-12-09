// SPDX-License-Identifier: GPL-3.0-or-later
/// Schnittstellen fuer die naechsten Stufen. Stufe 1a liefert schlichte
/// Umsetzungen; 1b (Ende-zu-Ende, Medien) und 1c (FCM, Vordergrund-Dienst,
/// Desktop-Tray) haengen sich hier ein, ohne den [MessengerDienst] umzubauen.
library;

import 'protokoll.dart';
import 'store_api.dart';
import 'zugang.dart';

/// Ende-zu-Ende fuer Direktnachrichten (`ecdh-p256-aesgcm-v1`, Stufe 1b).
abstract class DmVerschluesselung {
  /// Nach dem Verbinden: Geraeteschluessel anmelden (`POST /api/devices`),
  /// Verlauf anderer Geraete holen (`/api/link/backfill`).
  Future<void> bereit(StoreApi api, MessengerKonto konto, String geraetId);

  /// Klartext oder null (nicht fuer dieses Geraet verschluesselt).
  Future<String?> entschluesseln(Gespraech g, Nachricht n);

  /// Buendel `{v, alg, epk, perDevice}` fuer alle Geraete beider Seiten.
  /// Wirft, wenn das Gegenueber noch kein Geraet hat.
  Future<Map<String, dynamic>> verschluesseln(Gespraech g, String klartext);

  /// `keys/<uid>`: ein eigenes Geraet hat einen neuen Schluessel.
  void schluesselGeaendert();

  /// `inbox/<uid>` mit Verlaufsanfrage/-entscheid.
  void inbox(InboxArt art, Map<String, dynamic> ereignis);

  bool get kann;
}

/// Stufe 1a: keine Direktnachrichten (Anzeige "kommt mit Stufe 1b").
class OhneDm implements DmVerschluesselung {
  const OhneDm();
  @override
  Future<void> bereit(StoreApi api, MessengerKonto konto, String geraetId) async {}
  @override
  Future<String?> entschluesseln(Gespraech g, Nachricht n) async => null;
  @override
  Future<Map<String, dynamic>> verschluesseln(Gespraech g, String klartext) =>
      Future.error(UnsupportedError('Direktnachrichten kommen mit der nächsten Version.'));
  @override
  void schluesselGeaendert() {}
  @override
  void inbox(InboxArt art, Map<String, dynamic> ereignis) {}
  @override
  bool get kann => false;
}

/// Hinweise an die Person (Ton, Vibration; ab 1c Systemmeldungen, FCM,
/// Tray-Zaehler). Die Fenster (Notfall, Ankuendigung) zeigt die Oberflaeche
/// selbst nach dem Stand des Dienstes.
abstract class Hinweise {
  /// Fremde neue Nachricht (live).
  void neueNachricht(Gespraech g, Nachricht n, String absender, {required bool imOffenenChat});

  /// Ankuendigung (Kanal) – Fenster plus Ton.
  void ankuendigung(Gespraech g, Nachricht n, String absender);

  /// Notfall – Sirene und Vibration; wiederholt, bis bestaetigt.
  void notfall(Gespraech g, Nachricht n, String absender);

  /// Entwarnung im Notfall-Kanal (sanfter Ton).
  void entwarnung();

  /// Krisenmodus an/aus (`sys/crisis`).
  void krise(bool aktiv);

  /// Ungelesen gesamt (Tray, Startsymbol).
  void ungelesen(int gesamt);
}

/// Nichts tun (Tests).
class StilleHinweise implements Hinweise {
  const StilleHinweise();
  @override
  void neueNachricht(Gespraech g, Nachricht n, String absender, {required bool imOffenenChat}) {}
  @override
  void ankuendigung(Gespraech g, Nachricht n, String absender) {}
  @override
  void notfall(Gespraech g, Nachricht n, String absender) {}
  @override
  void entwarnung() {}
  @override
  void krise(bool aktiv) {}
  @override
  void ungelesen(int gesamt) {}
}
