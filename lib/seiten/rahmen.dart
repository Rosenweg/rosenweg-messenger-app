// SPDX-License-Identifier: GPL-3.0-or-later
/// Rahmen des Messengers: wie [RosenwegRahmen] und [rosenwegStarten] der
/// Basis (v0.15.0), dazu die [Darstellung] – Thema (hell/dunkel/System,
/// schwarz), Schriftgrösse, Sprache – und die [AppSperre]. Die Basis legt
/// Thema-Modus und Sprache in ihrer MaterialApp fest; solange sie dafuer
/// keine Parameter hat, baut der Messenger dieselbe MaterialApp selbst, aus
/// denselben Teilen der Basis (rosenwegThema, AnmeldeTor,
/// ZurueckAufDerStartseite, AktualisierungsLeiste).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import 'app_sperre.dart';
import 'darstellung.dart';

/// Wie [rosenwegStarten], aber mit [MessengerRahmen]; laedt vorher die
/// [Darstellung] (kein Aufblitzen des falschen Themas, Sperre vor dem
/// ersten Bild).
void messengerStarten(RosenwegApp app, Widget Function(RosenwegSitzung sitzung) inhalt,
    {RosenwegSitzung? sitzung,
    RosenwegAktualisierung? aktualisierung,
    Widget Function(RosenwegSitzung sitzung)? ohneAnmeldung}) {
  Protokoll.einrichten(app.ordner);
  RosenwegSitzung? s;
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      Protokoll.schreiben('Start ${app.name} (${kDebugMode ? 'Debug' : 'Release'})');
      FlutterError.onError = (d) {
        FlutterError.presentError(d);
        Protokoll.schreiben('Flutter-Fehler', d.exception, d.stack);
      };
      PlatformDispatcher.instance.onError = (e, st) {
        Protokoll.schreiben('Unerwarteter Fehler', e, st);
        s?.unerwartet(e);
        return true;
      };
      s = sitzung ?? RosenwegSitzung(app);
      s!.ohneAnmeldungNutzbar = ohneAnmeldung != null;
      await s!.farbe.erinnern();
      final d = Darstellung();
      await d.laden();
      Darstellung.aktuell = d;
      s!.starten();
      final a = aktualisierung ?? RosenwegAktualisierung(app);
      a.starten();
      runApp(MessengerRahmen(
        sitzung: s!,
        darstellung: d,
        inhalt: (_) => inhalt(s!),
        aktualisierung: a,
        ohneAnmeldung: ohneAnmeldung == null ? null : (_) => ohneAnmeldung(s!),
      ));
    },
    (e, st) {
      Protokoll.schreiben('Unerwarteter Fehler', e, st);
      s?.unerwartet(e);
    },
  );
}

/// [RosenwegRahmen] mit [Darstellung] und [AppSperre].
class MessengerRahmen extends StatefulWidget {
  const MessengerRahmen({
    super.key,
    required this.sitzung,
    required this.darstellung,
    required this.inhalt,
    this.aktualisierung,
    this.ohneAnmeldung,
    this.jetzt,
  });
  final RosenwegSitzung sitzung;
  final Darstellung darstellung;
  final WidgetBuilder inhalt;
  final WidgetBuilder? ohneAnmeldung;
  final RosenwegAktualisierung? aktualisierung;

  /// Uhr der App-Sperre (Tests).
  final DateTime Function()? jetzt;

  @override
  State<MessengerRahmen> createState() => _MessengerRahmenState();
}

class _MessengerRahmenState extends State<MessengerRahmen> {
  late int _formatStand = widget.darstellung.formatStand;

  @override
  void initState() {
    super.initState();
    widget.darstellung.addListener(_geaendert);
  }

  @override
  void dispose() {
    widget.darstellung.removeListener(_geaendert);
    super.dispose();
  }

  // Datums-/Zeitformat oder Sprache geaendert: alles neu bauen (die Formate
  // lesen [Darstellung.aktuell] ohne context), der Zustand bleibt.
  void _geaendert() {
    if (widget.darstellung.formatStand == _formatStand || !mounted) return;
    _formatStand = widget.darstellung.formatStand;
    void neu(Element e) {
      e.markNeedsBuild();
      e.visitChildren(neu);
    }

    (context as Element).visitChildren(neu);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: widget.sitzung.personStand,
        builder: (context, stand, _) => ValueListenableBuilder<RosenwegGruppe>(
          valueListenable: widget.sitzung.farbe,
          builder: (context, farbe, _) => ListenableBuilder(
            listenable: widget.darstellung,
            builder: (context, _) => _material(stand, farbe),
          ),
        ),
      );

  Widget _material(int stand, RosenwegGruppe farbe) {
    final d = widget.darstellung;
    final a = widget.aktualisierung;
    final dunkel = rosenwegThema(Brightness.dark, farbe);
    return MaterialApp(
      key: ValueKey(stand),
      title: widget.sitzung.app.name,
      debugShowCheckedModeBanner: false,
      theme: rosenwegThema(Brightness.light, farbe),
      darkTheme: d.thema == Thema.schwarz ? schwarzesThema(dunkel) : dunkel,
      themeMode: d.themaModus,
      locale: d.locale,
      supportedLocales: const [Locale('de', 'CH'), Locale('de'), Locale('en')],
      // „Wie das Gerät“: Englisch nur bei englischem Geraet, sonst Deutsch (wie bisher)
      localeResolutionCallback: (l, _) => l?.languageCode == 'en' ? const Locale('en') : const Locale('de', 'CH'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, kind) {
        var k = kind ?? const SizedBox();
        if (a != null && a.aktiv) k = AktualisierungsLeiste(aktualisierung: a, child: k);
        k = AppSperre(darstellung: d, app: widget.sitzung.app, sitzung: widget.sitzung, jetzt: widget.jetzt, child: k);
        final mq = MediaQuery.of(context);
        if (d.schrift == Schrift.normal) return k;
        return MediaQuery(data: mq.copyWith(textScaler: SchriftFaktor(mq.textScaler, d.schrift.faktor)), child: k);
      },
      home: ZurueckAufDerStartseite(
        sitzung: widget.sitzung,
        child: AnmeldeTor(sitzung: widget.sitzung, inhalt: widget.inhalt, ohneAnmeldung: widget.ohneAnmeldung),
      ),
    );
  }
}

/// Dunkles Rosenweg-Thema auf schwarzem Grund (OLED).
ThemeData schwarzesThema(ThemeData dunkel) => dunkel.copyWith(
      scaffoldBackgroundColor: Colors.black,
      canvasColor: Colors.black,
      colorScheme: dunkel.colorScheme.copyWith(surface: Colors.black),
    );

/// Schriftgrösse des Systems mal Faktor der App ([Schrift]); nichtlineare
/// Systemgroessen (Android 14) bleiben erhalten.
class SchriftFaktor extends TextScaler {
  const SchriftFaktor(this.system, this.faktor);
  final TextScaler system;
  final double faktor;

  @override
  double scale(double fontSize) => system.scale(fontSize) * faktor;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => system.textScaleFactor * faktor;

  @override
  bool operator ==(Object other) => other is SchriftFaktor && other.system == system && other.faktor == faktor;

  @override
  int get hashCode => Object.hash(system, faktor);
}
