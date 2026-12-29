---
title: "A Local Weather Channel for Jellyfin and Plex That Can Greet You When the TV Turns On"
seo_title: "A Weather Channel for Jellyfin and Plex"
description: "Get a local weather channel on Jellyfin or Plex with Nostalgex. LOCAL WEATHER is channel 299, and the new OPEN ON WEATHER setting makes it the first thing you see."
slug: jellyfin-weather-channel
date: 2026-12-12
draft: false
keyword: "jellyfin weather channel"
cover: "https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/jellyfin-weather-channel/header.webp"
cover_alt: "The LOCAL WEATHER channel in Nostalgex, showing current conditions for a home city"
og_image: "https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/jellyfin-weather-channel/cover.jpg"
og_image_alt: "The LOCAL WEATHER channel in Nostalgex, showing current conditions for a home city"
author: "Chad Mueller"
excerpt: "If you grew up flipping to Local on the 8s, Nostalgex has that kind of weather channel again. Now it can even be the first thing on when you open the app."
---

# A local weather channel for your Jellyfin or Plex library

> If you want a local weather channel on Jellyfin, Plex or Emby, Nostalgex already has one. LOCAL WEATHER is channel 299. It loops current conditions, today's forecast, a 5-day forecast and radar, with its own music. Set your city or postcode in Settings, Channels & Bundles, Local Weather, pick Fahrenheit, Celsius or Auto, and flip to it. Turn on OPEN ON WEATHER on the same page and Nostalgex opens on channel 299 instead of your last channel. Forecasts come from MET Norway. Radar covers the United States, Canada and Germany. It's free on Apple TV, Roku and in the web tuner, and it's live on Google Play for Android TV and Google TV too.

I can still hum the music. Not the sitcom themes. The other one. That soft loop under the local forecast, while you waited for The Simpsons to start. Right around eight minutes past the hour, the national stuff would cut away and a little computer at the cable office would tell you if you needed a jacket. Wind speed. Tomorrow's high. A radar blob creeping toward your county. Then back to the shows.

That was Local on the 8s, and I miss it more than I expected.

A weather app is fine when you just want the number. A weather channel is something you leave on. Nostalgex has one now, sitting in the guide with the rest of your 130+ channels, while your movies and shows keep playing on the others.

## Why would I want a weather channel on Jellyfin or Plex?

Because the homemade version is a project. People set up a self-hosted forecast, wrap it into a live stream, and add a playlist to Jellyfin's Live TV tuner. That's a perfectly valid way to do it if you like tinkering.

Nostalgex does it the plug and play way. You don't install anything on your server. No plugins, no Docker container, no playlist to add. Sign in to your Jellyfin, Plex or Emby library, set your city, and channel 299 is already in the guide.

## What's on the LOCAL WEATHER channel?

Four screens, on a loop:

1. **CURRENT CONDITIONS.** The temperature, how it feels, wind, humidity and a few other details for right now, with a little "as of" time so you know how fresh it is.
2. **TODAY'S FORECAST.** The rest of the day, broken into stretches, with wind and precipitation.
3. **5-DAY FORECAST.** Highs, lows and whether it's dry.
4. **RADAR.** A looping map of rain and snow, if you're in an area it covers.

![The LOCAL WEATHER channel in Nostalgex, showing current conditions](https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/jellyfin-weather-channel/local-weather-current.webp)

It has its own music, an original loop written for the channel. In the guide, it sits as one long bar. It isn't built from your library the way 80S SITCOMS or VHS VAULT are. The forecast comes from MET Norway, place names from GeoNames, and the radar from NOAA in the United States, Environment Canada in Canada, and Deutscher Wetterdienst in Germany. If you're somewhere else, the forecast still works. You just don't get the radar screen.

## How do I turn on the LOCAL WEATHER channel?

This is the part people get stuck on, so here is the exact path. It is the same on Apple TV, Roku and in the web tuner.

1. Open Nostalgex and go to **Settings**.
2. Open **Channels & Bundles**. It is not under Playback or Picture.
3. Open **Local Weather**. If you haven't picked a place yet, the row says NOT SET. If you have, it shows your city and ON or OFF.
4. Open **Location**. Type a city or a postcode (at least two letters), then pick the right match from the list.
5. Set **Units** if you want. Auto uses Fahrenheit in the United States and Celsius everywhere else. You can also lock it to F or C.
6. Leave **Show Local Weather** on. That's the switch that puts channel 299 in the guide.
7. Go back to the guide and flip to **channel 299**.

If you already landed on the channel and it says SET YOUR LOCATION IN SETTINGS, the line under that is the path: Settings, Channels & Bundles, Local Weather, Location.

![The Local Weather settings page in Nostalgex, with Location, Show Local Weather and OPEN ON WEATHER](https://pub-98e43e3b886d48018eab8387d373ddb4.r2.dev/site/blog/jellyfin-weather-channel/local-weather-open-on-weather.webp)

Want it out of the guide? Same page, turn Show Local Weather off. It stays off until you turn it back on.

## Can Nostalgex open straight to the weather?

Yes, and this is my favourite new switch. It's called **OPEN ON WEATHER**, and it lives on that same Local Weather page.

Turn it on and Nostalgex opens on channel 299 instead of the channel you were watching last. So you sit down with your coffee, turn on the TV, and the first thing you see is the temperature and whether you need the big coat. It's Local on the 8s, except you don't have to wait for 8 past the hour.

A few things worth knowing:

* It's off until you turn it on. Nothing changes unless you want it to.
* It needs a location set and Show Local Weather on. Without those, the switch has nothing to open on, so the app opens like it always does.
* Your last channel is still remembered. Turn OPEN ON WEATHER off and you're back to opening where you left off.
* It's on Apple TV, Roku and the web tuner, and live on Google Play for Android TV and Google TV.

When you're done with the forecast, flip up or down like always. Your movies and shows are right there on the other channels.

## Where can I watch it?

* **Apple TV:** [free on the App Store](https://apps.apple.com/app/apple-store/id6762563534?pt=128802261&ct=blog_weather_channel&mt=8). Needs tvOS 18 or later.
* **Roku:** free on the Roku Channel Store, code NOSTALGEX. See the [Roku page](https://www.nostalgex.app/roku?utm_source=blog&utm_medium=internal&utm_campaign=weather_channel_post&utm_content=roku).
* **Any browser:** the free [web tuner](https://www.nostalgex.app/web-tuner?utm_source=blog&utm_medium=internal&utm_campaign=weather_channel_post&utm_content=web_tuner), no account needed.

New to the idea? Start with [how to make Plex feel like cable TV again](https://www.nostalgex.app/blog/make-plex-feel-like-cable-tv?utm_source=blog&utm_medium=internal&utm_campaign=weather_channel_post&utm_content=related) or the full [channel guide](https://www.nostalgex.app/channels?utm_source=blog&utm_medium=internal&utm_campaign=weather_channel_post&utm_content=channels_page).

## FAQ

### How do I turn on the weather channel in Nostalgex?

Go to Settings, Channels & Bundles, Local Weather. Set your city or postcode, leave Show Local Weather on, then flip to channel 299.

### Can the weather channel be the first thing on when I open the app?

Yes. Turn on OPEN ON WEATHER in Settings, Channels & Bundles, Local Weather. Nostalgex then opens on channel 299 instead of your last channel. It needs a location set.

### Can I add a weather channel to Jellyfin without Docker?

Yes. Nostalgex connects to your Jellyfin server and puts LOCAL WEATHER on channel 299. Nothing gets installed on the server.

### Does it work with Plex and Emby too?

Yes. The same channel works with Plex, Jellyfin and Emby.

### Where does the weather data come from?

Forecasts come from MET Norway. Place names come from GeoNames. Radar comes from NOAA in the United States, Environment Canada in Canada, and Deutscher Wetterdienst in Germany. When you pick a place, that location is sent, rounded to about a kilometre, to nostalgex.app and on to MET Norway.

### Why don't I have radar?

Radar covers the United States, Canada and Germany. Everywhere else, the forecast still runs without the radar screen.

### Can I switch it to Celsius?

Yes. Units live on the same Local Weather settings page. Auto, F or C.

### How do I hide the weather channel?

Settings, Channels & Bundles, Local Weather, then turn off Show Local Weather.

### Is Nostalgex free?

Yes. It's free and open source under MIT, on Apple TV, Roku and the web, and live on Google Play for Android TV and Google TV.
