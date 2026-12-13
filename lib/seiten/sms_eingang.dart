// SPDX-License-Identifier: GPL-3.0-or-later
/// Von aussen: sms:/smsto:/mms:-Links (SENDTO/VIEW) und Teilen (SEND,
/// SEND_MULTIPLE). Teilen geht an jeden Chat – Rosenweg-Chats immer, SMS nur
/// auf dem geteilten Telefon (wie RosenwegTeilenActivity im Fork).
library;

import 'package:material_ui/material_ui.dart';
import 'package:rosenweg_basis/rosenweg_basis.dart';

import '../messenger/dienst.dart';
import '../sms/sms_dienst.dart';
import 'chats.dart';
import 'sms_gespraech.dart';
import 'sms_verwaltung.dart';

/// Gibt die Kennung des zu oeffnenden Chats zurueck (oder null, wenn schon
/// eine Seite offen ist bzw. abgebrochen wurde).
Future<String?> smsEingangBehandeln(BuildContext context, SmsEingang e, {required MessengerDienst dienst, required SmsDienst sms}) async {
  switch (e) {
    case EingangZiel(:final ziel):
      return ziel;
    case EingangSms(:final adressen, :final text):
      if (!sms.an) {
        zeigeMeldung(context, 'SMS gibt es nur auf den geteilten Rosenweg-Telefonen.');
        return null;
      }
      if (adressen.isEmpty) {
        await neueSmsOeffnen(context, sms, text: text);
        return null;
      }
      final tid = await sms.threadId(adressen);
      if (tid <= 0) return null;
      if (text.isNotEmpty) await sms.entwurfSetzen(tid, text);
      await sms.neuLaden();
      return 'sms:$tid';
    case EingangTeilen(:final text, :final dateien):
      final ziel = await showDialog<String>(context: context, builder: (c) => _ZielWahl(dienst: dienst, sms: sms));
      if (ziel == null || !context.mounted) return null;
      if (ziel == 'sms-neu' || ziel.startsWith('sms:')) {
        final anh = <SmsAnhangDaten>[];
        for (final d in dateien) {
          final a = await mmsTauglich(DateiDaten(name: d.name, bytes: d.bytes, typ: d.typ), sms.einstellungen.mmsGrenze);
          if (a != null) {
            anh.add(a);
          } else if (context.mounted) {
            zeigeMeldung(context, '„${d.name}“ ist zu gross für eine MMS.');
          }
        }
        if (!context.mounted) return null;
        if (ziel == 'sms-neu') {
          await neueSmsOeffnen(context, sms, text: text, anhaenge: anh);
        } else {
          final tid = smsThread(ziel)!;
          if (text.isNotEmpty) await sms.entwurfSetzen(tid, text);
          if (context.mounted) await smsGespraechSeite(context, sms, tid, anhaenge: anh);
        }
        return null;
      }
      // Rosenweg-Chat: gleich senden (Text mit der letzten Datei)
      try {
        if (dateien.isEmpty) {
          if (text.trim().isNotEmpty) await dienst.senden(ziel, text.trim());
        } else {
          for (var i = 0; i < dateien.length; i++) {
            final d = dateien[i];
            await dienst.medienSenden(ziel, name: d.name, bytes: d.bytes, typ: d.typ, text: i == dateien.length - 1 ? text : '');
          }
        }
      } catch (x) {
        if (context.mounted) zeigeMeldung(context, 'Nicht gesendet: $x', fehler: true);
      }
      return ziel;
  }
}

class _ZielWahl extends StatelessWidget {
  const _ZielWahl({required this.dienst, required this.sms});
  final MessengerDienst dienst;
  final SmsDienst sms;

  @override
  Widget build(BuildContext context) {
    final rw = [
      for (final g in dienst.gespraeche)
        if (g.kannSchreiben(istAdmin: dienst.istAdmin) && (!g.istDm || dienst.dmMoeglich)) g,
    ];
    final smsListe = sms.an ? sms.gespraeche : const [];
    return AlertDialog(
      title: const Text('Senden an …'),
      contentPadding: const EdgeInsets.symmetric(vertical: 8),
      content: SizedBox(
        width: 420,
        height: 480,
        child: ListView(children: [
          if (sms.an) ListTile(leading: const Icon(Icons.sms_outlined), title: const Text('Neue SMS'), onTap: () => Navigator.pop(context, 'sms-neu')),
          for (final g in rw)
            ListTile(
              leading: GespraechsBild(dienst: dienst, gespraech: g, radius: 18),
              title: Text(dienst.titel(g)),
              onTap: () => Navigator.pop(context, g.id),
            ),
          for (final g in smsListe)
            ListTile(
              leading: SmsBild(titel: sms.titel(g), gruppe: g.istGruppe, radius: 18),
              title: Text(sms.titel(g)),
              subtitle: const Text('SMS'),
              onTap: () => Navigator.pop(context, g.listenId),
            ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen'))],
    );
  }
}
