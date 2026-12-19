import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Firebase: il plugin Google Services si applica SOLO se esiste google-services.json
// (lo scarica il titolare dalla console Firebase, app Android "it.hamburgeria.rider", vedi README
// "App rider"). Senza il file l'app si compila lo stesso e funziona senza notifiche push.
val googleServicesJson = file("google-services.json")
if (googleServicesJson.exists()) {
    apply(plugin = "com.google.gms.google-services")
} else {
    logger.lifecycle("google-services.json assente: build senza Firebase (push disattivate).")
}

// Firma di rilascio: android/key.properties (mai nel repository, vedi README). Se manca, la
// build di RILASCIO si ferma con un messaggio chiaro (un APK firmato con la chiave di debug
// non si può aggiornare con quello vero). Per una prova locale si può forzare con
// `flutter build apk --release --android-project-arg=allowDebugSigning=true`. La build di
// debug non cambia.
val keyPropertiesFile = rootProject.file("key.properties")
val keyProperties = Properties().apply {
    if (keyPropertiesFile.exists()) keyPropertiesFile.inputStream().use { load(it) }
}
val hasReleaseKey = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
    .all { !keyProperties.getProperty(it).isNullOrBlank() }
val allowDebugSigning = (findProperty("allowDebugSigning") as String?) == "true"
val releaseRequested = gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }
if (releaseRequested && !hasReleaseKey && !allowDebugSigning) {
    throw GradleException(
        "Build di rilascio senza android/key.properties: crea la chiave di firma come " +
            "spiegato nel README (\"App rider\"). Solo per una prova locale: " +
            "--android-project-arg=allowDebugSigning=true."
    )
}

android {
    namespace = "it.hamburgeria.rider"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "it.hamburgeria.rider"
        // Firebase Messaging richiede almeno API 24 (Android 7.0).
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = rootProject.file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                logger.lifecycle("key.properties assente: APK di rilascio firmato con la chiave di DEBUG.")
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
