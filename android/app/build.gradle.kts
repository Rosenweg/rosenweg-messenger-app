plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    // geladen, angewendet unten nur mit google-services.json
    id("com.google.gms.google-services") apply false
}

// FCM (gemeinsames Firebase-Projekt rosenweg-4303): oeffentliche Client-Angaben in
// google-services.json. Fehlt die Datei (z. B. in einem Fork), baut die App
// ohne FCM; der Messenger laeuft dann ueber MQTT (offen bzw. Vordergrund-Dienst).
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

// Play-Fassung (rosenweg_basis app.yml setzt -ProsenwegPlay=true fuer das AAB):
// ohne SMS/MMS, siehe src/play/AndroidManifest.xml und docs/play-richtlinien.md.
val rosenwegPlay = findProperty("rosenwegPlay")?.toString() == "true"

android {
    namespace = "ch.rosenweg4303.messenger"
    // 37.2 statt flutter.compileSdkVersion (36): commons-rosenweg (über rosenweg_basis) zieht androidx core 1.19 / Compose 1.13, die mindestens 37.1 verlangen
    compileSdk {
        version = release(37) {
            minorApiLevel = 2
        }
    }
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_25
        targetCompatibility = JavaVersion.VERSION_25
        // rosenweg_basis ab 0.8: flutter_local_notifications (Benachrichtigung) braucht es
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "ch.rosenweg4303.messages"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // rosenweg_basis: Anmeldung ueber commons-rosenweg (Anmeldeschirm mit Karte), verlangt 26
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        buildConfigField("boolean", "ROSENWEG_PLAY", rosenwegPlay.toString())
    }

    buildFeatures {
        buildConfig = true
    }

    if (rosenwegPlay) {
        sourceSets.getByName("release").manifest.srcFile("src/play/AndroidManifest.xml")
    }

    // Rosenweg-Signierschluessel nur ueber Umgebungsvariablen (CI-Secrets,
    // siehe .github/workflows/android.yml). Ohne sie: Debug-Signatur, damit
    // `flutter run --release` und der CI-Bau ohne Schluessel gehen.
    val signierDatei = providers.environmentVariable("SIGNING_STORE_FILE").orNull
    signingConfigs {
        if (signierDatei != null) {
            create("rosenweg") {
                storeFile = file(signierDatei)
                storePassword = providers.environmentVariable("SIGNING_STORE_PASSWORD").get()
                keyAlias = providers.environmentVariable("SIGNING_KEY_ALIAS").get()
                keyPassword = providers.environmentVariable("SIGNING_KEY_PASSWORD").get()
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (signierDatei != null) "rosenweg" else "debug")
            // android.*-Ersatzklassen aus mmslib nicht umbenennen (siehe proguard-rules.pro)
            proguardFiles("proguard-rules.pro")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_25
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Benachrichtigung (flutter_local_notifications) ueber rosenweg_basis
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Stufe 2: SMS/MMS. MMS senden/empfangen mit org.fossify:mmslib (Open Source,
    // Apache-2.0, ueber JitPack wie im Kotlin-Fork messages-rosenweg).
    implementation("org.fossify:mmslib:1.0.1")
    // Videos fuer das MMS-Limit verkleinern (sms/VideoVerkleinern.kt): androidx.media3
    // Transformer, Open Source (Apache-2.0); der Fork verkleinerte Videos nicht.
    implementation("androidx.media3:media3-transformer:1.11.1")
    implementation("androidx.media3:media3-effect:1.11.1")
    implementation("androidx.media3:media3-common:1.11.1")
    // Meldungen im Nachrichtenstil, Direktantwort, Verknuepfungen
    implementation("androidx.core:core-ktx:1.13.1")
    // TeilenPruefungTest, SendeFehlerTest, XmlSicherungTest (android/app/src/test)
    testImplementation("junit:junit:4.13.2")
}
