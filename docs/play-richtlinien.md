# Google Play: Berechtigungen und Erklärungen

Stand 10.12.2026 (Version 2.1.0). Was die App an heiklen Berechtigungen und
Vordergrund-Diensten hat, wozu, wie sie ohne Freigabe weiterläuft und was in
der Play Console einzutragen ist. Geprüft gegen die Android-Referenz
(developer.android.com: Vordergrund-Dienst-Typen, `canUseFullScreenIntent`,
`canScheduleExactAlarms`, `FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED`). Die
Play-Richtlinien selbst (SMS/Anrufliste, Vollbild-Intents, Vordergrund-Dienste)
vor dem Einreichen in der Play Console nochmals lesen – Google ändert sie.

## Übersicht

| Berechtigung / Typ | Wofür | Ohne Freigabe |
|---|---|---|
| `POST_NOTIFICATIONS` (Laufzeit, 13+) | Meldungen, Notfall-Alarm | kein Alarm; Einstellungen zeigen es rot |
| `USE_FULL_SCREEN_INTENT` | Notfall: rotes Vollbild über dem Sperrbildschirm | ab Android 14 nur mit Freigabe der Person (`canUseFullScreenIntent`); sonst Banner (Heads-up, `IMPORTANCE_HIGH`) – die Sirene läuft trotzdem |
| `ACCESS_NOTIFICATION_POLICY` | Notfall: „Nicht stören“ kurz aufheben und danach zurückstellen | nur mit Freigabe der Person (Systemeinstellung); ohne bleibt „Nicht stören“ unangetastet, die Sirene spielt auf dem Alarm-Kanal (der bei „Nicht stören“ oft trotzdem hörbar ist) |
| `SCHEDULE_EXACT_ALARM` | Notfall-Wiederholung alle 2 min, geplante SMS | Prüfung `canScheduleExactAlarms()`; ohne: `setAndAllowWhileIdle` (ungenau) |
| ~~`USE_EXACT_ALARM`~~ | entfernt: Play erlaubt es nur Wecker- und Kalender-Apps | – |
| `VIBRATE`, `WAKE_LOCK` | Vibration (Alarm), Bildschirm wecken | normale Berechtigungen |
| `RECEIVE_BOOT_COMPLETED` | offener Alarm, Zustellweg, geplante SMS nach Neustart | normale Berechtigung |
| `USE_BIOMETRIC` | App-Sperre mit Fingerabdruck/Gesicht (`BiometricPrompt` des Systems) | normale Berechtigung; ohne Bildschirmsperre am Gerät nur eigene PIN |
| `FOREGROUND_SERVICE` + `FOREGROUND_SERVICE_SPECIAL_USE` | Dienst `MessengerDienst`: eigene Verbindung zum Broker | – |
| `FOREGROUND_SERVICE_MEDIA_PLAYBACK` | Dienst `NotfallSirene`: hält den Prozess, solange die Sirene spielt (höchstens ~32 s je Alarm) | Start verboten → Sirene läuft ohne Dienst (kann eingefroren werden) |
| ~~`FOREGROUND_SERVICE_REMOTE_MESSAGING`~~ | entfernt: der Typ ist laut Android für Weiterleiten zwischen Geräten („host local server to relay messages across devices“), nicht für eine eigene Verbindung | – |
| SMS: `READ_SMS`, `SEND_SMS`, `RECEIVE_SMS`, `RECEIVE_MMS`, `RECEIVE_WAP_PUSH`, `READ_PHONE_STATE` | Standard-SMS-App auf geteilten Rosenweg-Telefonen (Stufe 2) | siehe unten |
| `READ_CONTACTS` | Namen zu Nummern (SMS) | Nummern ohne Namen |
| `CAMERA` | Foto senden, QR (Basis) | gefragt erst beim Tippen |

Nicht verwendet: `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` (Play-heikel). Die
Einstellungen öffnen stattdessen die Liste der Akku-Optimierung
(`ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS`, braucht keine Berechtigung);
die Person wählt selbst.

## Vordergrund-Dienste (Play Console: „Foreground service types“)

### specialUse – `MessengerDienst` (eigene Verbindung)

Im Manifest mit `PROPERTY_SPECIAL_USE_FGS_SUBTYPE`. Text für die Console
(englisch, wie dort verlangt):

> The app is the messenger of a residential cooperative. Messages and
> emergency alarms are normally delivered through Firebase Cloud Messaging.
> When FCM cannot deliver – the device has no Google Play services, no FCM
> token can be obtained or registered, or the local network has no internet
> access during an outage while the cooperative's own MQTT broker is still
> reachable – or when the user explicitly enables "reachable without
> internet", the app keeps one persistent connection to the cooperative's
> own MQTT broker in a foreground service, so that emergency alarms and
> messages still arrive. The service shows a permanent notification, stops
> automatically when FCM works again (debounced), and never runs while the
> user is signed out. No other foreground service type fits: remoteMessaging
> is for relaying messages between devices, dataSync is limited in duration.

Video für die Console: Einstellungen → „Auch ohne Internet erreichbar“
einschalten → dauerhafte Meldung erscheint; Flugmodus mit WLAN ohne Internet
→ „Zustellung: eigene Verbindung (offline)“.

### mediaPlayback – `NotfallSirene`

> Plays the emergency siren (alarm audio stream) of the cooperative's
> emergency channel for up to 30 seconds per alarm, repeated every two
> minutes until the user taps "Verstanden" (at most one hour). The service
> only keeps the process alive while the siren is audible; its notification
> is the alarm notification with the "Verstanden" action.

## Vollbild-Intent (Android 14+)

Play gewährt `USE_FULL_SCREEN_INTENT` von selbst nur Apps, deren Kernfunktion
Anrufe oder Wecker sind. Diese App fragt nicht danach, sondern prüft
`NotificationManager.canUseFullScreenIntent()`:

- erlaubt → Vollbild (`NotfallActivity`, `showWhenLocked`, `turnScreenOn`),
- sonst → nur Banner mit „Verstanden“; in den Einstellungen („Notfall-Alarm“)
  führt ein Tipp zu `Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT`.

Console-Erklärung (falls gefragt): „Emergency alarms of a residential
cooperative (fire, water, intrusion). The full-screen intent is used only for
these alarms and only when the user has granted it.“

## Genaue Wecker

`SCHEDULE_EXACT_ALARM` (nicht `USE_EXACT_ALARM`). Vor jedem genauen Wecker
`canScheduleExactAlarms()`; sonst `setAndAllowWhileIdle`. Freigabe über die
Einstellungen (`ACTION_REQUEST_SCHEDULE_EXACT_ALARM`). Ab Android 14 ist sie
für neu installierte Apps aus; ohne sie kann sich die Notfall-Wiederholung im
Ruhezustand verspäten (die Erinnerungen des Servers per FCM kommen trotzdem).

## „Nicht stören“

`ACCESS_NOTIFICATION_POLICY` wirkt nur, wenn die Person die App unter
„Zugriff auf ‚Nicht stören‘“ freigibt (Einstellungen → „Notfall-Alarm“ →
„‚Nicht stören‘ durchbrechen“). Die App prüft
`isNotificationPolicyAccessGranted` vor jedem Eingriff, stellt Filter,
Klingelmodus und Alarm-Lautstärke nach der Sirene zurück und läuft ohne
Freigabe ohne Fehler weiter.

## SMS und MMS (Richtlinie „SMS und Anrufliste“)

Die App ist eine **Standard-SMS-App** (Ausnahme „Default SMS handler“), aber
nur auf **geteilten Rosenweg-Telefonen** (Rosenweg Gerät installiert). Auf
privaten Handys schaltet `SmsModus` alle SMS-Bausteine per PackageManager aus;
dort fragt die App nie nach SMS-Rechten. Laufzeit-Rechte für SMS fragt sie nur,
**solange sie Standard-SMS-App ist** (`SmsKanal.rechteAnfragen`, zuerst die
Rolle über `RoleManager.ROLE_SMS`).

Erklärung für die Console (Permissions Declaration Form, Kernfunktion
„Default SMS handler“):

> On shared phones of the residential cooperative (managed devices with the
> cooperative's device app), the messenger is the default SMS/MMS app and shows
> SMS conversations together with the cooperative's chats. It reads, sends and
> receives SMS/MMS only in that role; on private phones the SMS components are
> disabled and no SMS permission is requested.

**Entschieden 10.12.2026 (Stefan): Play-Fassung ohne SMS.** Das AAB für Play
wird mit `-ProsenwegPlay=true` gebaut (rosenweg_basis `app.yml`); dann legt
`android/app/src/play/AndroidManifest.xml` alle SMS/MMS-Rechte
(`READ_SMS`, `SEND_SMS`, `RECEIVE_SMS`, `RECEIVE_MMS`, `RECEIVE_WAP_PUSH`,
`READ_PHONE_STATE`, `READ_CONTACTS`) und SMS-Bausteine ab, und
`SmsModus.geteilt` ist immer falsch (`BuildConfig.ROSENWEG_PLAY`). Die
Formular-Erklärung oben braucht es für Play damit nicht. Die SMS-Fassung für
geteilte Telefone gibt es weiter als APK über Rosenweg /apps.

## Firebase / FCM

Seit 2.1.10 das gemeinsame Firebase-Projekt `rosenweg-4303` („Rosenweg“) für alle
Rosenweg-Apps (`android/app/google-services.json`, `ios/Runner/GoogleService-Info.plist`;
vorher das eigene Projekt `rosenweg-messenger`). Nach dem Update gibt Firebase ein
neues Token aus, die App meldet es wie gewohnt beim message-store an. Der Server
(rosenweg-messenger `message-store/fcm.js`) sendet zuerst über das gemeinsame
Projekt und nimmt für Geräte mit alter Version den alten Schlüssel. Keine Änderung
an den Berechtigungen.

Möglich, aber nicht angeschlossen: ein FCM-Topic `rosenweg-notfall` im
gemeinsamen Projekt, das alle Rosenweg-Apps abonnieren, damit ein Notfall auch
ohne Gerätetoken je App ankommt. Weder App noch Server nutzen es bisher.

## Zugang für die Prüfung (Play Console: „App-Zugriff“)

Kein Prüfkonto (Entscheid Stefan 10.12.2026): Ein echtes Konto sähe das
Personenverzeichnis und die echten Ankündigungen. Stattdessen zeigt die
Play-Fassung (`rosenwegPlayBuild`) vor der Anmeldung eine Startseite mit
„Anmelden“ und „Vorführung ansehen“ (`lib/seiten/vorfuehrung.dart`); die
Vorführung läuft mit erfundenen Daten ohne Server (wie `RW_ATTRAPPE`).

Text für die Console („Weitere Informationen“, englisch):

> The app is for residents of the Rosenweg housing cooperative; accounts are
> created by the cooperative's committee, so no reviewer account can be
> provided. To review all features without an account, tap "Vorführung
> ansehen" (Demo) on the start screen. The demo uses invented people and
> messages, works offline and sends nothing. Group chats, the announcement
> channel, the emergency channel and direct messages can be opened and used
> there.
