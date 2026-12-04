' What the weather channel keeps on the TV: the viewer's place, units and switch (the registry
' section "weather", as the web tuner keeps them in localStorage), and the last forecast (a file
' in the cache, so a restart does not ask again before the document's own Expires).
'
' Copyright (c) 2026 nostalgex-roku contributors, MIT License.

' The viewer's place, or invalid when none is set.
function NxWxReadPlace() as Dynamic
    raw = NxRegSection("weather").Read("place")
    if raw = invalid or raw = "" then return invalid
    return NxWxNormalizePlace(ParseJson(raw))
end function

sub NxWxSavePlace(place as Dynamic)
    reg = NxRegSection("weather")
    if place = invalid then
        reg.Delete("place")
    else
        reg.Write("place", FormatJson(place))
    end if
    reg.Flush()
end sub

' "auto", "F" or "C".
function NxWxReadUnits() as String
    u = NxRegSection("weather").Read("units")
    if u = "F" or u = "C" then return u
    return "auto"
end function

sub NxWxSaveUnits(units as String)
    reg = NxRegSection("weather")
    reg.Write("units", units)
    reg.Flush()
end sub

' AUTO, F, C, AUTO: what OK on the UNITS row does.
function NxWxNextUnits(units as String) as String
    if units = "auto" then return "F"
    if units = "F" then return "C"
    return "auto"
end function

function NxWxUnitsLabel(units as String) as String
    if units = "F" then return Chr(176) + "F"
    if units = "C" then return Chr(176) + "C"
    return "AUTO"
end function

' Whether LOCAL WEATHER is in the guide: on until the viewer turns it off, as on the web tuner.
function NxWxChannelOn() as Boolean
    return NxRegSection("weather").Read("channel") <> "0"
end function

sub NxWxSaveChannelOn(on as Boolean)
    reg = NxRegSection("weather")
    if on then reg.Write("channel", "1") else reg.Write("channel", "0")
    reg.Flush()
end sub

' OPEN ON WEATHER (N-100, Chad 2026-12-01: "open on weather should also be built on the other platforms"): a launch
' tunes CH 299 instead of the last channel or the first one. Off until the viewer turns it on, per TV, in the
' registry's weather section, sent nowhere. It wins over OPEN ON LAST CHANNEL (the last channel is still saved, so
' turning this off opens on it again) and a deep link or a rebuild's resume still win over it (GuideView.onGuide).
' Every function takes the registry section, so the tests run on a stand-in (the off-TV interpreter has no registry).
function NxWxOpenOnWeatherOn(reg as Dynamic) as Boolean
    if reg = invalid then return false
    return reg.Read("openOnWeather") = "1"
end function

sub NxWxSaveOpenOnWeather(reg as Dynamic, on as Boolean)
    if reg = invalid then return
    if on then reg.Write("openOnWeather", "1") else reg.Write("openOnWeather", "0")
    reg.Flush()
end sub

' Whether the row can work: the channel is in the guide (its switch is on) and the viewer has set a place. Without
' either the row is unavailable and a launch opens as usual. The stored choice is kept, not cleared, so it comes
' back when the channel or the place does.
function NxWxOpenOnWeatherAvailable(channelOn as Boolean, place as Dynamic) as Boolean
    return channelOn and type(place) = "roAssociativeArray"
end function

' Why the row is unavailable, in the Apple TV's words (`7d00ea3f`): "CHANNEL OFF" first (SHOW LOCAL WEATHER is off), then
' "NO LOCATION" (no place set), "" when it can work. The row's line under the title says what to do.
function NxWxOpenOnWeatherBlock(channelOn as Boolean, place as Dynamic) as String
    if not channelOn then return "CHANNEL OFF"
    if type(place) <> "roAssociativeArray" then return "NO LOCATION"
    return ""
end function

function NxWxOpenOnWeatherBlockLine(block as String) as String
    if block = "CHANNEL OFF" then return "Turn on SHOW LOCAL WEATHER to start on channel 299"
    if block = "NO LOCATION" then return "Set a LOCATION to start on channel 299"
    return "Start on LOCAL WEATHER, channel 299, instead of the last channel"
end function

' The same, read from the TV's registry.
function NxWxOpenOnWeatherReady() as Boolean
    return NxWxOpenOnWeatherAvailable(NxWxChannelOn(), NxWxReadPlace())
end function

' One GET with a second try when nothing answered. The first request to nostalgex.app after the stick has sat idle
' for a minute or two fails with code 0 (3 of 3 on the stick, 2026-11-28: a place search, another place search, the
' first forecast) and the next one works, so a viewer's first search read PLACE LIST NOT AVAILABLE. Only code 0 is tried
' again, once, after `pauseMs`; any answer (a 404, a 500) stands. `get(address, headers, limitMs)` is the one
' attempt ({ code, text, headers }), `pause` what waits between them (Sleep on the TV, a counter in the tests).
' A timeout also returns code 0, so the worst case is about 30 s on the task thread (two 15 s tries).
function NxWxGetRetrying(get as Function, pause as Function, address as String, headers as Object, limitMs as Integer, pauseMs = 500 as Integer) as Object
    got = get(address, headers, limitMs)
    if got.code = 0 then
        print "weather: no answer from "; address; "; trying once more"
        pause(pauseMs)
        got = get(address, headers, limitMs)
    end if
    return got
end function

' The relay and the place files: the site's, and in a sideloaded build a manifest line (nx_weather_base)
' can point them at a stand-in server on the network. A signed build never reads that line.
function NxWxBase() as String
    info = CreateObject("roAppInfo")
    if info.IsDev() then
        b = NxToStr(info.GetValue("nx_weather_base"))
        if Left(b, 7) = "http://" or Left(b, 8) = "https://" then return b
    end if
    return "https://www.nostalgex.app"
end function

function NxWxForecastPath() as String
    return NxCacheRoot() + "/nostalgex-weather.json"
end function

' The last forecast kept: { key, savedSec, expiresSec, body }, or invalid when none, or for another place.
function NxWxReadForecast(key as String) as Dynamic
    ' No file is the first read: not an error to print. This also runs on the render thread (WeatherView.onActive),
    ' where roFileSystem is MAIN and TASK only: CreateObject gives invalid there and a call on it stopped the app on
    ' the stick the first time CH 299 was tuned after a launch (1.0.14). With no roFileSystem the read goes on and the
    ' missing file prints its one line, as before 1.0.14.
    fs = CreateObject("roFileSystem")
    if fs <> invalid then
        if not fs.Exists(NxWxForecastPath()) then return invalid
    end if
    raw = ReadAsciiFile(NxWxForecastPath())
    if raw = "" then return invalid
    v = ParseJson(raw)
    if type(v) <> "roAssociativeArray" or v.key <> key or type(v.body) <> "roAssociativeArray" or type(v.body.properties) <> "roAssociativeArray" then return invalid
    return v
end function

sub NxWxSaveForecast(key as String, savedSec as Integer, expiresSec as Integer, body as Object)
    WriteAsciiFile(NxWxForecastPath(), FormatJson({ key: key, savedSec: savedSec, expiresSec: expiresSec, body: body }))
end sub

sub NxWxDeleteForecast()
    DeleteFile(NxWxForecastPath())
end sub

' The place's key for the kept forecast: its coordinates at 2 decimals, as the relay is asked.
function NxWxPlaceKey(place as Object) as String
    lat# = place.lat
    lon# = place.lon
    return NxWxFixed(lat#, 2) + "," + NxWxFixed(lon#, 2)
end function

' The seconds a Cache-Control or Expires date gives, from an HTTP date ("Sun, 15 Nov 2026 14:00:00 GMT"),
' or invalid.
function NxWxParseHttpDate(text as Dynamic) as Dynamic
    s = NxToStr(text).Trim()
    if s = "" then return invalid
    comma = Instr(1, s, ",")
    if comma > 0 then s = Mid(s, comma + 1).Trim()
    parts = s.Split(" ")
    if parts.Count() < 4 then return invalid
    months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
    mo = 0
    for i = 0 to 11
        if UCase(Left(parts[1], 3)) = months[i] then mo = i + 1
    end for
    clock = parts[3].Split(":")
    if mo = 0 or clock.Count() < 3 then return invalid
    day = parts[0].ToInt()
    year = parts[2].ToInt()
    if day < 1 or day > 31 or year < 1970 then return invalid
    return NxWxDaysFromCivil(year, mo, day) * 86400 + clock[0].ToInt() * 3600 + clock[1].ToInt() * 60 + clock[2].ToInt()
end function
