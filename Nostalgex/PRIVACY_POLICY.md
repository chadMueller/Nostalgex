# Privacy Policy

Effective: December 2, 2026

Nostalgex turns your own Plex, Jellyfin, or Emby library into live TV channels. We do not host, supply, or stream any media. Everything you watch comes off your own server.

This policy covers four separate things: the Nostalgex app on Apple TV, the Nostalgex app on Roku, the Nostalgex app on Android TV, and the nostalgex.app website. They collect different things, so they are described separately.

## Summary

- No accounts. Nothing is sold or rented to anyone.
- Your server address and login token stay on your Apple TV, Roku or Android TV, or in your browser if you use the web tuner or the Docker tuner.
- The Apple TV app, and the Android TV app from release 17, send a small, fixed list of anonymous usage events so we can tell whether things are working. No names, no library contents, no titles. The Roku app sends none.
- The website, and the sign-in screen of the hosted web tuner, use one lightweight analytics script to count page visits. The Docker tuner has none, and neither does the tuner once you are watching.
- Nothing we collect follows you into other companies' apps or across the web.

## The app: what it sends

Nostalgex sends anonymous usage events to [TelemetryDeck](https://telemetrydeck.com), a privacy-focused analytics service, so we can tell whether the app is working: how often it installs and connects, whether playback starts and stays up, and which settings people actually use. Every event carries a `demo` flag so demo-mode exploration can be filtered out of the real numbers.

This is the complete list of events the app can send. Not every occurrence is sent: within one visit the app sends the first of each kind (for example one playback error per server type and reason code) and adds up the rest as counts on the end-of-visit event below.

**Launch and credentials**

- App launched, marked as either the first launch on this install or a return launch, so installs can be joined to connect success
- A saved sign-in could not be read back on launch (device data loss), with the keychain status code (a short number, no server or token bytes)
- A fresh sign-in was written to the keychain but could not be verified back (the session will die on relaunch)

**Connecting to a server** — the same event names apply to Plex, Jellyfin, and Emby, with a `backend` parameter naming which one:

- Connect started, with the backend and the method (`pin`, `password`, or `quick_connect`)
- Connect completed, with the backend and the number of reachable servers found
- Connect failed, with the backend and a short reason code (for example `no_reachable_server`, `jellyfin_auth_failed`, `emby_unreachable`)
- Connect cancelled, with the backend and the method (the user tapped Cancel)
- Connect code expired, with the backend and the method (PIN or Quick Connect timed out)
- Server picker confirmed, with the number of servers the user chose to include

**Library**

- A library scan started, and whether it was a background refresh
- A library scan finished, with the number of channels, the number of items, whether it happened in the background, how many milliseconds it took, and whether it was partial (one or more servers only returned some of the library)
- A library scan failed in the foreground, with a short error reason
- A library scan was abandoned, with the item count so far and whether the user asked to stop waiting (`userInitiated=true`) or the stall watchdog gave up (`userInitiated=false`)
- A library scan finished but built no channels (the "no channels found" state)
- The user tapped the STOP WAITING button on the loading screen
- A background library refresh failed (silent to the user), with a short error reason

**Tuning and playback**

Each of the three events below also carries a short "channel identity" that is fixed by the app, not by your library:

- `channelType`: either `static` (a channel Nostalgex ships in its own catalog, the same across every install) or `collection` (a channel that Nostalgex built from a movie collection on your own server)
- `channelID`: only present for `static` channels — a small number from Nostalgex's own catalog
- `channelName`: only present for `static` channels — the display name from the app's own built-in lineup (for example `REWATCHABLES MOVIES`, `KIDZ CARTOONS`, `90S SITCOMS`). This is read from the copy of the channel list that ships inside the app on the App Store, never from any list your server might host, and never from your library
- `bundle`: the fixed bundle key the channel belongs to (`nostalgex`, `kids`, `truecrime`, `essentials`, `premium`, `arthouse`, `adventureland`, `sports`, `decades`, `franchises`, `franchise`, `streamers`, `seasonal`, `high-rotation`, or `collections-franchises` / `collections-actors` / `collections-custom` for user-collection channels)

For channels Nostalgex builds from your own collections, `channelType` is `collection` and none of `channelID`, `channelName`, or the collection's title is sent — only the bundle key, so the app can tell franchise-style collections apart from actor collections apart from custom collections at the group level. The names of collections, servers, and titles from your library never leave the device.

- A channel was tuned to by the user, with the channel number, the backend, the method (`guide`, `mini_strip`, `next`, or `previous`), and the channel identity above. Automatic re-selections (library load, snapshot restore, background refresh, foreground return) never fire this event
- Playback became ready to play, with the channel number, the backend, whether the stream is direct play or a server-side transcode, and the channel identity above
- Playback stopped, with the channel number, the backend, the delivery mode, the channel identity above, and the accumulated active watch time (a number of seconds — no titles, no scenes, no timestamps). Sent once per channel stay of at least a minute, with programmes on the same channel added together, when the user changes channel, disconnects, backgrounds the app, or the sleep timer stops playback
- Playback errored, with the channel number, the backend, and one of a short fixed list of reason codes: `no_playable_source`, `transcoding_unavailable`, `player_failed`, `watchdog_skip`, `stalled`
- Playback fell back to a server-side transcode after direct play failed, with the channel number and the backend

**Session length**

- The app moved to the background, carrying the number of wall-clock seconds it spent in the foreground since the last launch or return-to-foreground. No screen, activity, or content details — just the length of the visit. Used to measure total time in the app. It also carries, as ranges (0, 1, 2-5, 6-20, 21-50, 51-200, 201+), how many channel changes, playback starts and playback errors happened in the visit and how many events were counted but not sent, plus which kind of server (Plex, Jellyfin, Emby, or demo) was in use

**Settings and app use**

- A setting changed. One generic event covers channel package toggles, server toggles, rescan taps, disconnect taps, retro mode, stream quality, subtitle language, audio language, subtitle-in-fullscreen toggle, auto foreign-audio subtitles, Plex playback reporting toggle, and sleep timer minutes. The event carries a short setting key (for example `retro_mode`, `bundle:essentials`, `subtitle_language`) and a short value (`true`/`false`, a language code, or a numeric bucket). No library or server identity is included; server toggles do not include the server's identifier
- The user tapped RATE NOSTALGEX (opens the App Store)

**Tip jar**

From version 1.0.34 the app sends three events about tips. Each carries the tier and nothing else: one of `popcorn`, `tv_dinner` or `pizza_night`. No number of tips, price, total, currency or transaction ID, and no title or channel.

- `tip.started`: you confirmed a tip and the App Store sheet was asked for
- `tip.completed`: the tip went through and the thank-you card was shown. Sent once per tip, including a tip a parent approves later with Ask to Buy
- `tip.failed`: a tip you started was refused by the store or failed verification. Cancelling, or waiting for approval, sends nothing

**Update emails**

- The update-emails QR code in Settings was shown, with the backend. Not sent in demo mode

The QR code is a plain link to the signup form on nostalgex.app. You type your email on your phone, not on the Apple TV, and the app never sees it. There is no event for scanning, and nothing links these events to an email address.

## The app: what it never sends

- Your name, email address, or any account details
- Your Plex, Jellyfin, or Emby username, password, or token
- Your server address, hostname, or IP address
- Your library contents. No titles, no filenames, no posters, no watch history
- Any name that came from your library. That includes the names of collections you have on your server, the names of your servers themselves, folder names, and titles. The only channel names that are sent are the built-in ones from Nostalgex's own lineup, read from the copy shipped inside the app
- Any advertising identifier, and nothing that lets anyone track you across other apps or websites

## The app: how events are grouped

Every event carries an anonymous device identifier so one Apple TV's events can be counted as one device instead of many. It comes from Apple's vendor identifier, which is specific to us and is not shared with other developers. It is hashed on your device before it leaves, and TelemetryDeck hashes it again on arrival. It cannot be turned back into you, and it resets if you delete the app.

Alongside each event, the analytics library also records ordinary technical details: app version and build number, tvOS version, Apple TV model, platform and architecture, language and region, and whether the build came from the App Store, TestFlight, or a debug run.

## The website

The marketing pages on nostalgex.app load one analytics script, statsngraphs: the home page, the app and server pages, the support and self-host pages, the blog and the channel guide. The hosted web tuner loads the same script on its sign-in screen, the page at nostalgex.app/web-tuner where you pick Plex, Jellyfin or Emby and sign in. It counts page visits, referrers, and basic device and country information. It does not use advertising cookies and does not build a profile of you across other sites.

Here is what the script sends. The page it ran on (for the tuner, /web-tuner), the page you came from, and any campaign tags on the link you followed (like utm_source). A second small message goes after you have been on a page for 10 seconds. It also reports a click on a link that leaves nostalgex.app (the link's address and its text) or a link to a file, and a few named button clicks set up in its dashboard. On the tuner's sign-in screen those are the Plex and Jellyfin buttons, and all it records is the button's label. When you sign up for update emails it reports that the signup worked and which form it came from. It keeps a random visitor ID and a session ID in your browser's local storage, not in cookies, so a return visit counts as the same browser. The country and device type are worked out from the request itself, which, like any request to a website, carries your IP address. It does not read anything you type. Your server address, username, password and token are never sent to it, and your library and what you watch are not on the page it runs on. It does nothing if your browser sends Do Not Track or Global Privacy Control.

If you sign up for update emails, your email address goes to Resend, the service that sends them. Along with it we store which signup form or QR code you used (for example the home page, the connect page, or the Apple TV app's settings screen), the page you signed up on, and any campaign tags that were on the link you followed. Nothing else about your visit is stored with it, and it is never joined to app analytics. Every email has an unsubscribe link.

Once you are connected and watching, the tuner page does not load the script, so nothing about your library or what you play is measured. If your browser has a saved sign-in, the tuner skips the sign-in screen and the script is not loaded at all. The Docker tuner never loads the script. To sort titles onto channels, the web tuner looks up public movie and TV metadata the same way the app does: through the shared Supabase cache and the relay described below, sending only public TMDB and IMDb ids. No library titles, account, or server details are sent with them. For the music video channels it also looks up genres on MusicBrainz, then Deezer for any it can't place, and years on MusicBrainz, the same as the app: for each music video your browser searches by song title and artist name. Nothing about you, your account or your server goes with it, though like any website they can see your IP address. The answers are kept in your browser, so it doesn't ask again every time you open it. The privacy policy page does not load them either. All of this is separate from the app, and nothing from the app is joined to anything from the website.

The web tuner and the Docker tuner keep your sign-in in your browser: for Plex, your account token, and your server's name, address and token; for Jellyfin or Emby, your server's name and address, your user name, your user ID there and its access token. The sign-in stays until you press SIGN OUT in Settings or your server stops accepting it, and none of it is sent to us. Your password is never stored. The day schedules the tuner saves hold your library's item numbers and air times and carry your server's address in their names; SIGN OUT does not remove them, clearing this site's data in your browser does.

## What the app stores on your device

Nostalgex keeps your setup on your Apple TV so you do not have to sign in again:

- Your server address and login token, stored in the device Keychain
- Which server type you connected to, and your Jellyfin or Emby user ID
- Your channel and bundle preferences, retro mode, subtitle and audio language settings, and the date of your last library scan
- A cached copy of your channel guide, and a short list of what is on now for the Apple TV home screen. Both are titles and artwork links from your own library, kept in the app's cache on the device

This stays on your device. It is not synced to us, and it is removed when you delete the app.

## Services the app connects to

- Your own Plex, Jellyfin, or Emby server, for the library and for playback
- plex.tv, for Plex sign-in using Plex's own PIN flow. That is Plex's system, not ours
- TMDB (The Movie Database) and OMDb, for public movie and TV metadata used to sort titles onto the right channels. TMDB and OMDb lookups go through a small relay on nostalgex.app so the app never carries an API key. The relay forwards the public TMDB or IMDb id of the title being looked up and nothing else: no library titles, no account, no device or server details, and it keeps no log of what was asked.
- MusicBrainz, then Deezer for any it can't place, to find the genres of your music videos, and their years from MusicBrainz, for the music video channels. For each music video the app searches by song title and artist name, straight from your Apple TV. Nothing about you, your account, your server or your Apple TV goes with it, though like any website they can see your IP address. The answers are kept on your Apple TV, so it doesn't ask again every time it opens.
- iCloud, only if you turn on SYNC WITH MY OTHER APPLE TVS in Settings under SERVERS & ACCOUNTS. It is off by default and set on each Apple TV separately. When it is on, your channel packages, collections and franchises, retro mode, guide text size, subtitle, audio and stream quality settings, and the two playback reporting switches are stored in your own iCloud account, so your other Apple TVs on the same Apple ID match. That goes to Apple, not to us. Server addresses, tokens, user IDs and everything in the Keychain stay on each Apple TV, and so does the sync switch itself.
- A Supabase database we run, which caches the metadata above so it does not have to be fetched again on every device

These lookups use public identifiers and titles for the purpose of matching metadata. The Supabase cache is keyed on public TMDB identifiers and holds metadata about films and shows. It does not record who asked for it, and it holds no account, device, or server information.

## Sign-in

Plex sign-in on the Apple TV runs through Plex's own PIN system. We never see your Plex username or password. Jellyfin and Emby sign-in goes straight from the app to the server you typed in. Tokens are held in the Keychain on your Apple TV and are never sent to us. On Roku, Plex sign-in offers the same PIN code, entered at plex.tv/link, or your Plex email and password typed on the TV, sent straight to plex.tv and never to us; either way only the token plex.tv returns is kept, never your password. Jellyfin and Emby sign-in goes straight from the TV to your server, and tokens are kept in the app's own storage on the TV. On Android TV, Plex sign-in uses the same PIN code, entered at plex.tv/link or scanned from the QR code on screen, so the TV never sees your Plex password. Jellyfin and Emby sign-in goes straight from the TV to your server, and tokens are kept in the app's own storage on the TV.

## Playback reporting

The Apple TV app and the web tuner can report what you are watching back to your own Plex, Jellyfin, or Emby server. There are two separate switches, and both are **off** by default. On the Apple TV they are SHOW NOW PLAYING ON and MARK WATCHED ON, each followed by your server's name, in Settings under PLAYBACK & PICTURE, in the WATCH HISTORY section. In the web tuner they are Show Now Playing and Mark Watched, in Settings under PLAYBACK. You can use either one on its own.

- Show Now Playing lets your server show what is playing.
- Mark Watched counts a film or episode as watched when you join it in its first 15% and watch at least 75% of it.

With both off, nothing is reported and nothing in your library changes. Channel surfing never fills your Continue Watching row. On Plex the reports carry no position, so nothing is left half watched. On Jellyfin and Emby the app first reads the watch state your server already has and puts it back when the program ends, except that a watch Mark Watched counts stays counted; if it can't read it, it reports nothing for that program. When a switch is on, the reports go only to the server you connected. They do not come to us. If you have turned on iCloud sync on your Apple TVs, the two switches are shared between them through your iCloud account.

## Weather channel

If you set a location for the weather channel, the town or postcode you pick is saved on your device. To get the forecast, the app sends that spot's coordinates, rounded to about a kilometre, to our weather relay on nostalgex.app, which asks MET Norway (the Norwegian Meteorological Institute, api.met.no) for it. We don't store the location or write it to a log, and we don't use your IP address to work out where you are. Our host and MET Norway see your IP address and those coordinates in their ordinary server logs. In the US and Canada the radar map is fetched straight from the National Weather Service or Environment and Climate Change Canada, and in Germany from the Deutscher Wetterdienst (DWD), who see your IP address and a map window around your town.

## Channel list updates

The apps fetch the channel list (channels.json) from nostalgex.app to receive channel updates without an app release. That request carries no account or library data.

## The Roku app

The Nostalgex app for Roku works with Plex, Jellyfin and Emby. It does not send usage analytics, and it does not use Roku's advertising identifier.

It connects to:

- plex.tv, to sign you in to Plex and to find your servers. Two ways: the plex.tv/link code, entered at plex.tv/link or scanned from the QR code on screen (the QR code is drawn on the TV itself, so it is not sent to any QR service, and the TV never sees your Plex password this way), or your Plex email and password typed on the TV and sent straight to plex.tv over HTTPS, never to us. Either way the TV keeps only the token plex.tv returns; your password is never saved to the TV's storage or sent anywhere else.
- Your own Plex server, for your library and for playback. On your home network the app may reach the server at its local address over plain HTTP, the way Plex's own apps do at home. It only does that for a private home-network address, and your token travels in a request header, not in the address. Otherwise it uses HTTPS.
- Your own Jellyfin or Emby server, for sign-in, your library and playback. To find it, the app sends a short broadcast on your home network asking which Jellyfin or Emby servers are there (UDP port 7359), which only devices on that network receive. You can also type the server's address. Jellyfin can sign in with a Quick Connect code you approve in Jellyfin. Jellyfin and Emby can both sign in with a username and password, which go straight to your server and are not saved on the TV; the app keeps only the access token your server sends back. The same rules apply as for Plex: HTTPS, or plain HTTP only to a private home-network address, and the token travels in a request header, not in the address.
- The metadata relay on nostalgex.app and the Supabase cache described above, to sort titles onto channels. It sends only public TMDB and IMDb ids. Metadata it fetches is written back to the cache under the title's TMDB id, the same as the Apple TV app and the web tuner. No library titles, account, server or device details go with it.

When you press USE MY ROKU EMAIL on the email and password screen, the app asks Roku to share your Roku account email, so it can fill in the EMAIL field for you. It asks only when you press it. Roku shows its own Sign in screen and you choose whether to share it; if you go back, nothing is shared. The app keeps the address only while you sign in and never saves it. It goes to plex.tv, never to us, and only if you press SIGN IN.

The Roku app can report what you are watching back to your own Plex, Jellyfin or Emby server. There are two separate switches, SHOW NOW PLAYING ON and MARK WATCHED ON, each followed by Plex, Jellyfin or Emby, in Settings, and both are off by default. SHOW NOW PLAYING lets your server show what is playing. MARK WATCHED counts a programme as watched when you join it in its first 15% and watch at least 75% of it. You can use either one on its own. With both off, the app does not report what you watch and does not change anything in your library. On Plex the reports carry no position, so nothing is left half watched, and when MARK WATCHED counts an episode the app removes the show from Continue Watching again, unless it was already there. On Jellyfin and Emby the app first reads the watch state your server already has and puts it back when the programme ends or you change channel, except that a watch MARK WATCHED counts stays counted; if it can't read it, it reports nothing for that programme. When a switch is on, the reports go only to your server. They do not come to us. When you leave a channel your server was converting, the app asks the server to stop that conversion. When a programme won't play, the app asks the same server for it again: converted, then at 1080p. When STREAM QUALITY is set to HIGH, MEDIUM or LOW, the app asks your server to send no more than that level's picture size and bitrate. For a film with forced subtitles (the lines it always shows, such as dialogue in another language), the app asks your Jellyfin or Emby server for that subtitle file. It also asks ahead of time for films airing within the hour, so your server has the file ready. Those requests carry no token.

On the TV it keeps your sign-in (your Plex token, or your Jellyfin or Emby server's address, your user ID there and its access token), a random ID for this install (your server uses it to tell this TV apart in its list of devices), your server list, your channel packages and other settings, and a saved copy of your library and guide so it opens quickly, plus the titles, times and file details of the channel the app opens on for the next few hours, so it can start playing right away after the TV loses power. Signing out in Settings removes the token, the install ID, the server list, the saved library and guide, those saved hours, and the metadata cache. Removing the app removes your sign-in, settings and those saved hours; the saved library and guide sit in the Roku's own cache, which the Roku clears when it needs the room, so sign out first if you want them gone straight away.

If the TV warns that the app is running low on memory, the app writes a note to the TV's own debug log. Those notes stay on the TV and are not sent anywhere.

## The Android TV app

The Nostalgex app for Android TV works with Plex, Jellyfin and Emby. From release 17 it sends anonymous usage events to [TelemetryDeck](https://telemetrydeck.com), the same service and the same kind of events as the Apple TV app, described under "The app: what it sends" above. It does not send crash reports, does not show ads, and does not use Android's advertising ID. It asks only for internet access, to reach your servers and the services below, and not for your location, camera, microphone, contacts or files.

What the Android TV app sends, from release 17. Every value is a number or a word from a fixed list built into the app. Nothing you typed and nothing from your library is ever one of them. Each event is marked as coming from Android (`platform` is `android`), with the app version and build number, and whether it came from demo mode.

- App launched, marked as the first launch on this install or a return launch; the app went to the background, with how long it was open and rough counts (like 2-5 or 6-20) of the channel changes, playback starts and playback errors in that visit
- Connect started, completed, failed, cancelled or code expired, with the backend (Plex, Jellyfin or Emby), the method (`pin`, `password` or `quick_connect`) and, for a failure, a short reason code from a fixed list (`server_discovery`, `no_server`, `unreachable`, `plex_tv_unreachable`, `incorrect_login` or `quick_connect_failed`). The server address never leaves the TV
- Server picker confirmed and library picker confirmed, with counts only (servers, libraries chosen, libraries left out)
- A library load started, completed, failed or came back empty, with counts (channels, items, milliseconds), whether it was a background refresh, a short error code, and when STOP WAITING was pressed
- A channel was tuned, with the channel number, how you got there (`guide`, `mini_strip`, `next`, `previous`) and the channel's name and bundle from the app's own built-in lineup (for example `VHS VAULT`). Channels built from your own collections or franchises send only a category (`collections-custom` or `collections-franchises`), never an id or a name
- Playback ready, stopped, fell back to a transcode, or failed, with the channel details above, whether it played directly or was converted, how many seconds were watched, and a short error code (`no_playable_source`, `transcoding_unavailable`, `player_failed`, `watchdog_skip` or `stalled`)
- A setting was changed, with the setting and its new value (retro mode, stream quality, subtitle and audio language, automatic subtitles, sleep timer minutes, the two playback reporting switches, a bundle or library switched on or off, rescan, disconnect)
- The rating banner was shown, tapped or opened, and RATE in Settings was pressed

It never sends programme, film, episode or show titles, the names of your library, collections or franchises, server names, addresses or ports, account names, emails, passwords or tokens, the place you set for the weather channel or any other location, the media server's file paths, or any advertising identifier. The channel name from the app's own lineup is the only name that goes.

Every event carries a random ID made on the TV the first time the app runs, so one TV's events count as one device. It is not your Android ID, your advertising ID or your Google account. It is hashed on the TV before it leaves, TelemetryDeck hashes it again on arrival, it cannot be turned back into you, and it is kept out of Android Backup. Events go over HTTPS in small batches, and a batch that fails to send is dropped, not stored or retried. Like any web service, TelemetryDeck's servers see the connection's IP address, and it says it does not store it. Only a release build on a real TV sends anything: a debug build, an emulator and a test send nothing. There is no setting in the app to turn this off, the same as on the Apple TV. If you want your Android analytics removed, email us.

It connects to:

- plex.tv, to sign you in to Plex and to find your servers, using Plex's PIN code, entered at plex.tv/link or scanned from the QR code on screen. The QR code is drawn on the TV itself, so it is not sent to any QR service, and the TV never sees your Plex password. The TV keeps only the token plex.tv returns. Plex also receives a random ID for this install, the app version and your TV's model name, the same kind of details any Plex app sends.
- Your own Plex server, for your library and for playback. The app tries your home network address first, then a remote HTTPS address, then a remote plain HTTP address, then Plex's relay. It sends your token in a request header and, for playback, in the stream address. When the address is plain HTTP, which is common at home, that traffic is not encrypted.
- Your own Jellyfin or Emby server, for sign-in, your library and playback. To find it, the app sends a short broadcast on your home network asking which Jellyfin or Emby servers are there (UDP port 7359), which only devices on that network receive. You can also type the server's address. Jellyfin can sign in with a Quick Connect code you approve in Jellyfin. Jellyfin and Emby can both sign in with a username and password, which go straight to your server and are not saved on the TV; the app keeps only the access token your server sends back and your user ID there. Your server also receives a random ID for this install and your TV's model name. The app allows plain HTTP, so on an http address your password and token are not encrypted.
- The metadata relay on nostalgex.app and the Supabase cache described above, to sort titles onto channels. The app tells the relay only that the request comes from the Android app (a client label, X-Nostalgex-Client: android), and sends only public TMDB and IMDb ids. Metadata it fetches is written back to the cache under the title's TMDB id, the same as the Apple TV app, the Roku app and the web tuner. No library titles, account, server or device details go with it.
- MusicBrainz, then Deezer for any it can't place, to find the genres of your music videos, and their years from MusicBrainz, for the music video channels. It only asks for music video libraries. For each music video the app searches by song title and artist name, straight from your TV. Nothing about you, your account, your server or your TV goes with it, though like any website they can see your IP address. The answers are kept on your TV, so it doesn't ask again every time it opens.
- In demo mode, Apple's public sample video, from Apple's servers. No account or server is used.

The Android TV app can report what you are watching back to your own Plex, Jellyfin or Emby server. There are two separate switches, SHOW NOW PLAYING ON and MARK WATCHED ON, each followed by your server's name, in Settings under PLAYBACK & PICTURE, and both are off by default. They work as they do on the Apple TV, described under Playback reporting above: with both off, nothing is reported and nothing in your library changes, and when a switch is on the reports go only to your server. They do not come to us.

On the TV it keeps your sign-in (your Plex account token and each Plex server's address and token, or your Jellyfin or Emby server's address, your user ID there and its access token), a random ID for this install, the random ID the usage events use, your channel bundles and other settings, a saved copy of your library and guide so it opens quickly, and a cache of the public metadata it fetched. These sit in the app's private storage on the TV, and the app does not add its own encryption to them. Android Backup can save one small file of settings and nothing else: your channel bundles, collections and franchises, retro mode, guide text size, subtitle, audio and stream quality settings, and the two playback reporting switches, the same ones the Apple TV keeps in iCloud. If you turn on SYNC WITH MY OTHER ANDROID TVS in Settings under SERVERS & ACCOUNTS, and Android Backup is on for your TV, that file goes to your Google account, and comes back when you set up a new TV from that backup, move across from your old one, or reinstall the app on the same TV. The switch is off by default and set on each TV separately. That goes to Google, not to us. Your sign-in, server addresses, tokens, saved library and guide, and the metadata cache are not in it and stay on the TV. DISCONNECT in Settings removes your sign-in and the saved library; the install ID, your settings, the saved daily schedule and the metadata cache stay until you remove the app, which removes everything on the TV. A copy of those settings in your Google account stays there until you delete it in your Google backup settings.

## Tracking

Nostalgex does not track you across apps or websites owned by other companies, and does not use data for advertising or ad measurement.

## Data retention

Analytics events are held by TelemetryDeck in aggregate and are not tied to an identifiable person. Website analytics are kept as visit counts. Anything stored on your Apple TV stays there until you remove the app, sign out, or reset the device.

## Your choices

- Deleting Nostalgex removes everything the app stored on your Apple TV, including your server token.
- Playback reporting is off unless you turn it on, and you can turn it back off at any time.
- If you want your app analytics removed, email us and we will ask TelemetryDeck to delete them.
- If you contact support, you decide what goes in the message.

## Children's privacy

Nostalgex is not directed at children and does not knowingly collect personal information from anyone, including children.

## Changes to this policy

If this policy changes, we'll update it here with a new effective date.

## Contact

Questions about this policy? Reach us at support@nostalgex.app, or through https://www.nostalgex.app/support

Muell Haus Inc.
