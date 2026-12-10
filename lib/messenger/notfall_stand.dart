// SPDX-License-Identifier: GPL-3.0-or-later
/// „Habe ich den Notfall bestätigt?“ beim message-store
/// (`GET /api/notfall/stand?convId=&clientMsgId=|msgId=`). Der Alarm auf
/// Android fragt vor jeder Wiederholung nach: Wer auf einem anderen Gerät
/// „Verstanden“ gedrückt hat, soll hier nicht weiter geweckt werden, auch wenn
/// weder App noch Vordergrund-Dienst laufen (keine MQTT-Verbindung, die die
/// eigene Lesebestätigung sehen würde).
library;

import 'package:rosenweg_basis/rosenweg_basis.dart' show Protokoll;

import 'store_api.dart';

/// true = bestätigt, entwarnt, gelöscht oder abgelaufen: aufhören zu klingeln.
/// Jeder Fehler (Netz, älterer Server ohne Endpunkt) gibt false: lieber weiter
/// klingeln als einen Notfall verschlucken.
Future<bool> notfallErledigt(StoreApi api, {required String convId, String? clientMsgId, int? serverId}) async {
  if (convId.isEmpty || (clientMsgId == null && serverId == null)) return false;
  try {
    final q = Uri(queryParameters: {
      'convId': convId,
      'clientMsgId': ?clientMsgId,
      if (serverId != null) 'msgId': '$serverId',
    }).query;
    final j = await api.json('GET', '/api/notfall/stand?$q');
    return j is Map && j['erledigt'] == true;
  } catch (e) {
    Protokoll.schreiben('Notfall: Stand beim Server', e);
    return false;
  }
}
