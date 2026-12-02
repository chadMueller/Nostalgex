package com.muellhaus.nostalgex.playback

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaSession
import androidx.media3.session.SessionCommands
import com.muellhaus.nostalgex.engine.NowPlaying

/**
 * The media session for the player (N-103), so the remote's play/pause, the Google Assistant ("pause") and the system's
 * "now playing" see Nostalgex like any media app. Metadata is the programme and the channel, for the system UI only: nothing
 * here is logged or sent anywhere. The schedule is not seekable, so a controller can play and pause and read state, and
 * nothing else (no seek, no skip, no stop).
 */
@OptIn(UnstableApi::class)
class NowPlayingSession(context: Context, player: Player) {
    private val session: MediaSession = MediaSession.Builder(context, player)
        .setId("nostalgex")
        .setCallback(object : MediaSession.Callback {
            override fun onConnect(session: MediaSession, controller: MediaSession.ControllerInfo): MediaSession.ConnectionResult =
                MediaSession.ConnectionResult.AcceptedResultBuilder(session)
                    .setAvailableSessionCommands(SessionCommands.EMPTY)
                    .setAvailablePlayerCommands(PLAYER_COMMANDS)
                    .build()
        })
        .build()

    fun release() = session.release()

    companion object {
        /** What a controller may do: play and pause, and read what is playing. */
        val PLAYER_COMMANDS: Player.Commands = Player.Commands.Builder()
            .addAll(
                Player.COMMAND_PLAY_PAUSE,
                Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
                Player.COMMAND_GET_METADATA,
                Player.COMMAND_GET_TIMELINE,
                Player.COMMAND_GET_AUDIO_ATTRIBUTES,
                Player.COMMAND_GET_VOLUME,
            )
            .build()

        /** The metadata one programme shows in the system UI. */
        fun metadata(text: NowPlaying.Text): MediaMetadata =
            MediaMetadata.Builder()
                .setTitle(text.title)
                .setSubtitle(text.subtitle)
                .setArtist(text.channel)
                .setDisplayTitle(text.title)
                .build()
    }
}
