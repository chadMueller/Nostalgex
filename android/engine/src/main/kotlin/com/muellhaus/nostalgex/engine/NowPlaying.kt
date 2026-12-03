package com.muellhaus.nostalgex.engine

/**
 * What the system's "now playing" shows for a programme (N-103, the media session): the programme's title, with the episode's
 * name after it, and the channel it is on. For the system UI and the Assistant only; these strings are never logged and
 * never sent to analytics (the privacy rule: no programme titles in telemetry).
 */
object NowPlaying {
    data class Text(val title: String, val subtitle: String?, val channel: String)

    /** `channelNumber` 0 or less leaves the number off. A blank episode name is no episode name. */
    fun text(channelNumber: Int, channelName: String, title: String, episodeTitle: String?): Text {
        val ep = episodeTitle?.trim()?.takeIf { it.isNotEmpty() && !it.equals(title.trim(), ignoreCase = true) }
        val channel = if (channelNumber > 0) "CH $channelNumber $channelName".trim() else channelName.trim()
        return Text(title.trim(), ep, channel)
    }
}
