// SPDX-License-Identifier: GPL-3.0-or-later
/// Bilder von Personen und Chats, ueberall gleich (Chatliste, Kopf eines
/// Chats, Personenwahl, Gruppen-Info, Kontakt, eigenes Profil). Wie
/// personAvatarMarkup/avatarMarkup der PWA und RosenwegAvatare der Kotlin-App:
/// eigenes Bild (data:-URL oder http) vor Standardbild; Personen ohne Bild
/// zeigen Initialen, Gruppen das Rosenweg-Logo, Kanaele ihr Symbol.
library;

import 'package:material_ui/material_ui.dart';

import '../messenger/dienst.dart';
import '../messenger/protokoll.dart';

/// Gruppen mit eigenem Standardlogo (assets/gruppen/, aus der PWA
/// pwa/icons/groups/); alle anderen Gruppen zeigen das Rosenweg-Logo.
const gruppenLogos = {'technik', 'ausschuss', 'stweg3', 'stweg6'};

/// Standardlogo einer Gruppe (wie groupLogoSrc der PWA).
String gruppenLogo(String chatId) => 'assets/gruppen/${gruppenLogos.contains(chatId) ? chatId : 'rosenweg'}.png';

/// Bild aus einer data:-URL oder http(s)-Adresse; null = keins oder unlesbar.
ImageProvider? bildQuelle(Object? quelle) {
  if (quelle is! String) return null;
  if (quelle.startsWith('https://') || quelle.startsWith('http://')) return NetworkImage(quelle);
  return datenBild(quelle);
}

/// Bild aus einer data:-URL (Gruppenbild, Personenbild); null = keins oder unlesbar.
/// Gemerkt je URL, damit das Bild beim Neuzeichnen nicht neu dekodiert wird.
ImageProvider? datenBild(Object? dataUrl) {
  if (dataUrl is! String || !dataUrl.startsWith('data:image/')) return null;
  final schon = _datenBilder.remove(dataUrl);
  if (schon != null) return _datenBilder[dataUrl] = schon;
  MemoryImage? neu;
  try {
    final b = UriData.parse(dataUrl).contentAsBytes();
    if (b.isNotEmpty) neu = MemoryImage(b);
  } catch (_) {}
  if (neu == null) return null;
  if (_datenBilder.length >= 64) _datenBilder.remove(_datenBilder.keys.first);
  return _datenBilder[dataUrl] = neu;
}

final _datenBilder = <String, MemoryImage>{};

/// Rundes Bild; laesst es sich nicht laden, erscheint [ersatz] (wie onerror der PWA).
class RundBild extends StatelessWidget {
  const RundBild({super.key, required this.bild, required this.ersatz, this.radius = 20});
  final ImageProvider bild;
  final Widget ersatz;
  final double radius;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: radius * 2,
        child: ClipOval(
          child: Image(image: bild, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => ersatz),
        ),
      );
}

/// Rundes Bild einer Person: eigenes Bild aus dem Verzeichnis, sonst Initialen.
class PersonenBild extends StatelessWidget {
  const PersonenBild({super.key, required this.name, this.avatar, this.radius = 20});
  final String name;

  /// data:-URL oder http(s)-Adresse.
  final String? avatar;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final ini = CircleAvatar(
      radius: radius,
      backgroundColor: farbeFuer(name),
      foregroundColor: Colors.white,
      child: Text(initialen(name), style: TextStyle(fontSize: radius * 0.8)),
    );
    final bild = bildQuelle(avatar);
    return bild == null ? ini : RundBild(bild: bild, ersatz: ini, radius: radius);
  }
}

/// Bild eines Chats: eigenes Bild (metadata.avatar) vor Standard; Standard ist
/// bei Gruppen das Logo, beim Notfall rot, bei Ankuendigungen das Megafon, bei
/// Direktnachrichten das Bild der Person.
class GespraechsBild extends StatelessWidget {
  const GespraechsBild({super.key, required this.dienst, required this.gespraech, this.radius = 22});
  final MessengerDienst dienst;
  final Gespraech gespraech;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final g = gespraech;
    if (g.istDm) {
      final p = dienst.speicher.personen[g.partner(dienst.eigeneId ?? '')];
      return PersonenBild(name: dienst.titel(g), avatar: p?.avatar, radius: radius);
    }
    final standard = _standard(context);
    final eigenes = bildQuelle(g.metadata['avatar']);
    return eigenes == null ? standard : RundBild(bild: eigenes, ersatz: standard, radius: radius);
  }

  Widget _standard(BuildContext context) {
    final g = gespraech;
    final f = Theme.of(context).colorScheme;
    if (g.istNotfallKanal) {
      return CircleAvatar(radius: radius, backgroundColor: const Color(0xFFB91C1C), child: const Icon(Icons.warning_amber_rounded, color: Colors.white));
    }
    final symbol = CircleAvatar(
      radius: radius,
      backgroundColor: g.istKanal ? f.tertiaryContainer : f.secondaryContainer,
      child: Icon(g.istKanal ? Icons.campaign_outlined : Icons.groups_outlined, color: g.istKanal ? f.onTertiaryContainer : f.onSecondaryContainer),
    );
    if (g.istKanal) return symbol;
    return RundBild(bild: AssetImage(gruppenLogo(g.id)), ersatz: symbol, radius: radius);
  }
}

/// Eigenes Bild (Eintrag im Verzeichnis), sonst Initialen des eigenen Namens.
class EigenesBild extends StatelessWidget {
  const EigenesBild({super.key, required this.dienst, this.radius = 18});
  final MessengerDienst dienst;
  final double radius;

  @override
  Widget build(BuildContext context) =>
      PersonenBild(name: eigenerName(dienst), avatar: dienst.speicher.personen[dienst.eigeneId]?.avatar, radius: radius);
}

/// Eigener Name: Verzeichnis, sonst Anmeldung (Token).
String eigenerName(MessengerDienst d) {
  final p = d.speicher.personen[d.eigeneId];
  if (p != null && p.anzeige != 'Unbekannt') return p.anzeige;
  return d.konto?.name ?? 'Du';
}

String initialen(String name) {
  final t = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (t.isEmpty) return '?';
  return (t.first[0] + (t.length > 1 ? t.last[0] : '')).toUpperCase();
}

/// Gleichbleibende Farbe je Name (wie hueFromString der PWA).
Color farbeFuer(String s) {
  var h = 0;
  for (final c in s.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return HSLColor.fromAHSL(1, (h % 360).toDouble(), 0.45, 0.45).toColor();
}
