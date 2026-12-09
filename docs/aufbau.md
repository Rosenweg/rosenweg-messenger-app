# Aufbau der Messenger-App

Eine Flutter-App für alle Geräte (Android, iOS, Windows, macOS, Linux, Web). Sie
ersetzt die PWA (`rosenweg-messenger/pwa`), die Tauri-Hülle (`desktop/`) und die
Kotlin-App `messages-rosenweg`. Das Protokoll ist 1:1 aus der PWA (`pwa/app.js`)
und dem message-store (`message-store/server.js`) übernommen – Server und alte
Apps laufen unverändert weiter, alle sprechen dieselbe Sprache.

## Stufen

| Stufe | Inhalt |
|---|---|
| 1a Fundament | Anmeldung, MQTT über WSS, Verlauf, lokale Ablage, Chats, Gruppen/Ankündigungen/Notfall, Häkchen, Reaktionen, Antworten, Bearbeiten, Löschen, Krisenband, Notfall-Alarm |
| 1b | Ende-zu-Ende-Direktnachrichten (wie `pwa/crypto.js`), Bilder und Dateien bis 25 MB (in DMs verschlüsselt) |
| 1c | Android: FCM, Vordergrund-Dienst „Auch ohne Internet erreichbar“ (in der Krise automatisch an), Notfall-Wiederholung alle 2 min. Desktop: eigene Verbindung im Hintergrund, Tray mit Zähler, Systemmeldungen, Autostart, nur eine Instanz. iOS: FCM/APNs vorbereitet |
| 2 | SMS/MMS als Standard-SMS-App auf Android, SMS und Rosenweg-Chats in einer Liste |

## Schichten

```
lib/messenger/protokoll.dart   reine Protokoll-Typen und -Regeln (kein I/O)
lib/messenger/zugang.dart      Messenger-Konto: Website-Zugang oder Rosenweg Gerät
lib/messenger/store_api.dart   REST des message-store (/api/token, /api/history …)
lib/messenger/mqtt/            MQTT-Verbindung (io: WebSocket, web: Browser-Client)
lib/messenger/ablage/          Dateien (App-Support/messenger), im Web nur Speicher
lib/messenger/speicher.dart    lokale Nachrichten, Gespräche, Personen (local-first)
lib/messenger/erweiterungen.dart  Schnittstellen für spätere Stufen (DM, Hinweise)
lib/messenger/e2e/krypto.dart  Ende-zu-Ende wie pwa/crypto.js (pointycastle, auch Web)
lib/messenger/e2e/dm.dart      Geräteschlüssel, Schlüssel der Gegenseite, Verlaufsabgleich
lib/messenger/dienst.dart      MessengerDienst: verbindet alles, ChangeNotifier für die Seiten
lib/messenger/aufbau.dart      setzt den Dienst für eine RosenwegSitzung zusammen
lib/messenger/attrappe.dart    Server/Broker/Store-Attrappe für Tests und Vorführung
lib/messenger/push_inhalt.dart FCM-Datennachricht → Meldung (Nachricht holen, DM entschlüsseln)
lib/plattform/                 Systemmeldungen, FCM, Android-Dienst, Infobereich, Start beim Anmelden
lib/seiten/                    Oberfläche (Chats, Gespräch, Meldungen, Einstellungen)
lib/sms/                       SMS/MMS (Stufe 2): Modell, Kanal zu Android, SmsDienst
android/.../messenger/sms/     SMS/MMS in Kotlin: Modus, Lesen, Senden, Empfang, Meldungen, geplant
```

Die Seiten kennen nur `MessengerDienst`. Der Dienst kennt nur Schnittstellen
(`MessengerZugang`, `StoreApi`, `MessengerTransport`, `Ablage`,
`DmVerschluesselung`, `Hinweise`); die Tests setzen dort die Attrappe ein.

## Anmeldung

Wie in der Kotlin-App:

1. Basis-Sitzung (`RosenwegSitzung`) liefert das Rosenweg-Token (`rw_app_…`).
2. `POST /api/messenger/zugang` (Bearer) → `{zugang, geheimnis, token, gueltig_bis, server, …}`.
   Zugang und Geheimnis liegen im Schlüsselbund (`<ordner>-messenger`).
3. `POST /api/messenger/zugang/token` erneuert das Messenger-Token (vor Ablauf, bei 401
   vom message-store einmal erzwungen). 401 = Zugang widerrufen → lokale Daten löschen,
   Basis-Sitzung abmelden. 403 = abgelehnt. Netzfehler → altes Token weiter verwenden.
4. Geteiltes Telefon: Rosenweg Gerät liefert das Konto über
   `RosenwegPlattform.geraetRufen('messenger_konto', arg: paket)`.
5. Abmelden: `POST /zugang/abmelden`, Schlüsselbund und Ablage leeren.

## Protokoll (Abbildung)

| PWA / Server | App |
|---|---|
| `POST /api/token {deviceId}` → `{mqttUsername, token, expiresIn}` | `StoreApi.mqttToken`, `MqttDaten` |
| MQTT `wss://mqtt.rosenweg4303.ch/mqtt`, Benutzer `msg-<uid>`, Passwort = JWT, Client `app_<deviceId>` | `MqttVerbindungsDaten`, `MqttClientTransport` |
| Will `presence/<uid>` offline (retained) | `presenceNutzlast` |
| Abos `<prefix>/msg/#`, `receipt/…`, `control/…`, `typing/…`, `inbox/<uid>`, `keys/<uid>`, `sys/crisis`, `presence/#` | `Topics.abos()` |
| Senden `<prefix>/msg/<uid>` mit `clientMsgId` | `sendeNutzlast`, Ausgang im Speicher bis zum Echo |
| `receipt/<conv>/<uid> {msgId,state,ts}` | `quittungsNutzlast`, `Haekchen` |
| `GET /api/history/:conv?since|before&order=desc` | `aeltereLaden`, `_nachholen` |
| `POST /read`, `react`, `delete`, `edit` | `MessengerDienst.reagieren/loeschen/bearbeiten` |
| `control/…` Reaktion/Löschen/Bearbeiten/Gruppen | `ControlEreignis` |
| `inbox/<uid>` „conversations“ → neues Token, neu verbinden | `InboxArt`, 1,5 s entprellt |
| `sys/crisis` | Krisenband (`KrisenBand`) |
| Notfall: `convId notfall` oder `priority emergency`, Entwarnung `clear` / Stoppwort | `istNotfall`, `istEntwarnung`, `MeldungsWache` |

Wiederverbinden mit Wartezeit 2 … 60 s, Token 2 min vor Ablauf erneuern.

## Ende-zu-Ende (Stufe 1b)

Byte für Byte wie `pwa/crypto.js` (`ecdh-p256-aesgcm-v1`); `test/krypto_test.dart`
prüft gegen einen Vektor aus WebCrypto (Node), die Gegenrichtung lässt sich mit
`RW_E2E_AUS=<datei>` ausgeben und in Node entschlüsseln.

| PWA | App |
|---|---|
| Schlüsselpaar in IndexedDB, an die Geräte-ID gebunden | privater Skalar im Schlüsselbund (`messenger_e2e`), an die Geräte-ID gebunden; andere ID = neues Paar |
| `POST /api/devices` mit `sigPubkey`, bei `sigBind: required` Besitzbeweis | `E2eDm._anmelden`, `sigBindBeweis` |
| `encryptDM` an alle Geräte beider Seiten (`/api/keys/<uid>`) | `dmVerschluesseln`, Schlüssel 60 s zwischengelagert |
| Antwort-Vorschau in DMs neutral („Antwort“) | gleich |
| `RWMEDIA1|{t,m}`, Bytes AES-GCM, `X-Encrypted: 1` | `medienKlartext`, `MessengerDienst.medienSenden` |
| `syncDevices`: anfragen, prüfen, Backfill holen, nachschieben (Wasserzeichen) | `E2eDm.abgleichen` (nach Verbindung, alle 5 min, bei `keys/<uid>`) |
| Verlaufsanfrage mit `window.confirm`, ECDSA-Signatur (p1363) | Fenster in `MeldungsWache`, `E2eDm.entscheiden` |

Die Klartexte entschlüsselter DMs liegen nur in der lokalen Ablage dieses
Geräts; beim Abmelden oder Widerruf werden Ablage und Geräteschlüssel gelöscht.

Medien bis 25 MB: Foto (Handy-Kamera), Bild, Datei, Ziehen und Ablegen
(Desktop/Web). Bilder in der Blase, gross mit Zoom, Speichern und Teilen;
Dateien öffnen/speichern über die Basis.

## Meldungen ausserhalb der App (Stufe 1c)

`SystemHinweise` umhüllt die Hinweise der offenen App: ist die App nicht im
Vordergrund, kommt eine Systemmeldung (je Chat eine, Tipp öffnet den Chat).
Der Notfall meldet sich immer, auf Android als Alarm (eigener Kanal
`<kennung>.notfall`, Vollbild, Alarm-Ton) und – solange unbestätigt – alle
2 Minuten wieder (App und Server).

- **FCM** (Android, iOS): `FcmZustellung` meldet das Token nach jeder
  Verbindung an (`POST /api/push/fcm {app, token, deviceId, geraet}`), beim
  Abmelden ab (`DELETE`). Der Server schickt nur Kennungen
  (`typ, convId, msgId, notfall`); `fcmImHintergrund` holt die Nachricht
  selbst und entschlüsselt DMs auf dem Gerät (`pushAuswerten`). Fehlt
  `android/app/google-services.json`, wird das Google-Services-Plugin nicht
  angewendet und FCM ist still aus. Der Dienstkonto-Schlüssel liegt nur am
  Server (`/run/secrets/fcm/<paket>.json`).
- **Auch ohne Internet erreichbar** (Android, Einstellung): Vordergrund-Dienst
  (`MessengerDienst.kt`, Typ `remoteMessaging`) mit eigener Flutter-Engine
  (`messengerHintergrund` in main.dart), eigener MQTT-Verbindung (Client-ID
  `svc…`) und eigenem Ablage-Ordner (`messenger-dienst`). Er meldet nur, wenn
  die App nicht sichtbar ist. Startet nach Neustart wieder. In der Krise
  (`sys/crisis`) schaltet die App ihn von selbst ein.
- **Computer**: Infobereich und Start beim Anmelden über `DesktopMeldungen`
  der Basis (beim ersten Start an). Fenster schliessen = verstecken, die
  Verbindung bleibt offen; Ungelesen als Hinweistext (macOS/Linux auch als
  Zahl). Nur eine Instanz: Linux über GApplication, Windows über einen Mutex
  (ein zweiter Start holt das Fenster nach vorn). Ersetzt die Tauri-Hülle.
- **iOS**: Firebase-Angaben (`GoogleService-Info.plist`) und
  `UIBackgroundModes remote-notification` sind drin. **Es fehlt der
  APNs-Schlüssel** (Apple-Developer-Konto → Keys → APNs, in Firebase unter
  Cloud Messaging hochladen) und die Fähigkeit „Push Notifications“
  (`aps-environment`) im Bereitstellungsprofil; bis dahin bekommt iOS kein
  Token und zeigt Meldungen nur bei offener App.

## SMS und MMS (Stufe 2, nur Android)

Wie der Kotlin-Fork `messages-rosenweg` (Fossify Messages + Rosenweg):
SMS-Gespräche und Rosenweg-Chats stehen in **einer** Liste (`ChatsSeite`,
SMS-Kennung `sms:<thread>`), angeheftete SMS zuerst, sonst nach Zeit.

**Regel (RosenwegSmsModus.kt):** SMS nur auf geteilten Rosenweg-Telefonen
(Rosenweg Gerät installiert = Provider `content://ch.rosenweg4303.telefon.anlage`
auflösbar). Dort fragt die App die Rolle „Standard-SMS-App“ an (Band „Als
SMS-App einrichten“, auch in den Einstellungen). Auf privaten Handys schaltet
`SmsModus.abgleichen` alle SMS-Bausteine per PackageManager aus (die App steht
dann nicht in der Auswahl der SMS-Apps); ist sie dort noch Standard-SMS-App,
kommen ein Band und eine Systemmeldung mit dem Weg zu den Standard-Apps.
Abgleich beim Start, nach Neustart/Update, beim Wechsel der SMS-App und alle
30 Minuten. Web, Desktop und iOS: `SmsPlattform.moeglich` ist false, es wird
nichts gerufen.

| Teil | Kotlin (`android/.../sms/`) | Dart |
|---|---|---|
| Kanal | `SmsKanal` (Methoden `…/sms`, Ereignisse `…/sms_ereignisse`) | `SmsPlattform`, `KanalSmsPlattform` |
| Rolle, Modus | `SmsModus`, `SmsModusEmpfang` | `SmsModus`, `SmsRolleBand` |
| Lesen/Schreiben Telephony | `SmsLeser` (Threads, SMS, MMS-Teile, Suche, Kontakte, SIMs, Sperrliste, Export/Import) | `SmsDienst` |
| Senden | `SmsSenden` (mehrteilig, gesendet/zugestellt, Dual-SIM, MMS über `org.fossify:mmslib`), `SmsGesendet`, `SmsZugestellt`, `MmsGesendet` | `SmsDienst.senden` |
| Empfang | `SmsEmpfang` (SMS_DELIVER), mmslib-`PushReceiver` (WAP_PUSH_DELIVER) + `MmsEmpfang`, `KopflosSenden` (RESPOND_VIA_MESSAGE) | Ereignis `neu` |
| Meldungen | `SmsMeldungen` (Nachrichtenstil, Direktantwort, Gelesen, Löschen, Sperrbildschirm, eigener Kanal je Gespräch), `MeldungAktion` | – |
| Geplant | `SmsGeplant`, `GeplantWecker` (genau), `GeplantNeuStellen` (Neustart, Update, Zeit) | `SmsDienst.planen` |
| Verknüpfungen | `SmsVerknuepfungen` (ShortcutManagerCompat) | – |
| Eingang | Alias `.SmsEingang` (SENDTO/VIEW `sms: smsto: mms: mmsto:`), Alias `.Teilen` (SEND, SEND_MULTIPLE, immer an) | `smsEingangBehandeln` |
| Zusätze | `SmsZusatz` (SharedPreferences, JSON): Einstellungen, angeheftet, Archiv, Papierkorb, Namen, Entwürfe, Stichwörter, geplant, SIM je Gespräch | `SmsDienst` liest/schreibt über den Kanal |

Geteilte Dateien (Teilen) nimmt `TeilenPruefung` nur als fremde `content://`-URI
mit Lesefreigabe an; `file://`, eigene Provider und `mms`/`sms`/`mms-sms` sind
gesperrt (sonst könnte eine fremde App eigene Daten als MMS hinausschicken).
Test: `android/app/src/test/.../TeilenPruefungTest.kt`.

Funktionen wie im Fork: Anheften, Archiv (mit „archiviert lassen“, leeren),
Papierkorb (Wiederherstellen, Leeren, nach 30 Tagen weg), Nummern sperren
(Sperrliste von Android), unbekannte Nummern sperren, Stichwörter sperren
(Import/Export als Textdatei), geplante Nachrichten, Entwürfe, Zeichenzähler,
einfache Zeichen, Enter sendet, Zustellberichte, lange Nachricht als MMS,
Gruppen-MMS, MMS-Grösse mit Bildverkleinerung, Sichtbarkeit auf dem
Sperrbildschirm, Umbenennen, Details/Eigenschaften, Text auswählen, Kopieren,
Weiterleiten, Teilen, Anhang speichern, gelesen/ungelesen, Nummer wählen und
kopieren, zum Kontakt hinzufügen, vCard ansehen, Sprachnachricht abspielen,
Suche, Export/Import von SMS und MMS (JSON wie Fossify Messages),
Verknüpfungen, eigene Benachrichtigung je Gespräch, Personen verwalten,
erneut senden, Meldung „nicht gesendet“.

### Fehlt noch (SMS)

- Mehrfachauswahl (Gespräche und Nachrichten markieren, „Alle auswählen“);
  die Aktionen gibt es je Gespräch bzw. Nachricht.
- Gesperrte **Nummern** importieren/exportieren (Stichwörter gehen).
- Import aus XML (SMS Backup & Restore); nur JSON.
- Sprachnachricht aufnehmen und Kontakt (vCard) als Anhang senden.
- Videos werden für das MMS-Limit nicht verkleinert (nur Bilder).
- Kontaktfotos als Bild in Liste und Meldung (es gibt Initialen).
- Suche öffnet das Gespräch, springt aber nicht zur Nachricht.
- Ausführliche Fehlertexte beim Senden (SendingErrors.kt); es kommt ein
  allgemeiner Hinweis.
- Nach einer Direktantwort verschwindet die Meldung (im Fork bleibt sie mit
  der Antwort stehen).
- Kein lokaler Spiegel der SMS (Room im Fork): sehr grosse Posteingänge laden
  die Liste langsamer.
- Noch nicht auf einem geteilten Telefon mit SIM ausprobiert (nur Build und
  Tests mit Fake-Kanal).

## Lokale Ablage

JSON-Dateien je Gespräch (höchstens 2000 Nachrichten), atomar geschrieben,
300 ms entprellt. Kein sqlite/drift: die CI baut auch Web, ohne Codegenerator,
und das Lock muss zu Flutter 3.47.5 passen. Gehört die Ablage einer anderen
Person (`userId`), wird sie geleert. Im Web bleibt alles nur im Speicher.

## Offen / Server

- Rosenweg Gerät muss `messenger_konto` auch für `ch.rosenweg4303.messenger`
  beantworten (bisher nur `ch.rosenweg4303.messages`).
- Die Basis gibt keine Geräte-Kennung heraus; die App nimmt eine zufällige
  Kennung (sha256) für `geraet_kennung`.
- macOS fragt beim ersten Mal nach dem eigenen Schlüsselbund-Eintrag.
- In der offenen App klingt nur der System-Klick (eigene Töne fehlen noch);
  Systemmeldungen nutzen den Ton des Systems.
- iOS: APNs-Schlüssel fehlt (siehe oben).
- Web: keine Meldungen bei geschlossenem Tab (FCM-Web-Push fehlt).
- Bilder aus der Zwischenablage einfügen (PWA: Einfügen) fehlt: dafür bräuchte es
  ein weiteres Paket (Zwischenablage mit Bildern).
- Die Geräteliste der PWA mit „Verlauf übertragen“ von Hand fehlt; der
  automatische Abgleich deckt denselben Weg ab.
