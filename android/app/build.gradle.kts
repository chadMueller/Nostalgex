import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

// Enrichment (TMDB and OMDb through the Nostalgex relay and its shared Supabase cache) is off
// unless local.properties, which git ignores, turns it on and names the Supabase project:
//   nostalgex.enrichment=on
//   nostalgex.supabaseUrl=https://<project>.supabase.co
//   nostalgex.supabaseAnonKey=<anon key>
// and, for testing against a local stand-in only, nostalgex.relayUrl (default: the real relay).
// The Roku's .env carries the same three (NOSTALGEX_ENRICHMENT and its two neighbours).
val localProps = Properties().apply {
    rootProject.file("local.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
}
fun localProp(key: String) = localProps.getProperty(key, "").trim()
fun quoted(s: String) = "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

// Release signing for Google Play. The upload key stays with whoever uploads: the keystore's
// path, alias and passwords come from Gradle properties (-P, or ~/.gradle/gradle.properties) or
// the environment variables of the same name, never from the repo:
//   NOSTALGEX_UPLOAD_STORE_FILE, NOSTALGEX_UPLOAD_STORE_PASSWORD,
//   NOSTALGEX_UPLOAD_KEY_ALIAS, NOSTALGEX_UPLOAD_KEY_PASSWORD
// With any of them missing, the release build is signed with the local debug key, so
// `./gradlew :app:installRelease` sideloads it like the debug build.
fun signingValue(key: String): String? =
    (providers.gradleProperty(key).orNull ?: providers.environmentVariable(key).orNull)?.trim()?.takeIf { it.isNotEmpty() }
val uploadSigning = listOf(
    "NOSTALGEX_UPLOAD_STORE_FILE", "NOSTALGEX_UPLOAD_STORE_PASSWORD",
    "NOSTALGEX_UPLOAD_KEY_ALIAS", "NOSTALGEX_UPLOAD_KEY_PASSWORD",
).associateWith(::signingValue).takeIf { values -> values.values.all { it != null } }?.mapValues { it.value!! }

android {
    namespace = "com.muellhaus.nostalgex"
    compileSdk = 37

    // The loaders are tested against a local server with the android.jar stubs (Log and Build return defaults).
    testOptions { unitTests.isReturnDefaultValues = true }

    defaultConfig {
        applicationId = "com.muellhaus.nostalgex"
        // The SHIELD runs Android 11 (API 30); 28 still covers older Android TV boxes.
        minSdk = 28
        targetSdk = 36
        versionCode = 18
        versionName = "1.0.0"

        val enrichmentOn = localProp("nostalgex.enrichment") == "on"
        buildConfigField("boolean", "ENRICHMENT", enrichmentOn.toString())
        buildConfigField("String", "SUPABASE_URL", quoted(if (enrichmentOn) localProp("nostalgex.supabaseUrl").trimEnd('/') else ""))
        buildConfigField("String", "SUPABASE_ANON_KEY", quoted(if (enrichmentOn) localProp("nostalgex.supabaseAnonKey") else ""))
        buildConfigField("String", "RELAY_URL", quoted(if (enrichmentOn) localProp("nostalgex.relayUrl") else ""))
        // TelemetryDeck (N-103): the Apple TV's app ID, read from its Info.plist in this repo (the ID ships in every build; it is not a secret),
        // or nostalgex.telemetryDeckAppId in local.properties. Empty sends nothing. A debug build and an emulator send nothing whatever it says.
        val plistId = rootProject.projectDir.parentFile.resolve("Nostalgex/Info.plist").takeIf { it.exists() }?.readText()
            ?.let { Regex("<key>TelemetryDeckAppID</key>\\s*<string>([^<]*)</string>").find(it)?.groupValues?.get(1)?.trim() }.orEmpty()
        buildConfigField("String", "TELEMETRYDECK_APP_ID", quoted(localProp("nostalgex.telemetryDeckAppId").ifEmpty { plistId }.takeIf { !it.startsWith("$(") } ?: ""))
        // The weather channel's relay, for testing against a local stand-in only (default: nostalgex.app's own).
        buildConfigField("String", "WEATHER_RELAY_URL", quoted(localProp("nostalgex.weatherRelayUrl")))
    }

    signingConfigs {
        if (uploadSigning != null) {
            create("upload") {
                storeFile = file(uploadSigning.getValue("NOSTALGEX_UPLOAD_STORE_FILE"))
                storePassword = uploadSigning.getValue("NOSTALGEX_UPLOAD_STORE_PASSWORD")
                keyAlias = uploadSigning.getValue("NOSTALGEX_UPLOAD_KEY_ALIAS")
                keyPassword = uploadSigning.getValue("NOSTALGEX_UPLOAD_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        // A release build runs much faster than a debug one on the TV (no debugger hooks, full
        // compiler optimisation). It is signed with the upload key when one is given (above),
        // and otherwise with the local debug key.
        // R8 (N-108): minify, obfuscate and shrink code and resources, as Play's Feb 15, 2027 DEX rule asks (25% on each of
        // optimization, shrinking and obfuscation once an app has over 10 MB of DEX). The rules that keep anything are in
        // proguard-rules.pro, each with its reason. The mapping file travels inside the bundle for Play's crash reports.
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.getByName(if (uploadSigning != null) "upload" else "debug")
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    lint {
        // Fail on a call the TV's Android doesn't have. :engine is guarded by compiling
        // against the JDK 8 API instead (engine/build.gradle.kts), since lint has no minSdk for it.
        fatal += "NewApi"
    }
}

kotlin {
    jvmToolchain(21)
}

// The weather channel's place shards, basemap and music are the web tuner's files (public/weather at the repo root), copied into the
// assets at build time so the repo holds one copy. The mp3 twin of the music and the sound set's licence text stay out: Android plays the m4a.
val weatherAssets = tasks.register<Sync>("weatherAssets") {
    from(rootDir.parentFile.resolve("public/weather")) { exclude("music/*.mp3", "music/LICENSE*") }
    into(layout.buildDirectory.dir("generated/weatherAssets/weather"))
}
android.sourceSets.getByName("main").assets.srcDir(layout.buildDirectory.dir("generated/weatherAssets").get().asFile)
tasks.matching { (it.name.startsWith("merge") && it.name.endsWith("Assets")) || it.name.contains("Lint") || it.name.startsWith("lint") }.configureEach { dependsOn(weatherAssets) }

dependencies {
    testImplementation(libs.junit)
    implementation(project(":engine"))
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.okhttp)
    implementation(libs.media3.exoplayer)
    implementation(libs.media3.exoplayer.hls)
    implementation(libs.media3.ui)
    implementation(libs.media3.session)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
    implementation(libs.tv.material)
    implementation(libs.activity.compose)
    implementation(libs.zxing.core)
    implementation(libs.tvprovider)
    implementation(libs.work.runtime)
}
