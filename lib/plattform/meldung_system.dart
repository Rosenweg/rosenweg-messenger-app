// SPDX-License-Identifier: GPL-3.0-or-later
/// Meldungen des Systems fuer den Messenger: je Chat eine (neue ersetzt die
/// alte). Den Notfall-Alarm auf Android (Sirene, Vollbild, Wiederholung) macht
/// Kotlin (android/.../notfall/, lib/plattform/notfall_android.dart); hier
/// bleibt er fuer die anderen Plattformen. Gemeinsam fuer die laufende App,
/// den Vordergrund-Dienst und den FCM-Hintergrund.
///
/// Android: Chat-Meldungen im Nachrichtenstil mit „Antworten“ und „Als gelesen
/// markieren“, Verlaufsanfragen mit „Bestätigen“/„Ablehnen“ (Kotlin,
/// lib/plattform/meldung_android.dart); sonst die einfache Meldung der Basis.
library;

import 'package:flutter/foundation.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/push_inhalt.dart';
import 'meldung_android.dart';

/// Ziel beim Antippen: `chat:<convId>` bzw. `verlauf`.
String meldungsZiel(String convId) => convId.isEmpty ? 'verlauf' : 'chat:$convId';

/// convId aus dem Ziel einer angetippten Meldung (oder null).
String? chatAusZiel(String? ziel) => ziel != null && ziel.startsWith('chat:') ? ziel.substring(5) : null;

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

Future<void> meldungZeigen(RosenwegApp app, PushMeldung m) async {
  // Android: Notfall und Entwarnung macht der Alarm in Kotlin (notfall/), auch aus FCM
  if (_android && (m.notfall || m.entwarnung)) return;
  if (_android && await MeldungAndroid.zeigen(meldungsId(m.convId), m)) return;
  await Benachrichtigung.einrichten(app);
  await Benachrichtigung.zeigen(
    id: meldungsId(m.convId),
    titel: m.titel,
    text: m.text,
    ziel: meldungsZiel(m.convId),
    kanal: m.notfall ? 'notfall' : 'nachrichten',
  );
}

/// Meldung eines Chats wegnehmen (gelesen, bestaetigt).
Future<void> meldungWeg(String convId) async {
  try {
    await Benachrichtigung.entfernen(meldungsId(convId));
    if (_android) await MeldungAndroid.weg(meldungsId(convId));
  } catch (_) {}
}
