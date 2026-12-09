// SPDX-License-Identifier: GPL-3.0-or-later
/// Ende-zu-Ende fuer Direktnachrichten, Byte fuer Byte wie `pwa/crypto.js`
/// (`ecdh-p256-aesgcm-v1`):
///
/// * Jedes Geraet hat ein ECDH-P-256-Schluesselpaar; nur der oeffentliche
///   Schluessel (roh, 65 Byte, Base64) geht an `POST /api/devices`.
/// * Senden: frisches Wegwerf-Paar; je Zielgeraet
///   ECDH(eph, geraet) → HKDF-SHA256 (salt = iv, info = `rw-dm|` + deviceId)
///   → AES-256-GCM, derselbe Klartext je Geraet. Buendel
///   `{v:1, alg, epk, perDevice:{<deviceId>:{iv, ct}}}`.
/// * Medien: Bytes unter einem frischen AES-256-GCM-Schluessel; Schluessel und
///   IV stehen im verschluesselten Text (`RWMEDIA1|…`).
/// * Signaturschluessel ECDSA P-256 (SHA-256, Format p1363) fuer
///   Verlaufsanfragen; `sigBindProof` = HMAC ueber HKDF(ECDH).
///
/// Reines Dart (pointycastle + crypto), laeuft auf allen Plattformen und im Web.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:pointycastle/export.dart';

const dmAlg = 'ecdh-p256-aesgcm-v1';

final _kurve = ECCurve_secp256r1();

SecureRandom _zufallsquelle() {
  final r = Random.secure();
  return FortunaRandom()..seed(KeyParameter(Uint8List.fromList(List.generate(32, (_) => r.nextInt(256)))));
}

final SecureRandom _zufall = _zufallsquelle();

Uint8List zufallsBytes(int n) => _zufall.nextBytes(n);

String b64(List<int> b) => base64.encode(b);
Uint8List unb64(String s) => base64.decode(s);

Uint8List _zahlBytes(BigInt z, int laenge) {
  final out = Uint8List(laenge);
  var x = z;
  for (var i = laenge - 1; i >= 0; i--) {
    out[i] = (x & BigInt.from(0xff)).toInt();
    x = x >> 8;
  }
  return out;
}

BigInt _bytesZahl(List<int> b) {
  var z = BigInt.zero;
  for (final x in b) {
    z = (z << 8) | BigInt.from(x);
  }
  return z;
}

/// Ein P-256-Schluesselpaar (privater Skalar 32 Byte).
class P256Paar {
  P256Paar._(this.privat, this.oeffentlich);

  final ECPrivateKey privat;
  final ECPublicKey oeffentlich;

  factory P256Paar.neu() {
    final g = ECKeyGenerator()..init(ParametersWithRandom(ECKeyGeneratorParameters(_kurve), _zufall));
    final p = g.generateKeyPair();
    return P256Paar._(p.privateKey, p.publicKey);
  }

  /// Aus dem gespeicherten Skalar (Base64, 32 Byte).
  factory P256Paar.aus(String privatB64) {
    final d = _bytesZahl(unb64(privatB64));
    return P256Paar._(ECPrivateKey(d, _kurve), ECPublicKey(_kurve.G * d, _kurve));
  }

  String get privatB64 => b64(_zahlBytes(privat.d!, 32));

  /// Roh (unkomprimiert, 65 Byte), wie `exportKey('raw')`.
  Uint8List get rohOeffentlich => oeffentlich.Q!.getEncoded(false);
  String get oeffentlichB64 => b64(rohOeffentlich);

  /// ECDH: x-Koordinate des gemeinsamen Punkts (32 Byte), wie `deriveBits(256)`.
  Uint8List gemeinsam(String gegenueberB64) {
    final q = _kurve.curve.decodePoint(unb64(gegenueberB64));
    if (q == null || q.isInfinity) throw ArgumentError('ungueltiger Schluessel');
    final s = (q * privat.d!)!;
    if (s.isInfinity) throw ArgumentError('ungueltiger Schluessel');
    return _zahlBytes(s.x!.toBigInteger()!, 32);
  }

  /// ECDSA P-256 mit SHA-256, Signatur r‖s (je 32 Byte, `p1363`).
  Uint8List signieren(List<int> daten) {
    final s = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))..init(true, PrivateKeyParameter<ECPrivateKey>(privat));
    final sig = s.generateSignature(Uint8List.fromList(daten)) as ECSignature;
    return Uint8List.fromList([..._zahlBytes(sig.r, 32), ..._zahlBytes(sig.s, 32)]);
  }
}

/// HKDF-SHA256 (RFC 5869).
Uint8List hkdf(List<int> ikm, List<int> salz, List<int> info, int laenge) {
  final prk = c.Hmac(c.sha256, salz.isEmpty ? Uint8List(32) : salz).convert(ikm).bytes;
  final out = <int>[];
  var t = <int>[];
  for (var i = 1; out.length < laenge; i++) {
    t = c.Hmac(c.sha256, prk).convert([...t, ...info, i]).bytes;
    out.addAll(t);
  }
  return Uint8List.fromList(out.sublist(0, laenge));
}

Uint8List _gcm(bool verschluesseln, List<int> schluessel, List<int> iv, List<int> daten) {
  final g = GCMBlockCipher(AESEngine())
    ..init(verschluesseln, AEADParameters(KeyParameter(Uint8List.fromList(schluessel)), 128, Uint8List.fromList(iv), Uint8List(0)));
  return g.process(Uint8List.fromList(daten));
}

/// AES-256-GCM, Ergebnis Chiffrat‖Tag wie WebCrypto.
Uint8List aesGcmZu(List<int> schluessel, List<int> iv, List<int> klar) => _gcm(true, schluessel, iv, klar);

/// Wirft bei falschem Tag.
Uint8List aesGcmAuf(List<int> schluessel, List<int> iv, List<int> chiffrat) => _gcm(false, schluessel, iv, chiffrat);

Uint8List _dmSchluessel(P256Paar ich, String gegenueberB64, List<int> iv, String deviceId) =>
    hkdf(ich.gemeinsam(gegenueberB64), iv, utf8.encode('rw-dm|$deviceId'), 32);

/// Ein Zielgeraet.
typedef ZielGeraet = ({String deviceId, String pubkey});

/// Buendel fuer alle [ziele] (je Geraet einmal; unbrauchbare Schluessel werden
/// uebersprungen). Wirft, wenn kein Geraet uebrig bleibt.
Map<String, dynamic> dmVerschluesseln(String klartext, Iterable<ZielGeraet> ziele) {
  final eph = P256Paar.neu();
  final klar = utf8.encode(klartext);
  final je = <String, String>{};
  for (final z in ziele) {
    if (z.deviceId.isNotEmpty && z.pubkey.isNotEmpty) je[z.deviceId] = z.pubkey;
  }
  final perDevice = <String, dynamic>{};
  je.forEach((id, pub) {
    try {
      final iv = zufallsBytes(12);
      final k = _dmSchluessel(eph, pub, iv, id);
      perDevice[id] = {'iv': b64(iv), 'ct': b64(aesGcmZu(k, iv, klar))};
    } catch (_) {
      // ein kaputter Schluessel darf die anderen Geraete nicht aufhalten
    }
  });
  if (perDevice.isEmpty) throw StateError('no recipient device keys');
  return {'v': 1, 'alg': dmAlg, 'epk': eph.oeffentlichB64, 'perDevice': perDevice};
}

/// Klartext fuer [deviceId] oder null (nicht fuer dieses Geraet / kaputt).
String? dmEntschluesseln(Object? buendel, P256Paar ich, String deviceId) {
  if (buendel is! Map || buendel['alg'] != dmAlg) return null;
  final epk = buendel['epk'];
  final per = buendel['perDevice'];
  if (epk is! String || per is! Map) return null;
  final e = per[deviceId];
  if (e is! Map || e['iv'] is! String || e['ct'] is! String) return null;
  try {
    final iv = unb64(e['iv'] as String);
    final k = hkdf(ich.gemeinsam(epk), iv, utf8.encode('rw-dm|$deviceId'), 32);
    return utf8.decode(aesGcmAuf(k, iv, unb64(e['ct'] as String)));
  } catch (_) {
    return null;
  }
}

/// Medien-Bytes verschluesseln (frischer Schluessel).
({Uint8List chiffrat, String key, String iv}) bytesVerschluesseln(List<int> bytes) {
  final k = zufallsBytes(32);
  final iv = zufallsBytes(12);
  return (chiffrat: aesGcmZu(k, iv, bytes), key: b64(k), iv: b64(iv));
}

Uint8List bytesEntschluesseln(List<int> chiffrat, String keyB64, String ivB64) => aesGcmAuf(unb64(keyB64), unb64(ivB64), chiffrat);

/// `sigBindProof` aus crypto.js: Besitzbeweis des E2E-Schluessels.
String sigBindBeweis(P256Paar ich, String ephPubB64, String nonce, String deviceId, String sigPubkey) {
  final k = hkdf(ich.gemeinsam(ephPubB64), utf8.encode(nonce), utf8.encode('rw-sig-bind-key-v1'), 32);
  return b64(c.Hmac(c.sha256, k).convert(utf8.encode('rw-sig-bind-v1|$deviceId|$sigPubkey|$nonce')).bytes);
}

/// Fingerabdruck `ABCD EF01 2345 6789` (SHA-256, 16 Hex-Zeichen).
String fingerabdruck(String pubkeyB64) {
  final h = c.sha256.convert(unb64(pubkeyB64)).toString().toUpperCase().substring(0, 16);
  return [for (var i = 0; i < 16; i += 4) h.substring(i, i + 4)].join(' ');
}

/// Kennzeichen fuer Medien in DMs.
const medienVorsilbe = 'RWMEDIA1|';

/// `RWMEDIA1|{t, m}` → Bildtext und Beschreibung, sonst null.
({String text, Map<String, dynamic> medien})? medienAusKlartext(String? s) {
  if (s == null || !s.startsWith(medienVorsilbe)) return null;
  try {
    final o = jsonDecode(s.substring(medienVorsilbe.length));
    if (o is Map && o['m'] is Map && (o['m'] as Map)['mediaId'] != null) {
      return (text: '${o['t'] ?? ''}', medien: Map<String, dynamic>.from(o['m'] as Map));
    }
  } catch (_) {}
  return null;
}

String medienKlartext(String text, Map<String, dynamic> medien) => '$medienVorsilbe${jsonEncode({'t': text, 'm': medien})}';
