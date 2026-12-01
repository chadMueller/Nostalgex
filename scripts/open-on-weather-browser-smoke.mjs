#!/usr/bin/env node
/**
 * OPEN ON WEATHER (Trello N-100) and KEEP THE SCREEN AWAKE ON CH 299 (Trello N-099) in the real plex-tuner.html, headless,
 * against a Jellyfin-shaped stub holding a few hundred films (so several library channels are on the air) and a stub relay
 * that answers with the golden MET document.
 *
 * OPEN ON WEATHER:
 *   - the row is in Settings > CHANNELS & BUNDLES > LOCAL WEATHER, a real button (a TV browser has no keys), OFF by default,
 *     pressable by mouse at 960x540 (device pixel ratio 2) and on a phone, and its text, aria-pressed and the saved key follow;
 *   - it is unavailable (disabled, with a line that says why) while no place is set or the weather channel is off, and what was
 *     chosen stays stored and is back in force when both are;
 *   - off: the tuner opens as it did (the last channel, or the first), and nothing writes the switch;
 *   - on, place set, channel on: opening the tuner, and reopening it after a reload, tunes CH 299, whether or not OPEN ON LAST
 *     CHANNEL is on and whatever channel was remembered; the remembered channel is not replaced by the weather channel;
 *   - a channel link (?channel=) still opens its own channel;
 *   - on, but no place or the channel switched off: the tuner opens as usual.
 *
 * KEEP THE SCREEN AWAKE: with a stub Wake Lock API that counts requests and releases, tuning CH 299 holds one 'screen' lock; a
 * channel change, a hidden tab and the end of the sleep timer let it go; a visible tab and tuning back take it again; no
 * other channel ever asks; a browser with no API, or one that refuses, loses nothing and throws nothing.
 *
 * GUIDE TIMEOUT on CH 299: a guide left alone over the weather loop goes to the picture alone, as it does over a film, and
 * any input brings it back.
 *
 * Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable `playwright`.
 * Run: `npm run test:open-on-weather:browser`. Headless only.
 */
import http from "node:http";
import { fileURLToPath } from "node:url";
import { readFileSync, existsSync, statSync, mkdirSync } from "node:fs";
import { extname, join, normalize } from "node:path";

const { chromium } = await import(process.env.PLAYWRIGHT || "playwright");
const root = fileURLToPath(new URL("../", import.meta.url));
const shots = process.env.SHOTS || "";
if (shots) mkdirSync(shots, { recursive: true });
const golden = JSON.parse(readFileSync(join(root, "scripts/weather-golden.json"), "utf8"));

// ── A stub library: 600 films ───────────────────────────────────────────────────
const GENRES = ["Action", "Comedy", "Drama", "Thriller", "Horror", "Romance", "Science Fiction", "Adventure", "Animation", "Family", "Crime", "Mystery", "War", "Western", "Documentary", "Fantasy"];
const CERTS = ["G", "PG", "PG-13", "R", "PG", "PG-13"];
const films = Array.from({ length: 600 }, (_, i) => {
  const ticks = (85 + (i % 40)) * 60 * 10000000;
  return {
    Id: `film${i}`, Name: `Film ${i}`, Type: "Movie", ProductionYear: 1960 + (i % 62), Genres: [GENRES[i % GENRES.length], GENRES[(i * 7 + 3) % GENRES.length]],
    OfficialRating: CERTS[i % CERTS.length], CommunityRating: 5 + (i % 40) / 10, RunTimeTicks: ticks, ProviderIds: { Tmdb: String(1000 + i) }, Studios: [],
    DateCreated: "2020-01-01T00:00:00.0000000Z", Overview: "A film.",
    MediaSources: [{ Id: `ms${i}`, Container: "mp4", Bitrate: 4000000, RunTimeTicks: ticks, Size: 2000000, SupportsDirectPlay: true,
      MediaStreams: [{ Type: "Video", Codec: "h264", Width: 1280, Height: 720, Index: 0, IsDefault: true }, { Type: "Audio", Codec: "aac", Language: "eng", Channels: 2, Index: 1, IsDefault: true }] }],
  };
});
const jellyfin = http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  res.writeHead(200, { "Content-Type": "application/json" });
  const url = req.url;
  if (url.startsWith("/System/Info/Public")) return res.end(JSON.stringify({ ServerName: "lab", Version: "10.11.11", ProductName: "Jellyfin Server", Id: "lab" }));
  if (url.startsWith("/UserViews")) return res.end(JSON.stringify({ Items: [{ Id: "lib1", Name: "Movies", CollectionType: "movies" }], TotalRecordCount: 1 }));
  if (url.includes("IncludeItemTypes=Movie")) {
    const u = new URL(url, "http://x");
    const start = Number(u.searchParams.get("StartIndex") || 0);
    const limit = Number(u.searchParams.get("Limit") || films.length);
    return res.end(JSON.stringify({ Items: films.slice(start, start + limit), TotalRecordCount: films.length }));
  }
  res.end(JSON.stringify({ Items: [], TotalRecordCount: 0 }));
});
const types = { ".html": "text/html", ".js": "text/javascript", ".cjs": "text/javascript", ".css": "text/css", ".json": "application/json", ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".woff2": "font/woff2", ".m4a": "audio/mp4", ".mp3": "audio/mpeg" };
const files = http.createServer((req, res) => {
  const p = normalize(join(root, decodeURIComponent(req.url.split("?")[0]).replace(/^\/weather\//, "/public/weather/")));
  if (!p.startsWith(root) || !existsSync(p) || statSync(p).isDirectory()) { res.writeHead(404); return res.end(); }
  let body = readFileSync(p);
  if (p.endsWith("plex-tuner.html")) {
    if (process.env.NX_TUNER_HTML) body = readFileSync(process.env.NX_TUNER_HTML);
    body = body.toString().replace(/<script src="https:\/\/cdn\.jsdelivr\.net\/npm\/hls\.js[^>]*><\/script>/, "<script>window.Hls = { isSupported: () => false };</script>");
  }
  res.writeHead(200, { "Content-Type": types[extname(p)] || "application/octet-stream" });
  res.end(body);
});
await new Promise((r) => jellyfin.listen(0, "127.0.0.1", r));
await new Promise((r) => files.listen(0, "127.0.0.1", r));
const api = `http://127.0.0.1:${jellyfin.address().port}`;
const base = `http://127.0.0.1:${files.address().port}`;

let passed = 0;
const failures = [];
const check = (label, ok, detail = "") => { if (ok) passed += 1; else failures.push(`${label}${detail ? `: ${detail}` : ""}`); };
const browser = await chromium.launch({ headless: true });

const TORONTO = { name: "Toronto", region: "ON", cc: "CA", lat: 43.65, lon: -79.38, tz: "America/Toronto", kind: "city" };
const WEATHER_ID = 1030000;

/**
 * `seed` is extra localStorage set before the first load only. `wake` is the Wake Lock API the page gets: "ok" (a stub that counts),
 * "reject" (every request is refused), "none" (no API, as on plain http or an older TV browser). The stub also lets a test hide the
 * tab, taking back what is held as a browser does.
 */
async function openPage(width, height, { seed = {}, wake = "ok", mobile = false, dsf = 1, query = "" } = {}) {
  const ctx = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: dsf, ...(mobile ? { isMobile: true, hasTouch: true } : {}) });
  await ctx.route((u) => !u.hostname.match(/^(127\.0\.0\.1|localhost)$/), (route) => route.abort());
  await ctx.route(/\/api\/weather/, (route) => route.fulfill({ status: 200, contentType: "application/json", headers: { "access-control-allow-origin": "*" }, body: JSON.stringify(golden.met) }));
  await ctx.addInitScript(([url, extra, mode]) => {
    window.__wl = { requests: 0, released: 0, active: new Set(), mode };
    if (mode === "none") { try { Object.defineProperty(Navigator.prototype, "wakeLock", { configurable: true, get: () => undefined }); } catch (e) { /* none */ } }
    else {
      Object.defineProperty(navigator, "wakeLock", { configurable: true, value: {
        request: async (type) => {
          window.__wl.requests += 1;
          if (window.__wl.mode === "reject") throw new DOMException("not allowed", "NotAllowedError");
          const s = new EventTarget();
          s.type = type; s.released = false;
          s.release = async () => { if (s.released) return; s.released = true; window.__wl.active.delete(s); window.__wl.released += 1; s.dispatchEvent(new Event("release")); };
          window.__wl.active.add(s);
          return s;
        },
      } });
    }
    let vis = "visible";
    Object.defineProperty(document, "visibilityState", { configurable: true, get: () => vis });
    Object.defineProperty(document, "hidden", { configurable: true, get: () => vis === "hidden" });
    // A hidden tab: the browser takes back what a page holds, then the page hears visibilitychange.
    window.__setVisible = async (v) => {
      vis = v ? "visible" : "hidden";
      if (!v) for (const s of [...window.__wl.active]) await s.release();
      document.dispatchEvent(new Event("visibilitychange"));
    };
    if (location.pathname.endsWith("plex-tuner.html") && !sessionStorage.getItem("nx-seeded")) {
      sessionStorage.setItem("nx-seeded", "1");
      localStorage.setItem("plex90_saved_auth", JSON.stringify({ token: "t", serverUrl: url, serverName: "lab", backend: "jellyfin", jellyfinUserId: "u" }));
      for (const [k, v] of Object.entries(extra)) localStorage.setItem(k, v);
    }
  }, [api, seed, wake]);
  const page = await ctx.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(String(e).slice(0, 160)));
  await page.goto(`${base}/plex-tuner.html${query}`);
  await waitForGuide(page);
  return { ctx, page, errors };
}
async function waitForGuide(page) {
  await page.waitForFunction(() => localStorage.getItem("nostalgex_completed_initial_load") === "1" && typeof currentChannel !== "undefined" && currentChannel !== null, null, { timeout: 45000 }).catch(() => {});
  await page.waitForTimeout(800);
}
async function reload(page, query = "") {
  await page.goto(`${base}/plex-tuner.html${query}`);
  await waitForGuide(page);
}
const setLS = (page, k, v) => page.evaluate(([key, val]) => { if (val === null) localStorage.removeItem(key); else localStorage.setItem(key, val); }, [k, v]);
const state = (page) => page.evaluate(() => ({
  current: currentChannel,
  currentName: (CHANNELS.find((c) => c.id === currentChannel) || {}).name || null,
  libraryChannels: CHANNELS.filter((c) => c.enabled && !c.weather).map((c) => ({ id: c.id, name: c.name, number: chNum(c) })),
  remembered: localStorage.getItem("nostalgex_last_channel"),
  openLast: localStorage.getItem("nostalgex_open_last_channel"),
  openWeather: localStorage.getItem("nostalgex_open_on_weather"),
}));
const wl = (page) => page.evaluate(() => ({ requests: window.__wl.requests, released: window.__wl.released, held: window.__wl.active.size }));
const settle = (page, ms = 250) => page.waitForTimeout(ms);
// Settings > CHANNELS & BUNDLES > LOCAL WEATHER, as the channel card's button and the list row get there.
const openWeatherSettings = async (page) => {
  await page.evaluate(() => { showConfig(); switchConfigTab("bundles"); openChannelsPage("weather"); });
  await page.waitForTimeout(250);
};
const row = (page) => page.evaluate(() => {
  const b = document.getElementById("wx-open-toggle");
  const d = document.getElementById("wx-open-desc");
  const r = b.getBoundingClientRect();
  return { text: b.textContent, pressed: b.getAttribute("aria-pressed"), disabled: b.disabled, on: b.classList.contains("on"), desc: d.textContent, visible: b.offsetParent !== null && r.width > 0, inView: r.right <= innerWidth + 1 && r.left >= -1,
    title: b.closest(".cfg-row").querySelector(".cfg-row-title").textContent };
});

// ═══ 1. The row, at 1440, the TV browser's 960x540 at DPR 2, and a phone ═══
{
  const { ctx, page, errors } = await openPage(1440, 900, { seed: { nostalgex_weather_place: JSON.stringify(TORONTO) } });
  const s0 = await state(page);
  check("the stub library puts at least three channels on the air", s0.libraryChannels.length >= 3, String(s0.libraryChannels.length));
  check("a new browser never wrote the switch (the default is a default)", s0.openWeather === null, String(s0.openWeather));
  check("a new install, place set, switch never chosen: opens on a library channel, not the weather", s0.current !== WEATHER_ID && s0.libraryChannels.some((c) => c.id === s0.current));
  await openWeatherSettings(page);
  const r0 = await row(page);
  check("the row is on the LOCAL WEATHER page, titled Open on weather", /open on weather/i.test(r0.title), r0.title);
  check("it is OFF by default, available with a place set and the channel on", r0.text === "OFF" && r0.pressed === "false" && !r0.disabled && !r0.on, JSON.stringify(r0));
  check("its line is the Apple TV's", r0.desc === "Start on LOCAL WEATHER, channel 299, instead of the last channel", r0.desc);
  check("it sits directly under the place setting, as on the Apple TV (before the units)", await page.evaluate(() => {
    const p = document.getElementById("channels-page-weather");
    const rows = [...p.querySelectorAll(".cfg-row")];
    const at = (id) => rows.findIndex((x) => x.querySelector("#" + id));
    return at("wx-change-btn") >= 0 && at("wx-open-toggle") === at("wx-change-btn") + 1 && at("wx-units-chips") === at("wx-open-toggle") + 1;
  }));
  if (shots) await page.screenshot({ path: `${shots}/open-on-weather-row-off.png` });
  await page.click("#wx-open-toggle");
  const r1 = await row(page);
  check("pressing it turns it ON, saved as 1, aria-pressed follows", r1.text === "ON" && r1.pressed === "true" && r1.on && (await state(page)).openWeather === "1", JSON.stringify(r1));
  if (shots) await page.screenshot({ path: `${shots}/open-on-weather-row-on.png` });
  check("the arrow keys walk to the row (the whole row is the stop, as on the other settings)", await page.evaluate(() => { document.getElementById("wx-remove-btn").focus(); moveConfigFocus(1); const t = document.getElementById("wx-open-toggle"); return !!document.activeElement && (document.activeElement === t || document.activeElement.contains(t)); }));
  await page.evaluate(() => activateConfigRow(document.getElementById("wx-open-toggle").closest(".cfg-row")));
  check("Enter on the row presses its button (ON to OFF, saved as 0)", (await state(page)).openWeather === "0" && (await row(page)).text === "OFF");
  await page.evaluate(() => activateConfigRow(document.getElementById("wx-open-toggle").closest(".cfg-row")));
  await page.click("#wx-open-toggle");
  const r2 = await row(page);
  check("pressing it again turns it OFF, saved as 0 (a choice, not a default)", r2.text === "OFF" && r2.pressed === "false" && (await state(page)).openWeather === "0");
  await page.click("#wx-open-toggle");

  // Unavailable without the channel, and without a place; what was chosen stays.
  await page.click("#wx-channel-toggle");
  const r3 = await row(page);
  check("the weather channel switched off: the button says CHANNEL OFF, is unavailable, the line says why, and what was chosen is kept", r3.disabled && r3.text === "CHANNEL OFF" && !r3.on && r3.pressed === null && r3.desc === "Turn on Show the weather channel to start on channel 299" && (await state(page)).openWeather === "1", JSON.stringify(r3));
  await page.evaluate(() => document.getElementById("wx-open-toggle").click());
  check("a press on the unavailable row changes nothing", (await state(page)).openWeather === "1");
  await page.click("#wx-channel-toggle");
  check("the channel back on: the row is back, still ON", await row(page).then((r) => !r.disabled && r.on && r.text === "ON"));
  await page.click("#wx-remove-btn");
  const r4 = await row(page);
  check("no place: the button says NO LOCATION, is unavailable, the line says to set one, and what was chosen is kept", r4.disabled && r4.text === "NO LOCATION" && !r4.on && r4.desc === "Set a location to start on channel 299" && (await state(page)).openWeather === "1", JSON.stringify(r4));
  await page.evaluate(() => activateConfigRow(document.getElementById("wx-open-toggle").closest(".cfg-row")));
  check("Enter on an unavailable row does nothing", (await state(page)).openWeather === "1");
  await page.click("#wx-channel-toggle");
  check("channel off AND no place: the channel is named first, as on the Apple TV", (await row(page)).text === "CHANNEL OFF");
  await page.click("#wx-channel-toggle");
  check("no page errors", errors.length === 0, errors.join(" | "));
  await ctx.close();
}
for (const [label, w, h, opts] of [["960x540 at DPR 2 (a TV browser)", 960, 540, { dsf: 2 }], ["phone 390x844", 390, 844, { mobile: true, dsf: 2 }]]) {
  const { ctx, page, errors } = await openPage(w, h, { ...opts, seed: { nostalgex_weather_place: JSON.stringify(TORONTO) } });
  await openWeatherSettings(page);
  await page.locator("#wx-open-toggle").scrollIntoViewIfNeeded();
  const r = await row(page);
  check(`${label}: the row is visible and inside the window`, r.visible && r.inView, JSON.stringify(r));
  if (opts.mobile) await page.tap("#wx-open-toggle"); else await page.click("#wx-open-toggle");
  check(`${label}: a real press turns it ON and saves it`, (await state(page)).openWeather === "1" && (await row(page)).text === "ON");
  if (shots) await page.screenshot({ path: `${shots}/open-on-weather-${w}x${h}.png` });
  check(`${label}: no page errors`, errors.length === 0, errors.join(" | "));
  await ctx.close();
}

// ═══ 2. What opening the tuner does ═══
{
  // Seeded before the very first load (the scan path): on, place set.
  const { ctx, page, errors } = await openPage(1440, 900, { seed: { nostalgex_weather_place: JSON.stringify(TORONTO), nostalgex_open_on_weather: "1" } });
  let s = await state(page);
  check("first load with it on: opens on CH 299", s.current === WEATHER_ID && s.currentName === "LOCAL WEATHER", JSON.stringify({ c: s.current, n: s.currentName }));
  check("the weather canvas is up", await page.evaluate(() => document.getElementById("weather-screen").classList.contains("on")));
  check("the page's own tune did not become the remembered channel", s.remembered === null, String(s.remembered));

  // The viewer tunes a library channel: remembered. Then a reload: weather still wins.
  const b = s.libraryChannels[1];
  await page.evaluate((id) => tuneFromGuide(id), b.id);
  await settle(page);
  s = await state(page);
  check("the viewer tunes a library channel: it is the remembered one", s.current === b.id && /"id":/.test(s.remembered || "") && s.remembered.includes(b.name), String(s.remembered));
  await reload(page);
  s = await state(page);
  check("reload with it on and a last channel remembered: CH 299 wins over OPEN ON LAST CHANNEL", s.current === WEATHER_ID, JSON.stringify({ c: s.current }));
  check("opening on the weather did not replace the remembered channel", s.remembered && s.remembered.includes(b.name), String(s.remembered));
  check("the switch is still on after the reload", s.openWeather === "1");

  // OPEN ON LAST CHANNEL off does not matter.
  await setLS(page, "nostalgex_open_last_channel", "0");
  await reload(page);
  check("OPEN ON LAST CHANNEL off, weather on: still CH 299", (await state(page)).current === WEATHER_ID);
  await setLS(page, "nostalgex_open_last_channel", null);

  // A channel link opens its own channel.
  const link = s.libraryChannels[2];
  await reload(page, `?channel=${link.number}`);
  s = await state(page);
  check("a channel link (?channel=) still opens its own channel", s.current === link.id, JSON.stringify({ current: s.current, want: link.id }));
  check("the link did not turn the switch off", s.openWeather === "1");
  await reload(page, "?channel=299");
  check("a link to 299 opens CH 299", (await state(page)).current === WEATHER_ID);
  await reload(page);
  check("and the next visit without the link is back on CH 299", (await state(page)).current === WEATHER_ID);

  // Off: as before.
  await setLS(page, "nostalgex_open_on_weather", "0");
  await reload(page);
  s = await state(page);
  check("switched off: opens on the last channel, as it did", s.current === b.id, JSON.stringify({ c: s.current, want: b.id }));
  await setLS(page, "nostalgex_last_channel", null);
  await reload(page);
  s = await state(page);
  check("switched off, nothing remembered: opens on the first library channel", s.current === s.libraryChannels[0].id);
  check("switched off: opening does not write the switch", s.openWeather === "0");

  // On, but the channel is switched off in Settings: as usual.
  await setLS(page, "nostalgex_open_on_weather", "1");
  await setLS(page, "nostalgex_weather_channel", "0");
  await page.evaluate((b0) => localStorage.setItem("nostalgex_last_channel", JSON.stringify({ id: b0.id, name: b0.name })), b);
  await reload(page);
  s = await state(page);
  check("on, but the weather channel is off: opens as usual (the last channel), no CH 299 anywhere", s.current === b.id && !(await page.evaluate(() => CHANNELS.some((c) => c.weather))), JSON.stringify({ c: s.current }));
  await setLS(page, "nostalgex_weather_channel", null);
  await reload(page);
  check("the channel back on: the choice that was kept opens CH 299 again", (await state(page)).current === WEATHER_ID);

  // On, but no place: as usual.
  const saved = await page.evaluate(() => localStorage.getItem("nostalgex_weather_place"));
  await setLS(page, "nostalgex_weather_place", null);
  await reload(page);
  s = await state(page);
  check("on, but no place is set: opens as usual (the last channel)", s.current === b.id, JSON.stringify({ c: s.current }));
  await setLS(page, "nostalgex_weather_place", saved);
  await reload(page);
  check("the place back: CH 299 again", (await state(page)).current === WEATHER_ID);
  check("no page errors", errors.length === 0, errors.join(" | "));
  await ctx.close();
}

// ═══ 3. Keep the screen awake on CH 299 ═══
{
  const { ctx, page, errors } = await openPage(1440, 900, { seed: { nostalgex_weather_place: JSON.stringify(TORONTO) } });
  const lib = (await state(page)).libraryChannels;
  let w = await wl(page);
  check("a library channel playing: no wake lock is asked for", w.requests === 0 && w.held === 0, JSON.stringify(w));
  await page.evaluate((id) => tuneFromGuide(id), WEATHER_ID);
  await settle(page);
  w = await wl(page);
  check("tuning CH 299 holds one screen lock", w.requests === 1 && w.held === 1, JSON.stringify(w));
  await page.evaluate((id) => tuneFromGuide(id), lib[1].id);
  await settle(page);
  w = await wl(page);
  check("a channel change lets it go", w.held === 0 && w.released === 1, JSON.stringify(w));
  await page.evaluate((id) => tuneFromGuide(id), WEATHER_ID);
  await settle(page);
  w = await wl(page);
  check("tuning back takes a fresh one", w.requests === 2 && w.held === 1, JSON.stringify(w));
  await page.evaluate(() => window.__setVisible(false));
  await settle(page);
  w = await wl(page);
  check("a hidden tab: nothing is held", w.held === 0, JSON.stringify(w));
  check("a hidden tab does not ask again", w.requests === 2, JSON.stringify(w));
  await page.evaluate(() => window.__setVisible(true));
  await settle(page);
  w = await wl(page);
  check("visible again: it is taken again", w.held === 1 && w.requests === 3, JSON.stringify(w));
  await page.evaluate(() => expireSleepPlayback());
  await settle(page);
  w = await wl(page);
  check("the sleep timer ends playback: the lock goes", w.held === 0, JSON.stringify(w));
  await page.evaluate(() => window.__setVisible(false));
  await page.evaluate(() => window.__setVisible(true));
  await settle(page);
  check("after the sleep timer, a visible tab does not take it back", (await wl(page)).held === 0);
  await page.evaluate((id) => tuneFromGuide(id), WEATHER_ID);
  await settle(page);
  check("tuning CH 299 again after the sleep timer takes it", (await wl(page)).held === 1);
  await page.evaluate(() => wxToggleChannel());
  await settle(page);
  w = await wl(page);
  check("switching the weather channel off while it is on screen lets it go", w.held === 0, JSON.stringify(w));
  check("no page errors", errors.length === 0, errors.join(" | "));
  await ctx.close();
}
{
  // A browser that refuses: nothing breaks, the channel still plays.
  const { ctx, page, errors } = await openPage(1440, 900, { wake: "reject", seed: { nostalgex_weather_place: JSON.stringify(TORONTO), nostalgex_open_on_weather: "1" } });
  await settle(page, 600);
  const w = await wl(page);
  check("a refusing browser: it was asked, nothing is held", w.requests >= 1 && w.held === 0, JSON.stringify(w));
  check("a refusing browser: CH 299 is up and drawing", await page.evaluate(() => currentChannel === WXE.CHANNEL_ID && document.getElementById("weather-screen").classList.contains("on")));
  check("a refusing browser: no page errors", errors.length === 0, errors.join(" | "));
  await ctx.close();
}
{
  // No API at all (a plain-http Docker page, an older TV browser).
  const { ctx, page, errors } = await openPage(1440, 900, { wake: "none", seed: { nostalgex_weather_place: JSON.stringify(TORONTO), nostalgex_open_on_weather: "1" } });
  await settle(page, 600);
  check("no Wake Lock API in this browser (as the stub set it)", await page.evaluate(() => !navigator.wakeLock));
  check("no API: CH 299 is up and drawing", await page.evaluate(() => currentChannel === WXE.CHANNEL_ID && document.getElementById("weather-screen").classList.contains("on")));
  await page.evaluate(() => expireSleepPlayback());
  await page.evaluate(() => window.__setVisible(false));
  await page.evaluate(() => window.__setVisible(true));
  check("no API: sleep timer, hide and show all pass quietly", errors.length === 0, errors.join(" | "));
  await ctx.close();
}

// ═══ 4. GUIDE TIMEOUT treats CH 299 like a film ═══
{
  const { ctx, page, errors } = await openPage(1440, 900, { seed: { nostalgex_weather_place: JSON.stringify(TORONTO), nostalgex_open_on_weather: "1" } });
  const idle = () => page.evaluate(() => document.body.classList.contains("nx-idle"));
  check("CH 299 is up with the guide showing, GUIDE TIMEOUT at its 5 MIN default", await page.evaluate(() => currentChannel === WXE.CHANNEL_ID && guideVisible && guideTimeout === "5m"));
  await page.evaluate(() => { lastActivityAt = Date.now() - 4 * 60 * 1000; });
  await page.waitForTimeout(5500);
  check("4 minutes alone on CH 299: not yet", !(await idle()));
  await page.evaluate(() => { lastActivityAt = Date.now() - 301 * 1000; });
  await page.waitForTimeout(5500);
  check("5 minutes alone on CH 299: the picture alone, as over a film", await idle());
  check("the weather picture fills the window while the guide is away", await page.evaluate(() => { const r = document.getElementById("video-container").getBoundingClientRect(); return r.width >= innerWidth - 1 && r.height >= innerHeight - 1; }));
  if (shots) await page.screenshot({ path: `${shots}/guide-timeout-ch299.png` });
  await page.keyboard.press("ArrowDown");
  check("a key brings the guide back", !(await idle()));
  check("no page errors", errors.length === 0, errors.join(" | "));
  await ctx.close();
}

await browser.close();
jellyfin.closeAllConnections?.(); files.closeAllConnections?.(); jellyfin.close(); files.close();
if (failures.length) {
  console.error(`open on weather + screen awake (browser): ${failures.length} failed, ${passed} passed`);
  for (const f of failures) console.error("  FAIL " + f);
  process.exit(1);
}
console.log(`open on weather + screen awake (browser): ${passed} checks passed`);
