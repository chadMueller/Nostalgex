---
title: "How to Get a Jellyfin TV Guide for Your Own Library on Apple TV, Roku and Android TV"
seo_title: "How to Get a Jellyfin TV Guide for Your Library"
description: "Jellyfin's TV guide stays empty without a tuner. Here's how to get a TV guide for your own Jellyfin library on Apple TV, Roku, Android TV or in a browser."
cover: "https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/jellyfin-tv-guide-own-library/cover.jpg"
cover_alt: "Nostalgex TV guide on Apple TV airing a teen comedy on the Teen Movies channel from a home media library"
excerpt: "Jellyfin's Live TV section won't show your own movies, which surprises a lot of people. Here's what it's actually for and three ways to get a real channel guide."
author: "Chad Mueller"
slug: jellyfin-tv-guide-own-library
date: 2026-10-19
updated: 2026-12-14
draft: false
---

# How to Get a Jellyfin TV Guide for Your Own Library on Apple TV, Roku and Android TV

> To get a TV guide for your own Jellyfin library, use an app that builds the guide itself, like [Nostalgex](/?utm_source=blog&utm_medium=internal&utm_campaign=jellyfin_tv_guide_refresh): install it on Apple TV, Roku or Android TV (open beta), or open the web tuner, sign in to Jellyfin, and it builds 130+ channels with a retro guide. The other routes are a Jellyfin plugin like Live Channels or a channel server like Tunarr that feeds Jellyfin's own Live TV. Jellyfin's guide won't show your own movies by itself, because it only fills up when you add a tuner or an IPTV playlist.

There's a post on r/jellyfin that I think about a lot. Someone asked about [setting up Live TV](https://www.reddit.com/r/jellyfin/comments/1ugvlg3/live_tv_setup/) because they assumed it would take their files and turn them into "a sort of 24/7 live cable TV thing" with "a TV guide like cable had." The replies were basically: nope, that's for antennas and IPTV.

That was my assumption too, years ago. It's a reasonable one. The feature is called Live TV, it has a guide, and you've got a server full of stuff. What that poster wanted is what most people mean by retro TV: flip on the TV, see a guide, land in the middle of something you forgot you owned. So let me lay out what Jellyfin actually does here and the ways to get there. I built Nostalgex, which is one of those ways, so I'll be upfront about where it fits.

## Does Jellyfin have a TV guide for my own movies and shows?

Not by itself. Jellyfin's guide is real and it's good, but it only shows channels that come from a tuner. Your movie and TV libraries don't feed into it on their own. Out of the box, there's nothing in Jellyfin that schedules your library into channels.

## Why is my Jellyfin TV guide empty?

Because Jellyfin's guide is built for live TV from a tuner, not for your library. The [Jellyfin docs](https://jellyfin.org/docs/general/server/live-tv/) describe it as a way to watch and record live television using supported hardware. You add a tuner, like an HDHomeRun with an antenna or an M3U playlist from an IPTV service, and then you add a guide data source so the channels have listings. That's why so many of the autocomplete searches for "jellyfin tv guide" are about guide data providers and guides that won't update. Those are tuner problems.

If you've got an antenna and want broadcast TV in Jellyfin, the [setup guide](https://jellyfin.org/docs/general/server/live-tv/setup-guide/) is the place to start. If you want your own movies in a guide, read on.

## How do I get pseudo TV channels in Jellyfin?

There are three routes, and they're pretty different.

### Option 1: a Jellyfin TV guide plugin (Live Channels)

Plugins like [Live Channels](https://github.com/JPKribs/jellyfin-plugin-livechannels) live inside your server and register channels with Jellyfin's own Live TV, so they show up in the regular guide in every Jellyfin client. You define each channel yourself from libraries, collections or genres. It's neat if you like that kind of control, and it's work if you don't.

### Option 2: a channel server like Tunarr or JellyStream

Tools like [Tunarr](https://tunarr.com/), [jellyfin virtual tv](https://github.com/lolimmlost/jellyfin-virtual-tv) and [JellyStream](https://github.com/oarko/jellystream) run as a separate service. They build the schedule and hand Jellyfin an M3U playlist and an XMLTV guide, which you add under Live TV in the dashboard. Then you refresh channels, refresh the guide, and hope they agree. This is the most flexible route and also the one people complain about most when streams stutter. Plenty of people swear by it though. If you're choosing between Tunarr and ErsatzTV, I compared all three in [Tunarr vs ErsatzTV vs Nostalgex](/blog/tunarr-ersatztv-alternative-apple-tv?utm_source=blog&utm_medium=internal&utm_campaign=jellyfin_tv_guide_refresh).

### Option 3: an app that builds the guide for you

Instead of changing your server, the app on your TV reads your library, makes the schedule, and asks Jellyfin for the file when it's time to play. Nothing to install on the server, nothing to configure in the dashboard. That's what Nostalgex does.

![Nostalgex guide grid with VHS Vault, Classic Fam Jams, Girls Night, Teen Movies and Retro Toons channels filled automatically](https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/jellyfin-tv-guide-own-library/girls-night-guide-grid.webp)

XDA Developers [set this up with a Jellyfin server](https://www.xda-developers.com/this-jellyfin-plugin-made-my-media-library-feel-like-old-school-cable-tv/) in October and found it much easier than configuring Tunarr or ErsatzTV channel by channel, with less control in exchange.

## How do I get a TV guide for my Jellyfin library on Apple TV?

Install Nostalgex on the Apple TV, choose Jellyfin, sign in with Quick Connect, and open the guide. The [Nostalgex for Jellyfin](/jellyfin?utm_source=blog&utm_medium=internal&utm_campaign=jellyfin_tv_guide_refresh) page has a look at the guide and the short version. You need an Apple TV on tvOS 18 or later and a Jellyfin server the Apple TV can reach.

![Nostalgex on Apple TV after setup, tuned to the Buddies channel with the program info and guide below](https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/jellyfin-tv-guide-own-library/buddies-channel-eurotrip.webp)

1. **Install Nostalgex** free from the [App Store](https://apps.apple.com/app/apple-store/id6762563534?pt=128802261&ct=blog_jellyfin_guide&mt=8) on your Apple TV.
2. **Choose Jellyfin** when it asks which server you use.
3. **Sign in with Quick Connect.** The Apple TV shows a code. Open Jellyfin in a browser where you're already signed in, go to Quick Connect, and enter it. No typing a long password with the Siri Remote. You can also type your server address and log in the normal way. Typing just the IP works, since it looks on port 8096 for you.
4. **Open the guide.** That's it. Your library gets sorted into channels on its own: Saturday morning cartoons, 90s sitcoms, the VHS vault, decades, franchises. There are 130+ channels in 14 bundles, and the ones you see depend on what's in your library. No westerns, no westerns channel.

Everything is already playing when you tune in, so you drop into the middle of a movie the way you would have in 1996. You can switch whole bundles on and off in settings, like turning off the kids bundle, but you don't program anything.

## How do I get a Jellyfin TV guide on Roku?

Add Nostalgex from the Roku Channel Store, choose Jellyfin, sign in, and flip. The steps are short:

1. **Add Nostalgex** from the Streaming Store on your Roku, or from your Roku account with the code **NOSTALGEX**. The [Roku page](/roku?utm_source=blog&utm_medium=internal&utm_campaign=jellyfin_tv_guide_refresh) links straight to it.
2. **Choose Jellyfin** on the sign in screen.
3. **Sign in.** The easy way is Quick Connect: approve the code from Jellyfin on your phone or computer. You can also pick your user from the server's list, or type a username and password.
4. **Flip.** Nostalgex builds the channels and something is already playing.

At home, the Roku app reaches a Jellyfin server on plain http when the address is on your home network. I wrote up the Roku side in more detail in [live TV for Jellyfin without a tuner, on Roku](/blog/jellyfin-emby-live-tv-roku?utm_source=blog&utm_medium=internal&utm_campaign=jellyfin_tv_guide_refresh).

## How do I get a Jellyfin TV guide on Android TV or Google TV?

Get the Nostalgex open beta on Google Play, choose Jellyfin, and let it find your server. The open beta is for Android 9 and up, in the United States, Canada, the United Kingdom, Ireland, Australia and New Zealand.

1. **Install Nostalgex** from [Google Play](/android?utm_source=blog&utm_medium=internal&utm_campaign=jellyfin_tv_guide_refresh) on your Android TV or Google TV.
2. **Choose Jellyfin** when it asks which server you use.
3. **Connect.** Nostalgex looks for your Jellyfin server on your network. If it can't find it, type the server address.
4. **Open the guide** and start flipping.

## How do I get a Jellyfin TV guide in a web browser?

Open the free [web tuner](/web-tuner?utm_source=blog&utm_medium=internal&utm_campaign=jellyfin_tv_guide_refresh) in any browser and connect Jellyfin. It's the fastest way to see if you like this before installing anything. There's one catch: browsers block a secure page from talking to a plain http server, so your Jellyfin server needs an https address with a valid certificate. If it's only on http on your home network, use the Apple TV or Roku app instead, which have no such limit, or run the web tuner as a [Docker container](/self-host?utm_source=blog&utm_medium=internal&utm_campaign=jellyfin_tv_guide_refresh) on your network. A reverse proxy or a tunnel like Tailscale Serve can get you an https address if you want the browser route.

A few things that matter to Jellyfin people specifically, because I'm one of you:

* It reads your library and never adds, renames, moves or deletes anything.
* In the Apple TV app, your server address and token stay in the Apple TV keychain. I never see your username or password.
* It's free and open source under the MIT license, with no account to make. It needs no subscription and no Plex Pass.
* It direct plays when the device can decode the file and only falls back to transcoding when it has to. Subtitle and audio language choices stick.

## Do I have to set up M3U, XMLTV or a tuner for this?

No. That's the whole point of the app route. You don't touch Jellyfin's Live TV settings at all, and nothing about your server changes. If you already have an antenna set up in Jellyfin, it keeps working exactly as before.

Comparing Apple TV apps? Here's my roundup of [channel surfing apps for Apple TV](/blog/apple-tv-channel-surfing-apps?utm_source=blog&utm_medium=internal&utm_campaign=jellyfin_tv_guide_refresh).

If you're curious what this looks like on Plex, I wrote [a longer walkthrough here](/blog/make-plex-feel-like-cable-tv?utm_source=blog&utm_medium=internal&utm_campaign=jellyfin_tv_guide_refresh). Most of it applies to Jellyfin too.

## FAQ

### How do I get a TV guide for my Jellyfin library?

Use an app that builds the guide itself, like Nostalgex: install it on Apple TV, Roku or Android TV (open beta), or open the web tuner, sign in to Jellyfin, and it builds 130+ channels from your library. A plugin or a channel server like Tunarr can also feed Jellyfin's own Live TV.

### Does Jellyfin have pseudo TV built in?

No. Jellyfin's Live TV only shows channels from a tuner or IPTV playlist. To get channels from your own library, you need a plugin, a separate channel server, or an app like Nostalgex that builds the guide itself.

### Do I need a Jellyfin plugin to get live channels?

Not if you use Nostalgex. It reads your library directly from the Apple TV, Roku or Android TV app or the web tuner, so there's nothing to install on the server.

### Can I keep using Swiftfin alongside Nostalgex?

Sure. They're separate apps. Use Swiftfin when you want to pick something specific and Nostalgex when you want to see what's on.

### Does Nostalgex change anything on my Jellyfin server?

No. It reads your library to build the channels. It never adds, renames, moves or deletes anything. The [Nostalgex for Jellyfin](/jellyfin?utm_source=blog&utm_medium=internal&utm_campaign=jellyfin_tv_guide_refresh) page covers what it reads and what it stores.

### Why won't the web tuner connect to my Jellyfin server?

Almost always because the server is on plain http. Browsers block that from a secure page. Give the server an https address, run the web tuner as a Docker container, or use the Apple TV or Roku app, which connect to http servers on your network.

### Is NostalgiaTV available for Jellyfin on Apple TV?

NostalgiaTV, a separate app, supports Jellyfin on Android, Android TV and Amazon devices. It isn't on Apple TV as of December 2026. On Apple TV, Nostalgex connects to Jellyfin with Quick Connect and builds the guide for you.
