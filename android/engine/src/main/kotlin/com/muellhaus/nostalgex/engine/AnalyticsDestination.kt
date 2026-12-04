package com.muellhaus.nostalgex.engine

/**
 * Whether this run of the app sends signals to TelemetryDeck at all (N-103; the Apple TV's `AnalyticsDestination`, Chad,
 * 2026-12-01: "shut off the debug and ui tests - that seems silly to be tracking that"). The free plan counts every signal, so
 * only a release build on a real TV sends: Play users. A debug build, an emulator, a unit or instrumented test and a harness
 * send nothing, and neither does a build with no TelemetryDeck app ID.
 */
object AnalyticsDestination {
    /** Pure, so every case is tested without building a release app. */
    fun sendsSignals(isDebugBuild: Boolean, isEmulator: Boolean, isConfigured: Boolean, isTestRun: Boolean = false, isHarness: Boolean = false): Boolean =
        isConfigured && !isDebugBuild && !isEmulator && !isTestRun && !isHarness

    /**
     * Whether a device's own build properties say it is an emulator (the Android Studio and Google emulators, and the common
     * look-alikes). A real TV reports none of these.
     */
    fun looksLikeEmulator(fingerprint: String?, hardware: String?, product: String?, model: String?, manufacturer: String?, brand: String?, device: String?): Boolean {
        val f = fingerprint.orEmpty().lowercase(); val hw = hardware.orEmpty().lowercase(); val p = product.orEmpty().lowercase()
        val mo = model.orEmpty().lowercase(); val ma = manufacturer.orEmpty().lowercase(); val b = brand.orEmpty().lowercase(); val d = device.orEmpty().lowercase()
        return f.startsWith("generic") || f.startsWith("unknown") || f.contains("emulator") || f.contains("sdk_gphone") || f.contains("vbox") ||
            hw.contains("goldfish") || hw.contains("ranchu") || hw.contains("vbox86") ||
            p.contains("sdk") || p.contains("emulator") || p.contains("simulator") || p.contains("vbox") ||
            mo.contains("emulator") || mo.contains("android sdk built for") || mo.contains("sdk_") ||
            ma.contains("genymotion") || (b.startsWith("generic") && d.startsWith("generic"))
    }
}

/**
 * What every signal carries beside its own parameters. `platform=android` is how the dashboard splits this app from the Apple
 * TV's; `demo` is the Apple TV's flag, so demo mode is filtered the same way; `appVersion` is the version name and code. Nothing
 * else: no OS version, no device model, no locale. The TelemetryDeck client ID is a hash (see `Analytics` in the app).
 */
object AnalyticsContext {
    fun parameters(demo: Boolean, appVersion: String): Map<String, String> =
        mapOf("platform" to "android", "demo" to if (demo) "true" else "false", "appVersion" to appVersion)
}
