// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

/// [adresse] `wss://host/pfad` (WebSocket mit TLS, Port 443).
MqttClient mqttClientErzeugen(String adresse, String kennung, int port) {
  final c = MqttServerClient.withPort(adresse, kennung, port);
  c.useWebSocket = true;
  c.websocketProtocols = MqttClientConstants.protocolsSingleDefault;
  return c;
}
