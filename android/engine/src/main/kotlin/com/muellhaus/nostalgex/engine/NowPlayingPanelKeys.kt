package com.muellhaus.nostalgex.engine

/**
 * The now-playing panel's Up key, as the Apple TV's `NowPlayingPanelLayout.upClosesPanel` holds it: Up closes
 * the panel only when it had nowhere to go (the top row of a column), never from inside an open list, and inside
 * a list it is the list's own: it moves between the rows. The Android panel took Up in every state, so with a list
 * open focus could not leave the saved option upwards (I-137).
 */
object NowPlayingPanelKeys {
    fun upClosesPanel(moveFailed: Boolean, pickerOpen: Boolean): Boolean = !pickerOpen && moveFailed

    /** The panel's key handler takes Up only with no list open; with one open the key goes on to focus traversal. */
    fun panelTakesUp(pickerOpen: Boolean): Boolean = !pickerOpen

    /**
     * The row a list opens on: the saved option, or the first row when the saved value is not among the options
     * (a language the preset list lacks), so focus always lands somewhere visible. -1 for an empty list.
     */
    fun pickerFocusIndex(options: List<String>, current: String?): Int {
        if (options.isEmpty()) return -1
        val i = if (current == null) -1 else options.indexOf(current)
        return if (i >= 0) i else 0
    }
}
