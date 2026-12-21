---
title: "Does Plex Live TV Play Your Own Movies? How to Get Pluto Style Virtual Channels From Your Library"
seo_title: "Why Plex Live TV Can't Play Your Own Movies"
description: "Plex Live TV can't play your own movies because its guide only lists Plex's streaming channels and tuners. Here's why, and the fix for your Plex library."
cover: "https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/plex-virtual-channels-own-movies/cover.jpg"
cover_alt: "Pluto style live channel from a Plex library: a romantic comedy airing on Nostalgex LOL in the Nostalgex guide"
excerpt: "Plex has a Live TV tab and a server full of your movies, but the two never meet. Here's why, and the ways to get Pluto style channels out of your own library."
author: "Chad Mueller"
slug: plex-virtual-channels-own-movies
date: 2026-10-26
updated: 2026-12-11
draft: false
---

# Does Plex Live TV Play Your Own Movies? How to Get Pluto Style Virtual Channels From Your Library

> No. Plex Live TV can't play your own movies, because its guide only lists Plex's free streaming channels and channels from a tuner you connect, like an antenna. The fix is a separate tool that builds channels from your library: a channel server like Tunarr that pretends to be a tuner, or an app like [Nostalgex](/?utm_source=blog&utm_medium=internal&utm_campaign=plex_virtual_channels_refresh) that builds 130+ channels from your Plex library on its own, free, on Apple TV, Roku, Android TV (open beta) and in a browser.

I get some version of this question every week, usually from someone who just found the Live TV tab in Plex and got excited for about thirty seconds. You've got a server with hundreds of movies on it. Plex has a Live TV section with a guide. Surely you can put your movies in the guide?

You can't, at least not with Plex alone. I'll explain what Live TV actually is, then the ways to get the thing you were hoping for. I built Nostalgex, one of those ways, so factor that in.

## Is Plex like Pluto TV?

Pretty close, actually. The Live TV section in Plex is mostly a free, ad supported streaming service. Plex licenses channels and runs them with commercials, which is the same model as Pluto TV or the Roku Channel. They keep adding more, too. [Pocket Lint wrote up four more](https://www.pocket-lint.com/plex-adds-4-new-free-live-tv-channels-to-its-streaming-lineup/) recently.

So if you searched "is Plex like Pluto TV," the answer is yes, for that part of Plex. It's a different thing from your personal media, and that's the part that trips people up.

## Why can't Plex Live TV play your own movies?

Plex Live TV can't play your own movies because Plex built that guide for two kinds of channels: Plex's own free streaming channels, and channels from a tuner plugged into your server. Your movies and shows live in your libraries, which are a separate part of Plex, and nothing in Live TV turns a library into scheduled channels. So the Live TV tab and your movie collection sit side by side and never meet.

## What's the fix for Plex Live TV not playing your own movies?

The fix is to use a tool that builds the channels from your library, either a channel server like Tunarr or ErsatzTV that poses as a tuner inside Plex, or an app like Nostalgex that builds the guide itself on your TV. If you want channels on lots of devices and like programming them, go with the server route. If you want to flip channels tonight without setting up a server, the app route is the easy one.

## Can you make virtual channels in Plex from your own movies?

Not with Plex Live TV on its own. Here are the three routes, side by side:

| Route | What you get | What it takes |
|---|---|---|
| Plex Live TV | Plex's free streaming channels and antenna TV | Nothing, but your own movies never show up |
| Tunarr or ErsatzTV added to Plex as a tuner | Your own channels inside Plex's guide | A separate server, schedules you build, and Plex's tuner setup |
| An app like Nostalgex | 130+ channels built from your library | Install the app on Apple TV, Roku or Android TV (open beta), or open the web tuner, and sign in |

 The guide in Plex fills from two places: Plex's free streaming channels, and a tuner you connect to your server. A tuner usually means an HDHomeRun and an antenna for broadcast TV.

Per [Plex's own support page](https://support.plex.tv/articles/226463767-frequently-asked-questions-dvr-live-tv/), watching antenna TV live through a tuner is free, and recording it needs Plex Pass. Neither one puts The Goonies on channel 7 at 8 o'clock.

The workaround people have used for years is to fake a tuner. Tools like Tunarr or ErsatzTV build channels out of your library and pretend to be an HDHomeRun, and Plex happily adds them to the guide. It works, and threads like [this one on r/PlexMedia](https://www.reddit.com/r/PlexMedia/comments/1p4gx2d/plex_virtual_channels_make_your_own_tv_stations/) are full of people who love it. You're also running another server, building your own schedules, and sorting out transcoding. I went deep on that route in [a separate post about Tunarr and ErsatzTV](/blog/tunarr-ersatztv-alternative-apple-tv?utm_source=blog&utm_medium=internal&utm_campaign=plex_virtual_channels_refresh).

## How do I make a 24/7 channel from my Plex library?

Use an app that builds the channels itself instead of going through Plex Live TV at all. The app reads your library, makes a schedule, and asks your Plex server for each file when it's time to play. Nothing to install on the server, no fake tuner.

That's the gap I built Nostalgex for. If what you're after is the feeling of flipping past a sitcom rerun and landing on a movie you haven't seen in years, this is the easy way to get it. You install it on your Apple TV, sign in with a code at plex.tv/link, and it builds 130+ channels in 14 bundles from what you own. It's also on [Roku](/roku?utm_source=blog&utm_medium=internal&utm_campaign=plex_virtual_channels_refresh) (add it with code NOSTALGEX) and in [open beta on Android TV and Google TV](/android?utm_source=blog&utm_medium=internal&utm_campaign=plex_virtual_channels_refresh). You don't choose what goes on each channel. It sorts things by genre, decade, studio and franchise on its own, so you get stuff like SAT MORNING CARTOONS, 90S SITCOMS, VHS VAULT and BUDDIES (home of our [Friday buddy cop lineup](/blog/best-90s-buddy-cop-movies-channel?utm_source=blog&utm_medium=internal&utm_campaign=plex_virtual_channels_refresh)). Every channel keeps running even when nobody's watching, so you land in the middle of something like real TV.

It's basically Pluto, except every channel is made of movies and shows you already own. It's free, open source under MIT, and needs no account. On Apple TV it needs tvOS 18 or later. The [Nostalgex for Plex](/plex?utm_source=blog&utm_medium=internal&utm_campaign=plex_virtual_channels_refresh) page has the one minute setup.

Want to compare Coax and Bunny Ears TV too? See [the best channel surfing apps for Apple TV](/blog/apple-tv-channel-surfing-apps?utm_source=blog&utm_medium=internal&utm_campaign=plex_virtual_channels_refresh).

I'm not going to repeat the full Plex setup here, because I already wrote it up in [how to make Plex feel like cable TV](/blog/make-plex-feel-like-cable-tv?utm_source=blog&utm_medium=internal&utm_campaign=plex_virtual_channels_refresh). That post covers why a guide beats a poster wall and walks through every step.

## Do I need Plex Pass for channels made from my own library?

Not with Nostalgex. It doesn't use Plex Live TV or Plex DVR, so none of the Plex Pass features come into it. It needs nothing paid at all: no Plex Pass, no subscription, nothing.

One honest footnote, since it's Plex's rule and not mine. Streaming your own media from outside your home network needs a Remote Watch Pass or Plex Pass, according to Plex's [free vs paid page](https://support.plex.tv/articles/202526943-plex-free-vs-paid/). On your own network, which is where an Apple TV usually lives, there's nothing to pay.

If you go the fake tuner route with Tunarr or ErsatzTV, watching those channels in Plex works through Plex's Live TV and DVR setup, so check Plex's current requirements for that path before you commit.

## Can I watch my Plex channels in a web browser?

Yes. The free [web tuner](/web-tuner?utm_source=blog&utm_medium=internal&utm_campaign=plex_virtual_channels_refresh) runs the same idea in a browser, and it's the quickest way to see if you like it. Browsers need the server on https, and Plex handles that for you by giving servers secure addresses, so most Plex setups just work. Connect, and your channels are already on.

The web tuner and the Apple TV app don't show identical lineups, by the way. The Apple TV app has a few extra scheduling tricks, like putting new additions in prime time.

## What kinds of channels do you get?

The 130+ channels come in 14 bundles, and the ones you see depend on what's in your library. There are decades, genres, studios and franchises, plus the comfort stuff like SAT MORNING CARTOONS, 90S SITCOMS and VHS VAULT. You can switch whole bundles on and off in settings, but you never have to program a channel.

![Nostalgex guide showing Classic Fam Jams, Girls Night, Teen Movies, Retro Toons and Action Adventure channels from one movie library](https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/plex-virtual-channels-own-movies/teen-movies-channel-guide.webp)

There are seasonal bundles too, like SCREAM for horror and TIS THE SEASON for the holidays, and you switch them on in settings. If you want a preview of what a night on the horror channels feels like, I wrote up [a 90s slasher marathon](/blog/90s-slasher-movies-halloween-marathon?utm_source=blog&utm_medium=internal&utm_campaign=plex_virtual_channels_refresh).

Get Nostalgex free on the [App Store](https://apps.apple.com/app/apple-store/id6762563534?pt=128802261&ct=blog_plex_virtual_channels&mt=8) or try the [web tuner](/web-tuner?utm_source=blog&utm_medium=internal&utm_campaign=plex_virtual_channels_refresh) tonight.

## FAQ

### Is Plex like Pluto TV?

Plex's Live TV section is, since it's a free, ad supported set of streaming channels. Your own movies and shows are a separate part of Plex and don't appear in that guide.

### Why can't Plex Live TV play your own movies?

Plex Live TV can't play your own movies because its guide only lists Plex's free streaming channels and channels from a tuner you connect. Your libraries are a separate part of Plex, and Live TV doesn't schedule them.

### What's the fix for Plex Live TV not playing your own movies?

Use a tool that builds channels from your library. A channel server like Tunarr or ErsatzTV can pose as a tuner inside Plex, or an app like Nostalgex builds 130+ channels from your library on its own, on Apple TV, Roku, Android TV (open beta) or in a browser.

### Can I add my own movies to Plex Live TV?

Not directly. You'd need a tool like Tunarr or ErsatzTV that pretends to be a tuner. Or you can skip Plex Live TV and use an app like Nostalgex, which builds channels from your library on its own.

### Do I need Plex Pass to use Nostalgex?

No. Nostalgex needs no paid service. It doesn't use Plex Live TV or DVR. A free Plex account works.

### Is NostalgiaTV for Plex on Apple TV?

No. NostalgiaTV is a separate app for Plex, Jellyfin and Emby that runs on Android, Android TV and Amazon devices. If you're on Apple TV, Nostalgex does the same kind of thing for free.

### Does Nostalgex work on Roku or Fire TV?

Yes on Roku, and yes on Android TV. Nostalgex is on the Roku Channel Store (add code NOSTALGEX), on Apple TV with tvOS 18 or later, in open beta on Google Play for Android TV and Google TV, and in a browser through the web tuner. There is no Fire TV version.

<!--
Build notes for publish (do not change yet):
- Keep date: 2026-10-26. Set updated: to the publish date (proposed Fri Dec 11, 2026).
- At publish time: run npm run blog:render so public/sitemap.xml lastmod for /blog/plex-virtual-channels-own-movies and /blog follows updated.
- Add a dated entry at the top of docs/DEVLOG.md (same shape as PR #347).
- Existing R2 images kept. No new captures.
- SCREAM "this month" paragraph removed; seasonal bundles now named without dates.
-->
