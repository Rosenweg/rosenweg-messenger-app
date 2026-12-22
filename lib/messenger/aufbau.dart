// SPDX-License-Identifier: GPL-3.0-or-later
/// Den [MessengerDienst] zusammenstecken: fuer eine Sitzung der Basis (App),
/// fuer den Vordergrund-Dienst auf Android und fuer Meldungen aus FCM im
/// Hintergrund (beide ohne Sitzung: der Zugang ist dann schon eingerichtet).
library;

import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import 'ablage/ablage.dart';
import 'attrappe.dart';
import 'dienst.dart';
import 'e2e/dm.dart';
import 'erweiterungen.dart';
import 'mqtt/transport.dart';
import 'protokoll.dart';
import 'push_inhalt.dart';
import 'speicher.dart';
import 'store_api.dart';
import 'zugang.dart';

/// Wartet beim ersten Zugriff auf die eigentliche Ablage (App-Ordner).
class _SpaeteAblage implements Ablage {
  _SpaeteAblage(this._f);
  final Future<Ablage> _f;
  @override
  Future<String?> lesen(String name) async => (await _f).lesen(name);
  @override
  Future<void> schreiben(String name, String inhalt) async => (await _f).schreiben(name, inhalt);
  @override
  Future<void> entfernen(String name) async => (await _f).entfernen(name);
  @override
  Future<void> allesLoeschen() async => (await _f).allesLoeschen();
}

/// Geraete-ID `dev_<32 hex>`, einmal erzeugt (bindet den Geraeteschluessel;
/// Teil der MQTT-Client-ID).
Future<String> geraeteId(GeheimAblage a) async {
  const k = 'messenger_geraet_id';
  final alt = await a.lesen(k);
  if (alt != null) return alt;
  final r = Random.secure();
  final id = 'dev_${List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  await a.setzen({k: id});
  return id;
}

String geraetName() => 'Rosenweg Messenger (${kIsWeb ? 'Browser' : _plattform()})';

/// Die Teile ohne Dienst: Zugang, REST, Ablage, Schluessel.
class MessengerTeile {
  MessengerTeile._(this.geheim, this.zugang, this.api, this.ablage, this.e2e);
  final GeheimAblage geheim;
  final MessengerZugang zugang;
  final StoreApi api;
  final Ablage ablage;
  final E2eDm e2e;

  /// [geteilt]: geteiltes Telefon (Rosenweg Geraet). [unterordner]: eigener
  /// Ordner fuer den Vordergrund-Dienst (zwei Engines schreiben nie dieselben
  /// Dateien). [kontoToken] nur zum ersten Einrichten (App mit Sitzung).
  factory MessengerTeile(
    RosenwegApp app, {
    required bool geteilt,
    Future<String?> Function()? kontoToken,
    String unterordner = 'messenger',
  }) {
    final geheim = GeheimAblage.schluesselbund(Schluesselbund('${app.ordner}-messenger'));
    final name = geraetName();
    final MessengerZugang zugang = geteilt
        ? GeraetZugang(paket: app.kennung)
        : PrivatZugang(website: app.konfig.api, kontoToken: kontoToken ?? () async => null, ablage: geheim, geraetName: name);
    final ablage = _SpaeteAblage(standardAblage(unterordner: unterordner));
    return MessengerTeile._(geheim, zugang, HttpStoreApi(zugang), ablage, E2eDm(geheim: geheim, ablage: ablage, geraetName: name, codePflicht: !geteilt));
  }

  MessengerDienst dienst({
    Hinweise hinweise = const StilleHinweise(),
    List<Zustellung> zustellung = const [],
    String kennungVorsilbe = 'app',
    Future<void> Function()? onWiderrufen,
    bool notfallSelbstWiederholen = true,
    Future<bool> Function(Gespraech g, Nachricht n)? notfallBekannt,
  }) =>
      MessengerDienst(
        zugang: zugang,
        api: api,
        transport: MqttClientTransport(),
        speicher: NachrichtenSpeicher(ablage),
        geraetId: () => geraeteId(geheim),
        hinweise: hinweise,
        dm: e2e,
        zustellung: zustellung,
        kennungVorsilbe: kennungVorsilbe,
        onWiderrufen: onWiderrufen,
        notfallSelbstWiederholen: notfallSelbstWiederholen,
        notfallBekannt: notfallBekannt,
      );
}

/// Dienst fuer [sitzung]: geteiltes Telefon ueber Rosenweg Geraet, sonst
/// eigener Zugang an der Website.
MessengerDienst messengerFuer(
  RosenwegSitzung sitzung, {
  Hinweise hinweise = const StilleHinweise(),
  List<Zustellung> zustellung = const [],
  bool notfallSelbstWiederholen = true,
  Future<bool> Function(Gespraech g, Nachricht n)? notfallBekannt,
}) =>
    MessengerTeile(sitzung.app, geteilt: sitzung.geteiltesTelefon, kontoToken: sitzung.zugang.zugangsToken).dienst(
      hinweise: hinweise,
      zustellung: zustellung,
      notfallSelbstWiederholen: notfallSelbstWiederholen,
      notfallBekannt: notfallBekannt,
      onWiderrufen: () async {
        if (!sitzung.geteiltesTelefon) await sitzung.abmelden();
      },
    );

/// FCM-Datennachricht im Hintergrund auswerten (eigener Isolate, ohne
/// Sitzung): Nachricht holen, DM entschluesseln. null = keine Meldung.
Future<PushMeldung?> pushAuswerten(RosenwegApp app, Map<String, dynamic> daten, {required bool geteilt}) async {
  final t = MessengerTeile(app, geteilt: geteilt);
  final speicher = NachrichtenSpeicher(t.ablage);
  final person = await speicher.gespeichertePerson();
  if (person == null) return null; // nie angemeldet oder abgemeldet
  await speicher.laden(person);
  final id = await geraeteId(t.geheim);
  final schluessel = await t.e2e.vorbereiten(id);
  return meldungAusPush(
    daten,
    api: t.api,
    speicher: speicher,
    entschluesseln: (g, n) async => schluessel ? t.e2e.entschluesseln(g, n) : null,
    eigeneId: person,
    offeneAnfrage: () async {
      final l = await E2eDm.offeneAnfragen(t.api, id);
      if (l.isEmpty) return null;
      // die neueste (FCM sagt nicht, welche)
      l.sort((a, b) => (a.zeit ?? DateTime(0)).compareTo(b.zeit ?? DateTime(0)));
      return l.last;
    },
  );
}

/// Dienst mit Vorfuehrdaten (RW_ATTRAPPE, Tests, Bildschirmfotos).
MessengerDienst messengerAttrappe({Hinweise hinweise = const StilleHinweise(), AttrappeServer? server}) {
  final s = server ?? AttrappeServer();
  final ablage = SpeicherAblage();
  return MessengerDienst(
    zugang: AttrappeZugang(ich: s.ich),
    api: AttrappeStore(s),
    transport: AttrappeBroker(s),
    speicher: NachrichtenSpeicher(ablage),
    geraetId: () async => 'dev_attrappe',
    hinweise: hinweise,
    dm: E2eDm(geheim: GeheimAblage.imSpeicher(), ablage: ablage, geraetName: 'Attrappe'),
  );
}

String _plattform() => switch (defaultTargetPlatform) {
      TargetPlatform.android => 'Android',
      TargetPlatform.iOS => 'iPhone/iPad',
      TargetPlatform.macOS => 'Mac',
      TargetPlatform.windows => 'Windows-PC',
      TargetPlatform.linux => 'Linux-PC',
      _ => 'App',
    };
