# org.fossify:mmslib bringt Ersatzklassen fuer versteckte Android-APIs mit
# (android.net.LinkProperties, IConnectivityManager, ...). R8 haelt sie fuer
# eigene Klassen und benennt sie um (z. B. d11). Zur Laufzeit gewinnt aber die
# Systemklasse; Aufrufe auf die umbenannte Klasse scheitern dann im Verifier
# ("'this' argument 'android.net.LinkProperties' not instance of 'd11'") und
# GeneratedPluginRegistrant bricht ab: kein Plugin, App startet nur bis zum Fehler.
# Darum die Namen unter android.* unveraendert lassen.
-keep class android.** { *; }
-dontwarn android.**
