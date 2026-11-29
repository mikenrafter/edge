import java.util.Base64
import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration — declared here but NOT auto-applied;
    // see the conditional `apply(plugin = ...)` block below. A fresh clone
    // with no google-services.json (gitignored, no committed placeholder)
    // used to hard-fail the build here. Firebase telemetry is now optional:
    // no file -> these plugins simply never get applied, app builds and runs
    // fine without Crashlytics/Analytics/Performance.
    id("com.google.gms.google-services") apply false
    id("com.google.firebase.firebase-perf") apply false
    id("com.google.firebase.crashlytics") apply false
    // END: FlutterFire Configuration
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Keep the Android package and Dart startup on the same Flutter build option.
val cleanroomDefines = (project.findProperty("dart-defines") as? String).orEmpty()
    .split(",")
    .filter { it.isNotEmpty() }
    .map { Base64.getDecoder().decode(it).toString(Charsets.UTF_8) }
    .filter { it.startsWith("EDGE_CLEANROOM=") }
require(cleanroomDefines.size <= 1) { "Pass EDGE_CLEANROOM only once." }
val cleanroom = cleanroomDefines.singleOrNull() == "EDGE_CLEANROOM=true"

// Only wire up Firebase when a real, non-empty google-services.json is
// present (see note above) — keeps a from-scratch clone buildable with zero
// Firebase credentials, real or placeholder. `.exists()` alone isn't enough:
// CI writes this file unconditionally from a secret
// (`base64 -d > google-services.json`), so a fork or run with that secret
// unset/blank still produces a 0-byte file that would pass `.exists()` and
// then fail the google-services plugin trying to parse it.
val hasRealGoogleServicesJson = !cleanroom && file("google-services.json").let { it.exists() && it.length() > 0 }
if (hasRealGoogleServicesJson) {
    apply(plugin = "com.google.gms.google-services")
    apply(plugin = "com.google.firebase.firebase-perf")
    apply(plugin = "com.google.firebase.crashlytics")
}

// Release signing. Locally this reads android/key.properties; in CI the same values
// arrive as env vars (the workflow decodes the keystore from a secret). If neither is
// present we fall back to debug signing so a plain `flutter run` still works.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}
fun signingValue(propKey: String, envKey: String): String? =
    keystoreProperties.getProperty(propKey) ?: System.getenv(envKey)
val hasReleaseSigning =
    signingValue("storeFile", "ANDROID_KEYSTORE_PATH") != null

android {
    namespace = "wtf.openstrap.openstrap_edge"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Desugars java.time/java.nio APIs on older API levels.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "wtf.openstrap.openstrap_edge"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(26, flutter.minSdkVersion) // Health Connect requires API 26+
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // The launcher label comes from here for official and dev builds.
        manifestPlaceholders["appLabel"] = "Edge"

        // Retain FULL native debug symbols in the release bundle so Play Console
        // AND Crashlytics can symbolicate native/ANR frames. Without this, ANRs
        // sampled in native code (e.g. libm.so __kernel_rem_pio2 / sin / cos, and
        // the Dart AOT frames in libapp.so) show up as raw addresses / blank
        // frames with "root cause unknown" — which is exactly why the v42 staging
        // ANRs on 0.9.13 were unsymbolicated and hard to triage.
        ndk {
            debugSymbolLevel = "FULL"
        }
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(signingValue("storeFile", "ANDROID_KEYSTORE_PATH")!!)
                storePassword = signingValue("storePassword", "ANDROID_KEYSTORE_PASSWORD")
                keyAlias = signingValue("keyAlias", "ANDROID_KEY_ALIAS")
                keyPassword = signingValue("keyPassword", "ANDROID_KEY_PASSWORD")
            }
        }
    }

    val forkDevRelease = project.findProperty("forkDevRelease") == "true"
    sourceSets {
        if (cleanroom) {
            getByName("main") {
                manifest.srcFile("src/cleanroom/AndroidManifest.xml")
                java.srcDir("src/cleanroom/kotlin")
                res.srcDir("src/cleanroom/res")
            }
            getByName("profile").manifest.srcFile("src/cleanroom/profile/AndroidManifest.xml")
        } else {
            getByName("debug").res.srcDir("src/devBranding/res")
            getByName("profile").res.srcDir("src/devBranding/res")
            if (forkDevRelease) {
                getByName("release").res.srcDir("src/devBranding/res")
            }
        }
    }

    buildTypes {
        debug {
            // A debug build is a different app: its own id, label and data, so
            // `make install` sits beside a release install instead of failing
            // with INSTALL_FAILED_UPDATE_INCOMPATIBLE (different signing key)
            // or replacing the copy that holds real history.
            applicationIdSuffix = ".dev"
            versionNameSuffix = "-dev"
            manifestPlaceholders["appLabel"] = ":Edge"
        }
        // Flutter's plugin creates `profile` from `debug` before this block
        // runs, so it does not inherit the suffix above. Set it again, so
        // `make install-profile` is the same Edge Dev app (id, label, debug
        // key, data) at AOT speed rather than a second copy of release.
        getByName("profile") {
            signingConfig = signingConfigs.getByName("debug")
            applicationIdSuffix = ".dev"
            versionNameSuffix = "-dev"
            manifestPlaceholders["appLabel"] = ":Edge"
            if (cleanroom) {
                isDebuggable = false
                isMinifyEnabled = true
                proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            }
        }
        release {
            // Fork builds (`-PforkDevRelease=true`, set by the fork's release
            // script) ship release as the same :Edge app as profile: its own
            // id, label and data beside the official install.
            if (forkDevRelease) {
                applicationIdSuffix = ".dev"
                versionNameSuffix = "-dev"
                manifestPlaceholders["appLabel"] = ":Edge"
            }
            // Use the real release key when it's configured (local key.properties or CI
            // env), otherwise fall back to debug so `flutter run --release` still works.
            signingConfig = if (hasReleaseSigning && !forkDevRelease) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // Upload native symbols to Crashlytics on release builds so ANR/native
            // stacks resolve to real frames instead of "root cause unknown". Pairs
            // with debugSymbolLevel=FULL above. (The Dart AOT layer — libapp.so —
            // additionally needs `flutter build … --split-debug-info=build/symbols`
            // and a `firebase crashlytics:symbols:upload` step in CI; see release
            // docs. Uncaught Dart exceptions already symbolicate via the Flutter
            // error handler — this is specifically for the sampled native/ANR path.)
            // Only configurable when the crashlytics plugin was actually applied
            // above (real google-services.json present) — otherwise this
            // extension type doesn't exist and configuring it unconditionally
            // would fail Gradle's configuration phase even with the plugin
            // block skipped.
            if (hasRealGoogleServicesJson) {
                configure<com.google.firebase.crashlytics.buildtools.gradle.CrashlyticsExtension> {
                    nativeSymbolUploadEnabled = true
                }
            }
        }
    }

    if (cleanroom) {
        buildTypes.configureEach {
            applicationIdSuffix = ".cleanroom"
            versionNameSuffix = "-cleanroom"
            manifestPlaceholders["appLabel"] = "Edge Cleanroom"
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

// Match plugin/native-asset packaging to Flutter's AOT targets. The artifact
// verifier checks the exact ABI set and Flutter library pairs before publishing.
val flutterAbiNames = mapOf(
    "android-arm" to "armeabi-v7a",
    "android-arm64" to "arm64-v8a",
    "android-x64" to "x86_64",
)
val flutterTargetAbis = (project.findProperty("target-platform")?.toString()
    ?: "android-arm,android-arm64,android-x64")
    .split(",").map { flutterAbiNames.getValue(it) }
for (buildType in listOf("release", "profile")) {
    android.buildTypes.getByName(buildType).ndk {
        abiFilters.clear()
        abiFilters.addAll(flutterTargetAbis)
    }
}

if (cleanroom) {
    // Flutter copies the app's profile flags into missing plugin build types.
    // Shrink together at app level to avoid independently obfuscated names colliding.
    rootProject.subprojects {
        plugins.withId("com.android.library") {
            extensions.getByType<com.android.build.api.dsl.LibraryExtension>()
                .buildTypes.maybeCreate("profile").isMinifyEnabled = false
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Backs isCoreLibraryDesugaringEnabled.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Native sleep-session writer. Match health 11.1.1's AndroidX version so
    // the app and plugin compile against one Health Connect API surface.
    implementation("androidx.health.connect:connect-client:1.1.0-alpha07")
    // KeepAliveWorker (service watchdog). The workmanager Flutter plugin ships the
    // runtime transitively, but as an `implementation` dep it isn't visible to app
    // code at compile time — declare it explicitly for our native Worker.
    implementation("androidx.work:work-runtime-ktx:2.9.1")
    testImplementation("junit:junit:4.13.2")
}

// A real google-services.json lists the package ids it was registered for. The
// debug build's id is `<release id>.dev`; when the file has no client for it the
// plugin fails the whole debug build ("No matching client found"). Skip it for
// debug in that case: a debug install then has no Firebase, which is fine.
if (hasRealGoogleServicesJson &&
    !file("google-services.json").readText().contains("wtf.openstrap.openstrap_edge.dev")
) {
    tasks.matching { it.name == "processDebugGoogleServices" }.configureEach { enabled = false }
}
