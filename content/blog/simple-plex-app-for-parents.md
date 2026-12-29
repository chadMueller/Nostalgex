---
title: "Setting Up Your Parents' TV This Holiday Visit"
seo_title: "A Simple Plex App for Parents This Holiday Visit"
description: "Set up your parents' TV this holiday visit with Nostalgex, a simple Plex, Jellyfin or Emby app. Sign in once, bump the guide text to LARGER, and they just flip channels."
slug: simple-plex-app-for-parents
date: 2026-12-19
draft: false
keyword: "simple plex app for parents"
cover: "https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/simple-plex-app-for-parents/header.webp"
cover_alt: "The Nostalgex guide with GUIDE TEXT SIZE set to LARGER, ready to flip channels"
og_image: "https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/simple-plex-app-for-parents/cover.jpg"
og_image_alt: "The Nostalgex guide with larger text, built from a home library"
author: "Chad Mueller"
excerpt: "If your parents get lost in the Plex grid, set the living room TV up once this visit. Sign in, make the guide text bigger, and leave them a TV they can actually flip."
---

# Setting up your parents' TV this holiday visit

> Nostalgex is a simple app for watching a Plex, Jellyfin or Emby library on the TV. You sign in once, the 130+ channels fill themselves from the movies and shows you already own, and after that it's just the remote: up, down and OK. There's a GUIDE TEXT SIZE setting with three steps, SMALLER, DEFAULT and LARGER, so you can make the guide easier to read from the couch. It's free on Apple TV, Roku and in the web tuner.

Every holiday visit has a version of this scene. Somebody wants to watch a movie. The Plex app comes on. There are rows of posters, a search box, and a parent holding the remote like it might bite. Five minutes later you're the human search box, standing in the middle of the living room, asking whether they want the 1989 one or the other 1989 one.

I built Nostalgex so that moment can be over in a single setup. You sign in. You make the guide a little bigger. Then you hand them the remote and go back to the kitchen.

## What do they actually have to do?

Flip channels. That's it.

Nostalgex turns your own library into live channels with a retro TV guide, the kind you used to read in the newspaper. Something is already on when you land on a channel, mid-show, like cable. They don't pick a title from a shelf. They don't write a lineup. You sign in to the family's Plex, Jellyfin or Emby server once, and the channels fill themselves from what's on it.

If they already know how to change the channel on a regular TV, they already know how to use this.

![The Nostalgex guide with GUIDE TEXT SIZE set to LARGER](https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/simple-plex-app-for-parents/guide-larger-text.webp)

## How do I set it up for them?

Do this on the TV they'll actually watch, whether that's the guest room, the living room, or the set at their house.

1. **Add Nostalgex.** On Apple TV, get it [free from the App Store](https://apps.apple.com/app/apple-store/id6762563534?pt=128802261&ct=blog_parents_tv&mt=8) (it needs tvOS 18 or later). On a Roku TV or Roku player, add it from the Roku Channel Store with the code NOSTALGEX, or use the [Roku page](https://www.nostalgex.app/roku?utm_source=blog&utm_medium=referral&utm_campaign=simple-plex-app-for-parents). In a browser, open the [web tuner](https://www.nostalgex.app/web-tuner?utm_source=blog&utm_medium=referral&utm_campaign=simple-plex-app-for-parents). If you want the web tuner running at home, that's a [Docker container](https://www.nostalgex.app/blog/docker-web-tuner-1-0-1-how-to?utm_source=blog&utm_medium=referral&utm_campaign=simple-plex-app-for-parents).
2. **Sign in once.** Pick Plex, Jellyfin or Emby. For Plex, you sign in with your Plex account. For Jellyfin, you enter the server address, a username and a password, or use Quick Connect. For Emby, it's the server address, a username and a password (Emby doesn't have Quick Connect). When the sign-in works, Nostalgex keeps it. The next time the app opens, it goes back to the guide. You shouldn't have to type the password again on that TV.
3. **Make the guide text bigger.** Open Settings, then PLAYBACK & PICTURE on Apple TV and Roku, or Settings, GENERAL, DISPLAY in the web tuner. Find the GUIDE TEXT SIZE row. It has three steps: SMALLER, DEFAULT and LARGER. Select the row until it says LARGER. On Apple TV, Roku and the web tuner, LARGER also makes the guide rows taller, so the type has room to breathe. That's the one I use for a couch that's a bit farther from the screen.
4. **Hand them the remote.** Up and down moves through the guide. OK tunes the channel. After that, they can just keep flipping.

If you want the TV to come back on the last channel they were watching, turn on OPEN ON LAST CHANNEL. On Apple TV and Roku it's in the same PLAYBACK & PICTURE list. In the web tuner it's in Settings, GENERAL, PLAYBACK.

Or, if your dad checks the forecast before anything else, set his city in Settings, Channels & Bundles, Local Weather and turn on OPEN ON WEATHER. Then the TV opens on the weather channel, channel 299, and he can flip from there. That one's on Apple TV, Roku and the web tuner.

![The GUIDE TEXT SIZE setting in Nostalgex, set to LARGER](https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/simple-plex-app-for-parents/guide-text-size-settings.webp)

## What if I'm setting this up at their house?

If the library lives in the same house as the TV, sign in and you're done. If the library lives at your house and the TV is at theirs, their TV still needs to reach your server the same way the regular Plex, Jellyfin or Emby app would. Nostalgex plays that library. It doesn't keep its own copy of the movies.

One Apple TV note, if they already use Nostalgex on another Apple TV under the same iCloud account: Settings, SERVERS & ACCOUNTS has a switch at the top, SYNC WITH MY OTHER APPLE TVS. It's off unless you turn it on. When it's on, it shares the lineup and settings (including GUIDE TEXT SIZE) through iCloud. It doesn't replace signing in to the server on that TV.

## A couple of extras worth flipping on

* **Holiday channels.** If this visit lands in December, Nostalgex will likely offer the TIS THE SEASON bundle. Say yes, or turn it on yourself in Settings, Channels & Bundles. That's how the Christmas movie and Christmas episode channels show up, built from what you own.
* **Kids in the room too?** On Apple TV and in the web tuner, WATERSHED in Settings, Channels & Bundles holds R, 18 and TV-MA titles until 9 PM on every channel. It's off unless you turn it on. The Roku app doesn't have this switch yet.

## Where can they watch it?

* **Apple TV:** [free on the App Store](https://apps.apple.com/app/apple-store/id6762563534?pt=128802261&ct=blog_parents_tv&mt=8). Needs tvOS 18 or later.
* **Roku:** free on the Roku Channel Store, code NOSTALGEX. It's been tested on a Roku Streaming Stick Plus and on TCL Roku TVs. See the [Roku setup](https://www.nostalgex.app/blog/nostalgex-on-roku?utm_source=blog&utm_medium=referral&utm_campaign=simple-plex-app-for-parents).
* **Any browser:** the [web tuner](https://www.nostalgex.app/web-tuner?utm_source=blog&utm_medium=referral&utm_campaign=simple-plex-app-for-parents), or as a Docker container at home.

For the bigger picture, here's [how to make Plex feel like cable TV again](https://www.nostalgex.app/blog/make-plex-feel-like-cable-tv?utm_source=blog&utm_medium=referral&utm_campaign=simple-plex-app-for-parents).

## FAQ

### What's a simple Plex app for parents?

Nostalgex. You sign in to the family's Plex, Jellyfin or Emby server once, it builds 130+ channels from that library, and after that they just flip channels on a retro TV guide.

### Do they have to sign in every time?

No. On Apple TV, Roku and in the web tuner, the sign-in is saved on that TV or in that browser. Opening the app again takes them back to the guide.

### How do I make the TV guide text bigger?

Open Settings. On Apple TV and Roku, go to PLAYBACK & PICTURE. In the web tuner, go to GENERAL, then DISPLAY. Set GUIDE TEXT SIZE to LARGER. The three steps are SMALLER, DEFAULT and LARGER, and they're the same on all three.

### Does this work if they don't have an Apple TV?

Yes. It's also a free Roku app (code NOSTALGEX) and a free web tuner in a browser.

### Does Nostalgex come with the movies?

No. It only plays what's on your own Plex, Jellyfin or Emby server.

### Is it free?

Yes. It's free and open source under MIT.
