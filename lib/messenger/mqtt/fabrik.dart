// SPDX-License-Identifier: GPL-3.0-or-later
// MQTT-Client je Plattform: Dart-Sockets (dart:io) auf Telefon und Desktop,
// im Browser nur WebSocket (MqttBrowserClient).
export 'fabrik_io.dart' if (dart.library.js_interop) 'fabrik_web.dart';
