plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The app's id in the stores and on the phone. It can't change once published.
// The site names it too: public/.well-known/assetlinks.json and open-in-app.tsx.
val appId = "com.almalab.app"

// Notifications (FCM): the app's Firebase settings come from
// google-services.json when it is here (the CI writes it from a secret).
// Without it the app builds and runs, without notifications. Read here rather
// than with Google's plugin, so the build doesn't depend on that plugin.
val googleServices: Map<String, String>? =
    file("google-services.json").takeIf { it.exists() }?.let { f ->
        runCatching {
            @Suppress("UNCHECKED_CAST")
            val json = groovy.json.JsonSlurper().parse(f) as Map<String, Any?>
            @Suppress("UNCHECKED_CAST")
            val project = json["project_info"] as Map<String, Any?>
            @Suppress("UNCHECKED_CAST")
            val client = (json["client"] as List<Map<String, Any?>>).first { c ->
                val info = c["client_info"] as Map<String, Any?>
                (info["android_client_info"] as Map<String, Any?>)["package_name"] == appId
            }
            @Suppress("UNCHECKED_CAST")
            val key = ((client["api_key"] as List<Map<String, Any?>>).first())["current_key"] as String
            @Suppress("UNCHECKED_CAST")
            mapOf(
                "google_app_id" to ((client["client_info"] as Map<String, Any?>)["mobilesdk_app_id"] as String),
                "gcm_defaultSenderId" to (project["project_number"] as String),
                "project_id" to (project["project_id"] as String),
                "google_api_key" to key,
                "google_storage_bucket" to ((project["storage_bucket"] as String?) ?: ""),
            )
        }.onFailure { logger.warn("google-services.json not used: ${it.message}") }.getOrNull()
    }

android {
    namespace = appId
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = appId
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        googleServices?.forEach { (name, value) -> resValue("string", name, value) }
    }

    buildFeatures {
        resValues = true
    }

    // The release key: android/app/release.p12, made by CI from the
    // ANDROID_SIGNING_SEED secret (tool/signing_key.py), the same for every
    // build so a new version installs over the old one and Android links open
    // the app. Without it (a build by hand, a pull request from Dependabot)
    // the debug key signs, as before.
    val releaseKeystore = file("release.p12")
    val releasePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
    val hasReleaseKey = releaseKeystore.exists() && !releasePassword.isNullOrEmpty()
    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = releaseKeystore
                storeType = "PKCS12"
                storePassword = releasePassword
                keyAlias = "almalab"
                keyPassword = releasePassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKey) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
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

dependencies {
    // Notifications: the phone's FCM token and messages (the version the
    // React Native app builds with).
    implementation("com.google.firebase:firebase-messaging:25.0.1")
}
