package com.muellhaus.nostalgex.engine

/**
 * OPEN ON WEATHER (N-100, Apple TV first): a launch opens on CH 299 LOCAL WEATHER. The switch sits
 * in Settings, CHANNELS & BUNDLES, LOCAL WEATHER, under LOCATION. Per TV like OPEN ON LAST CHANNEL,
 * never synced. Off unless the viewer turns it on.
 *
 * It only counts while the weather channel can play: its switch is on (so CH 299 is in the
 * lineup) and a place is set. Otherwise the row says why and a launch opens as if it were off.
 */
object OpenOnWeather {
    /** The Settings switch, under the Apple TV's key. */
    const val ENABLED_KEY = "nostalgex_open_on_weather"

    /** Off unless the viewer turns it on. */
    const val ENABLED_BY_DEFAULT = false

    /** The switch as stored (`null` when the viewer never chose). */
    fun isOn(stored: Boolean?): Boolean = stored ?: ENABLED_BY_DEFAULT

    /** Why the row can't be used right now, shown where the switch would be, or null when it can. */
    fun blocker(channelOn: Boolean, hasPlace: Boolean): String? = when {
        !channelOn -> "CHANNEL OFF"
        !hasPlace -> "NO LOCATION"
        else -> null
    }
}

/**
 * Which channel a launch tunes first, in one place so the order is written down once (the Apple
 * TV's LaunchChannelChoice):
 *  1. a channel a link asked for (`nostalgex://channel/<id>`, the home-screen row), when it is in
 *     the guide: it opens full screen;
 *  2. CH 299, when OPEN ON WEATHER is on, CH 299 is in the lineup and a weather place is set;
 *  3. the remembered channel (OPEN ON LAST CHANNEL, already resolved by [LaunchChannelMemory]);
 *  4. the first library channel. The weather channel is a guest in the guide, never the plain default.
 *
 * Demo mode (what Google's reviewers see) ignores a link, the switch and the memory.
 */
object LaunchChannelChoice {
    /** The channel to tune, and whether a link asked for it (so it opens full screen). */
    data class Launch<T>(val channel: T, val viaLink: Boolean)

    fun <T> choose(
        channels: List<T>,
        isWeather: (T) -> Boolean,
        link: T?,
        openOnWeather: Boolean,
        weatherHasPlace: Boolean,
        remembered: T?,
        demo: Boolean = false,
    ): Launch<T>? {
        if (channels.isEmpty()) return null
        if (!demo && link != null) return Launch(link, viaLink = true)
        if (!demo && openOnWeather && weatherHasPlace) channels.firstOrNull(isWeather)?.let { return Launch(it, viaLink = false) }
        if (!demo && remembered != null) return Launch(remembered, viaLink = false)
        return Launch(channels.firstOrNull { !isWeather(it) } ?: channels.first(), viaLink = false)
    }
}
