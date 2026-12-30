// The schedule and channel filter, as plain Kotlin with no Android in it, so the golden
// files from the Apple TV run on the JVM in a second, with no device or emulator.
plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
}

kotlin {
    jvmToolchain(21)
    compilerOptions {
        // Compiled against the JDK 8 API, close to what Android guarantees on the TVs this runs
        // on, so a newer JDK call fails here instead of on the TV. Stream.toList (Java 16)
        // compiled against JDK 21 and crashed a SHIELD on Android 11.
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_1_8)
        freeCompilerArgs.add("-Xjdk-release=1.8")
    }
}

java {
    sourceCompatibility = JavaVersion.VERSION_1_8
    targetCompatibility = JavaVersion.VERSION_1_8
}

dependencies {
    implementation(libs.kotlinx.serialization.json)
    // The music lookups are suspend functions that wait on the network (MusicEnrichment).
    implementation(libs.kotlinx.coroutines.core)
    testImplementation(libs.junit)
}

/**
 * The web tuner's Jellyfin and Emby scan run over the Roku port's saved server answers, so
 * MediaBrowserScanTest compares the Kotlin scan with the JS's own output. Needs node.
 */
val genMediaBrowserVectors = tasks.register<Exec>("genMediaBrowserVectors") {
    val out = layout.buildDirectory.file("vectors/mediabrowser.json")
    inputs.file("scripts/gen-mediabrowser-vectors.mjs")
    inputs.file(rootDir.parentFile.resolve("plex-tuner.html"))
    inputs.file(rootDir.parentFile.resolve("roku/tests/fixtures/mediabrowser-server.json"))
    inputs.file(rootDir.parentFile.resolve("roku/tests/gen-mediabrowser.mjs"))
    outputs.file(out)
    commandLine("node", "scripts/gen-mediabrowser-vectors.mjs", out.get().asFile.absolutePath)
}

val genEnrichmentVectors = tasks.register<Exec>("genEnrichmentVectors") {
    val out = layout.buildDirectory.file("vectors/enrichment.json")
    inputs.file("scripts/gen-enrichment-vectors.mjs")
    inputs.file(rootDir.parentFile.resolve("scripts/nostalgex-enrichment.js"))
    inputs.file(rootDir.parentFile.resolve("roku/tests/gen-enrichment.mjs"))
    inputs.file(rootDir.parentFile.resolve("channels.json"))
    outputs.file(out)
    commandLine("node", "scripts/gen-enrichment-vectors.mjs", out.get().asFile.absolutePath)
}

/**
 * The web tuner's franchise builder over the Roku port's text edge cases (Unicode titles, case
 * mapping, token boundaries, name order), so FranchiseVectorTest compares the Kotlin port with
 * the JS's own answers. Upstream's golden file is read directly by FranchiseGoldenTest. Needs node.
 */
val genFranchiseVectors = tasks.register<Exec>("genFranchiseVectors") {
    val out = layout.buildDirectory.file("vectors/franchise.json")
    inputs.file("scripts/gen-franchise-vectors.mjs")
    inputs.file(rootDir.parentFile.resolve("scripts/nostalgex-franchise-builder.js"))
    inputs.file(rootDir.parentFile.resolve("roku/tests/gen-franchise.mjs"))
    inputs.file(rootDir.parentFile.resolve("franchises.json"))
    outputs.file(out)
    commandLine("node", "scripts/gen-franchise-vectors.mjs", out.get().asFile.absolutePath)
}

/**
 * The web tuner's server collections run over the Roku port's fixtures, so
 * CollectionsVectorTest compares the Kotlin candidates, folds, numbering and server calls with
 * the JS's own output. Needs node.
 */
val genCollectionsVectors = tasks.register<Exec>("genCollectionsVectors") {
    val out = layout.buildDirectory.file("vectors/collections.json")
    inputs.file("scripts/gen-collections-vectors.mjs")
    inputs.file(rootDir.parentFile.resolve("scripts/nostalgex-collections.js"))
    inputs.file(rootDir.parentFile.resolve("roku/tests/gen-collections.mjs"))
    inputs.file(rootDir.parentFile.resolve("channels.json"))
    outputs.file(out)
    commandLine("node", "scripts/gen-collections-vectors.mjs", out.get().asFile.absolutePath)
}

/** The web tuner's watch state over the Roku port's scripts, for WatchStateTest. Needs node. */
val genWatchVectors = tasks.register<Exec>("genWatchVectors") {
    val out = layout.buildDirectory.file("vectors/watch.json")
    inputs.file("scripts/gen-watch-vectors.mjs")
    inputs.file(rootDir.parentFile.resolve("scripts/nostalgex-watch-state.js"))
    inputs.file(rootDir.parentFile.resolve("roku/tests/gen-watch.mjs"))
    outputs.file(out)
    commandLine("node", "scripts/gen-watch-vectors.mjs", out.get().asFile.absolutePath)
}

val genResolveVectors = tasks.register<Exec>("genResolveVectors") {
    val out = layout.buildDirectory.file("vectors/resolve.json")
    inputs.file("scripts/gen-resolve-vectors.mjs")
    inputs.file(rootDir.parentFile.resolve("scripts/nostalgex-server-resolve.js"))
    outputs.file(out)
    commandLine("node", "scripts/gen-resolve-vectors.mjs", out.get().asFile.absolutePath)
}

/**
 * The web tuner's schedule engine over the Roku port's fixtures: the day's ordering under each EPISODE ORDER, the
 * pick rules and whole packed days, for EpisodeOrderVectorTest. Needs node.
 */
val genScheduleVectors = tasks.register<Exec>("genScheduleVectors") {
    val out = layout.buildDirectory.file("vectors/schedule.json")
    inputs.file("scripts/gen-schedule-vectors.mjs")
    inputs.file(rootDir.parentFile.resolve("scripts/nostalgex-daily-manifest.js"))
    // The Roku generator imports its other gen-*.mjs modules, and reads the place files' index.
    inputs.files(fileTree(rootDir.parentFile.resolve("roku/tests")) { include("gen-*.mjs") })
    inputs.file(rootDir.parentFile.resolve("public/weather/places/meta.json"))
    outputs.file(out)
    commandLine("node", "scripts/gen-schedule-vectors.mjs", out.get().asFile.absolutePath)
}

tasks.test {
    // The generated vectors are inputs, not only dependencies: a change to the web tuner or a Roku
    // fixture changes them, and the tests have to run again (not report the last result).
    inputs.files(genMediaBrowserVectors, genEnrichmentVectors, genFranchiseVectors, genCollectionsVectors, genWatchVectors, genResolveVectors, genScheduleVectors)
    systemProperty("nostalgex.resolveVectors", layout.buildDirectory.file("vectors/resolve.json").get().asFile.absolutePath)
    systemProperty("nostalgex.watchVectors", layout.buildDirectory.file("vectors/watch.json").get().asFile.absolutePath)
    systemProperty("nostalgex.collectionsVectors", layout.buildDirectory.file("vectors/collections.json").get().asFile.absolutePath)
    systemProperty("nostalgex.franchiseVectors", layout.buildDirectory.file("vectors/franchise.json").get().asFile.absolutePath)
    systemProperty("nostalgex.enrichmentVectors", layout.buildDirectory.file("vectors/enrichment.json").get().asFile.absolutePath)
    systemProperty("nostalgex.scheduleVectors", layout.buildDirectory.file("vectors/schedule.json").get().asFile.absolutePath)
    systemProperty("nostalgex.mediaBrowserVectors", layout.buildDirectory.file("vectors/mediabrowser.json").get().asFile.absolutePath)
    // The golden files and channels.json live at the repo root, shared with every surface.
    systemProperty("nostalgex.repoRoot", rootDir.parentFile.absolutePath)
    inputs.files(
        rootDir.parentFile.resolve("scripts/schedule-parity-golden.json"),
        // EPISODE ORDER (I-103): what the Apple TV airs under SHUFFLE.
        rootDir.parentFile.resolve("scripts/episode-order-golden.json"),
        // FILM ROTATION and the SAME-DAY RULE (I-158), and the days the clocks change.
        rootDir.parentFile.resolve("scripts/film-rotation-golden.json"),
        rootDir.parentFile.resolve("scripts/schedule-dst-golden.json"),
        rootDir.parentFile.resolve("scripts/filter-golden.json"),
        rootDir.parentFile.resolve("scripts/utf8-repair-golden.json"),
        rootDir.parentFile.resolve("scripts/music-title-golden.json"),
        rootDir.parentFile.resolve("scripts/channel-requirements-golden.json"),
        rootDir.parentFile.resolve("scripts/audio-pick-golden.json"),
        rootDir.parentFile.resolve("scripts/jellyfin-library-golden.json"),
        rootDir.parentFile.resolve("scripts/library-picker-golden.json"),
        rootDir.parentFile.resolve("scripts/stream-quality-golden.json"),
        rootDir.parentFile.resolve("scripts/season-golden.json"),
        rootDir.parentFile.resolve("scripts/franchise-golden.json"),
        rootDir.parentFile.resolve("franchises.json"),
        rootDir.parentFile.resolve("channels.json"),
        rootDir.parentFile.resolve("channels-memberships.json"),
        rootDir.parentFile.resolve("scripts/franchise-lineup-golden.json"),
        rootDir.parentFile.resolve("scripts/watch-cleanup-golden.json"),
        // The weather channel (I-016): the golden from the web tuner's engine, and the place shards the app ships.
        rootDir.parentFile.resolve("scripts/weather-golden.json"),
        rootDir.parentFile.resolve("public/weather/places"),
    )
}
