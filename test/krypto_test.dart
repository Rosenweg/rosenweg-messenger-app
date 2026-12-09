// SPDX-License-Identifier: GPL-3.0-or-later
// Ende-zu-Ende gegen WebCrypto: der Vektor stammt aus Node (WebCrypto, gleiche
// Schritte wie pwa/crypto.js). RW_E2E_AUS=<datei> schreibt die Gegenrichtung
// zum Pruefen mit Node.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rosenweg_messenger_app/messenger/e2e/krypto.dart';

const _webcrypto = r'''{"d":"qPlaDi0MLthr2PRjpMi2DzYgWwUIjqaGJDhr/hJetJg=","pub":"BNbx+QbVUly3UYQxTOz4bfOEk7yEZgtRsBpm2K1vej61OUOyuRS2jDRN2EGZS3ZATvJch2eLYZtIHsce0zRp+20=","bundle":{"v":1,"alg":"ecdh-p256-aesgcm-v1","epk":"BPnnoR5n4dkN2PSARcSjIuMp7I1jAu0knHijmpAqZnipB0HmRAmxaUHxFJcyYMzf9d5cq6oBN6xkdN+zQw/MXDg=","perDevice":{"dev_test":{"iv":"vQ6cgCBsuE32kiWa","ct":"fXhXVQD9teKp3vDUZscbkcPfrbiGpSLBS/d5xSOOovxkxo2BLx8mL3Bx"}}},"ephPub":"BP5/LeYvIpUkEQH4gSgU/ST3Y/NL6MCOQsqJDTIxm1Cl8h/Q1p6tv2N18BNCmRMYIue4Tc5Z7hkwKbg5OHJPORk=","mac":"WQ1tHiTV6hhvh7BiHnCHd1qtubmNOvlaCNYFv5IRb5k=","fp":"2D1E 9342 5129 9D1C"}''';

void main() {
  final v = jsonDecode(_webcrypto) as Map<String, dynamic>;

  test('WebCrypto-Buendel entschluesseln', () {
    final ich = P256Paar.aus(v['d'] as String);
    expect(ich.oeffentlichB64, v['pub']);
    expect(dmEntschluesseln(v['bundle'], ich, 'dev_test'), 'Grüezi 🌹 aus WebCrypto');
    expect(dmEntschluesseln(v['bundle'], ich, 'dev_anders'), isNull);
    expect(dmEntschluesseln(v['bundle'], P256Paar.neu(), 'dev_test'), isNull);
  });

  test('sigBindProof und Fingerabdruck wie crypto.js', () {
    final ich = P256Paar.aus(v['d'] as String);
    expect(sigBindBeweis(ich, v['ephPub'] as String, 'n123', 'dev_test', 'SIGPUB'), v['mac']);
    expect(fingerabdruck(v['pub'] as String), v['fp']);
  });

  test('hin und zurueck, mehrere Geraete, kaputter Schluessel', () {
    final a = P256Paar.neu();
    final b = P256Paar.neu();
    final bu = dmVerschluesseln('Hallo', [
      (deviceId: 'a', pubkey: a.oeffentlichB64),
      (deviceId: 'b', pubkey: b.oeffentlichB64),
      (deviceId: 'kaputt', pubkey: 'AAAA'),
    ]);
    expect((bu['perDevice'] as Map).keys, unorderedEquals(['a', 'b']));
    expect(dmEntschluesseln(jsonDecode(jsonEncode(bu)), a, 'a'), 'Hallo');
    expect(dmEntschluesseln(bu, b, 'b'), 'Hallo');
    expect(() => dmVerschluesseln('x', [(deviceId: 'k', pubkey: 'AAAA')]), throwsStateError);
  });

  test('Medien und RWMEDIA1', () {
    final m = bytesVerschluesseln(utf8.encode('Bilddaten'));
    expect(utf8.decode(bytesEntschluesseln(m.chiffrat, m.key, m.iv)), 'Bilddaten');
    final t = medienKlartext('Schau', {'mediaId': 'm1', 'key': m.key, 'iv': m.iv, 'mtype': 'image'});
    expect(medienAusKlartext(t)!.text, 'Schau');
    expect(medienAusKlartext(t)!.medien['mediaId'], 'm1');
    expect(medienAusKlartext('Hallo'), isNull);
  });

  test('Gegenrichtung fuer Node', () {
    final ziel = Platform.environment['RW_E2E_AUS'];
    final ich = P256Paar.neu();
    final sig = P256Paar.neu();
    final bu = dmVerschluesseln('Grüezi aus Dart 🌹', [(deviceId: 'dev_test', pubkey: ich.oeffentlichB64)]);
    final m = bytesVerschluesseln(utf8.encode('Medien aus Dart'));
    const text = 'rw-history-decision-v1|q1|confirm|n|FP|dev';
    final j = {
      'd': ich.privatB64, 'pub': ich.oeffentlichB64, 'bundle': bu,
      'sigPub': sig.oeffentlichB64, 'sig': b64(sig.signieren(utf8.encode(text))), 'text': text,
      'mkey': m.key, 'miv': m.iv, 'mct': b64(m.chiffrat),
    };
    if (ziel != null) File(ziel).writeAsStringSync(jsonEncode(j));
  });
}
