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
| 1c | Android: FCM, eigene Verbindung im Vordergrund-Dienst (Einstellung, Krise oder automatisch, wenn FCM nicht geht – Zustellweg der Basis), Notfall-Alarm in Kotlin (Sirene, Vollbild, Wiederholung alle 2 min per AlarmManager, auch ohne laufende App). Desktop: eigene Verbindung im Hintergrund, Tray mit Zähler, Systemmeldungen, Autostart, nur eine Instanz. iOS: FCM/APNs vorbereitet |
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
lib/messenger/e2e/geraete.dart „Meine Geräte“: Zeilen aus /api/link/devices (Name, Plattform, zuletzt aktiv)
lib/messenger/dienst.dart      MessengerDienst: verbindet alles, ChangeNotifier für die Seiten
lib/messenger/aufbau.dart      setzt den Dienst für eine RosenwegSitzung zusammen
lib/messenger/attrappe.dart    Server/Broker/Store-Attrappe für Tests und Vorführung
lib/messenger/push_inhalt.dart FCM-Datennachricht → Meldung (Nachricht holen, DM entschlüsseln)
lib/plattform/                 Systemmeldungen (Android mit Knöpfen), FCM, Web-Push, Speicher im Browser, Android-Dienst, Notfall-Alarm (Kanal), eigene Töne, Infobereich, Start beim Anmelden
web/push_sw.js                 Service Worker nur für Web-Push (Bereich push/)
lib/seiten/                    Oberfläche (Chats, Gespräch, Meldungen, Einstellungen)
lib/sms/                       SMS/MMS (Stufe 2): Modell, Kanal zu Android, SmsDienst
android/.../messenger/sms/     SMS/MMS in Kotlin: Modus, Lesen, Senden, Empfang, Meldungen, geplant
android/.../messenger/notfall/ Notfall-Alarm in Kotlin: Sirene, Vollbild, Wiederholung, FCM direkt
android/.../messenger/meldung/ Chat-Meldungen in Kotlin: Nachrichtenstil, Antworten, gelesen, Verlaufsanfrage, Verknüpfungen, Töne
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
| „Meine Geräte“ (📱): Liste, „Verlauf übertragen“ (`backfillToDevice`) | Einstellungen → „Meine Geräte“ (`GeraeteSeite`), `E2eDm.verlaufUebertragen` |
| `ensurePersistentStorage`: `navigator.storage.persist()`, Band 30 Tage | `SpeicherDauer`, `SpeicherBand`, Einstellung „Speicher im Browser“ (nur Web) |

### Meine Geräte

Einstellungen → Messenger-Verbindung → **„Meine Geräte“**: alle eigenen
angemeldeten Geräte aus `GET /api/link/devices` mit Name, Plattform (aus dem
Namen: die Apps melden „Rosenweg Messenger (Android)“ usw., alte PWA-Zeilen mit
rohem User-Agent werden zum Gerätetyp), zuletzt aktiv und Fingerabdruck;
dieses Gerät zuerst und markiert, das Verlauf-Postfach `hist-…` des Servers
nicht. Bei jedem anderen Gerät **„Verlauf übertragen“** wie die PWA: allen
hier lesbaren DM-Verlauf für genau dieses Gerät und diesen Schlüssel neu
verschlüsseln und in Teilen zu 200 hochladen (`POST /api/link/backfill`). Es
ist derselbe Weg wie der automatische Abgleich (`_nachschieben`), nur ohne
Wasserzeichen und ohne die 45-Tage-Grenze; vorher wird der aktuelle Schlüssel
des Geräts frisch geprüft. Hat er sich geändert oder ist er noch nicht
bestätigt (Server 403), sagt die Seite das statt still nichts zu tun. Die
Zahl im Knopf ist, was der Server neu abgelegt hat (doppelt = einmal).

**„Gerät entfernen“** (Papierkorb bei jedem anderen Gerät, mit Rückfrage):
`DELETE /api/devices/:id` (`E2eDm.geraetEntfernen`). Der Server setzt
`revoked_at` (nur eigene Geräte), löscht die Web-Push-Abos, FCM-Tokens und den
liegenden Verlauf des Geräts und meldet `keys/<uid>`; danach verschlüsselt
niemand mehr für dieses Gerät. Dieses Gerät selbst entfernt man durch
Abmelden. Meldet sich ein entferntes Gerät wieder an, antwortet der Server mit
`revoked: true` (es bleibt entfernt); die Seite zeigt dann einen Hinweis.

### Speicher im Browser (nur Web)

Wie die PWA: Der Chat-Schlüssel liegt im Speicher der Seite. Beim Start bittet
die App um dauerhaften Speicher (`navigator.storage.persist()`); sagt der
Browser nein, erscheint oben ein Band mit der Warnung („Später“ = 30 Tage
Ruhe, `speicher_warnung_bis`). Unter Einstellungen → „Speicher im Browser“
steht der Stand, bei „Nein“ mit Warnung und „Erneut beim Browser erbitten“.

Die Klartexte entschlüsselter DMs liegen nur in der lokalen Ablage dieses
Geräts; beim Abmelden oder Widerruf werden Ablage und Geräteschlüssel gelöscht.

Medien bis 25 MB: Foto (Handy-Kamera), Bild, Datei, Ziehen und Ablegen
(Desktop/Web). Bilder in der Blase, gross mit Zoom, Speichern und Teilen;
Dateien öffnen/speichern über die Basis.

## Meldungen ausserhalb der App (Stufe 1c)

`SystemHinweise` umhüllt die Hinweise der offenen App: ist die App nicht im
Vordergrund, kommt eine Systemmeldung (je Chat eine, Tipp öffnet den Chat).
Der Notfall meldet sich immer; auf Android als Alarm in Kotlin (siehe
„Notfall-Alarm (Android)“), sonst als Systemmeldung, die die offene App alle
2 Minuten wiederholt. Der Server erinnert zusätzlich alle 2 Minuten per FCM
(`notfall-erinnerung`), bis eine Lesebestätigung da ist.

- **FCM** (Android, iOS): `FcmZustellung` meldet das Token nach jeder
  Verbindung an (`POST /api/push/fcm {app, token, deviceId, geraet}`), beim
  Abmelden ab (`DELETE`). Der Server schickt nur Kennungen
  (`typ, convId, msgId, notfall`); die App holt die Nachricht selbst und
  entschlüsselt DMs auf dem Gerät (`pushAuswerten`): iOS in
  `fcmImHintergrund`, Android über Kotlin (siehe „Meldungen mit Knöpfen“). Fehlt
  `android/app/google-services.json`, wird das Google-Services-Plugin nicht
  angewendet und FCM ist still aus. Der Dienstkonto-Schlüssel liegt nur am
  Server (`/run/secrets/fcm/<paket>.json`).
- **Web-Push** (Web-Fassung, `WebPushZustellung`): Meldungen auch bei
  geschlossenem Tab, solange der Browser läuft. Gewählt ist **Web-Push mit
  VAPID wie die PWA**, nicht FCM im Browser: FCM-Web bräuchte eine Web-App im
  Firebase-Projekt (`apiKey`, `appId`, eigener VAPID-Schlüssel von Firebase,
  Firebase-JS im Service Worker), und der Server schickt FCM nur als
  Datennachricht ohne Anzeige – der Service Worker müsste Text und Absender
  selbst holen, hat dafür aber keine Anmeldung. Web-Push bringt Titel und Text
  mit; bei Direktnachrichten nur „Neue verschlüsselte Nachricht“, nie den
  Klartext (wie bei FCM). Das geht ohne Änderung am Server.
  - Einstellung **„Meldungen im Browser“** (aus, bis die Person sie
    einschaltet; die Erlaubnis fragt der Browser erst nach diesem Klick).
  - Eigener Service Worker `web/push_sw.js` mit Bereich `push/` (der Service
    Worker von Flutter bleibt unberührt), Abo mit dem Schlüssel aus
    `GET /api/push/vapid`, dann `POST /api/push/subscribe {subscription,
    deviceId}`; nach jeder Verbindung erneut gemeldet.
  - Ist ein Tab der App sichtbar und vorn, zeigt der Service Worker nichts
    (die App meldet selbst), ausser beim Notfall. Notfall und Erinnerungen:
    gleiche Meldung ersetzt, klingelt neu, bleibt stehen.
  - Tipp auf die Meldung: offener Tab → nach vorn und Chat öffnen
    (`postMessage {typ: 'chat'}`), sonst neuer Tab mit `?chat=<convId>`.
  - Ausschalten oder Abmelden meldet das Abo beim Server ab
    (`DELETE /api/push/subscribe {endpoint}`) und kündigt es im Browser.
    Ältere Server ohne diesen Endpunkt löschen es beim nächsten Senden (410).
  - Ohne VAPID-Schlüssel am Server (503) bleibt es still bei „nur bei offenem
    Tab“; beim Einschalten sagt die App es.
  - iPhone/iPad: Web-Push nur, wenn die Seite zum Home-Bildschirm hinzugefügt
    ist (iOS 16.4+).
- **Eigene Verbindung** (Android): Vordergrund-Dienst (`MessengerDienst.kt`,
  Typ `specialUse`, Begründung in [play-richtlinien.md](play-richtlinien.md))
  mit eigener Flutter-Engine (`messengerHintergrund` in main.dart), eigener
  MQTT-Verbindung (Client-ID `svc…`) und eigenem Ablage-Ordner
  (`messenger-dienst`). Er meldet nur, wenn die App nicht sichtbar ist.
  **Wann er läuft, entscheidet der Zustellweg der Basis** (rosenweg_basis
  `Zustellweg`, Regeln im README der Basis, gleich in den Kotlin-Apps):
  - Einstellung „Auch ohne Internet erreichbar“ (opt-in, wie bisher),
  - Krise (`sys/crisis`, von der App und vom Dienst gemeldet),
  - **automatisch**, wenn FCM nicht gehen kann: keine Google-Play-Dienste;
    FCM-Token nicht zu bekommen oder vom Server abgelehnt (`FcmZustellung`
    meldet `Zustellweg.fcm(ok)`; Netzfehler zählen nicht). „Kein Schlüssel am
    Server“ ist ein 503 des message-store mit `code: fcm_not_configured`
    (ältere Server: nur `error: fcm not configured`); `nichtEingerichtet` in
    `store_api.dart` macht daraus eine Antwort (`ApiFehler`) statt „Server nicht
    erreichbar“, also schaltet die App um. Ein 503 des Webservers ohne diese
    Angaben zählt weiter als Netzfehler; aktives Netz ohne
    bestätigtes Internet (`NET_CAPABILITY_VALIDATED` fehlt), aber der Broker
    `mqtt.rosenweg4303.ch:443` antwortet (WLAN Rosenweg in der Krise).
    Zurück zu FCM, sobald es wieder geht. Entprellt: 30 s bis zur eigenen
    Verbindung, 3 min zurück. Geprüft bei Netz verfügbar (PendingIntent, auch
    ohne Prozess), Wechsel von INTERNET/VALIDATED (solange ein Prozess läuft),
    alle 15 min (ungenauer Wecker), App-Start, Neustart.
  - Den Dienst startet und stoppt die Basis (Haken: Klassenname
    `ch.rosenweg4303.messenger.MessengerDienst`), auch nach Neustart. Verbietet
    Android den Start aus dem Hintergrund (ab 12, ausser Akku-Optimierung aus),
    fragt eine Meldung „Eigene Verbindung nötig“; ein Tipp startet ihn.
  - Einstellungen zeigen „Zustellung: FCM“ bzw. „Zustellung: eigene
    Verbindung“ mit Grund (z. B. „Automatisch (offline)“).
### Meldungen mit Knöpfen (Android)

Wie die Kotlin-App (DirectReplyReceiver, MarkAsReadReceiver,
NotificationHelper, MessengerVerbindung) und die SMS-Seite (`SmsMeldungen.kt`):

- **Chat-Meldung** (`meldung/ChatMeldungen.kt`): je Chat eine im
  Nachrichtenstil (Absender, Gruppe, letzte Nachrichten; dieselbe Nachricht aus
  FCM und MQTT nur einmal, über die `clientMsgId`), Knöpfe **„Antworten“**
  (Direktantwort, nicht in Kanälen ohne Schreibrecht) und **„Als gelesen
  markieren“**, Verknüpfung je Chat (`ChatVerknuepfungen.kt`, Bereich
  „Unterhaltungen“, Teilen-Ziel, langes Drücken aufs Symbol). Kanal wie bisher
  (`ch.rosenweg4303.messenger.nachrichten`). Andere Plattformen: einfache
  Meldung der Basis.
- **Verlaufsanfrage** eines neuen eigenen Geräts: Meldung mit Gerät, Zeit,
  Schlüssel und **„Bestätigen“/„Ablehnen“** (beide nur entsperrt,
  `setAuthenticationRequired`). Der Entscheid geht mit Besitzbeweis wie im
  Fenster der App (`E2eDm.entscheiden`: Challenge, Signatur des
  Geräteschlüssels) – das geht ohne offene App, der Schlüssel liegt im
  Schlüsselbund. Zusätzlich: die Anfrage wird frisch beim Server geholt, und
  nur wenn ihr Schlüssel noch den Fingerabdruck aus der Meldung hat, wird
  entschieden (sonst Meldung „nichts entschieden, bitte prüfen“). Gezeigt von
  FCM (`typ=verlaufsanfrage`, neueste offene Anfrage), vom Vordergrund-Dienst
  und von der App im Hintergrund (`VerlaufsMelder`); in der offenen App fragt
  weiter das Fenster.
- **Ausführen:** Ein Knopf legt in Kotlin einen Auftrag in eine Warteschlange
  (`MeldungAuftraege.kt`, SharedPreferences, verfällt nach 6 h). Eine Engine
  mit verbundenem `MessengerDienst` nimmt ihn (gesperrt für andere 60 s) und
  führt ihn über den normalen Weg aus (`auftragAusfuehren`: `senden` mit fester
  `clientMsgId` – doppelt = einmal; `gelesenMarkieren`: Lesebestätigungen,
  Zähler 0, `POST …/read`; Notfälle bleiben offen, die bestätigt nur
  „Verstanden“). Wer: die App oder der Vordergrund-Dienst (`MeldungBruecke`),
  sonst eine kurze Engine ohne Fenster (`meldungHintergrund` in main.dart,
  Client-ID `akt_…`, Ablage der App, höchstens 90 s). Ohne Verbindung bleibt
  der Auftrag liegen, bis eine Engine verbunden ist; geht er nicht (z. B. kein
  Schreibrecht), zeigt Kotlin „Antwort nicht gesendet“ mit Grund.
- **Sicherheit:** Chat, Meldung und Person eines Knopfs stehen nur in der
  Data-URI des PendingIntents (`rosenweg://chat/<convId>/<meldungId>/<konto>/<knopf>`,
  Verlauf `rosenweg://verlauf/<id>/<konto>/confirm|deny`); „Antworten“ ist
  veränderlich nur für das RemoteInput-Ergebnis, fillIn kann die URI nicht
  ändern. Jeder Auftrag gehört der Person, für die die Meldung galt: Kotlin gibt
  nur Aufträge der angemeldeten Person heraus (`nehmen(konto)`), Dart prüft
  nochmals; fremde werden still verworfen. Abmelden entfernt Warteschlange,
  alle Meldungen des Kanals und die Verknüpfungen.
- **FCM auf Android:** firebase_messaging bekommt keinen Hintergrund-Handler
  mehr. `NotfallFcm.kt` nimmt jede Datennachricht direkt an und gibt Chats und
  Verlaufsanfragen an `MeldungKanal.push`: läuft eine Engine mit Dienst, macht
  sie die Meldung (verbunden: kommt ohnehin über MQTT), sonst die kurze Engine
  (`goAsync`, höchstens 9 s). Grund: in der Engine von firebase_messaging gibt
  es die Kanäle der App nicht, also keine Knöpfe.

### Eigene Töne (offene App, alle Plattformen)

Wie die PWA (`beep`, `alarmSound`, `okChime`): `assets/toene/*.wav`, selbst
erzeugt (`assets/toene/erzeugen.py`, Lizenz der App). `neu` (anderer Chat,
Ankündigung), `leise` (offener Chat), `alarm` (Notfall; auf Android klingt die
Sirene aus Kotlin), `ok` (Entwarnung, nach „Verstanden“). Einstellungen „Töne“
und „Ton im offenen Chat“; Notfall und Entwarnung klingen immer. Kein
zusätzliches Paket (`lib/plattform/toene.dart`): Android MediaPlayer, iOS
AudioServices, macOS NSSound, Windows `PlaySoundW` (dart:ffi), Linux
`paplay`/`pw-play`/`aplay`, Web Audio-Element.

## Notfall-Alarm (Android)

Aus `messages-rosenweg` (`RosenwegNotfall.kt`, `NotfallActivity.kt`)
übernommen, in `android/.../notfall/`:

| Teil | Kotlin | Inhalt |
|---|---|---|
| Alarm | `NotfallAlarm` | Sirene 600–1200 Hz (AudioTrack, `USAGE_ALARM`, 30 s), `lautMachen`/zurück (Alarm-Lautstärke voll, Klingelmodus normal, „Nicht stören“ kurz aus, falls freigegeben), Vibrationsschleife (`USAGE_ALARM`), Bildschirm wecken, Entwarnungs-Zweiklang 660/880 Hz, Kanal `rosenweg_notfall` (`IMPORTANCE_HIGH`, `bypassDnd`, ohne Ton – die Sirene spielt selbst), Meldung `CATEGORY_ALARM`, dauerhaft, Knopf „Verstanden“, Vollbild-Intent nur mit Freigabe (Android 14+, sonst Banner) |
| Vollbild | `NotfallActivity` | rot, über dem Sperrbildschirm, „Verstanden“; Zurück schliesst nicht |
| Wiederholung | `NotfallEmpfang` | AlarmManager alle 2 min (genau mit `SCHEDULE_EXACT_ALARM`, sonst `setAndAllowWhileIdle`), höchstens 60 min; Zustand in SharedPreferences (`messenger_notfall`), überlebt das Prozess-Ende. Ersetzt auf Android den Dart-Timer (`notfallSelbstWiederholen: false`). Vor jeder Wiederholung fragt die App den Server (`GET /api/notfall/stand`, `NotfallKanal.standPruefen`: laufende Engine mit Messenger-Dienst, sonst die Hintergrund-Engine): sind alle Schlüssel des Alarms bestätigt (anderes Gerät), entwarnt, gelöscht oder abgelaufen, antwortet Dart mit `standErledigt` (convId, `start`, gefragte Schlüssel, bestätigte Schlüssel). Kotlin stillt nur, wenn der Alarm noch derselbe ist (`start`), keine Schlüssel dazugekommen sind, alle bestätigt sind und die Antwort innert 6 s kommt (`NotfallStand.darfStillen`); `c:null` u. ä. zählt nie. Die Sirene wartet darauf höchstens 6 s (`goAsync`); ohne Antwort klingelt sie wie bisher |
| Neustart | `NotfallStart` | BOOT_COMPLETED/MY_PACKAGE_REPLACED: offenen Alarm wieder einplanen, liegengebliebene Bestätigungen senden; nimmt nur diese zwei Aktionen |
| Sirene-Dienst | `NotfallSirene` | Vordergrund-Dienst `mediaPlayback`, solange die Sirene spielt (Prozess nicht einfrieren) |
| FCM | `NotfallFcm` | eigener Empfänger für `com.google.android.c2dm.intent.RECEIVE` neben firebase_messaging, `permission="com.google.android.c2dm.permission.SEND"` (nur Google Play darf senden): `notfall=1` oder `notfall-erinnerung` → Alarm; `notfall=0` im Kanal `notfall` → Entwarnung. **Ohne Dart-Isolate** |
| Kanal | `NotfallKanal` | `ch.rosenweg4303.messenger/notfall` in allen Engines (Dart: `lib/plattform/notfall_android.dart`) |

**Wege.** FCM löst in Kotlin aus; die offene App und der Vordergrund-Dienst
melden Notfälle aus MQTT über `SystemHinweise(notfallNativ: NotfallAndroid())`.
Kotlin fasst beides zusammen: FCM kennt nur die Server-ID, MQTT nur die
`clientMsgId`; ein offener Alarm im selben Gespräch nimmt die zweite Kennung
auf, statt neu zu alarmieren (neu laut nur bei einer wirklich neuen Nachricht
nach > 60 s). Schon alarmierte, bestätigte oder entwarnte Kennungen lösen 24 h
lang nie wieder aus; Server-Erinnerungen bei offenem Alarm ändern nichts (die
Wiederholung macht der Wecker). Den Text eines FCM-Alarms holt eine kurze
Engine ohne Fenster (`notfallHintergrund` in main.dart, `pushAuswerten`), sonst
bringt ihn MQTT.

**Entwarnung** (nur Kanal `notfall`) beendet Sirene, Meldung und Vollbild und
spielt den sanften Ton – aber nur, wenn sie nicht älter ist als der offene
Alarm (spät zugestellt). FCM-Entwarnung gegen einen MQTT-Alarm: höchstens 15 s
Spiel für Uhren, ohne Zeit gar nicht.

**„Verstanden“ = Lesebestätigung** (wie bisher, der Server erinnert bis dahin).
Entscheid: **Warteschlange + Senden über Dart**, keine zweite MQTT-Umsetzung in
Kotlin.
1. Kotlin stellt alles ab und legt `{convId, clientMsgId?, serverId?}` in die
   Warteschlange (SharedPreferences, 24 h).
2. Läuft eine Engine mit MessengerDienst (App oder Vordergrund-Dienst,
   `NotfallBruecke`), sendet sie sofort (`MessengerDienst.notfallQuittieren`,
   derselbe Weg wie das Fenster in der App: `receipt/<conv>/<uid>` `read`).
3. Sonst startet Kotlin die kurze Engine `notfallHintergrund`: sie holt das
   Messenger-Token, verbindet mit eigener Client-ID `ntf_<geraet>`, sendet und
   trennt (höchstens 90 s).
4. Was nicht hinausgeht (kein Netz), bleibt in der Warteschlange und geht beim
   nächsten Verbinden einer Engine bzw. nach einem Neustart hinaus.

**Anderes eigenes Gerät bestätigt:** Die eigene Lesebestätigung kommt über
`receipt/<conv>/#` zurück; der MessengerDienst beendet dann den Notfall und
Kotlin den Alarm (wie `gelesenErkannt` im Fork). Das geht nur, solange die App
oder der Vordergrund-Dienst verbunden ist; sonst hören die Erinnerungen des
Servers auf, aber der Wecker hier klingelt bis zu 60 min weiter (siehe Offen).

**Freigaben** (Einstellungen → „Notfall-Alarm“): Meldungen, „Nicht stören“
durchbrechen, Vollbild (Android 14+), genaue Wecker – je mit Tipp in die
Systemeinstellung. Ohne Freigabe geht der Alarm schwächer weiter.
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
Privat gibt die App ab Android 13 auch SMS-, Kontakte-, Telefonstatus- und
Mikrofonrecht zurück (`revokeSelfPermissionsOnKill`, wirkt beim nächsten Ende
des Prozesses); Android 8–12 kann das nicht, dort bleiben die Rechte stehen,
werden aber nicht benutzt.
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
Gruppen-MMS, MMS-Grösse mit Bild- und Videoverkleinerung, Sichtbarkeit auf dem
Sperrbildschirm, Umbenennen, Details/Eigenschaften, Text auswählen, Kopieren,
Weiterleiten, Teilen, Anhang speichern, gelesen/ungelesen, Nummer wählen und
kopieren, zum Kontakt hinzufügen, vCard ansehen, Sprachnachricht abspielen,
Suche, Export/Import von SMS und MMS (JSON wie Fossify Messages, Import auch XML),
Verknüpfungen, eigene Benachrichtigung je Gespräch, Personen verwalten,
erneut senden, Meldung „nicht gesendet“.

### Seit Issue #15, Punkt 7 (Entscheid Stefan 10.12.2026)

| Funktion | Kotlin | Dart |
|---|---|---|
| Mehrfachauswahl im Gespräch (Auswählen im Nachrichtenmenü, Alle auswählen, Kopieren, Teilen, Anhänge speichern, Löschen) | – | `SmsAuswahlLeiste` in `sms_gespraech.dart` |
| Mehrfachauswahl in der Liste (Auswählen im Gesprächsmenü, Alle auswählen, gelesen/ungelesen, anheften/lösen, archivieren, Nummern sperren, löschen) | – | `SmsListenAuswahlLeiste` in `sms_verwaltung.dart`, `GespraechsListe` |
| Gesperrte Nummern importieren/exportieren (Textdatei, mit Komma wie der Fork; Import nimmt auch Zeilen/Strichpunkt) | – | `SmsDienst.nummernImport/nummernExport`, `nummernAus` |
| Import aus XML (SMS Backup & Restore, SMS **und** MMS; SAX, ohne externe Entitäten) | `XmlSicherung` → gleiches Einlesen wie JSON | `smsImportieren` |
| Sprachnachricht aufnehmen (AMR-NB/3GPP, `audio/3gpp`, stoppt an der MMS-Grenze; `RECORD_AUDIO` nur im Haupt-Manifest, Play-Manifest entfernt es) | `Aufnahme` (MediaRecorder) | `sprachnachrichtAufnehmen` |
| Kontakt als vCard 3.0 senden | – | `kontaktWaehlen`, `vcardSchreiben` |
| Videos für das MMS-Limit verkleinern (H.264/AAC in MP4, Höhe 480→144, Bitrate aus Grenze und Länge) | `VideoVerkleinern` (androidx.media3 Transformer, Apache-2.0) | `mmsTauglich(video:)` |
| Kontaktfotos in Liste, Kopf, Personen, Suche und Meldung | `SmsLeser.foto`, `SmsMeldungen` (Person-Icon, grosses Bild) | `SmsBild` mit `RundBild` aus `bilder.dart` |
| Suche springt zur Nachricht (lädt ältere nach, leuchtet kurz) | – | `SmsGespraechsAnsicht(ziel:)`, `SmsDienst.nachrichtenBis` |
| Ausführliche Fehlertexte beim Senden („… (S4/38)“, „… (M4/500)“) in Blase, Eigenschaften und Meldung | `SendeFehler`, Zusatz `sendefehler` | `SmsDienst.fehlerText` |
| Nach der Direktantwort bleibt die Meldung mit der Antwort stehen | `SmsMeldungen.antwortZeigen` | – |
| Erster Gruppenversand: Gruppen-MMS oder einzeln (danach Schalter in den Einstellungen) | – | `gruppenAbfrage`, `SmsEinstellungen.gruppenMmsEntschieden` |
| Hinweis bei ungültiger Nummer (Kurznummer mit Buchstaben, zu kurz) | – | `ungueltigeNummer`, `ungueltigeNummerZeigen` |

Tests: `test/sms_rest_test.dart` (Fake-Kanal), Kotlin
`SendeFehlerTest`, `XmlSicherungTest`, `VideoVerkleinernTest`.

### Fehlt noch (SMS)

- Kein lokaler Spiegel der SMS (Room im Fork): sehr grosse Posteingänge laden
  die Liste langsamer. Bewusst nicht gebaut: ohne Messung auf einem geteilten
  Telefon nicht nötig und nicht klein machbar.
- Noch nicht auf einem geteilten Telefon mit SIM ausprobiert (nur Build und
  Tests mit Fake-Kanal) – besonders Aufnahme, Videoverkleinern, Fehlertexte
  und die stehenbleibende Meldung nach der Direktantwort.

## Gruppen-Info und Kontakt

Tipp auf den Kopf eines Chats (`_Kopf` in `lib/seiten/gespraech.dart`) öffnet
`lib/seiten/gruppen_info.dart` (Issue #15, Punkt 1, Entscheid Stefan 10.12.2026),
wie `openGroupInfo`/`openContactInfo` der PWA:

| PWA / Server | App |
|---|---|
| `GET /api/conversations/:id/members` → `{members:[{userId, role}]}` | `StoreApi.mitglieder`, `Mitglied` |
| `PATCH /api/conversations/:id {title}` / `{avatar}` (data:-URL ≤ 400 000 Zeichen, `null` = weg) | `umbenennen`, `gruppenBildSetzen` |
| `POST …/members {userIds}`, `DELETE …/members/:userId` | `mitgliederHinzufuegen`, `mitgliedEntfernen` |
| `POST …/members/:userId/role {role}` (`admin`/`member`/`readonly`) | `rolleSetzen` |

- **Gruppe:** Bild, Titel, Mitgliederzahl, Mitglieder mit Rolle (Admin, Mitglied,
  Nur-Lesen; eigene Person „(du)“). Verwalten darf, wer in der Gruppe `admin` ist
  oder Admin des Servers (`isConvAdmin`): Personen aus `/api/directory`
  hinzufügen, entfernen (mit Bestätigung), Rolle ändern, umbenennen, Gruppenbild
  (256 px über `fotoAufnehmen` der Basis) setzen oder entfernen. Danach lädt
  `MessengerDienst` die Chatliste neu (Titel, Bild, Zahl im Kopf).
- **Kanäle** (Ankündigungen, Notfall): nur lesend. Der Server erlaubt Admins die
  Verwaltung zwar, führt Mitglieder und `publisher`/`member` aber bei jedem Token
  aus den Rosenweg-Gruppen nach; Änderungen von Hand hielten nicht.
- **Direktnachricht:** Kontakt mit Name, Rosenweg-Nr. (`stweg`), online/zuletzt
  online und dem Hinweis Ende-zu-Ende verschlüsselt.
- Die Attrappe bildet die Endpunkte samt Rechten nach (`AttrappeServer.mitgliedschaft`).

## Bilder und geteilte Medien

Issue #15, Punkte «Bilder» und «Geteilte Medien» (Entscheid Stefan 10.12.2026).

- **Ein Baustein für alle Bilder:** `lib/seiten/bilder.dart` (über `chats.dart`
  weitergereicht). `PersonenBild` zeigt das Bild aus dem Verzeichnis (data:-URL
  oder http), sonst Initialen; lässt sich ein Bild nicht laden, ebenfalls
  Initialen (wie `onerror` der PWA). `GespraechsBild`: DM = Bild der Person;
  Gruppe/Kanal = eigenes Bild (`metadata.avatar`) vor Standard. Standard ist bei
  Gruppen das Logo aus `assets/gruppen/` (aus `pwa/icons/groups/`):
  `technik`, `ausschuss`, `stweg3`, `stweg6` nach Chat-ID, alle anderen
  `rosenweg` (`groupLogoSrc` der PWA, `RosenwegAvatare.kt`). Notfall rot,
  Ankündigungen Megafon wie bisher (PWA: 🚨/📢).
- Verwendet in Chatliste, Kopf eines Chats, Personenwahl (neuer Chat, Mitglieder
  hinzufügen), Gruppen-Info, Kontakt. Absender in Gruppen-Chats zeigen wie in
  der PWA nur den Namen, kein Bild.
- **Eigenes Profil:** Bild oben links in der Chatliste (`meAva` der PWA, Name als
  Hinweis) und Abschnitt «Mein Profil» in den Einstellungen. Quelle ist der
  eigene Eintrag in `/api/directory`, Name sonst aus dem Token; `rosenweg_basis`
  bleibt unverändert.
- **Medien und Dateien** (`lib/seiten/geteilte_medien.dart`, `renderSharedMedia`
  der PWA, `zeigeMedien` der Kotlin-App): Abschnitt in Gruppen-Info und Kontakt
  (Zahl, neueste Bilder) und eigene Seite mit Raster der Bilder und Liste der
  Dateien, neueste zuerst, je `mediaId` einmal. Quelle sind die Nachrichten auf
  dem Gerät (DMs mit Schlüssel, nur lokal); «Ältere Nachrichten durchsuchen»
  lädt weitere Seiten wie im Chat. Tipp: Bild gross, Datei öffnen (`medien.dart`).
- Attrappe: Gruppe «Technik» mit zwei Bildern und einem PDF, Profilbilder als
  gezeichnete Umrisse (`lib/messenger/attrappe_bilder.dart`, keine echten Personen).

## Chats und Nachrichten

Issue #15, Punkt 4 (Entscheid Stefan 10.12.2026: alle Lücken zu PWA und
Kotlin-App schliessen).

- **Suche im Chat:** Lupe im Kopf (PWA `#chat-search`). Durchsucht Text und
  Dateinamen der geladenen Nachrichten auf dem Gerät (DMs sind entschlüsselt
  nur hier lesbar), neuester Treffer zuerst, «2 / 7», ↑/↓ (Enter/Umschalt+Enter),
  Fundstellen markiert, aktueller Treffer umrandet. Vor dem ältesten Treffer
  lädt ↑ ältere Seiten nach und sucht dort weiter.
- **Volltextsuche in der Chatliste:** das Suchfeld findet Chats (auch
  archivierte) und ab 2 Zeichen Nachrichten aller Rosenweg-Chats in der lokalen
  Ablage (`NachrichtenSpeicher.suchen`, wie die Suche der Kotlin-App über die
  gespiegelten Nachrichten): Chat, Absender, Ausschnitt. Tipp setzt ein
  Sprungziel (`MessengerDienst.springen`), die Chat-Ansicht holt es ab.
- **Springen:** `GespraechsAnsicht._springen` lädt fehlende ältere Nachrichten
  nach, scrollt schrittweise hin (die Liste baut nur Sichtbares) und lässt die
  Blase kurz aufleuchten (PWA `scrollToOriginal`). Genutzt von Suche, Zitat-Tipp
  und Volltexttreffern.
- **Chatliste verwalten** (langes Drücken/Rechtsklick, `chat_verwaltung.dart`,
  wie die SMS-Zeilen): Anheften (oben, Nadel), Archivieren (Zeile «Archiviert»,
  eigene Ansicht; bleibt archiviert bei neuen Nachrichten), als (un)gelesen
  markieren (Punkt bis zum Öffnen), **auf diesem Gerät löschen** (Kotlin
  `RosenwegHooks.gespraechGeloescht`): Nachrichten weg, der Verlauf bis zu diesem
  Zeitpunkt kommt nicht wieder, der Chat erscheint mit der nächsten Nachricht.
  Der **Notfall-Kanal** lässt sich weder archivieren noch löschen
  (`MessengerDienst.darfAusblenden`): dort kommen Alarme an, die niemand
  übersehen darf.
- **Entwürfe:** angefangener Text bleibt je Chat (gedämpft gespeichert, beim
  Schliessen sicher), die Liste zeigt «Entwurf: …» (Kotlin `saveSmsDraft`).
- **Nachrichtenmenü** zusätzlich: Text auswählen, Teilen (Anhang über
  `dateiTeilen` der Basis, Text über share_plus; ohne Teilen-Menü in die
  Zwischenablage), Anhang speichern, Details (gesendet, auf diesem Gerät
  empfangen, bearbeitet, Status, zugestellt/gelesen «x von y», Namen nur aus
  live eingetroffenen Bestätigungen), Auswählen, Für mich löschen. **Mehrfachauswahl:**
  mehrere kopieren (`[Zeit] Name: Text`), Anhänge speichern, für mich löschen,
  für alle löschen (wenn erlaubt).
- **Nur auf diesem Gerät** liegt das alles im `index` (Abschnitt `lokal`:
  `pin`, `archiv`, `ungelesen`, `entwurf`, `geleert`, `verborgen`); der Server
  kennt es nicht, ein anderes Gerät hat seinen eigenen Stand.
- **Bild aus der Zwischenablage:** Strg/Cmd+V im Eingabefeld sendet ein Bild
  (PWA `dateiAusZwischenablage`), dazu «Bild aus der Zwischenablage» im
  Anhang-Menü und auf Android Bilder direkt von der Tastatur
  (`contentInsertionConfiguration`). Paket `pasteboard` (Apache-2.0, alle sechs
  Plattformen).
- **Verbindungsband:** ohne Verbindung «Keine Verbindung zum Rosenweg.» und
  darunter «Wenn das Internet ausgefallen ist: Im WLAN **Rosenweg** geht der
  Messenger trotzdem.» (nicht bei Ablehnung durch den Server). Bewusst nicht die
  Frage der PWA «Bist du im WLAN Rosenweg?» (Entscheid Stefan 10.12.2026).
- Attrappe: «Ankündigungen» mit langem Verlauf (mehr als eine Seite) und einem
  Nachtrag, der die älteste Nachricht zitiert.

## Darstellung und App-Sperre

Issue #15, Punkt 6. Vorbild ist die Kotlin-App (Fossify Messages: Farben
anpassen, Schriftgrösse, Datums-/Zeitformat, Sprache, App-Passwortschutz); die
PWA folgt dem Browser und hat dafür nichts Eigenes. Abschnitte «Darstellung»
und «App-Sperre» der Einstellungsseite (`lib/seiten/einstellungen_darstellung.dart`),
Werte in `Darstellung` (`lib/seiten/darstellung.dart`, App-Speicher
`einstellungen`, je Gerät).

| Einstellung | Werte | Wirkung |
|---|---|---|
| Thema | wie das System (Standard), hell, dunkel, schwarz (OLED) | `themeMode` der MaterialApp; Farben bleiben `rosenwegThema` mit Gruppenfarbe |
| Schriftgrösse | klein, normal, gross, sehr gross (×0,875 … ×1,3) | `TextScaler` der ganzen App, zusätzlich zur Systemgrösse |
| Datumsformat | Standard `d.M.yyyy` (wie bisher) und die acht von Fossify | Chatliste (ohne Jahr), Tageszeilen, Details, geteilte Medien, SMS |
| 24-Stunden-Format | an (Standard) / aus (2:05 PM) | alle Uhrzeiten |
| Sprache | Deutsch (Standard), English, wie das Gerät | `locale` der MaterialApp (Flutters eigene Texte), Datum/Zeit, Sperrschirm; übrige Texte noch deutsch |

Thema-Modus und Sprache legt die MaterialApp der Basis (`RosenwegRahmen`)
fest. Darum startet der Messenger mit `messengerStarten`/`MessengerRahmen`
(`lib/seiten/rahmen.dart`): dieselbe MaterialApp aus denselben Teilen der
Basis, dazu `themeMode`, `locale` und die App-Sperre im `builder`. Sobald die
Basis das anbietet, kann der eigene Rahmen weg.

**App-Sperre** (`lib/seiten/app_sperre.dart`, wie Fossify `AppLockManager`):
beim Start und nach mehr als 30 s im Hintergrund (wählbar: sofort, 30 s,
1/5/15 min) liegt der Sperrschirm über allem. Die App darunter läuft weiter
(Verbindung, Meldungen, Notfall-Alarm), ist aber unsichtbar, ohne Fokus und
nicht bedienbar. Ein- und Ausschalten nur mit der bisherigen Sperre.

- Android: «Fingerabdruck, Gesicht oder Geräte-PIN» über die Bildschirmsperre
  des Geräts, ohne Zusatzpaket (`sperre/GeraeteSperre.kt`: `BiometricPrompt`
  des Systems ab Android 10, darunter `KeyguardManager`). Ist am Gerät keine
  Bildschirmsperre mehr eingerichtet (das ging nur mit der alten), fällt die
  App-Sperre weg. Wahlweise auch hier die eigene PIN.
- Computer, Browser, iOS: eigene PIN (4–12 Ziffern), gespeichert nur Salz und
  PBKDF2-SHA256 (20 000 Runden, pointycastle). Begründung: läuft auf allen
  Plattformen gleich und ohne Paket; Windows Hello/Touch ID gäbe es nur mit
  `local_auth` (FragmentActivity auf Android, Linux und Web fehlen ganz), und
  am Computer schützt meist schon die Sitzung des Betriebssystems.
- Nach 5 falschen PINs 30 s warten. «PIN vergessen?» meldet ab (die
  Nachrichten auf dem Gerät werden gelöscht), erst dann fällt die Sperre weg;
  auf geteilten Telefonen nicht (Abmelden nur über Rosenweg Gerät).

## Lokale Ablage

JSON-Dateien je Gespräch (höchstens 2000 Nachrichten), atomar geschrieben,
300 ms entprellt. Kein sqlite/drift: die CI baut auch Web, ohne Codegenerator,
und das Lock muss zu Flutter 3.47.5 passen. Gehört die Ablage einer anderen
Person (`userId`), wird sie geleert. Im Web bleibt alles nur im Speicher.

## Offen / Server

- Notfall (Android): Bestätigt ein anderes eigenes Gerät, während hier weder
  App noch Vordergrund-Dienst laufen, hört der Wecker spätestens bei der
  nächsten Wiederholung auf (Abfrage `GET /api/notfall/stand`, braucht den
  message-store mit diesem Endpunkt; ältere klingeln weiter bis „Verstanden“).
- Notfall (Android): Ohne Freigabe für Vordergrund-Dienste aus dem Hintergrund
  (Wecker ungenau, Android 14+) kann Android den Prozess während der Sirene
  einfrieren; das Vollbild hält ihn sonst am Leben.
- Rosenweg Gerät (`android-sip-rosenweg`, `AnlageProvider`): `messenger_konto`
  prüft kein Paket, nur die Signatur-Berechtigung `ch.rosenweg4303.permission.ANLAGE`
  (bringt das Plugin der Basis mit). Die App läuft unter der applicationId
  `ch.rosenweg4303.messages` (ersetzt die alte App, namespace bleibt
  `ch.rosenweg4303.messenger`); damit gelten dort schon Akku-Ausnahme
  (`AdbSelbst.AKKU_AUSNAHME`), Meldungs-Recht (`Sperre.fremdeRechte`) und
  „Daten beim Abmelden selbst löschen“ (`Katalog.LOESCHT_SELBST`,
  `abmeldung/SelbstLoeschen.kt`, Authority `${applicationId}.rosenweg.loeschen`),
  dazu im Einrichtungsskript der Website „Nicht stören“ und Vollbild.
- Die Basis gibt keine Geräte-Kennung heraus; die App nimmt eine zufällige
  Kennung (sha256) für `geraet_kennung`.
- macOS fragt beim ersten Mal nach dem eigenen Schlüsselbund-Eintrag.
- Systemmeldungen nutzen den Ton des Systems (eigene Töne nur in der offenen App).
- Meldungen mit Knöpfen gibt es nur auf Android; iOS und Desktop zeigen die
  einfache Meldung der Basis (Antippen öffnet den Chat).
- Liest ein anderes eigenes Gerät einen Chat, bleibt die Meldung hier stehen,
  bis die App den Chat öffnet.
- iOS: APNs-Schlüssel fehlt (siehe oben).
- Web-Push: am message-store müssen `VAPID_PUBLIC_KEY`/`VAPID_PRIVATE_KEY`
  (wie für die PWA) gesetzt sein, sonst 503 und keine Meldungen bei
  geschlossenem Tab. Der Webserver muss `/app/<kurzname>/push_sw.js` als
  JavaScript ausliefern (liegt im Build wie die übrigen Dateien). Abos lassen
  sich am Server nicht abmelden (kein `DELETE /api/push/subscribe`); sie
  verschwinden erst beim nächsten Senden (410). Pushes gehen an alle Abos der
  Person, auch wenn ein Tab offen ist (der Service Worker blendet sie dann aus).
- Bilder aus der Zwischenablage einfügen (PWA: Einfügen) fehlt: dafür bräuchte es
  ein weiteres Paket (Zwischenablage mit Bildern).
- Handy: Der Titel oben (AppBar der Detailseite aus `RosenwegMasterDetail`)
  bleibt nach dem Umbenennen bis zum nächsten Öffnen der alte; `detailTitel`
  der Basis ist ein fester Text. Liste und Kopf zeigen den neuen Namen sofort.
- „Meine Geräte“: Ein Gerät entfernen geht nicht – dafür bräuchte der
  message-store einen Endpunkt (z. B. `DELETE /api/devices/:id` bzw.
  `POST /api/devices/:id/revoke`: `revoked_at` setzen, eigene Geräte, nicht
  das anfragende, `keys/<uid>` melden). Die App zeigt dann den Knopf.
