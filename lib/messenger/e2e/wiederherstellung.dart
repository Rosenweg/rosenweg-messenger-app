// SPDX-License-Identifier: GPL-3.0-or-later
/// Wiederherstellungscode: ein ausgedruckter Code bestätigt ein neues Gerät,
/// wenn kein bestätigtes mehr da ist. Darstellung (Crockford-Base32 mit
/// Prüfzeichen, 7 Vierergruppen) und Ableitung (Argon2id) sind dieselben wie in
/// Rosenweg Passwort (`passwort_krypto`, docs/krypto.md dort).
///
/// ```
/// K     = Argon2id(Code-Bytes, Salz 16, ops 3, 64 MiB)            (32 Byte)
/// Seed  = crypto_kdf(K, id 1, "rwmsgrec")                         (32 Byte)
/// Paar  = Ed25519 aus Seed (crypto_sign_seed_keypair)
/// ```
///
/// Der Server (message-store, recovery.js) kennt nur Salz, Parameter und den
/// öffentlichen Schlüssel. Hinterlegen darf nur ein bestätigtes Gerät
/// (ECDSA-Signatur des Geräts + Ed25519-Signatur des neuen Code-Schlüssels über
/// [hinterlegenText]); ein Gerät bestätigen geht mit der Ed25519-Signatur über
/// [bestaetigenText].
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:passwort_krypto/passwort_krypto.dart' show Argon2Parameter, Krypto;
import 'package:sodium/sodium_sumo.dart';

export 'package:passwort_krypto/passwort_krypto.dart' show Krypto;

/// Kontext für crypto_kdf (genau 8 Zeichen).
const _kdfKontext = 'rwmsgrec';

Future<Krypto>? _krypto;

/// libsodium laden (Web: sodium.js, sonst FFI), einmal je Lauf.
Future<Krypto> kryptoLaden() => _krypto ??= Future(() async => Krypto(await SodiumSumoInit.init()));

/// Stand beim Server (`GET /api/recovery`).
class CodeStand {
  const CodeStand({required this.vorhanden, required this.kannErzeugen, required this.vertraut, this.erstellt, this.benutzt, this.salz, this.ops, this.mem});

  /// null = der Server kennt den Wiederherstellungscode (noch) nicht.
  static CodeStand? aus(Object? j) {
    if (j is! Map || j['exists'] is! bool) return null;
    return CodeStand(
      vorhanden: j['exists'] as bool,
      kannErzeugen: j['canSet'] == true,
      vertraut: j['trusted'] == true,
      erstellt: j['createdAt'] == null ? null : DateTime.tryParse('${j['createdAt']}')?.toLocal(),
      benutzt: j['lastUsedAt'] == null ? null : DateTime.tryParse('${j['lastUsedAt']}')?.toLocal(),
      salz: j['salt'] is String ? j['salt'] as String : null,
      ops: j['ops'] is int ? j['ops'] as int : null,
      mem: j['mem'] is int ? j['mem'] as int : null,
    );
  }

  /// Die Person hat einen Code hinterlegt.
  final bool vorhanden;

  /// Dieses Gerät darf einen Code hinterlegen oder ersetzen (bestätigt, mit Signaturschlüssel).
  final bool kannErzeugen;

  /// Dieses Gerät ist bestätigt.
  final bool vertraut;
  final DateTime? erstellt;
  final DateTime? benutzt;

  /// Salz (Base64) und Argon2id-Aufwand des hinterlegten Codes – kein Geheimnis,
  /// damit leitet das Gerät den Schlüssel ab, bevor es die Sicherheitsabfrage holt.
  final String? salz;
  final int? ops;
  final int? mem;
}

/// Frisch erzeugter Code, noch nicht beim Server hinterlegt.
class NeuerCode {
  NeuerCode._(this.text, this._bytes);

  /// Zum Anzeigen und Ausdrucken: `R80M-2T4J-…` (7 Vierergruppen).
  final String text;
  final Uint8List _bytes;

  /// Die Vierergruppen einzeln (zur Kontrolle beim Abtippen).
  List<String> get gruppen => text.split('-');
}

/// Schlüssel aus dem Code: unterschreibt und nennt seinen öffentlichen Teil.
class CodeSchluessel {
  CodeSchluessel._(this._k, this._paar);
  final Krypto _k;
  final KeyPair _paar;

  String get oeffentlichB64 => base64.encode(_paar.publicKey);

  String signieren(String text) =>
      base64.encode(_k.sodium.crypto.sign.detached(message: Uint8List.fromList(utf8.encode(text)), secretKey: _paar.secretKey));

  void dispose() => _paar.secretKey.dispose();
}

/// Der Code ist falsch getippt (Länge, Prüfzeichen) – [text] ist für die Person.
class CodeFehler implements Exception {
  CodeFehler(this.text);
  final String text;
  @override
  String toString() => text;
}

NeuerCode neuerCode(Krypto k) {
  final b = k.sodium.randombytes.buf(16);
  return NeuerCode._(k.codeAus(b), b);
}

/// Eingetippten Code lesen (Gross/Klein, Striche, Leerzeichen egal; O→0, I/L→1).
/// Wirft [CodeFehler] bei falscher Länge oder Tippfehler.
Uint8List codeLesen(Krypto k, String eingabe) {
  try {
    return k.codeLesen(eingabe);
  } catch (_) {
    final n = eingabe.replaceAll(RegExp(r'[\s\-]'), '').length;
    throw CodeFehler(n != 28
        ? 'Der Code hat 28 Zeichen (7 Vierergruppen), eingegeben sind $n.'
        : 'Der Code enthält einen Tippfehler. Bitte Zeichen für Zeichen vergleichen.');
  }
}

Uint8List neuesSalz(Krypto k) => k.sodium.randombytes.buf(16);

/// Argon2id und Ableitung des Ed25519-Paars (siehe Kopf der Datei).
CodeSchluessel codeSchluessel(Krypto k, Uint8List codeBytes, Uint8List salz, {required int ops, required int mem}) {
  final haupt = k.codeSchluessel(codeBytes, salz, Argon2Parameter(ops: ops, mem: mem));
  try {
    final seed = k.sodium.crypto.kdf.deriveFromKey(masterKey: haupt, context: _kdfKontext, subkeyId: BigInt.one, subkeyLen: 32);
    try {
      return CodeSchluessel._(k, k.sodium.crypto.sign.seedKeyPair(seed));
    } finally {
      seed.dispose();
    }
  } finally {
    haupt.dispose();
  }
}

CodeSchluessel schluesselFuerNeuenCode(Krypto k, NeuerCode c, Uint8List salz) =>
    codeSchluessel(k, c._bytes, salz, ops: standardOps, mem: standardMem);

/// Standard wie Rosenweg Passwort (128 Bit Zufall brauchen keinen höheren Aufwand).
const standardOps = 3;
const standardMem = 64 * 1024 * 1024;

/// Titel und Text zu einem Code-Ereignis des Servers (Inbox `recovery-<art>`,
/// FCM `typ: wiederherstellungscode, art`); wie die Web-Push-Texte des Servers.
/// null = unbekannte Art.
({String titel, String text})? codeMeldung(String art, [String geraet = '']) {
  final g = geraet.trim().isEmpty ? 'unbekannt' : geraet.trim();
  return switch (art) {
    'set' => (
        titel: 'Wiederherstellungscode neu erzeugt',
        text: geraet.trim().isEmpty
            ? 'Ein früherer Code gilt nicht mehr. Warst das nicht du, prüfe «Meine Geräte» und erzeuge einen neuen Code.'
            : 'Auf Gerät: $g. Ein früherer Code gilt nicht mehr. Warst das nicht du, entferne das Gerät unter «Meine Geräte» und erzeuge einen neuen Code.',
      ),
    'trusted' => (
        titel: 'Gerät mit Wiederherstellungscode bestätigt',
        text: geraet.trim().isEmpty
            ? 'Warst das nicht du, entferne das Gerät unter «Meine Geräte» und erzeuge einen neuen Code.'
            : 'Gerät: $g. Warst das nicht du, entferne es unter «Meine Geräte» und erzeuge einen neuen Code.',
      ),
    'failed' => (
        titel: 'Falscher Wiederherstellungscode',
        text: geraet.trim().isEmpty
            ? 'Auf einem deiner Geräte wurde ein falscher Code eingegeben. Warst das nicht du, prüfe «Meine Geräte» und ändere dein Rosenweg-Passwort.'
            : 'Auf Gerät $g wurde ein falscher Code eingegeben. Warst das nicht du, entferne das Gerät unter «Meine Geräte» und ändere dein Rosenweg-Passwort.',
      ),
    'removed' => (
        titel: 'Wiederherstellungscode gelöscht',
        text: 'Das Gerät, das ihn erzeugt hat, wurde entfernt. Erzeuge auf einem bestätigten Gerät einen neuen Code.',
      ),
    'kept' => (
        titel: 'Wiederherstellungscode prüfen',
        text: 'Das Gerät, das deinen Code erzeugt hat, wurde entfernt. Der Code gilt aber weiter. Erzeuge jetzt auf einem bestätigten Gerät einen neuen – erst dann ist der alte ungültig.',
      ),
    _ => null,
  };
}

/// Wie `hinterlegenText` in message-store/recovery.js.
String hinterlegenText({
  required String userId,
  required String deviceId,
  required String nonce,
  required String salt,
  required int ops,
  required int mem,
  required String sigPubkey,
}) =>
    ['rw-recovery-set-v1', userId, deviceId, nonce, salt, ops, mem, sigPubkey].join('|');

/// Wie `bestaetigenText` in message-store/recovery.js.
String bestaetigenText({required String userId, required String deviceId, required String keyHash, required String nonce}) =>
    ['rw-recovery-trust-v1', userId, deviceId, keyHash, nonce].join('|');

/// Wie `entfernenText` in message-store/recovery.js: ein bestätigtes Gerät entfernt
/// ein anderes und will dessen Code mit löschen.
String entfernenText({required String userId, required String byDeviceId, required String deviceId, required String nonce}) =>
    ['rw-recovery-remove-v1', userId, byDeviceId, deviceId, nonce].join('|');

/// Wie `schluesselHash` in message-store/recovery.js: voller SHA-256 (hex) über
/// den Geräteschlüssel als Text, genau wie er beim Server angemeldet ist.
String schluesselHash(String pubkeyText) => c.sha256.convert(utf8.encode(pubkeyText)).toString();
