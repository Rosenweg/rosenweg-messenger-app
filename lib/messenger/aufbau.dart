// SPDX-License-Identifier: GPL-3.0-or-later
/// Den [MessengerDienst] fuer eine Sitzung der Basis zusammenstecken.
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

/// Geraete-ID `dev_<32 hex>`, einmal erzeugt (bindet ab Stufe 1b den
/// Geraeteschluessel; Teil der MQTT-Client-ID).
Future<String> geraeteId(GeheimAblage a) async {
  const k = 'messenger_geraet_id';
  final alt = await a.lesen(k);
  if (alt != null) return alt;
  final r = Random.secure();
  final id = 'dev_${List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  await a.setzen({k: id});
  return id;
}

/// Dienst fuer [sitzung]: geteiltes Telefon ueber Rosenweg Geraet, sonst
/// eigener Zugang an der Website.
MessengerDienst messengerFuer(RosenwegSitzung sitzung, {Hinweise hinweise = const StilleHinweise()}) {
  final app = sitzung.app;
  final geheim = GeheimAblage.schluesselbund(Schluesselbund('${app.ordner}-messenger'));
  final geraetName = 'Rosenweg Messenger (${kIsWeb ? 'Browser' : _plattform()})';
  final ablage = _SpaeteAblage(standardAblage());
  final MessengerZugang zugang = sitzung.geteiltesTelefon
      ? GeraetZugang(paket: app.kennung)
      : PrivatZugang(
          website: app.konfig.api,
          kontoToken: sitzung.zugang.zugangsToken,
          ablage: geheim,
          geraetName: geraetName,
        );
  late final MessengerDienst d;
  d = MessengerDienst(
    zugang: zugang,
    api: HttpStoreApi(zugang),
    transport: MqttClientTransport(),
    speicher: NachrichtenSpeicher(ablage),
    geraetId: () => geraeteId(geheim),
    hinweise: hinweise,
    dm: E2eDm(geheim: geheim, ablage: ablage, geraetName: geraetName),
    kennungVorsilbe: 'app',
    onWiderrufen: () async {
      if (!sitzung.geteiltesTelefon) await sitzung.abmelden();
    },
  );
  return d;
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
