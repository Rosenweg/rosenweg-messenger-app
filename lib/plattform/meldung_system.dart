// SPDX-License-Identifier: GPL-3.0-or-later
/// Meldungen des Systems fuer den Messenger: je Chat eine (neue ersetzt die
/// alte), Notfall auf Android als Alarm (eigener Kanal, hoechste Stufe, Wecker-
/// Ton, ganzer Bildschirm). Gemeinsam fuer die laufende App, den
/// Vordergrund-Dienst und den FCM-Hintergrund.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/push_inhalt.dart';

/// Ziel beim Antippen: `chat:<convId>` bzw. `verlauf`.
String meldungsZiel(String convId) => convId.isEmpty ? 'verlauf' : 'chat:$convId';

/// convId aus dem Ziel einer angetippten Meldung (oder null).
String? chatAusZiel(String? ziel) => ziel != null && ziel.startsWith('chat:') ? ziel.substring(5) : null;

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

Future<void> meldungZeigen(RosenwegApp app, PushMeldung m) async {
  await Benachrichtigung.einrichten(app);
  if (m.notfall && _android) {
    try {
      await FlutterLocalNotificationsPlugin().show(
        id: meldungsId(m.convId),
        title: m.titel,
        body: m.text,
        payload: meldungsZiel(m.convId),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            '${app.kennung}.notfall',
            'Notfall',
            channelDescription: 'Alarm aus dem Notfall-Kanal, bis „Verstanden“',
            importance: Importance.max,
            priority: Priority.max,
            category: AndroidNotificationCategory.alarm,
            fullScreenIntent: true,
            audioAttributesUsage: AudioAttributesUsage.alarm,
            visibility: NotificationVisibility.public,
            color: const Color(0xFFB71C1C),
            ticker: 'Notfall',
          ),
        ),
      );
      return;
    } catch (e) {
      Protokoll.schreiben('Notfall-Meldung', e);
    }
  }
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
  } catch (_) {}
}
