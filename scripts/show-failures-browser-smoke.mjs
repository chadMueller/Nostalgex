#!/usr/bin/env node
/**
 * A show whose episodes fail to load is a gap, not an empty show (I-162, GitHub #393).
 *
 * Before: the loader answered an empty list for a show whose episodes failed, the read ended whole, the guide was saved without the
 * show and said GUIDE READY with nothing missing. Now (Android's 7ca091ae, ported): a failed show is asked once more at the end of its
 * library (Plex two at a time, Jellyfin and Emby one at a time, after a pause) and its episodes go back where the show was; the pass
 * stops after 4 failures in a row; a show that fails twice is counted in the header (GUIDE READY: 36 TITLES, 2 SHOWS MISSING); a
 * refresh keeps the episodes the saved guide had of it; and a guide that lost shows is saved as one to read again, not as whole.
 *
 * The real plex-tuner.html, headless, against a Plex-shaped and a Jellyfin-shaped stub whose shows can fail. Each scenario is a fresh
 * browser context. Negative control: TUNER_ROOT=/path runs another checkout (origin/main), which must fail.
 *
 * A show that always fails does not keep the guide incomplete, or read again on every page load, for ever: after an incomplete save a page
 * load leaves the guide alone for an hour; a failed show keeps its saved episodes until it has failed 3 reads and 24 hours have passed
 * since the first (a fake clock), then it is dropped, counted missing, and the guide is saved as whole. A show deleted from the server
 * leaves the guide. A sign-out during the second pass stops it.
 *
 * Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable `playwright`.
 * Run: `npm run test:show-failures`. Headless only.
 */
import http from "node:http";
import { fileURLToPath } from "node:url";
import { readFileSync, existsSync, statSync } from "node:fs";
import { extname, join, normalize, resolve } from "node:path";

const { chromium } = await import(process.env.PLAYWRIGHT || "playwright");
const root = process.env.TUNER_ROOT ? resolve(process.env.TUNER_ROOT) : fileURLToPath(new URL("../", import.meta.url));

const EPISODES = 6;
const TICKS = (min) => min * 60 * 10_000_000;
const showIds = (n) => Array.from({ length: n }, (_, i) => i + 1);

// ── The servers ──────────────────────────────────────────────────────────────
let SHOWS = 8;
let plan = { always: new Set(), first: new Set(), zero: new Set() };   // show ids whose episodes fail every time / on the first ask only
const calls = {};                                      // show id -> how many times its episodes were asked for
let down = false;                                      // the server answers 500 to the list of shows (every read fails)
let embyShaped = false;                                // the stub answers as an Emby server (its public info)
let holdMs = 0;                                        // the list of shows is held this long before it is answered (a scan that is still running when the tab is closed)
let libZero = false;                                   // the list of shows says it holds shows and sends none
let viewsMode = null;                                  // how the list of libraries misbehaves: "json500", "nolist" (a 200 with no list), "empty"
let itemsMode = null;                                  // "series-nolist": the list of shows is a 200 with no list; "episodes-nolist": show 4's episodes are
let movies = 0;                                        // a second library, of movies: how many it holds (0: the server has the shows library only)
let moviesDown = false;                                // that library answers 500
let moviesHoldMs = 0;                                  // that library is held this long before it answers (a read that is cut short while it waits)
let docsLib = false;                                   // Jellyfin and Emby: a third library, of 3 documentaries
let moviesFailAt = 0;                                  // that library is paged and answers 500 from this start index on (some pages come, then it fails)
let longShow = null;                                    // Jellyfin and Emby: { id, episodes, failFrom }: one show that long, whose episode pages answer 500 from failFrom on (0: they all come)
let cutShow = 0;                                        // a show whose last episode was deleted on the server (0: none)
let stamp = null;                                      // Plex: the sections carry updatedAt/contentChangedAt (the change fingerprint), this value; null: they carry none
let sectionCalls = 0;                                  // how many times the list of libraries was asked for (the light check, on Plex)
let listings = 0;                                      // how many times the list of shows was asked for (a read got that far)
const asked = (id) => {
  calls[id] = (calls[id] || 0) + 1;
  if (plan.always.has(id)) return false;
  if (plan.first.has(id) && calls[id] === 1) return false;
  return true;
};

const plexEpisode = (show, i) => ({
  ratingKey: `${show}${String(i).padStart(2, "0")}`, title: `Episode ${i}`, summary: "", duration: 1320000, index: i, parentIndex: 1, type: "episode",
  addedAt: Math.floor(Date.now() / 1000),
  Media: [{ container: "mp4", videoResolution: "720", bitrate: 2000, videoCodec: "h264", audioCodec: "aac", Part: [{ key: `/library/parts/${show}${i}/file.mp4` }] }],
});
const plex = http.createServer(async (req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  const url = new URL(req.url, "http://x");
  res.setHeader("Content-Type", "application/json");
  if (url.pathname === "/identity") return res.end(JSON.stringify({ MediaContainer: { machineIdentifier: "lab-plex", version: "1.43.4" } }));
  if (url.pathname === "/library/sections/2/all") {
    if (moviesDown) { res.writeHead(500); return res.end("{}"); }
    if (moviesHoldMs) await new Promise((r) => setTimeout(r, moviesHoldMs));
    const list = Array.from({ length: movies }, (_, i) => ({ ratingKey: `m${i + 1}`, title: `Film ${i + 1}`, year: 1990 + i, duration: 5400000, type: "movie", addedAt: Math.floor(Date.now() / 1000), Genre: [{ tag: "Drama" }],
      Media: [{ container: "mp4", videoResolution: "720", bitrate: 2000, videoCodec: "h264", audioCodec: "aac", Part: [{ key: `/library/parts/m${i + 1}/file.mp4` }] }] }));
    return res.end(JSON.stringify({ MediaContainer: { size: list.length, totalSize: list.length, Metadata: list } }));
  }
  if (url.pathname === "/library/sections") { sectionCalls++; return res.end(JSON.stringify({ MediaContainer: { Directory: [{ key: "1", title: "Shows", type: "show", ...(stamp == null ? {} : { updatedAt: 50, contentChangedAt: stamp }) }, ...(movies ? [{ key: "2", title: "Movies", type: "movie" }] : [])] } })); }
  if (url.pathname === "/library/sections/1/all") {
    listings++; if (down) { res.writeHead(500); return res.end("{}"); }
    if (holdMs) await new Promise((r) => setTimeout(r, holdMs));
    if (libZero) return res.end(JSON.stringify({ MediaContainer: { size: 0, totalSize: SHOWS, Metadata: [] } }));
    const list = showIds(SHOWS).map((id) => ({ ratingKey: String(id), title: `Show ${id}`, year: 1990, type: "show", Genre: [{ tag: "Comedy" }], contentRating: "TV-PG", rating: 7 }));
    return res.end(JSON.stringify({ MediaContainer: { size: list.length, totalSize: list.length, Metadata: list } }));
  }
  const leaves = url.pathname.match(/^\/library\/metadata\/(\d+)\/allLeaves$/);
  if (leaves) {
    const id = Number(leaves[1]);
    const answer = asked(id);
    if (plan.zero.has(id)) return res.end(JSON.stringify({ MediaContainer: { size: 0, totalSize: EPISODES, Metadata: [] } }));   // reports its episodes and sends none
    if (!answer) { res.writeHead(500); return res.end("{}"); }
    const list = Array.from({ length: EPISODES - (id === cutShow ? 1 : 0) }, (_, i) => plexEpisode(id, i + 1));
    const start = Number(url.searchParams.get("X-Plex-Container-Start") || 0);
    const size = Number(url.searchParams.get("X-Plex-Container-Size") || list.length);
    return res.end(JSON.stringify({ MediaContainer: { size: list.slice(start, start + size).length, totalSize: list.length, Metadata: list.slice(start, start + size) } }));
  }
  res.end(JSON.stringify({ MediaContainer: { size: 0, Metadata: [] } }));
});

const jfEpisode = (show, i) => ({
  Id: `e${show}-${i}`, Name: `Episode ${i}`, Type: "Episode", ParentIndexNumber: 1, IndexNumber: i, RunTimeTicks: TICKS(22), Overview: "",
  DateCreated: "2024-01-01T00:00:00Z", SeasonId: `s${show}`, UserData: { PlayCount: 0 },
  MediaSources: [{ Id: `ms-${show}-${i}`, Container: "mp4", Bitrate: 4000000, RunTimeTicks: TICKS(22), SupportsDirectPlay: true,
    MediaStreams: [{ Type: "Video", Codec: "h264", Width: 1280, Height: 720, Index: 0 }, { Type: "Audio", Codec: "aac", Language: "eng", Channels: 2, Index: 1 }] }],
});
const jellyfin = http.createServer(async (req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  const u = new URL(req.url, "http://x");
  res.setHeader("Content-Type", "application/json");
  if (req.url.startsWith("/System/Info/Public")) return res.end(JSON.stringify(embyShaped ? { ServerName: "lab", Version: "4.10.1.0", Id: "lab", LocalAddresses: [] } : { ServerName: "lab", Version: "10.11.11", ProductName: "Jellyfin Server", Id: "lab" }));
  if ((u.pathname === "/UserViews" || /^\/Users\/[^/]+\/Views$/.test(u.pathname)) && viewsMode) {
    if (viewsMode === "json500") { res.writeHead(500); return res.end(JSON.stringify({ type: "x", title: "An error occurred", status: 500 })); }
    if (viewsMode === "nolist") return res.end("{}");
    if (viewsMode === "empty") return res.end(JSON.stringify({ Items: [], TotalRecordCount: 0 }));
  }
  if (u.pathname === "/UserViews" || /^\/Users\/[^/]+\/Views$/.test(u.pathname)) return res.end(JSON.stringify({ Items: [{ Id: "lib-tv", Name: "Shows", CollectionType: "tvshows" }, ...(movies ? [{ Id: "lib-mov", Name: "Movies", CollectionType: "movies" }] : []), ...(docsLib ? [{ Id: "lib-doc", Name: "Documentaries", CollectionType: "movies" }] : [])], TotalRecordCount: 1 + (movies ? 1 : 0) + (docsLib ? 1 : 0) }));
  if (u.pathname === "/Items") {
    const parent = u.searchParams.get("ParentId");
    const types = String(u.searchParams.get("IncludeItemTypes") || "").split(",");
    let list = [];
    if (parent === "lib-mov") {
      if (moviesDown) { res.writeHead(500); return res.end("{}"); }
      if (moviesHoldMs) await new Promise((r) => setTimeout(r, moviesHoldMs));
      list = Array.from({ length: movies }, (_, i) => ({ Id: `m${i + 1}`, Name: `Film ${i + 1}`, Type: "Movie", ProductionYear: 1990 + i, Genres: ["Drama"], OfficialRating: "PG", RunTimeTicks: TICKS(90), ProviderIds: {}, DateCreated: "2024-01-01T00:00:00Z",
        MediaSources: [{ Id: `m${i + 1}`, Container: "mp4", RunTimeTicks: TICKS(90), MediaStreams: [{ Type: "Video", Codec: "h264", Height: 720, Index: 0 }, { Type: "Audio", Codec: "aac", Index: 1 }] }] }));
      if (moviesFailAt) {
        const from = Number(u.searchParams.get("StartIndex") || 0);
        if (from >= moviesFailAt) { res.writeHead(500); return res.end("{}"); }
        return res.end(JSON.stringify({ Items: list.slice(from, from + Number(u.searchParams.get("Limit") || list.length)), TotalRecordCount: list.length }));
      }
      return res.end(JSON.stringify({ Items: list, TotalRecordCount: list.length }));
    }
    if (parent === "lib-doc") {
      list = [1, 2, 3].map((i) => ({ Id: `d${i}`, Name: `Documentary ${i}`, Type: "Movie", ProductionYear: 2001, Genres: ["Documentary"], OfficialRating: "PG", RunTimeTicks: TICKS(90), ProviderIds: {}, DateCreated: "2024-01-01T00:00:00Z",
        MediaSources: [{ Id: `d${i}`, Container: "mp4", RunTimeTicks: TICKS(90), MediaStreams: [{ Type: "Video", Codec: "h264", Height: 720, Index: 0 }, { Type: "Audio", Codec: "aac", Index: 1 }] }] }));
      return res.end(JSON.stringify({ Items: list, TotalRecordCount: list.length }));
    }
    if (parent === "lib-tv" && types.includes("Series") && itemsMode === "series-nolist") return res.end("{}");
    if (parent === "4" && types.includes("Episode") && itemsMode === "episodes-nolist") { calls[4] = (calls[4] || 0) + 1; return res.end("{}"); }
    if (parent === "lib-tv" && types.includes("Series")) {
      listings++; if (down) { res.writeHead(500); return res.end("{}"); }
      if (holdMs) await new Promise((r) => setTimeout(r, holdMs));
      if (libZero) return res.end(JSON.stringify({ Items: [], TotalRecordCount: SHOWS }));
      list = showIds(SHOWS).map((id) => ({ Id: String(id), Name: `Show ${id}`, Type: "Series", ProductionYear: 1990, Genres: ["Comedy"], Studios: [], ProviderIds: {}, OfficialRating: "TV-PG", CommunityRating: 7 }));
    } else if (types.includes("Episode")) {
      const id = Number(parent);
      const answer = asked(id);
      if (plan.zero.has(id)) return res.end(JSON.stringify({ Items: [], TotalRecordCount: EPISODES }));   // reports its episodes and sends none
      if (!answer) { res.writeHead(500); return res.end("{}"); }
      const long = longShow && longShow.id === id ? longShow : null;
      if (long && long.failFrom && Number(u.searchParams.get("StartIndex") || 0) >= long.failFrom) { res.writeHead(500); return res.end("{}"); }
      list = Array.from({ length: long ? long.episodes : EPISODES - (id === cutShow ? 1 : 0) }, (_, i) => jfEpisode(id, i + 1));
    }
    const start = Number(u.searchParams.get("StartIndex") || 0);
    const limit = Number(u.searchParams.get("Limit") || list.length || 1);
    return res.end(JSON.stringify({ Items: list.slice(start, start + limit), TotalRecordCount: list.length }));
  }
  res.end(JSON.stringify({ Items: [], TotalRecordCount: 0 }));
});

// A second Plex server (Plex with several servers): one library of 3 films. `second.down`: it answers 500 to the list of libraries;
// `second.nolist`: the list of libraries is a 200 with no list in it. `second.allfail`: the list works and the library itself answers 500.
const second = { down: false, nolist: false, allfail: false };
const third = { down: false, nolist: false, allfail: false };   // a third Plex server (the same shape): one library of 3 cartoons
const extraServer = (st, base, library, titleWord, machine) => http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  const url = new URL(req.url, "http://x");
  res.setHeader("Content-Type", "application/json");
  if (url.pathname === "/identity") return res.end(JSON.stringify({ MediaContainer: { machineIdentifier: machine, version: "1.43.4" } }));
  if (url.pathname === "/library/sections") {
    if (st.down) { res.writeHead(500); return res.end("{}"); }
    if (st.nolist) return res.end(JSON.stringify({ MediaContainer: {} }));
    return res.end(JSON.stringify({ MediaContainer: { size: 1, Directory: [{ key: "1", title: library, type: "movie" }] } }));
  }
  if (url.pathname === "/library/sections/1/all") {
    if (st.allfail) { res.writeHead(500); return res.end("{}"); }
    const films = [1, 2, 3].map((n) => ({ ratingKey: `${base}${n}`, title: `${titleWord} ${n}`, summary: "", year: 2001, duration: 5400000, type: "movie", addedAt: Math.floor(Date.now() / 1000), Genre: [{ tag: "Documentary" }],
      Media: [{ container: "mp4", videoResolution: "720", bitrate: 2000, videoCodec: "h264", audioCodec: "aac", Part: [{ key: `/library/parts/${base}${n}/file.mp4` }] }] }));
    return res.end(JSON.stringify({ MediaContainer: { size: films.length, totalSize: films.length, Metadata: films } }));
  }
  res.end(JSON.stringify({ MediaContainer: { size: 0 } }));
});
const plex2 = extraServer(second, 90, "Documentaries", "Documentary", "lab-plex-2");
const plex3 = extraServer(third, 95, "Cartoons", "Cartoon", "lab-plex-3");

const types = { ".html": "text/html", ".js": "text/javascript", ".cjs": "text/javascript", ".css": "text/css", ".json": "application/json", ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".woff2": "font/woff2" };
const files = http.createServer((req, res) => {
  const p = normalize(join(root, decodeURIComponent(req.url.split("?")[0])));
  if (!p.startsWith(root) || !existsSync(p) || statSync(p).isDirectory()) { res.writeHead(404); return res.end(); }
  let body = readFileSync(p);
  if (p.endsWith("plex-tuner.html")) body = body.toString().replace(/<script src="https:\/\/cdn\.jsdelivr\.net\/npm\/hls\.js[^>]*><\/script>/, "<script>window.Hls = { isSupported: () => false };</script>");
  res.writeHead(200, { "Content-Type": types[extname(p)] || "application/octet-stream" });
  res.end(body);
});
for (const s of [plex, plex2, plex3, jellyfin, files]) await new Promise((r) => s.listen(0, "127.0.0.1", r));
const apiOf = { plex: `http://127.0.0.1:${plex.address().port}`, plex2: `http://127.0.0.1:${plex2.address().port}`, plex3: `http://127.0.0.1:${plex3.address().port}`, jellyfin: `http://127.0.0.1:${jellyfin.address().port}` };
const base = `http://127.0.0.1:${files.address().port}`;

let passed = 0;
const failures = [];
const check = (label, ok, detail = "") => { if (ok) passed += 1; else failures.push(`${label}${detail ? `: ${detail}` : ""}`); };
const browser = await chromium.launch({ headless: true });

/** A fresh visit: the stub is set up as asked, the page loads, and the state is read once the guide is up. */
async function openGuide(kind, setup) {
  SHOWS = setup.shows || 8;
  plan = { always: new Set(setup.always || []), first: new Set(setup.first || []), zero: new Set(setup.zero || []) };
  for (const k of Object.keys(calls)) delete calls[k];
  down = false; movies = setup.movies || 0; docsLib = setup.docs === true; moviesDown = false; moviesFailAt = 0; longShow = setup.longShow || null; cutShow = 0; listings = 0; sectionCalls = 0; stamp = setup.stamp ?? null; viewsMode = null; itemsMode = null; holdMs = 0; libZero = false; embyShaped = kind === "emby"; second.down = setup.secondDown === true; second.nolist = false; second.allfail = false; third.down = false; third.nolist = false; third.allfail = false;
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  if (setup.clockAt) await ctx.clock.setFixedTime(setup.clockAt);   // a fake clock: Date.now() is what the test says, timers run
  await ctx.route((u) => !u.hostname.match(/^(127\.0\.0\.1|localhost)$/), (route) => route.abort());
  if (setup.noGapStorage) await ctx.addInitScript(() => {   // storage full or blocked for the gap counts only
    const set = Storage.prototype.setItem;
    Storage.prototype.setItem = function (k, v) { if (k === "nostalgex_scan_gaps") throw new DOMException("full", "QuotaExceededError"); return set.call(this, k, v); };
  });
  const auth = kind === "plex"
    ? { token: "t", serverUrl: apiOf.plex, serverName: "lab", backend: "plex", userToken: "t" }
    : { token: "t", serverUrl: apiOf.jellyfin, serverName: "lab", backend: kind, jellyfinUserId: "u" };
  const servers = setup.second ? [{ name: "lab", url: apiOf.plex, token: "t", connections: [{ uri: apiOf.plex }], machineIdentifier: "SRV-A" }, { name: "second", url: apiOf.plex2, token: "t", connections: [{ uri: apiOf.plex2 }], machineIdentifier: "SRV-B" }, ...(setup.third ? [{ name: "third", url: apiOf.plex3, token: "t", connections: [{ uri: apiOf.plex3 }], machineIdentifier: "SRV-C" }] : [])] : null;
  await ctx.addInitScript(([a, tried, two]) => {
    if (location.pathname.endsWith("plex-tuner.html") && !sessionStorage.getItem("nx-seeded")) {
      sessionStorage.setItem("nx-seeded", "1");
      if (two) sessionStorage.setItem("plex90_selected_servers", JSON.stringify(two));
      localStorage.setItem("plex90_saved_auth", JSON.stringify(a));
      if (tried) localStorage.setItem("nostalgex_library_read_tried", tried);
    }
  }, [auth, setup.tried ? setup.tried(auth.serverUrl) : null, servers]);
  const page = await ctx.newPage();
  const notices = [];
  page.on("console", (m) => { if (m.type() === "warning" || m.type() === "log") notices.push(m.text()); });
  await page.goto(`${base}/plex-tuner.html`);
  if (!setup.noWait) await settled(page);
  return { ctx, page, notices };
}
const settled = async (page, minItems = 1) => {
  await page.waitForFunction((n) => typeof allItemsCache !== "undefined" && allItemsCache.length >= n && document.getElementById("loading-library").style.display !== "flex", minItems, { timeout: 60000 }).catch(() => {});
  await page.waitForTimeout(600);
};
/** The GUIDE READY line while it shows (4 seconds after a read), or "". */
const readyLine = (page) => page.waitForFunction(() => {
  const el = document.getElementById("top-notice");
  return el && !el.hidden && /READY|MISSING/.test(el.textContent) ? el.textContent : false;
}, null, { timeout: 15000 }).then((h) => h.jsonValue()).catch(() => "");
/** What Settings says about the read (its full line, whatever the corner notice had room for). */
const settingsLine = (page) => page.evaluate(() => { const el = document.getElementById("cfg-load-status-title"); return el ? el.textContent : ""; });
/** The corner notice is one line in the room between the wordmark and the rail: the full words, or a shorter form with the same count. */
const noticeSays = (line, titles, missing) => [`GUIDE READY: ${titles} TITLES, ${missing}`, `READY: ${titles}, ${missing}`, missing].includes(line);
/** The same page, later: the clock moves, the page loads again. Waits for the read it starts, if any (the GUIDE READY line), else a few seconds. */
const visitAt = async (ctx, page, at, { reads }) => {
  await ctx.clock.setFixedTime(at);
  await page.reload();
  await settled(page);
  const line = reads ? await readyLine(page) : "";
  if (!reads) await page.waitForTimeout(4000);
  else await page.waitForTimeout(800);   // the save follows the notice by a moment
  if (process.env.DEBUG_STATE) console.log("visit", new Date(at).toISOString(), reads, JSON.stringify(await saved(page)), await page.evaluate(() => localStorage.getItem("nostalgex_scan_gaps")), "calls4", calls[4], "line", line);
  return line;
};
/** A page opened at `at`, the picture started (the video says so), and the time the 5 second wait and the idle moment need. */
// Fingerprint requests (Plex) are counted in the page: the stub cannot tell them from the library listing a page makes anyway.
let sigTotal = 0;
const sigs = async (page) => sigTotal + await page.evaluate(() => window.__sig || 0);
const openAt = async (ctx, page, at, { play = true, waitMs = 8000 } = {}) => {
  sigTotal = await sigs(page);
  await ctx.clock.setFixedTime(at);
  await page.reload();
  await settled(page);
  await page.evaluate(() => { window.__sig = 0; if (typeof plexLibrarySignature === "function") { const orig = plexLibrarySignature; plexLibrarySignature = function (...a) { window.__sig++; return orig.apply(this, a); }; } });
  if (play) await page.evaluate(() => document.getElementById("plex-video").dispatchEvent(new Event("playing")));
  await page.waitForTimeout(waitMs);
};
const guide = (page) => page.evaluate(() => allItemsCache.map((i) => `${i.showKey}:${i.ratingKey}`));
const saved = (page) => page.evaluate(async () => {
  const c = await NostalgexStorage.libraryCache.load().catch(() => null);
  return c ? { items: c.items.length, incomplete: c.incomplete === true } : null;
});
/** What the guide on screen and the saved guide hold of each library (by title): the second server's documentaries, the first's films, the third's cartoons. */
const held = (page) => page.evaluate(async () => {
  const c = await NostalgexStorage.libraryCache.load().catch(() => null);
  const n = (list, re) => list.filter((i) => re.test(i.title || "")).length;
  const sv = c ? c.items : [];
  return { screen: { all: allItemsCache.length, doc: n(allItemsCache, /^Documentary/), film: n(allItemsCache, /^Film/), cartoon: n(allItemsCache, /^Cartoon/) }, saved: { all: sv.length, doc: n(sv, /^Documentary/), film: n(sv, /^Film/), cartoon: n(sv, /^Cartoon/), incomplete: !!c && c.incomplete === true } };
});
/** The guide holds titles matching `re` (a read that was behind the page load has brought a library back), or the wait runs out. */
const waitFor = (page, re, ms = 20000) => page.waitForFunction((src) => allItemsCache.some((i) => new RegExp(src).test(i.title || "")), re.source, { timeout: ms }).catch(() => {});
const reread = (page) => page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }));
const total = (n) => n * EPISODES;
/** Episodes of the shows in the order the guide holds them: show 1's, then 2's, and so on. */
const inShowOrder = (list) => {
  const shows = list.map((x) => Number(x.split(":")[0]));
  return shows.every((s, i) => i === 0 || s >= shows[i - 1]);
};
const callsFor = (ids) => ids.reduce((n, id) => n + (calls[id] || 0), 0);

for (const kind of process.env.KIND ? [process.env.KIND] : ["plex", "jellyfin"]) {
  const name = kind === "plex" ? "Plex" : "Jellyfin";

  // 1. Healthy: nothing is asked twice, nothing is missing.
  {
    const { ctx, page } = await openGuide(kind, {});
    const line = await readyLine(page);
    check(`${name}: healthy: all 8 shows load`, (await guide(page)).length === total(8), String((await guide(page)).length));
    check(`${name}: healthy: GUIDE READY says nothing is missing`, line === "GUIDE READY: 48 TITLES", line);
    check(`${name}: healthy: no show is asked twice`, callsFor(showIds(8)) === 8, JSON.stringify(calls));
    check(`${name}: healthy: saved as whole`, JSON.stringify(await saved(page)) === JSON.stringify({ items: 48, incomplete: false }));
    await ctx.close();
  }

  // 2. A show that fails once is asked again at the end of its library and goes back where it was.
  {
    const { ctx, page } = await openGuide(kind, { first: [3] });
    const line = await readyLine(page);
    const list = await guide(page);
    check(`${name}: a show that failed once comes on the second try`, list.length === total(8), String(list.length));
    check(`${name}: it was asked exactly twice`, calls[3] === 2, String(calls[3]));
    check(`${name}: its episodes are back where the show was (show 3, between 2 and 4)`, inShowOrder(list), list.map((x) => x.split(":")[0]).join(""));
    check(`${name}: nothing is said to be missing`, line === "GUIDE READY: 48 TITLES", line);
    check(`${name}: saved as whole`, JSON.stringify(await saved(page)) === JSON.stringify({ items: 48, incomplete: false }));
    await ctx.close();
  }

  // 3. Two shows that always fail: the guide has the rest, says what is missing, and is saved to be read again.
  {
    const { ctx, page } = await openGuide(kind, { always: [2, 6] });
    const line = await readyLine(page);
    const list = await guide(page);
    check(`${name}: two failing shows: the other six load`, list.length === total(6), String(list.length));
    check(`${name}: each failing show was asked once more, and only once`, calls[2] === 2 && calls[6] === 2, JSON.stringify(calls));
    check(`${name}: the notice says 2 SHOWS MISSING`, noticeSays(line, 36, "2 SHOWS MISSING"), line);
    check(`${name}: Settings says GUIDE READY: 36 TITLES, 2 SHOWS MISSING`, (await settingsLine(page)) === "GUIDE READY: 36 TITLES, 2 SHOWS MISSING", await settingsLine(page));
    const keep = await saved(page);
    check(`${name}: saved, but not as whole`, keep && keep.items === 36 && keep.incomplete === true, JSON.stringify(keep));
    // The next visit restores it and reads it again behind it.
    const before = callsFor([2, 6]);
    await page.reload();
    await settled(page);
    await page.waitForTimeout(5000);
    check(`${name}: the next visit, inside the hour, does not read the failing shows again`, callsFor([2, 6]) === before, `${before} -> ${callsFor([2, 6])}`);
    await ctx.close();
  }

  // 4. A refresh that loses a show keeps what the saved guide had of it.
  {
    const { ctx, page } = await openGuide(kind, {});
    await readyLine(page);
    plan.always = new Set([5]);
    calls[5] = 0;
    await reread(page);
    const line = await readyLine(page);
    const list = await guide(page);
    check(`${name}: refresh with show 5 failing: the guide keeps its 48 titles`, list.length === total(8), String(list.length));
    check(`${name}: show 5's saved episodes are in place`, list.filter((x) => x.startsWith("5:")).length === EPISODES && inShowOrder(list));
    check(`${name}: the saved copy is not smaller`, (await saved(page)).items === 48, JSON.stringify(await saved(page)));
    check(`${name}: what the saved guide had is not counted as missing`, line === "GUIDE READY: 48 TITLES", line);
    check(`${name}: but it is not saved as whole`, (await saved(page)).incomplete === true);
    await ctx.close();
  }

  // 5. The second pass stops after 4 failures in a row.
  {
    const dead = showIds(10);
    const { ctx, page } = await openGuide(kind, { shows: 12, always: dead });
    const line = await readyLine(page);
    const list = await guide(page);
    check(`${name}: 10 of 12 failing: the 2 that load are in the guide`, list.length === total(2), String(list.length));
    check(`${name}: the first pass asked all 10, the second only 4`, callsFor(dead) === 14, `${callsFor(dead)}`);
    check(`${name}: the notice says 10 SHOWS MISSING`, noticeSays(line, 12, "10 SHOWS MISSING"), line);
    check(`${name}: Settings says GUIDE READY: 12 TITLES, 10 SHOWS MISSING`, (await settingsLine(page)) === "GUIDE READY: 12 TITLES, 10 SHOWS MISSING", await settingsLine(page));
    await ctx.close();
  }

  // 6. A show that always fails: page loads inside the hour read nothing again.
  {
    const { ctx, page } = await openGuide(kind, { always: [2] });
    await readyLine(page);
    check(`${name}: always failing: the first read asked it twice (first try, second pass)`, calls[2] === 2, String(calls[2]));
    for (let n = 1; n <= 3; n++) { await page.reload(); await settled(page); await page.waitForTimeout(3500); }
    check(`${name}: always failing: three page loads in the hour ask the server for it no more`, calls[2] === 2, String(calls[2]));
    check(`${name}: always failing: the page loads still show the guide`, (await guide(page)).length === total(7), String((await guide(page)).length));
    await ctx.close();
  }

  // 7. A show that fails 3 reads and 24 hours is given up on (a fake clock). It keeps its saved episodes until then. Also for a show that
  // says it has episodes and sends none (15): that is a failed read too, not a finished show with none, so it is not accepted as whole
  // the second time it comes the same way.
  for (const mode of ["fails", "zero"]) {
    const how = mode === "zero" ? "zero of N: " : "";
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0 });
    await readyLine(page);
    check(`${name}: ${how}cap: healthy read, 48 titles, saved as whole`, (await guide(page)).length === total(8) && JSON.stringify(await saved(page)) === JSON.stringify({ items: 48, incomplete: false }));
    if (mode === "zero") plan.zero = new Set([4]); else plan.always = new Set([4]);
    calls[4] = 0;
    // 25 hours on: the saved guide is old, so the page reads again: read 1 of the failing show.
    let line = await visitAt(ctx, page, T0 + 25 * H, { reads: true });
    check(`${name}: ${how}cap: read 1: the guide keeps show 4's saved episodes`, (await guide(page)).length === total(8), String((await guide(page)).length));
    check(`${name}: ${how}cap: read 1: saved as incomplete`, (await saved(page)).incomplete === true);
    const asked1 = calls[4];
    // A page load 20 minutes later reads nothing: the guide is not an hour old.
    await visitAt(ctx, page, T0 + 25 * H + 20 * 60000, { reads: false });
    check(`${name}: ${how}cap: a page load 20 minutes later asks the server for nothing`, calls[4] === asked1, `${asked1} -> ${calls[4]}`);
    // An hour after read 1: read 2. Two hours: read 3. Neither is 24 hours from the first failure.
    await visitAt(ctx, page, T0 + 26 * H, { reads: true });
    line = await visitAt(ctx, page, T0 + 27 * H, { reads: true });
    check(`${name}: ${how}cap: read 3, an hour apart each: still kept, not given up on`, (await guide(page)).length === total(8) && (await saved(page)).incomplete === true, `${(await guide(page)).length}`);
    // 24 hours after the first failure and past read 3: read 4 gives up on it.
    line = await visitAt(ctx, page, T0 + 49 * H, { reads: true });
    check(`${name}: ${how}cap: given up on: its saved episodes are out of the guide`, (await guide(page)).length === total(7), String((await guide(page)).length));
    check(`${name}: ${how}cap: given up on: counted missing in the header`, noticeSays(line, 42, "1 SHOW MISSING"), line);
    check(`${name}: ${how}cap: given up on: saved as whole, so the normal schedule applies`, JSON.stringify(await saved(page)) === JSON.stringify({ items: 42, incomplete: false }), JSON.stringify(await saved(page)));
    const asked = calls[4];
    await visitAt(ctx, page, T0 + 49 * H + 30 * 60000, { reads: false });
    check(`${name}: ${how}cap: and the next page load reads nothing`, calls[4] === asked, `${asked} -> ${calls[4]}`);
    // A manual refresh reads right away, the cap or not.
    await page.evaluate(() => { tbRefresh(); });
    await page.waitForTimeout(6000);
    check(`${name}: ${how}cap: REFRESH asks again at once`, calls[4] > asked, `${asked} -> ${calls[4]}`);
    await ctx.close();
  }

  // 7a2. A library switched between two slices of the channel build: the build of the old choice stops, saves nothing, and leaves no pool
  // holding what was switched off. (The build is slowed so the switch lands mid-build.)
  {
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0);
    const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5 });
    await readyLine(page);
    check(`${name}: switch between slices: the films are in the first guide`, (await held(page)).screen.film === 5);
    await page.evaluate(async () => { await refreshLibraryRows(); });
    await page.evaluate(() => { const SF = NostalgexSlicedFilter; window.__make = SF.makeSlicer; SF.makeSlicer = (o) => window.__make({ ...o, sliceMs: 0, yieldFn: () => new Promise((r) => setTimeout(r, 100)) }); });
    await page.evaluate(() => { window.__read = fetchLibraryFromServer({ background: true, buildAllChannels: true }).catch(() => {}); });
    await page.waitForFunction(() => NostalgexLibraryLoad.state.channelBuildIndex >= 2, null, { timeout: 30000 });
    await page.evaluate(() => { NostalgexSlicedFilter.makeSlicer = window.__make; const sec = knownLibrarySections.find((s) => /^movies/i.test(s.title)); toggleLibrarySection(sec); });
    await page.waitForFunction(() => rescanRunning === false, null, { timeout: 60000 });
    await page.waitForTimeout(1500);
    const h = await held(page);
    check(`${name}: switch between slices: the guide and the saved guide have no films`, h.screen.film === 0 && h.saved.film === 0 && h.saved.all === total(8), JSON.stringify(h));
    const pools = await page.evaluate(() => CHANNELS.every((ch) => (ch.itemPool || []).every((it) => !/^Film/.test(it.title || ""))));
    check(`${name}: switch between slices: no channel pool holds a film`, pools === true, String(pools));
    await ctx.close();
  }

  // 7b. A show that never loads: an hour on from each failed read the guide is read again, but only until the show has had its 3 failed reads.
  // After the third, nothing reads (the open tab's hourly retry and its 6 hour check, a page load) until the 24 hour point of the first failure,
  // where the show is given up on. Before, the open tab read the whole library every hour for the day.
  {
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0 });
    await readyLine(page);
    plan.always = new Set([4]); calls[4] = 0;
    await visitAt(ctx, page, T0 + 25 * H, { reads: true });   // failed read 1
    await visitAt(ctx, page, T0 + 26 * H, { reads: true });   // failed read 2
    await visitAt(ctx, page, T0 + 27 * H, { reads: true });   // failed read 3
    const l0 = listings;
    for (const h of [28, 30, 34, 40, 48]) { await ctx.clock.setFixedTime(T0 + h * H); await page.evaluate(() => refreshLibraryIfChanged()); await page.waitForTimeout(1500); }
    check(`${name}: a show with 3 failed reads: the open tab's checks (1, 3, 7, 13 and 21 hours on) make no read`, listings === l0, `${l0} -> ${listings}`);
    await visitAt(ctx, page, T0 + 36 * H, { reads: false });
    check(`${name}: a show with 3 failed reads: a page load 9 hours on makes no read either`, listings === l0, `${l0} -> ${listings}`);
    await visitAt(ctx, page, T0 + 49 * H, { reads: true });
    check(`${name}: a show with 3 failed reads: at the 24 hour point it is given up on and the guide is saved whole`, (await guide(page)).length === total(7) && JSON.stringify(await saved(page)) === JSON.stringify({ items: 42, incomplete: false }), `${(await guide(page)).length} ${JSON.stringify(await saved(page))}`);
    await ctx.close();
  }

  // 7c. A read time in the future (the clock was set back since) counts as 0: it holds nothing off.
  {
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0 });
    await readyLine(page);
    const url = await page.evaluate(() => plexServerUrl);
    await page.evaluate(([at, u]) => { localStorage.setItem("nostalgex_library_read_tried", `${at}|${u}`); localStorage.setItem("nostalgex_library_checked", `${at}|${u}`); }, [T0 + 400 * H, url]);
    listings = 0;
    await visitAt(ctx, page, T0 + 25 * H, { reads: false });
    check(`${name}: a read tried "in the future" does not hold a 25 hour old guide's read off`, listings >= 1, String(listings));
    await ctx.close();
  }

  // 8. A show deleted from the server leaves the guide (it did not fail: it is not there).
  {
    const { ctx, page } = await openGuide(kind, {});
    await readyLine(page);
    SHOWS = 7;
    await reread(page);
    const line = await readyLine(page);
    const list = await guide(page);
    check(`${name}: a deleted show leaves the guide`, list.length === total(7) && !list.some((x) => x.startsWith("8:")), String(list.length));
    check(`${name}: a deleted show is not counted missing`, line === "GUIDE READY: 42 TITLES", line);
    check(`${name}: saved as whole`, JSON.stringify(await saved(page)) === JSON.stringify({ items: 42, incomplete: false }));
    await ctx.close();
  }

  // 9. A sign-out during the second pass stops it: the failed show is not asked again, and nothing is saved or remembered.
  {
    SHOWS = 8;
    const { ctx, page } = await openGuide(kind, { always: [3], clockAt: Date.UTC(2026, 11, 29, 9, 0, 0), noWait: true });
    await page.waitForFunction(() => true);
    for (let i = 0; i < 100 && !(calls[3] >= 1); i++) await new Promise((r) => setTimeout(r, 50));
    await page.evaluate(() => signOut());
    await page.waitForTimeout(5000);
    check(`${name}: sign-out in the second pass: the failed show was not asked again`, calls[3] === 1, String(calls[3]));
    check(`${name}: sign-out in the second pass: nothing is remembered of the failure`, (await page.evaluate(() => localStorage.getItem("nostalgex_scan_gaps"))) === null);
    check(`${name}: sign-out in the second pass: no guide was saved`, (await saved(page)) === null, JSON.stringify(await saved(page)));
    await ctx.close();
  }

  // 10. A newer read overtakes an older one in its second pass: the older does not ask for the failed show again.
  {
    const { ctx, page } = await openGuide(kind, { always: [3], noWait: true });
    for (let i = 0; i < 200 && !(calls[3] >= 1); i++) await new Promise((r) => setTimeout(r, 25));
    // The first read is in or near its 2 second pause. A newer read starts: it asks the show twice (first try, second pass).
    const newer = page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false })).catch(() => {});
    await newer;
    await page.waitForTimeout(3500);
    check(`${name}: a newer read overtaking the first: the failed show is asked once by the first read and twice by the newer, no more`, calls[3] === 3, String(calls[3]));
    await ctx.close();
  }

  // 11. Where the count cannot be saved (storage full or blocked), a failed show is given up on at once: no re-reading for ever.
  {
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0, noGapStorage: true });
    await readyLine(page);
    plan.always = new Set([4]);
    const line = await visitAt(ctx, page, T0 + 25 * H, { reads: true });
    check(`${name}: no storage for the count: the failed show is given up on at once, counted missing`, (await guide(page)).length === total(7) && noticeSays(line, 42, "1 SHOW MISSING"), `${(await guide(page)).length} ${line}`);
    check(`${name}: no storage for the count: saved as whole, so a page load does not read again`, JSON.stringify(await saved(page)) === JSON.stringify({ items: 42, incomplete: false }), JSON.stringify(await saved(page)));
    await ctx.close();
  }

  // 12. A restored guide with gaps, over an hour old, whose new reads all fail: a page load waits an hour from the last try.
  {
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0, always: [2] });
    await readyLine(page);
    check(`${name}: a guide with a gap is saved as incomplete`, (await saved(page)).incomplete === true);
    down = true;                                           // from now on every read fails (the list of shows answers 500)
    listings = 0;
    await visitAt(ctx, page, T0 + 2 * H, { reads: false });   // 2 hours on: the saved guide is old enough, a read is tried and fails
    check(`${name}: an old guide with a gap: a page load tries a read`, listings >= 1, String(listings));
    const tried = listings;
    check(`${name}: and the guide is still there`, (await guide(page)).length === total(7), String((await guide(page)).length));
    await visitAt(ctx, page, T0 + 2 * H + 15 * 60000, { reads: false });
    check(`${name}: 15 minutes later, a page load does not try again (an hour from the last try)`, listings === tried, `${tried} -> ${listings}`);
    await visitAt(ctx, page, T0 + 3 * H + 5 * 60000, { reads: false });
    check(`${name}: an hour after the last try, a page load tries again`, listings > tried, `${tried} -> ${listings}`);
    // A manual refresh reads at once, whatever was tried.
    down = false;
    const before = listings;
    await page.evaluate(() => { tbRefresh(); });
    await page.waitForTimeout(5000);
    check(`${name}: REFRESH reads at once`, listings > before, `${before} -> ${listings}`);
    await ctx.close();
  }
  // 14. A saved guide past its 24 hours is read again by a page load, but not when a read was tried in the last hour (it failed: it saves nothing, so
  //     the guide's age never moves and every page load would start another full read). REFRESH reads at once, and a try on another server counts for nothing.
  {
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0 });
    await readyLine(page);
    down = true;                                           // from now on every read fails
    listings = 0;
    await visitAt(ctx, page, T0 + 25 * H, { reads: false });
    check(`${name}: past 24 hours: a page load tries a read`, listings >= 1, String(listings));
    const tried = listings;
    // The page showed the old guide and the read failed: the saved guide keeps the date it was read, so it is still a day old for the next load.
    const savedAt = () => page.evaluate(async () => { const c = await NostalgexStorage.libraryCache.load().catch(() => null); return c ? c.ts : null; });
    check(`${name}: past 24 hours: the saved guide keeps the date it was read on`, (await savedAt()) === T0, String(await savedAt()));
    check(`${name}: past 24 hours: the saved guide is on screen while it fails`, (await guide(page)).length === total(8), String((await guide(page)).length));
    await visitAt(ctx, page, T0 + 25 * H + 10 * 60000, { reads: false });
    check(`${name}: past 24 hours, a read tried 10 minutes ago: a page load shows the saved guide and does not read`, listings === tried && (await guide(page)).length === total(8), `${tried} -> ${listings}, ${(await guide(page)).length}`);
    await visitAt(ctx, page, T0 + 26 * H + 5 * 60000, { reads: false });
    check(`${name}: past 24 hours, an hour after the last try: a page load reads again`, listings > tried, `${tried} -> ${listings}`);
    const before = listings;
    await visitAt(ctx, page, T0 + 26 * H + 20 * 60000, { reads: false });
    check(`${name}: past 24 hours: and after the second try the saved guide still has its date`, (await savedAt()) === T0, String(await savedAt()));
    check(`${name}: and 15 minutes after that, it does not`, listings === before, `${before} -> ${listings}`);
    await page.evaluate(() => { tbRefresh(); });
    await page.waitForTimeout(5000);
    check(`${name}: REFRESH reads at once, whatever was tried`, listings > before, `${before} -> ${listings}`);
    await ctx.close();
  }
  {
    // 19. A library that never answers: kept as it was for 3 reads and 24 hours, then counted missing and the read saved whole (Apple TV, Roku).
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5 });
    await readyLine(page);
    const whole = total(8) + 5;
    check(`${name}: lost library: both libraries are in the first read`, (await guide(page)).length === whole, String((await guide(page)).length));
    moviesDown = true;
    const at = async (t) => { await ctx.clock.setFixedTime(t); await page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {})); await page.waitForTimeout(1500); };
    const state = () => page.evaluate(() => ({ screen: allItemsCache.length, gaps: Object.keys(JSON.parse(localStorage.getItem("nostalgex_scan_gaps") || "{}")).length }));
    const savedItems = async () => (await saved(page))?.items;
    for (const [label, t] of [["first", T0 + 1 * H], ["second", T0 + 3 * H], ["third, but not 24 hours yet", T0 + 5 * H]]) {
      await at(t);
      const st = await state();
      check(`${name}: lost library: ${label} failed read: the guide on screen is as it was`, st.screen === whole, String(st.screen));
      check(`${name}: lost library: ${label} failed read: the saved guide is as it was`, (await savedItems()) === whole, String(await savedItems()));
      check(`${name}: lost library: ${label} failed read: the library is counted`, st.gaps === 1, String(st.gaps));
    }
    await at(T0 + 26 * H);
    const st = await state();
    check(`${name}: lost library: past 3 reads and 24 hours: the read is saved without the library`, st.screen === total(8) && (await savedItems()) === total(8), `${st.screen}, ${await savedItems()}`);
    check(`${name}: lost library: and it is saved whole, not as a guide to read again behind`, (await saved(page))?.incomplete === false);
    const line = await readyLine(page);
    check(`${name}: lost library: the header says 1 LIBRARY MISSING`, noticeSays(line, total(8), "1 LIBRARY MISSING") || /1 LIBRARY MISSING/.test(await settingsLine(page)), `${line} / ${await settingsLine(page)}`);
    // No more full reads from page loads: the guide was saved a moment ago.
    listings = 0;
    await visitAt(ctx, page, T0 + 28 * H, { reads: false });
    check(`${name}: lost library: a page load after it makes no read`, listings === 0, String(listings));
    // The library answers again: it is back, and the count is gone.
    moviesDown = false;
    await at(T0 + 29 * H);
    const back = await state();
    check(`${name}: lost library: answering again, it is back in the guide`, back.screen === whole && (await savedItems()) === whole, `${back.screen}, ${await savedItems()}`);
    check(`${name}: lost library: and the count is cleared`, back.gaps === 0, String(back.gaps));
    await ctx.close();
  }
  {
    // 22. A scan that is cut short, with a guide on screen, keeps that guide, on screen and saved (the rule on every platform; the Apple TV had it wrong).
    // (a) A RESCAN is a background read: it has no STOP WAITING and no stall watch, so nothing can cut it short, and the guide is whole all along.
    // (b) A read the viewer asked for with the loading screen up over a guide (a library switched in Settings) can be stopped: it keeps the guide.
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0);
    const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5 });
    await readyLine(page);
    const whole = total(8) + 5;
    moviesHoldMs = 5000;
    const rescan = page.evaluate(() => rescanLibrary({ cause: "rescan" }).then(() => "ok", (e) => String(e && e.message)));
    await page.waitForTimeout(1800);
    const during = (await guide(page)).length;
    await page.evaluate(() => stopWaitingForScan());
    await rescan;
    await page.waitForTimeout(1200);
    check(`${name}: cut short: a RESCAN's guide is whole while its second library is waited for`, during === whole, String(during));
    check(`${name}: cut short: STOP WAITING does nothing to a RESCAN, it ends whole`, (await guide(page)).length === whole && (await saved(page))?.items === whole, `${(await guide(page)).length}, ${JSON.stringify(await saved(page))}`);
    moviesHoldMs = 6000;
    const stopped = page.evaluate(() => fetchLibraryFromServer({ cause: "switch" }).then(() => "ok", (e) => String(e && e.message)));
    await page.waitForTimeout(2000);
    await page.evaluate(() => stopWaitingForScan());
    const outcome = await stopped;
    await page.waitForTimeout(1500);
    const afterStop = (await guide(page)).length;
    check(`${name}: cut short: a read stopped with STOP WAITING over a guide keeps the guide on screen`, afterStop === whole, `${afterStop} (${outcome})`);
    check(`${name}: cut short: and its saved copy`, (await saved(page))?.items === whole, JSON.stringify(await saved(page)));
    check(`${name}: cut short: and the loading screen is gone`, await page.evaluate(() => document.getElementById("loading-library").style.display !== "flex"));
    await ctx.close();
  }
  {
    // 23. The longest header line with MISSING fits: the full words, a shorter form, or the missing words alone (phone width, 960x540).
    const { ctx, page } = await openGuide(kind, { clockAt: Date.UTC(2026, 11, 29, 9, 0, 0) });
    await readyLine(page);
    for (const [label, w, h] of [["phone", 390, 844], ["960x540", 960, 540]]) {
      await page.setViewportSize({ width: w, height: h });
      for (const ready of [{ titles: 2015, shows: 114 }, { titles: 123456, shows: 1234, libraries: 12 }, { titles: 123456, shows: 1234, libraries: 12, servers: 2 }]) {
        await page.evaluate((r) => NostalgexLibraryLoad.finish(r), ready);
        await page.waitForTimeout(250);
        const seen = await page.evaluate(() => {
          const el = [document.getElementById("top-notice"), document.getElementById("m-top-notice")].find((e) => e && !e.hidden && e.offsetParent !== null);
          return el ? { text: el.textContent, scroll: el.scrollWidth, client: el.clientWidth } : null;
        });
        check(`${name}: header at ${label}: ${JSON.stringify(ready)} is shown with MISSING and not cut`, !!seen && /MISSING/.test(seen.text) && seen.scroll <= seen.client + 1, JSON.stringify(seen));
      }
    }
    await ctx.close();
  }
  if (kind !== "plex") {
    // 21. A library that sent some pages and then failed: its pages are in the guide, so at the cap it is not called missing (Apple TV, Roku).
    // Until then it is read again like any lost library, and the guide on screen and its saved copy stay as they were.
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 450 });
    await readyLine(page);
    const whole = total(8) + 450;
    check(`${name}: partial library: the first read holds both libraries`, (await guide(page)).length === whole, String((await guide(page)).length));
    moviesFailAt = 200;
    const at = async (t) => { await ctx.clock.setFixedTime(t); await page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {})); await page.waitForTimeout(1500); };
    const savedItems = async () => (await saved(page))?.items;
    for (const [label, t] of [["first", T0 + 1 * H], ["second", T0 + 3 * H], ["third, but not 24 hours yet", T0 + 5 * H]]) {
      await at(t);
      const n = (await guide(page)).length;
      check(`${name}: partial library: ${label} failed read: the guide on screen and its saved copy are as they were`, n === whole && (await savedItems()) === whole, `${n}, ${await savedItems()}`);
    }
    await at(T0 + 26 * H);
    const kept = total(8) + 200;
    check(`${name}: partial library: at the cap the read is saved with the pages that came (200 of the library)`, (await guide(page)).length === kept && (await savedItems()) === kept, `${(await guide(page)).length}, ${await savedItems()}`);
    const line = await readyLine(page);
    check(`${name}: partial library: and the header does not call it missing`, /GUIDE READY: 248 TITLES/.test(line) && !/MISSING/.test(line) && !/MISSING/.test(await settingsLine(page)), `${line} / ${await settingsLine(page)}`);
    moviesFailAt = 0;
    await at(T0 + 29 * H);
    check(`${name}: partial library: answering again, the whole library is back`, (await guide(page)).length === whole && (await savedItems()) === whole, `${(await guide(page)).length}, ${await savedItems()}`);
    await ctx.close();
  }
  {
    // 27. A library switched off in Settings whose read fails: the saved guide stays (it was cleared first, and the next load with the server off
    // was an error screen), the page opens on it, and the first read that works takes the library out. The choice mark covers it all the way.
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0);
    const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5 });
    await readyLine(page);
    const whole = total(8) + 5;
    const mark = () => page.evaluate(() => localStorage.getItem("nostalgex_library_choice_pending"));
    await page.evaluate(async () => { await refreshLibraryRows(); });
    down = true;
    await page.evaluate(() => { const sec = knownLibrarySections.find((s) => /movie/i.test(s.title)); toggleLibrarySection(sec); });
    await page.waitForTimeout(3000);
    check(`${name}: library switched off, its read fails: the guide on screen is as it was`, (await guide(page)).length === whole, String((await guide(page)).length));
    check(`${name}: library switched off, its read fails: the saved guide is still there`, (await saved(page))?.items === whole, JSON.stringify(await saved(page)));
    check(`${name}: library switched off, its read fails: the choice is marked as not matched`, /\|0$/.test((await mark()) || ""), String(await mark()));
    await page.reload();
    await settled(page);
    const open = await page.evaluate(() => ({ guide: guideVisible === true || document.querySelector("#grid-body .grid-row") !== null, loading: document.getElementById("loading-library").style.display === "flex" }));
    check(`${name}: library switched off, server down: the next page load opens on the saved guide, not an error screen`, (await guide(page)).length === whole && open.guide && !open.loading, `${(await guide(page)).length}, ${JSON.stringify(open)}`);
    down = false;
    // The page load's read failed (the mark is now tried): the hourly limit holds even with the server back, then the next load reads.
    listings = 0;
    await visitAt(ctx, page, T0 + 20 * 60000, { reads: false });
    check(`${name}: library switched off, server back: a page load 20 minutes after the failed try makes no read`, listings === 0 && (await guide(page)).length === whole, `${listings}, ${(await guide(page)).length}`);
    await visitAt(ctx, page, T0 + 2 * 3600 * 1000, { reads: true });
    check(`${name}: library switched off, server back: the first read that works takes the library out`, (await guide(page)).length === total(8) && (await saved(page))?.items === total(8), `${(await guide(page)).length}, ${JSON.stringify(await saved(page))}`);
    check(`${name}: and the mark is cleared`, (await mark()) === null, String(await mark()));
    await ctx.close();
  }
  if (kind !== "plex") {
    // 28j. Jellyfin and Emby: a library switched off while another library fails: the read saves its own guide, short of the failing library,
    // and the switched-off library is on neither the screen nor the saved guide, right after, on a reload and past the hour.
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5, docs: true });
    await readyLine(page);
    const mark = () => page.evaluate(() => localStorage.getItem("nostalgex_library_choice_pending"));
    check(`${name}: switch with a library failing: all three libraries are in the first read`, (await guide(page)).length === total(8) + 5 + 3, String((await guide(page)).length));
    await page.evaluate(async () => { await refreshLibraryRows(); });
    moviesDown = true;
    await page.evaluate(() => { const sec = knownLibrarySections.find((s) => /documentar/i.test(s.title)); toggleLibrarySection(sec); });
    await page.waitForTimeout(3500);
    let h = await held(page);
    check(`${name}: switch with a library failing: right after: no documentaries on screen or saved, short of the failing library, not whole`, h.screen.doc === 0 && h.saved.doc === 0 && h.saved.all === total(8) && h.saved.incomplete === true, JSON.stringify(h));
    check(`${name}: switch with a library failing: that read saved its own guide, so the mark is cleared`, (await mark()) === null, String(await mark()));
    await visitAt(ctx, page, T0 + 10 * 60000, { reads: false });
    h = await held(page);
    check(`${name}: switch with a library failing: a reload within the hour`, h.screen.doc === 0 && h.saved.doc === 0 && h.screen.all === total(8), JSON.stringify(h));
    moviesDown = false;
    await visitAt(ctx, page, T0 + 2 * H, { reads: false });
    await waitFor(page, /^Film/);
    await page.waitForTimeout(1500);
    h = await held(page);
    check(`${name}: switch with a library failing: past the hour the failing library comes back, whole, the documentaries still out`, h.saved.film === 5 && h.saved.incomplete === false && h.screen.doc === 0 && h.saved.doc === 0, JSON.stringify(h));
    await ctx.close();
  }
  if (kind === "plex") {
    // 20. Plex with two servers, one of which does not answer (the list of its libraries fails): counted like a lost library, kept as it was for 3
    // reads and 24 hours, then saved without it and "1 SERVER MISSING" (Android, Apple TV, Roku). Its libraries are not counted as well,
    // also when the list of libraries works and every library of the server fails (`allfail`): the server only.
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    for (const how of ["down", "nolist", "allfail"]) {
      const { ctx, page } = await openGuide(kind, { clockAt: T0, second: true });
      await readyLine(page);
      const whole = total(8) + 3;
      check(`${name}: lost server (${how}): both servers are in the first read`, (await guide(page)).length === whole, String((await guide(page)).length));
      second[how] = true;
      const at = async (t) => { await ctx.clock.setFixedTime(t); await page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {})); await page.waitForTimeout(1500); };
      const state = () => page.evaluate(() => { const g = JSON.parse(localStorage.getItem("nostalgex_scan_gaps") || "{}"); return { screen: allItemsCache.length, srv: Object.keys(g).filter((k) => k.startsWith("srv|")).length, other: Object.keys(g).filter((k) => !k.startsWith("srv|")).length }; });
      const savedItems = async () => (await saved(page))?.items;
      for (const [label, t] of [["first", T0 + 1 * H], ["second", T0 + 3 * H], ["third, but not 24 hours yet", T0 + 5 * H]]) {
        await at(t);
        const st = await state();
        check(`${name}: lost server (${how}): ${label} failed read: the guide on screen is as it was`, st.screen === whole, String(st.screen));
        check(`${name}: lost server (${how}): ${label} failed read: the saved guide is as it was`, (await savedItems()) === whole, String(await savedItems()));
        check(`${name}: lost server (${how}): ${label} failed read: the server is counted, and nothing else`, st.srv === 1 && st.other === 0, JSON.stringify(st));
      }
      await at(T0 + 26 * H);
      const st = await state();
      check(`${name}: lost server (${how}): past 3 reads and 24 hours: the read is saved without the server`, st.screen === total(8) && (await savedItems()) === total(8), `${st.screen}, ${await savedItems()}`);
      check(`${name}: lost server (${how}): and it is saved whole`, (await saved(page))?.incomplete === false);
      const line = await readyLine(page);
      check(`${name}: lost server (${how}): the header says 1 SERVER MISSING, not a library`, (noticeSays(line, total(8), "1 SERVER MISSING") || /1 SERVER MISSING/.test(await settingsLine(page))) && !/LIBRAR/.test(line), `${line} / ${await settingsLine(page)}`);
      listings = 0;
      await visitAt(ctx, page, T0 + 28 * H, { reads: false });
      check(`${name}: lost server (${how}): a page load after it makes no read`, listings === 0, String(listings));
      second[how] = false;
      await at(T0 + 29 * H);
      const back = await state();
      check(`${name}: lost server (${how}): answering again, it is back in the guide`, back.screen === whole && (await savedItems()) === whole, `${back.screen}, ${await savedItems()}`);
      check(`${name}: lost server (${how}): and the count is cleared`, back.srv === 0, String(back.srv));
      await ctx.close();
    }
    {
      // A first read with the second server down: what the first server has is on screen, and it is not saved (the next visit reads again).
      const { ctx, page } = await openGuide(kind, { clockAt: T0, second: true, secondDown: true, noWait: true });
      await settled(page);
      const items = (await guide(page)).length;
      check(`${name}: lost server: a first read shows the other server's titles`, items === total(8), String(items));
      check(`${name}: lost server: and does not save them as the whole library`, (await saved(page)) === null, JSON.stringify(await saved(page)));
      await ctx.close();
    }
    {
      // 24. A server switched off in Settings, and the read that follows is stopped (STOP WAITING): the guide on screen is kept (it still holds
      // the server's titles), and the library choice is remembered as not matched yet. The next page load reads straight away (the read that was
      // stopped counts as a try, the hourly limit does not hold it back) and the server is gone after that one read. Web titles carry no
      // library id, so they cannot be filtered out; a read is the only way. The mark survives the reload and is cleared by a read that finishes.
      const T0 = Date.UTC(2026, 11, 29, 9, 0, 0);
      const { ctx, page } = await openGuide(kind, { clockAt: T0, second: true, movies: 5 });
      await readyLine(page);
      const whole = total(8) + 5 + 3, mine = total(8) + 5;
      check(`${name}: server switched off, read stopped: both servers are in the guide to begin with`, (await guide(page)).length === whole, String((await guide(page)).length));
      moviesHoldMs = 6000;
      const mark = () => page.evaluate(() => localStorage.getItem("nostalgex_library_choice_pending"));
      const stopped = page.evaluate(() => { discoveredServers = JSON.parse(JSON.stringify(selectedServers)); return toggleServerInSettings("SRV-B", "second").then(() => "ok", (e) => String(e && e.message)); });
      await page.waitForTimeout(2000);
      check(`${name}: server switched off, read stopped: the choice is remembered as not matched yet`, /\|0$/.test((await mark()) || ""), String(await mark()));
      await page.evaluate(() => stopWaitingForScan());
      await stopped;
      await page.waitForTimeout(1500);
      check(`${name}: server switched off, read stopped: the guide on screen is kept`, (await guide(page)).length === whole, String((await guide(page)).length));
      check(`${name}: server switched off, read stopped: the mark is still there`, /\|0$/.test((await mark()) || ""), String(await mark()));
      moviesHoldMs = 0; listings = 0;
      await page.reload();
      await settled(page);
      await page.waitForTimeout(800);
      check(`${name}: server switched off, read stopped: the next page load reads at once (well inside the hour) and the server is gone`, listings >= 1 && (await guide(page)).length === mine, `${listings} reads, ${(await guide(page)).length}`);
      check(`${name}: server switched off, read stopped: and the mark is cleared by the read that finished`, (await mark()) === null, String(await mark()));
      await page.waitForTimeout(1200);
      check(`${name}: server switched off, read stopped: the saved guide is the new choice`, (await saved(page))?.items === mine, JSON.stringify(await saved(page)));
      await ctx.close();
    }
    {
      // 26. A server that was down long enough to be given up on and then comes back: the next check reads and the server returns. The check's
      // fingerprint is taken from the libraries' list, which a server that is down does not answer (null), so the one stored from before the outage
      // would have matched again and the check would have found nothing changed, leaving the server out until the 24 hour cap.
      const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
      const { ctx, page } = await openGuide(kind, { clockAt: T0, second: true });
      await readyLine(page);
      const whole = total(8) + 3;
      const check1 = async (t) => { await ctx.clock.setFixedTime(t); await page.evaluate(() => refreshLibraryIfChanged()); await page.waitForTimeout(2500); };
      const stored = () => page.evaluate(() => localStorage.getItem("nostalgex_library_signature"));
      // The fingerprint of the libraries' list: one value while the servers answer, none while one is down (a server that is down answers nothing).
      await page.evaluate(() => { window.__fpDown = false; plexLibrarySignature = async () => (window.__fpDown ? null : "fp-1"); });
      await check1(T0 + 7 * H);
      check(`${name}: server back after a give-up: a check with both servers up stores the library's fingerprint`, !!(await stored()), String(await stored()));
      second.down = true;
      await page.evaluate(() => { window.__fpDown = true; });
      for (const k of [14, 21, 28]) await check1(T0 + k * H);
      check(`${name}: server back after a give-up: while it is tried, the guide on screen is whole`, (await guide(page)).length === whole, String((await guide(page)).length));
      await check1(T0 + 40 * H);
      check(`${name}: server back after a give-up: given up on, the guide is saved without it`, (await guide(page)).length === total(8) && (await saved(page))?.items === total(8), `${(await guide(page)).length}, ${JSON.stringify(await saved(page))}`);
      check(`${name}: server back after a give-up: and no fingerprint is kept (the read left a server out)`, (await stored()) === null, String(await stored()));
      second.down = false;
      await page.evaluate(() => { window.__fpDown = false; });
      await check1(T0 + 47 * H);
      check(`${name}: server back after a give-up: the next check reads and the server is back in the guide`, (await guide(page)).length === whole && (await saved(page))?.items === whole, `${(await guide(page)).length}, ${JSON.stringify(await saved(page))}`);
      check(`${name}: server back after a give-up: and the fingerprint is kept again`, !!(await stored()), String(await stored()));
      await ctx.close();
    }
    for (const recover of [true, false]) {
      // 28. A library switched off while another library fails (still being tried). Once a read has finished with the new choice, a guide
      // that holds what was switched off is never shown or restored again: the read saves its own guide, short of the failing library (marked
      // incomplete, read again every hour), and the failing library's titles come back when it answers, or it is given up on at the cap.
      const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
      const tag = recover ? "answers again" : "never answers";
      const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5, second: true });
      await readyLine(page);
      const whole = total(8) + 5 + 3;
      const mark = () => page.evaluate(() => localStorage.getItem("nostalgex_library_choice_pending"));
      check(`${name}: switch with a library failing (${tag}): all three libraries are in the first read`, (await guide(page)).length === whole, String((await guide(page)).length));
      await page.evaluate(async () => { await refreshLibraryRows(); });
      moviesDown = true;
      await page.evaluate(() => { const sec = knownLibrarySections.find((s) => /documentar/i.test(s.title)); toggleLibrarySection(sec); });
      await page.waitForTimeout(3500);
      let h = await held(page);
      check(`${name}: switch with a library failing (${tag}): right after: the guide and the saved guide have no documentaries`, h.screen.doc === 0 && h.saved.doc === 0, JSON.stringify(h));
      check(`${name}: switch with a library failing (${tag}): the saved guide is the new choice, short of the failing library, and not whole`, h.saved.all === total(8) && h.saved.film === 0 && h.saved.incomplete === true, JSON.stringify(h));
      check(`${name}: switch with a library failing (${tag}): that read saved its own guide, so the mark is cleared`, (await mark()) === null, String(await mark()));
      await visitAt(ctx, page, T0 + 10 * 60000, { reads: false });
      h = await held(page);
      check(`${name}: switch with a library failing (${tag}): a reload within the hour opens on the new guide`, h.screen.doc === 0 && h.saved.doc === 0 && h.screen.all === total(8), JSON.stringify(h));
      listings = 0;
      await visitAt(ctx, page, T0 + 2 * H, { reads: false });
      h = await held(page);
      check(`${name}: switch with a library failing (${tag}): a reload past the hour reads again, and the documentaries stay out`, listings >= 1 && h.screen.doc === 0 && h.saved.doc === 0, `${listings}, ${JSON.stringify(h)}`);
      await visitAt(ctx, page, T0 + 4 * H, { reads: false });
      h = await held(page);
      check(`${name}: switch with a library failing (${tag}): and a reload after that`, h.screen.doc === 0 && h.saved.doc === 0, JSON.stringify(h));
      if (recover) {
        // A whole library that failed is retried hourly, not held for the 24 hour point: an open tab's check an hour after the third failed read reads.
        const l5 = listings;
        await ctx.clock.setFixedTime(T0 + 5 * H + 10 * 60000);
        await page.evaluate(() => refreshLibraryIfChanged());
        await page.waitForTimeout(2500);
        check(`${name}: switch with a library failing (${tag}): after its third failed read the open tab's check an hour on still reads (a library is not held for 24 hours)`, listings > l5, `${l5} -> ${listings}`);
        moviesDown = false;
        await visitAt(ctx, page, T0 + 7 * H, { reads: false });   // the check an hour after the third failed read was at 5 h 10 min: the next retry is due at 6 h 10 min
        await waitFor(page, /^Film/);
        await page.waitForTimeout(1500);
        h = await held(page);
        check(`${name}: switch with a library failing (${tag}): the failing library's titles come back, saved whole, the documentaries still out`, h.screen.film === 5 && h.saved.film === 5 && h.saved.incomplete === false && h.screen.doc === 0 && h.saved.doc === 0 && h.saved.all === total(8) + 5, JSON.stringify(h));
      } else {
        await visitAt(ctx, page, T0 + 26 * H, { reads: false });
        h = await held(page);
        check(`${name}: switch with a library failing (${tag}): at the cap the guide is saved whole without it, the documentaries still out`, h.saved.all === total(8) && h.saved.incomplete === false && h.screen.doc === 0 && h.saved.doc === 0, JSON.stringify(h));
        listings = 0;
        await visitAt(ctx, page, T0 + 28 * H, { reads: false });
        check(`${name}: switch with a library failing (${tag}): a reload after that makes no read`, listings === 0, String(listings));
      }
      await ctx.close();
    }
    {
      // 28a. The same for a server switched off while another server is down: the guide never holds the switched-off server's titles.
      const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
      const { ctx, page } = await openGuide(kind, { clockAt: T0, second: true, third: true });
      await readyLine(page);
      const whole = total(8) + 3 + 3;
      check(`${name}: server switched off, another server down: all three servers are in the first read`, (await guide(page)).length === whole, String((await guide(page)).length));
      const mark = () => page.evaluate(() => localStorage.getItem("nostalgex_library_choice_pending"));
      third.down = true;
      await page.evaluate(() => { discoveredServers = JSON.parse(JSON.stringify(selectedServers)); return toggleServerInSettings("SRV-B", "second"); });
      await page.waitForTimeout(3500);
      let h = await held(page);
      check(`${name}: server switched off, another server down: right after: no titles of the switched-off server on screen or saved`, h.screen.doc === 0 && h.saved.doc === 0 && h.saved.all === total(8) && h.saved.incomplete === true, JSON.stringify(h));
      check(`${name}: server switched off, another server down: that read saved its own guide, so the mark is cleared`, (await mark()) === null, String(await mark()));
      await visitAt(ctx, page, T0 + 10 * 60000, { reads: false });
      h = await held(page);
      check(`${name}: server switched off, another server down: a reload within the hour`, h.screen.doc === 0 && h.saved.doc === 0, JSON.stringify(h));
      await visitAt(ctx, page, T0 + 2 * H, { reads: false });
      h = await held(page);
      check(`${name}: server switched off, another server down: past the hour`, h.screen.doc === 0 && h.saved.doc === 0, JSON.stringify(h));
      third.down = false;
      await visitAt(ctx, page, T0 + 4 * H, { reads: false });
      await waitFor(page, /^Cartoon/);
      await page.waitForTimeout(1500);
      h = await held(page);
      check(`${name}: server switched off, another server down: the server that was down answers: its titles come back, the switched-off one's do not`, h.screen.cartoon === 3 && h.saved.cartoon === 3 && h.screen.doc === 0 && h.saved.doc === 0 && h.saved.incomplete === false, JSON.stringify(h));
      await ctx.close();
    }
    {
      // 28b. A switch read that fails completely keeps the guide and the mark; the page load that follows gets a part: the part is shown and saved.
      const T0 = Date.UTC(2026, 11, 29, 9, 0, 0);
      const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5, second: true });
      await readyLine(page);
      const whole = total(8) + 5 + 3;
      const mark = () => page.evaluate(() => localStorage.getItem("nostalgex_library_choice_pending"));
      await page.evaluate(async () => { await refreshLibraryRows(); });
      down = true; moviesDown = true;
      await page.evaluate(() => { const sec = knownLibrarySections.find((s) => /documentar/i.test(s.title)); toggleLibrarySection(sec); });
      await page.waitForTimeout(3500);
      let h = await held(page);
      check(`${name}: switch read fails completely: the guide and the saved guide are as they were, and the choice is still marked`, h.screen.all === whole && h.saved.all === whole && /\|0$/.test((await mark()) || ""), `${JSON.stringify(h)} ${await mark()}`);
      down = false;   // the shows answer again, the films still do not
      await visitAt(ctx, page, T0 + 60000, { reads: false });
      h = await held(page);
      check(`${name}: switch read fails completely: the page load that gets a part shows it, and it is saved (no documentaries)`, h.screen.all === total(8) && h.screen.doc === 0 && h.saved.all === total(8) && h.saved.doc === 0 && h.saved.incomplete === true, JSON.stringify(h));
      check(`${name}: switch read fails completely: and the mark is cleared by it`, (await mark()) === null, String(await mark()));
      await ctx.close();
    }
    {
      // 28c. A library switched ON while another library fails: the new library is in the guide and saved, short of the failing one.
      const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
      const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5, second: true });
      await readyLine(page);
      await page.evaluate(async () => { await refreshLibraryRows(); });
      const flip = () => page.evaluate(() => { const sec = knownLibrarySections.find((s) => /documentar/i.test(s.title)); toggleLibrarySection(sec); });
      await flip();   // off, everything answers
      await page.waitForTimeout(3000);
      let h = await held(page);
      check(`${name}: library switched on with another failing: first switched off with everything answering: no documentaries, whole`, h.screen.doc === 0 && h.saved.doc === 0 && h.saved.incomplete === false && h.saved.all === total(8) + 5, JSON.stringify(h));
      moviesDown = true;
      await flip();   // on, the films fail
      await page.waitForTimeout(3500);
      h = await held(page);
      check(`${name}: library switched on with another failing: the new library is in the guide and saved, short of the failing one`, h.screen.doc === 3 && h.saved.doc === 3 && h.saved.film === 0 && h.saved.incomplete === true, JSON.stringify(h));
      moviesDown = false;
      await visitAt(ctx, page, T0 + 2 * H, { reads: false });
      await waitFor(page, /^Film/);
      await page.waitForTimeout(1500);
      h = await held(page);
      check(`${name}: library switched on with another failing: the failing library comes back, whole`, h.saved.doc === 3 && h.saved.film === 5 && h.saved.incomplete === false, JSON.stringify(h));
      await ctx.close();
    }
    {
      // 28d. Control: no switch, so no mark. One library fails on a background read: the whole saved guide stays.
      const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
      const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5, second: true });
      await readyLine(page);
      const whole = total(8) + 5 + 3;
      moviesDown = true;
      await ctx.clock.setFixedTime(T0 + 7 * H);
      await page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {}));
      await page.waitForTimeout(2500);
      const h = await held(page);
      check(`${name}: no switch, a library fails on a background read: the whole guide stays, on screen and saved`, h.screen.all === whole && h.saved.all === whole && h.saved.incomplete === false && h.saved.film === 5, JSON.stringify(h));
      await ctx.close();
    }
    for (const marked of [false, true]) {
      // 28e. The 6 hour check reads in the background without a cause, so it follows the same rule: with the choice mark set a failing library
      // does not keep the guide as it was (the saved guide is the new choice, short of it, and the mark is cleared); without a mark it does.
      const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
      const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5, second: true });
      await readyLine(page);
      const whole = total(8) + 5 + 3;
      const mark = () => page.evaluate(() => localStorage.getItem("nostalgex_library_choice_pending"));
      moviesDown = true;
      if (marked) await page.evaluate(() => { localStorage.setItem("nostalgex_library_choice_pending", `${Date.now()}|0`); });
      await ctx.clock.setFixedTime(T0 + 7 * H);
      await page.evaluate(() => refreshLibraryIfChanged());
      await page.waitForTimeout(3000);
      const h = await held(page);
      if (marked) {
        check(`${name}: daily check with the choice mark: the guide on screen and the saved guide are the new read, short of the failing library`, h.screen.all === whole - 5 && h.saved.all === whole - 5 && h.saved.incomplete === true && h.saved.film === 0, JSON.stringify(h));
        check(`${name}: daily check with the choice mark: and the mark is cleared`, (await mark()) === null, String(await mark()));
        // The saved guide is incomplete now: the open tab's check tries the failing library again an hour on, not 6 hours on.
        moviesDown = false; listings = 0;
        await ctx.clock.setFixedTime(T0 + 7 * H + 30 * 60000);
        await page.evaluate(() => refreshLibraryIfChanged());
        await page.waitForTimeout(1500);
        check(`${name}: daily check, saved guide incomplete: 30 minutes on, the open tab's check makes no read`, listings === 0, String(listings));
        await ctx.clock.setFixedTime(T0 + 7 * H + 70 * 60000);
        await page.evaluate(() => refreshLibraryIfChanged());
        await page.waitForTimeout(3000);
        const back = await held(page);
        check(`${name}: daily check, saved guide incomplete: an hour on, the open tab's check reads again and the failing library is back, whole`, listings >= 1 && back.saved.film === 5 && back.saved.incomplete === false, `${listings}, ${JSON.stringify(back)}`);
      } else {
        check(`${name}: daily check without a mark: a library that fails keeps the whole guide, on screen and saved`, h.screen.all === whole && h.saved.all === whole && h.saved.incomplete === false, JSON.stringify(h));
      }
      await ctx.close();
    }
    {
      // 26b. The fingerprint when the read that gives up on a server is a RESCAN or a page load, not the 6 hour check: the saved guide has no
      // server, so the fingerprint of the library list kept from before must go too, or the check finds the list unchanged when the server is back.
      const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
      const { ctx, page } = await openGuide(kind, { clockAt: T0, second: true });
      await readyLine(page);
      const whole = total(8) + 3;
      const stored = () => page.evaluate(() => localStorage.getItem("nostalgex_library_signature"));
      await page.evaluate(() => { plexLibrarySignature = async () => "fp-1"; localStorage.setItem("nostalgex_library_signature", "fp-1"); });
      second.down = true;
      const rescanAt = async (t) => { await ctx.clock.setFixedTime(t); await page.evaluate(() => rescanLibrary()); await page.waitForTimeout(800); };
      for (const k of [14, 21, 28]) await rescanAt(T0 + k * H);
      await rescanAt(T0 + 40 * H);
      check(`${name}: fingerprint after a RESCAN gave up on a server: the saved guide is without it`, (await saved(page))?.items === total(8), JSON.stringify(await saved(page)));
      check(`${name}: fingerprint after a RESCAN gave up on a server: no fingerprint is kept`, (await stored()) === null, String(await stored()));
      second.down = false;
      await ctx.clock.setFixedTime(T0 + 47 * H);
      await page.evaluate(() => refreshLibraryIfChanged());
      await page.waitForTimeout(2500);
      check(`${name}: fingerprint after a RESCAN gave up on a server: the next check reads and the server is back`, (await guide(page)).length === whole && (await saved(page))?.items === whole, `${(await guide(page)).length}, ${JSON.stringify(await saved(page))}`);
      await ctx.close();
    }
    {
      // 29. A read that was stopped did not ask about every library: the ones it never reached keep their failure count (a library that fails for
      // good would otherwise start again at one, and never reach the cap, while stopped reads keep coming).
      const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
      const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5 });
      await readyLine(page);
      moviesDown = true;
      const at = async (t) => { await ctx.clock.setFixedTime(t); await page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {})); await page.waitForTimeout(1500); };
      await at(T0 + 1 * H);
      await at(T0 + 3 * H);
      const counted = await page.evaluate(() => localStorage.getItem("nostalgex_scan_gaps"));
      check(`${name}: stopped read: the failing library is counted by the reads that asked about it`, !!counted && Object.keys(JSON.parse(counted)).length === 1 && JSON.parse(counted)[Object.keys(JSON.parse(counted))[0]].n === 2, String(counted));
      await page.evaluate(async () => { await settleScanGaps([], newScanGaps({}), [], { isCurrent: () => true }, { abandoned: true }); });
      check(`${name}: stopped read: that never reached the library, so its count is kept`, (await page.evaluate(() => localStorage.getItem("nostalgex_scan_gaps"))) === counted, String(await page.evaluate(() => localStorage.getItem("nostalgex_scan_gaps"))));
      await page.evaluate(async () => { await settleScanGaps([], newScanGaps({}), [], { isCurrent: () => true }, { abandoned: false }); });
      check(`${name}: stopped read: (control) a read that asked and found it answering forgets the count`, (await page.evaluate(() => localStorage.getItem("nostalgex_scan_gaps"))) === null, String(await page.evaluate(() => localStorage.getItem("nostalgex_scan_gaps"))));
      await ctx.close();
    }
  }
  {
    // 25. The mark that says the guide does not match the library choice yet: a page load and the next check read at once, once. A read that
    // fails too is not repeated by every page load (the hourly limit takes over), and a read that finishes clears it.
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0 });
    await readyLine(page);
    const whole = total(8);
    const probe = () => page.evaluate(async () => ({ owed: libraryChoiceOwed(), mark: libraryChoiceMark(), cache: !!(await loadLibraryCache()), due: (() => { const LR = NostalgexLibraryRefresh; return LR.isDue(Date.now() / 1000, lastLibraryLoadAt / 1000, libraryCheckedAt(plexServerUrl) / 1000); })() }));
    const before = await probe();
    check(`${name}: choice mark: no mark, the saved guide is restored`, !before.owed && before.mark === "" && before.cache, JSON.stringify(before));
    await page.evaluate(([at]) => { localStorage.setItem("nostalgex_library_read_tried", `${at}|${plexServerUrl}`); noteLibraryChoiceChanged(); }, [T0 - 60000]);
    const owed = await probe();
    check(`${name}: choice mark: marked, with a read tried a minute ago: the saved guide is not used (a page load reads)`, owed.owed && !owed.cache, JSON.stringify(owed));
    // A read for the check (no cause) picks it up: the mark turns to tried, the hourly limit holds again if that read fails.
    down = true; listings = 0;
    await page.evaluate(() => refreshLibraryIfChanged());
    await page.waitForTimeout(1200);
    const afterFail = await probe();
    check(`${name}: choice mark: the check read at once, and it was the one try`, listings >= 1 && !afterFail.owed && /\|1$/.test(afterFail.mark), JSON.stringify({ listings, ...afterFail }));
    check(`${name}: choice mark: the read failed: the saved guide is used again (no read on every page load)`, afterFail.cache, JSON.stringify(afterFail));
    // The hourly limit holds for page loads and open tabs together: nothing before the hour, one try after it, and the saved guide is what shows.
    listings = 0;
    await visitAt(ctx, page, T0 + 20 * 60000, { reads: false });
    check(`${name}: choice mark: a page load 20 minutes after the failed try makes no read, and opens on the saved guide`, listings === 0 && (await guide(page)).length === whole, `${listings}, ${(await guide(page)).length}`);
    await ctx.clock.setFixedTime(T0 + 30 * 60000);
    await page.evaluate(() => refreshLibraryIfChanged());
    await page.waitForTimeout(1200);
    check(`${name}: choice mark: the open tab's check 30 minutes after the failed try makes no read`, listings === 0, String(listings));
    await visitAt(ctx, page, T0 + 70 * 60000, { reads: false });
    const hourOn = await probe();
    check(`${name}: choice mark: a page load past the hour reads, behind the saved guide, and the server being off shows no error screen`, listings >= 1 && (await guide(page)).length === whole && (await page.evaluate(() => document.getElementById("plex-connect").style.display !== "grid")), `${listings}, ${(await guide(page)).length}`);
    check(`${name}: choice mark: that read failed too: still marked, not owed`, !hourOn.owed && /\|1$/.test(hourOn.mark), JSON.stringify(hourOn));
    const tried = listings;
    const tab2 = await ctx.newPage();
    await tab2.goto(`${base}/plex-tuner.html`);
    await settled(tab2);
    await page.evaluate(() => refreshLibraryIfChanged());
    await page.waitForTimeout(1200);
    check(`${name}: choice mark: a second tab and the first tab's check, a moment after that try, make no read (the hour is shared)`, listings === tried, `${listings} vs ${tried}`);
    await tab2.close();
    down = false;
    await ctx.clock.setFixedTime(T0 + 2 * H);
    await page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {}));
    await page.waitForTimeout(1800);
    const done = await probe();
    check(`${name}: choice mark: a read that finishes clears it`, done.mark === "", JSON.stringify(done));
    check(`${name}: choice mark: and the guide is whole`, (await guide(page)).length === whole, String((await guide(page)).length));
    await ctx.close();
  }
  {
    // 25b. A library that fails for good while the choice mark is on: the first read saves its own guide, short of the library (incomplete), and
    // clears the mark. Then the usual rules: a page load reads it again once the saved guide is an hour old, and the 3 reads and 24 hours cap
    // ends it with the library counted missing, saved whole, so no page load reads every hour for ever.
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5 });
    await readyLine(page);
    const mark = () => page.evaluate(() => localStorage.getItem("nostalgex_library_choice_pending"));
    moviesDown = true;
    await page.evaluate(() => noteLibraryChoiceChanged());
    listings = 0;
    await visitAt(ctx, page, T0 + 66 * 60000, { reads: false });
    check(`${name}: mark and a library that fails for good: the first page load reads, saves its own guide short of the library, and clears the mark`, listings >= 1 && (await guide(page)).length === total(8) && (await saved(page))?.items === total(8) && (await saved(page))?.incomplete === true && (await mark()) === null, `${listings}, ${(await guide(page)).length}, ${JSON.stringify(await saved(page))}, ${await mark()}`);
    for (const [label, t] of [["second", T0 + 132 * 60000], ["third", T0 + 198 * 60000]]) {
      listings = 0;
      await visitAt(ctx, page, t, { reads: false });
      check(`${name}: mark and a library that fails for good: the ${label} page load, an hour on, reads again (incomplete guide)`, listings >= 1 && (await guide(page)).length === total(8), `${listings}, ${(await guide(page)).length}`);
    }
    listings = 0;
    await visitAt(ctx, page, T0 + 26 * H, { reads: false });
    check(`${name}: mark and a library that fails for good: past 3 reads and 24 hours the read is saved whole without the library`, listings >= 1 && (await guide(page)).length === total(8) && (await saved(page))?.items === total(8) && (await saved(page))?.incomplete === false, `${listings}, ${(await guide(page)).length}, ${JSON.stringify(await saved(page))}`);
    listings = 0;
    await visitAt(ctx, page, T0 + 28 * H, { reads: false });
    check(`${name}: mark and a library that fails for good: a page load after that makes no read`, listings === 0, String(listings));
    await ctx.close();
  }
  {
    // 18. The 6 hour check runs when a page is opened, not only in a tab that stays open for hours (I-169).
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000, M = 60000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0, stamp: 100 });
    await readyLine(page);
    const mediaBrowser = kind !== "plex";
    const at0 = await page.evaluate(async () => (await NostalgexStorage.libraryCache.load()).ts);
    check(`${name}: daily check: the first read saved the guide on ${new Date(T0).toISOString().slice(0, 10)}`, at0 === T0, String(at0));
    sigTotal = 0;
    const requests = async () => listings + await sigs(page);

    // A guide under 6 hours old: opening the page makes no request at all.
    let r = await requests();
    await openAt(ctx, page, T0 + 5 * H);
    check(`${name}: daily check: a guide 5 hours old makes no request when the page is opened`, (await requests()) === r, `${r} -> ${await requests()}`);
    check(`${name}: daily check: and the saved guide keeps the date of its read`, (await page.evaluate(async () => (await NostalgexStorage.libraryCache.load()).ts)) === T0);

    // 7 hours old, a show added on the server: nothing runs before the picture has started, then the check finds it.
    SHOWS = 9; stamp = 200;
    r = await requests();
    const dl0 = listings, ds0 = await sigs(page);
    const channel0 = await page.evaluate(() => currentChannel);
    await openAt(ctx, page, T0 + 7 * H, { play: false, waitMs: 8000 });
    check(`${name}: daily check: nothing is asked while the picture has not started`, (await requests()) === r, `${r} -> ${await requests()}`);
    check(`${name}: daily check: the saved guide is on screen meanwhile`, (await guide(page)).length === total(8), String((await guide(page)).length));
    await page.evaluate(() => { window.__loaderShown = false; new MutationObserver(() => { if (document.getElementById("loading-library").style.display === "flex") window.__loaderShown = true; }).observe(document.getElementById("loading-library"), { attributes: true, attributeFilter: ["style"] }); });
    await page.evaluate(() => document.getElementById("plex-video").dispatchEvent(new Event("playing")));
    // From here the picture is the viewer's: count every time the page stops, reloads or gives the player another source.
    await page.evaluate(() => {
      const v = document.getElementById("plex-video"); window.__videoTouched = 0; window.__videoTouchedAll = 0;
      // This fixture has no real video, so the player's own error recovery loads and pauses it all the time (the same with no check at all).
      // Only a touch with the check or the guide rebuild in its stack counts as the check's: the player's own (programme ended, error, retry) does not.
      const ours = /refreshLibraryIfChanged|fetchLibraryFromServer|renderActiveGuide|refreshLibraryRows|libraryRefresh|loadLibraryCache/;
      const note = () => { window.__videoTouchedAll++; if (ours.test(new Error().stack || "")) window.__videoTouched++; };
      for (const m of ["load", "pause"]) { const o = v[m].bind(v); v[m] = (...a) => { note(); return o(...a); }; }
      const srcDesc = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, "src");
      Object.defineProperty(v, "src", { configurable: true, get() { return srcDesc.get.call(v); }, set(x) { note(); srcDesc.set.call(v, x); } });
    });
    await page.waitForFunction((n) => allItemsCache.length >= n, total(9), { timeout: 30000 }).catch(() => {});
    await page.waitForFunction(() => libraryRefreshRunning === false, null, { timeout: 30000 });   // the check has finished (it keeps the fingerprint as it ends)
    check(`${name}: daily check: once it has, the added show is in the guide`, (await guide(page)).length === total(9), String((await guide(page)).length));
    check(`${name}: daily check: ${mediaBrowser ? "one read, no fingerprint" : "one fingerprint, one read"}`, listings === dl0 + 1 && (await sigs(page)) === ds0 + (mediaBrowser ? 0 : 1), `reads ${dl0} -> ${listings}, fingerprints ${ds0} -> ${await sigs(page)}`);
    check(`${name}: daily check: no loading screen and the channel stays`, !(await page.evaluate(() => window.__loaderShown)) && (await page.evaluate(() => currentChannel)) === channel0);
    check(`${name}: daily check: the check and the guide rebuild do not stop, restart or re-source the video that is running`, (await page.evaluate(() => window.__videoTouched)) === 0, `${await page.evaluate(() => window.__videoTouched)} from the check, ${await page.evaluate(() => window.__videoTouchedAll)} in all (the player's own error recovery)`);
    check(`${name}: daily check: the saved guide is dated by the read`, (await page.evaluate(async () => (await NostalgexStorage.libraryCache.load()).ts)) === T0 + 7 * H);

    // Ten opens in an hour, once the guide is 6 hours old.
    const base1 = T0 + 14 * H;
    r = await requests(); const l1 = listings, s1 = await sigs(page);
    for (let k = 0; k < 10; k++) await openAt(ctx, page, base1 + k * 6 * M, { waitMs: 7000 });
    if (mediaBrowser) check(`${name}: daily check: ten opens in an hour make one read`, listings === l1 + 1, `${l1} -> ${listings}`);
    else check(`${name}: daily check: ten opens in an hour make one fingerprint request and no read (nothing changed)`, (await sigs(page)) === s1 + 1 && listings === l1, `fingerprints ${s1} -> ${await sigs(page)}, reads ${l1} -> ${listings}`);

    // Jellyfin and Emby: at most one read in 6 hours. Plex: the next fingerprint 6 hours after the last.
    const l2 = listings, s2 = await sigs(page);
    await openAt(ctx, page, base1 + 5 * H + 30 * M);
    check(`${name}: daily check: 5 hours 30 minutes on: no request`, listings === l2 && (await sigs(page)) === s2, `reads ${l2} -> ${listings}, fingerprints ${s2} -> ${await sigs(page)}`);
    await openAt(ctx, page, base1 + 6 * H + 15 * M);
    if (mediaBrowser) check(`${name}: daily check: 6 hours on: one read`, listings === l2 + 1, `${l2} -> ${listings}`);
    else check(`${name}: daily check: 6 hours on: one fingerprint request, and no read`, (await sigs(page)) === s2 + 1 && listings === l2, `fingerprints ${s2} -> ${await sigs(page)}, reads ${l2} -> ${listings}`);

    // The hourly rule: a read tried in the last hour is not followed by a check, though the guide is due.
    const t3 = base1 + 13 * H + 15 * M;
    await page.evaluate((v) => localStorage.setItem("nostalgex_library_read_tried", v), `${t3 - 20 * M}|${await page.evaluate(() => plexServerUrl)}`);
    const l3 = listings, s3 = await sigs(page);
    await openAt(ctx, page, t3);
    check(`${name}: daily check: a read tried 20 minutes ago is not followed by a check`, listings === l3 && (await sigs(page)) === s3, `reads ${l3} -> ${listings}, fingerprints ${s3} -> ${await sigs(page)}`);
    await ctx.close();
  }
  {
    // A try that was made on another server says nothing about this one's guide.
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0 });
    await readyLine(page);
    await page.evaluate(([at]) => localStorage.setItem("nostalgex_library_read_tried", `${at}|http://other.example:32400`), [T0 + 25 * H - 60000]);
    down = true; listings = 0;
    await visitAt(ctx, page, T0 + 25 * H, { reads: false });
    check(`${name}: past 24 hours, a try a minute ago on another server: a page load still reads`, listings >= 1, String(listings));
    await ctx.close();
  }
  {
    // A page with no saved guide always reads, whatever was tried.
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0);
    const { ctx, page } = await openGuide(kind, { clockAt: T0, tried: (url) => `${T0 - 60000}|${url}` });
    await readyLine(page);
    check(`${name}: no saved guide, a read tried a minute ago: the page reads and builds the guide`, (await guide(page)).length === total(8) && listings >= 1, `${(await guide(page)).length} ${listings}`);
    await ctx.close();
  }
  // 16. A library that says it holds N shows and sends none is a read that did not work, not an empty library: the saved guide stays.
  {
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
    const { ctx, page } = await openGuide(kind, { clockAt: T0 });
    await readyLine(page);
    libZero = true;
    await page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {}));
    await page.waitForTimeout(1500);
    check(`${name}: zero of N for a library: the guide on screen is as it was`, (await guide(page)).length === total(8), String((await guide(page)).length));
    check(`${name}: zero of N for a library: the saved guide is as it was`, JSON.stringify(await saved(page)) === JSON.stringify({ items: 48, incomplete: false }), JSON.stringify(await saved(page)));
    await ctx.clock.setFixedTime(T0 + 25 * H);
    await page.reload();
    await page.waitForTimeout(6000);
    check(`${name}: zero of N for a library: a page load a day later keeps the guide and its saved copy`, (await guide(page)).length === total(8) && JSON.stringify(await saved(page)) === JSON.stringify({ items: 48, incomplete: false }), `${(await guide(page)).length} ${JSON.stringify(await saved(page))}`);
    await ctx.close();
  }

  // 17. RESCAN LIBRARY with the tab closed in the middle: the saved guide is still there on the next load (it used to be cleared first).
  {
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0);
    const { ctx, page } = await openGuide(kind, { clockAt: T0 });
    await readyLine(page);
    holdMs = 10000;                                         // the new read is still running when the tab goes
    await page.evaluate(() => { rescanLibrary(); });
    await page.waitForTimeout(1500);
    check(`${name}: RESCAN under way: the saved guide is still there`, JSON.stringify(await saved(page)) === JSON.stringify({ items: 48, incomplete: false }), JSON.stringify(await saved(page)));
    await page.close();
    holdMs = 0; down = true;                                // from here the server answers nothing, so only the saved guide can fill the next load
    const again = await ctx.newPage();
    await again.goto(`${base}/plex-tuner.html`);
    await settled(again);
    await again.waitForTimeout(2000);
    check(`${name}: RESCAN closed in the middle: the next load shows the saved guide`, (await guide(again)).length === total(8), String((await guide(again)).length));
    check(`${name}: RESCAN closed in the middle: and it is still saved`, JSON.stringify(await saved(again)) === JSON.stringify({ items: 48, incomplete: false }), JSON.stringify(await saved(again)));
    await ctx.close();
  }

  // 30. Jellyfin and Emby: a show whose second page of episodes fails is a show that failed, not a shorter show (#413). It is asked again, its
  // saved episodes are kept until the cap, and then it is counted missing. One show does not hold back what the read got of the others.
  if (kind !== "plex") {
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000, LONG = 250;
    const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5, longShow: { id: 4, episodes: LONG, failFrom: 0 } });
    await readyLine(page);
    const whole = total(7) + LONG + 5;
    check(`${name}: second page: the first read holds all ${LONG} episodes`, (await guide(page)).length === whole, String((await guide(page)).length));
    longShow.failFrom = 200;
    movies = 6;   // a film added on the server
    calls[4] = 0;
    const at = async (t) => { await ctx.clock.setFixedTime(t); await page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {})); await page.waitForTimeout(3000); };
    const state = async () => ({ screen: (await guide(page)).length, saved: await saved(page) });
    await at(T0 + 25 * H);
    let v = await state();
    check(`${name}: second page: the show is asked again at the end of its library`, calls[4] === 4, String(calls[4]));   // two pages, twice
    check(`${name}: second page: its episodes are kept, and the film the read found is in the guide`, v.screen === whole + 1, JSON.stringify(v));
    check(`${name}: second page: saved as incomplete, with the same titles`, JSON.stringify(v.saved) === JSON.stringify({ items: whole + 1, incomplete: true }), JSON.stringify(v));
    await at(T0 + 26 * H);
    await at(T0 + 27 * H);
    v = await state();
    check(`${name}: second page: read 3: still kept`, v.screen === whole + 1 && v.saved.incomplete === true, JSON.stringify(v));
    await at(T0 + 49 * H);
    v = await state();
    const line = await settingsLine(page);
    check(`${name}: second page: at the cap the show is out and the guide is saved as whole`, v.screen === total(7) + 6 && JSON.stringify(v.saved) === JSON.stringify({ items: total(7) + 6, incomplete: false }), JSON.stringify(v));
    check(`${name}: second page: and the header says so`, /1 SHOW MISSING/.test(line), line);
    longShow.failFrom = 0;
    await at(T0 + 75 * H);
    v = await state();
    check(`${name}: second page: answering again, all its episodes are back`, v.screen === whole + 1 && v.saved.items === whole + 1 && v.saved.incomplete === false, JSON.stringify(v));
    await ctx.close();
  }

  // 31. Two RESCANs in an outage (#413). The first loses a library, so the guide on screen is shorter than the saved one. A show that fails the
  // second is still in the saved guide, and its episodes come from there.
  {
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0);
    const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5 });
    await readyLine(page);
    const whole = total(8) + 5;
    const rescan = async () => { await page.evaluate(() => rescanLibrary({ cause: "rescan" }).catch(() => {})); await page.waitForTimeout(1500); };
    down = true;
    await rescan();
    check(`${name}: two RESCANs: the first shows the films only and leaves the saved guide`, (await guide(page)).length === 5 && (await saved(page)).items === whole, `${(await guide(page)).length}, ${JSON.stringify(await saved(page))}`);
    down = false;
    plan.always = new Set([4]);
    await rescan();
    const list = await guide(page);
    check(`${name}: two RESCANs: the show that failed the second has its saved episodes`, list.length === whole && list.filter((x) => x.startsWith("4:")).length === EPISODES, `${list.length}, ${JSON.stringify(await saved(page))}`);
    check(`${name}: two RESCANs: where the show was`, inShowOrder(list.filter((x) => /^\d/.test(x))), list.map((x) => x.split(":")[0]).join(""));
    check(`${name}: two RESCANs: and they are still saved, as incomplete`, JSON.stringify(await saved(page)) === JSON.stringify({ items: whole, incomplete: true }), JSON.stringify(await saved(page)));
    check(`${name}: two RESCANs: nothing is said to be missing`, !/MISSING/.test(await settingsLine(page)), await settingsLine(page));
    await ctx.close();
  }
  // 31b. The other way round: a new show that only the guide on screen has (the RESCAN that found it lost the films, so it was not saved).
  {
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0);
    const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5 });
    await readyLine(page);
    const rescan = async () => { await page.evaluate(() => rescanLibrary({ cause: "rescan" }).catch(() => {})); await page.waitForTimeout(1500); };
    SHOWS = 9;
    moviesDown = true;
    await rescan();
    check(`${name}: a new show, not saved yet: on screen, and not in the saved guide`, (await guide(page)).length === total(9) && (await saved(page)).items === total(8) + 5, `${(await guide(page)).length}, ${JSON.stringify(await saved(page))}`);
    moviesDown = false;
    plan.always = new Set([4, 9]);
    await rescan();
    const list = await guide(page);
    check(`${name}: a new show, not saved yet: it keeps its episodes when it fails the next read, and so does an old one`, list.length === total(9) + 5 && (await saved(page)).items === total(9) + 5, `${list.length}, ${JSON.stringify(await saved(page))}`);
    await ctx.close();
  }
  // 31c. A show that both have: the screen's list is used, so an episode deleted on the server does not come back from the older saved guide.
  {
    const T0 = Date.UTC(2026, 11, 29, 9, 0, 0);
    const { ctx, page } = await openGuide(kind, { clockAt: T0, movies: 5 });
    await readyLine(page);
    const rescan = async () => { await page.evaluate(() => rescanLibrary({ cause: "rescan" }).catch(() => {})); await page.waitForTimeout(1500); };
    const ofShow4 = async () => (await guide(page)).filter((x) => x.startsWith("4:")).length;
    cutShow = 4;
    moviesDown = true;
    await rescan();
    check(`${name}: a deleted episode: gone from the screen, still in the saved guide`, (await ofShow4()) === EPISODES - 1 && (await saved(page)).items === total(8) + 5, `${await ofShow4()}, ${JSON.stringify(await saved(page))}`);
    moviesDown = false;
    plan.always = new Set([4]);
    await rescan();
    check(`${name}: a deleted episode: it does not come back when its show fails the next read`, (await ofShow4()) === EPISODES - 1 && (await saved(page)).items === total(8) + 4, `${await ofShow4()}, ${JSON.stringify(await saved(page))}`);
    await ctx.close();
  }
}

// 13. A Jellyfin or Emby server that answers a read with something that is not a library: the saved guide stays on screen and in storage (#393 review).
//     A 500 with a JSON body used to be read as "no libraries", and the guide and its saved copy were replaced by nothing.
for (const kind of process.env.KIND ? (process.env.KIND === "plex" ? [] : [process.env.KIND]) : ["jellyfin", "emby"]) {
  const name = kind === "emby" ? "Emby" : "Jellyfin";
  const T0 = Date.UTC(2026, 11, 29, 9, 0, 0), H = 3600 * 1000;
  const held = async (page, label) => {
    check(`${name}: ${label}: the guide on screen is as it was`, (await guide(page)).length === total(8), String((await guide(page)).length));
    check(`${name}: ${label}: the saved guide is as it was`, JSON.stringify(await saved(page)) === JSON.stringify({ items: 48, incomplete: false }), JSON.stringify(await saved(page)));
  };
  for (const [mode, label] of [["json500", "the list of libraries is a 500 with a JSON body"], ["nolist", "the list of libraries is a 200 with no list"], ["empty", "the list of libraries is empty"]]) {
    const { ctx, page } = await openGuide(kind, { clockAt: T0 });
    await readyLine(page);
    await held(page, `${label}: first read`);
    viewsMode = mode;
    await page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {}));   // the 6 hour check's read
    await page.waitForTimeout(800);
    await held(page, `${label}: background read`);
    check(`${name}: ${label}: no error screen`, await page.evaluate(() => document.getElementById("plex-error-label").style.display !== "block"));
    // A page load past the 6 hour mark restores the saved guide and reads behind it.
    await ctx.clock.setFixedTime(T0 + 25 * H);
    await page.reload();
    await page.waitForTimeout(6000);
    await held(page, `${label}: page load a day later`);
    // The server answers again: the next read replaces the guide as usual.
    viewsMode = null;
    await page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {}));
    await page.waitForTimeout(3000);
    check(`${name}: ${label}: and once the server answers, a read works again`, (await guide(page)).length === total(8), String((await guide(page)).length));
    await ctx.close();
  }
  // The list of shows, or one show's episodes, that is a 200 with no list is a failed page: not an empty library, not a show with none.
  {
    const { ctx, page } = await openGuide(kind, { clockAt: T0 });
    await readyLine(page);
    itemsMode = "series-nolist";
    await page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {}));
    await page.waitForTimeout(800);
    await held(page, "the list of shows is a 200 with no list");
    await ctx.close();
  }
  {
    const { ctx, page } = await openGuide(kind, { clockAt: T0 });
    await readyLine(page);
    itemsMode = "episodes-nolist";
    await page.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {}));
    await page.waitForTimeout(6000);
    const list = await guide(page);
    check(`${name}: one show's episodes a 200 with no list: the show keeps its saved episodes`, list.length === total(8) && list.some((x) => x.startsWith("4:")), String(list.length));
    check(`${name}: one show's episodes a 200 with no list: it is a missing show, so the guide is saved as incomplete`, (await saved(page)).incomplete === true, JSON.stringify(await saved(page)));
    check(`${name}: one show's episodes a 200 with no list: it was asked again once, as a failed show`, calls[4] >= 2, String(calls[4]));
    await ctx.close();
  }
  // A read the viewer asked for takes an empty list as it is (a library that really was emptied).
  {
    const { ctx, page } = await openGuide(kind, { clockAt: T0 });
    await readyLine(page);
    viewsMode = "empty";
    await page.evaluate(() => rescanLibrary({ cause: "rescan" }).catch(() => {}));
    await page.waitForTimeout(3000);
    check(`${name}: a RESCAN the viewer asked for takes an empty library as it is`, (await guide(page)).length === 0, String((await guide(page)).length));
    await ctx.close();
  }
}

await browser.close();
for (const s of [plex, plex2, plex3, jellyfin, files]) s.close();
if (failures.length) {
  console.error(`show failures: ${failures.length} failed, ${passed} passed`);
  for (const f of failures) console.error(`  FAIL ${f}`);
  process.exit(1);
}
console.log(`show failures: ${passed} checks passed`);
process.exit(0);
