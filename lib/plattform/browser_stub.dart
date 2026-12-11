// SPDX-License-Identifier: GPL-3.0-or-later
/// Ausserhalb des Browsers: kein Web-Push, kein Browser-Speicher.
library;

import 'web_push.dart';

BrowserPush browserPush() => const _KeinBrowser();

Future<bool?> speicherDauerhaft({required bool erbitten}) async => null;

class _KeinBrowser implements BrowserPush {
  const _KeinBrowser();
  @override
  bool get moeglich => false;
  @override
  PushErlaubnis get erlaubnis => PushErlaubnis.gesperrt;
  @override
  Future<PushErlaubnis> erlaubnisFragen() async => PushErlaubnis.gesperrt;
  @override
  Future<Map<String, dynamic>?> abo({String? vapidSchluessel}) async => null;
  @override
  Future<bool> abbestellen() async => false;
  @override
  Stream<String> get chatGetippt => const Stream.empty();
  @override
  String? get startChat => null;
}
