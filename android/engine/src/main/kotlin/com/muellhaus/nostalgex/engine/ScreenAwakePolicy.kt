package com.muellhaus.nostalgex.engine

/**
 * Whether the TV may go to sleep right now (N-103; the Apple TV's `ScreenAwakePolicy`). One answer, so no holder can
 * release another's hold. Held: a programme playing, CH 299 LOCAL WEATHER on screen (drawn by the app, so there is no
 * video to hold the screen; #343), and a load the viewer is sitting in front of (the first load, or a RESCAN LIBRARY).
 * Not held: a paused film, a programme that has stopped, the sleep timer's stop, a failure card, the idle screens, a
 * background refresh behind the guide. GUIDE TIMEOUT already hands a still guide over to full screen.
 *
 * The player used to keep the screen on through every screen of the app, so the guide held it awake with nothing playing.
 */
object ScreenAwakePolicy {
    /**
     * - `playing`: the player wants to play and is buffering or ready ([isPlaying]).
     * - `weatherOnScreen`: CH 299 is tuned and the app is in front.
     * - `isLoading`: a foreground load. `hasCredentials` is false after a sign-out during a load, which releases the hold.
     */
    fun keepsAwake(playing: Boolean, weatherOnScreen: Boolean = false, isLoading: Boolean = false, hasCredentials: Boolean = true): Boolean =
        playing || weatherOnScreen || (isLoading && hasCredentials)

    /** Media3's states: 1 idle, 2 buffering, 3 ready, 4 ended. Playing is wanting to play while buffering or ready. */
    fun isPlaying(playWhenReady: Boolean, playbackState: Int): Boolean = playWhenReady && (playbackState == 2 || playbackState == 3)
}
