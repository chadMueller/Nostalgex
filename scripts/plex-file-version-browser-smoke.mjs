#!/usr/bin/env node
/**
 * A Plex title with two files: the tracks and the server's stream belong to the file the tuner chose.
 *
 * The scan keeps the version with the highest bitrate (pickBestVersion), and its codecs and part key
 * decide whether it can play as it is. The audio and subtitle tracks were read from the first version
 * all the same, and a server stream always asked for `mediaIndex=0`: with a 720p file listed before a
 * 4K one, the 720p file played, or a track id from one file was asked of the other. The Apple TV asks
 * for the version it chose (PlexMediaItem.mediaIndex).
 *
 * The real plex-tuner.html, headless, over a stub Plex server.
 * Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable
 * `playwright`. Run: `npm run test:plex-file-version`.
 */
import http from "node:http";
import { fileURLToPath } from "node:url";
import { readFileSync, existsSync, statSync } from "node:fs";
import { extname, join, normalize } from "node:path";

const { chromium } = await import(process.env.PLAYWRIGHT || "playwright");
const root = fileURLToPath(new URL("../", import.meta.url));

let passed = 0;
const failures = [];
const check = (label, ok, detail = "") => { if (ok) passed += 1; else failures.push(`${label}${detail ? `: ${detail}` : ""}`); };

const types = { ".html": "text/html", ".js": "text/javascript", ".cjs": "text/javascript", ".css": "text/css", ".json": "application/json", ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".woff2": "font/woff2" };
const files = http.createServer((req, res) => {
  const p = normalize(join(root, decodeURIComponent(req.url.split("?")[0])));
  if (!p.startsWith(root) || !existsSync(p) || statSync(p).isDirectory()) { res.writeHead(404); return res.end(); }
  let body = readFileSync(p);
  if (p.endsWith("plex-tuner.html")) body = body.toString().replace(/<script src="https:\/\/cdn\.jsdelivr\.net\/npm\/hls\.js[^>]*><\/script>/, "<script>window.Hls = { isSupported: () => false };</script>");
  res.writeHead(200, { "Content-Type": types[extname(p)] || "application/octet-stream" });
  res.end(body);
});
await new Promise((r) => files.listen(0, "127.0.0.1", r));
const base = `http://127.0.0.1:${files.address().port}`;
const browser = await chromium.launch({ headless: true });

const version = (name, bitrate, container, videoCodec) => ({ name, bitrate, container, videoCodec });
const SMALL = version("small", 2000, "mkv", "h264");
const BIG = version("big", 20000, "mkv", "h264");
const BIG_MP4 = version("bigmp4", 20000, "mp4", "h264");
const SMALL_MP4 = version("smallmp4", 2000, "mp4", "h264");
// ratingKey -> its versions, in the order the server lists them
const titles = { 101: [SMALL, BIG], 102: [BIG, SMALL], 103: [SMALL], 104: [SMALL, BIG_MP4], 105: [SMALL_MP4, BIG] };
// Track ids say which file they are in: English 1x and Spanish 2x; the small file starts on Spanish, the big one on English.
const track = (v, lang) => `${v.name}-${lang}`;
const media = (key, withStreams) => titles[key].map((v) => ({
  container: v.container, bitrate: v.bitrate, videoCodec: v.videoCodec, audioCodec: "aac", videoResolution: v.bitrate > 9000 ? "1080" : "480",
  Part: [{ key: `/library/parts/${key}-${v.name}/file.${v.container}`, ...(withStreams ? { Stream: [
    { id: track(v, "eng"), streamType: 2, languageCode: "eng", codec: "aac", channels: 2, ...(v.name.startsWith("big") ? { selected: true } : {}) },
    { id: track(v, "spa"), streamType: 2, languageCode: "spa", codec: "aac", channels: 2, ...(v.name.startsWith("big") ? {} : { selected: true }) },
    { id: track(v, "sub"), streamType: 3, languageCode: "eng", codec: "srt" },
  ] } : {}) }],
}));
const metadata = (key, withStreams) => ({ ratingKey: String(key), title: `Film ${key}`, year: 1988, duration: 5400000, type: "movie", viewCount: 5, addedAt: 1700000000, Genre: [{ tag: "Action" }], Media: media(key, withStreams) });
const list = Object.keys(titles).map((k) => metadata(k, false));
const plex = http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  const url = new URL(req.url, "http://x");
  res.setHeader("Content-Type", "application/json");
  const answer = (container) => res.end(JSON.stringify({ MediaContainer: container }));
  if (url.pathname === "/identity") return answer({ machineIdentifier: "lab" });
  if (url.pathname === "/library/sections") return answer({ Directory: [{ key: "1", title: "Movies", type: "movie" }] });
  if (url.pathname === "/library/sections/1/all") return answer({ size: list.length, totalSize: list.length, Metadata: list });
  const one = url.pathname.match(/^\/library\/metadata\/(\d+)$/);
  if (one && titles[one[1]]) return answer({ size: 1, Metadata: [metadata(one[1], true)] });
  if (/^\/(video|library\/parts)\//.test(url.pathname)) { res.writeHead(404); return res.end(); }
  answer({ size: 0, Metadata: [] });
});
await new Promise((r) => plex.listen(0, "127.0.0.1", r));
const api = `http://127.0.0.1:${plex.address().port}`;

const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: "en-US" });
await ctx.route((u) => !u.hostname.match(/^(127\.0\.0\.1|localhost)$/), (route) => route.abort());
await ctx.addInitScript(([url]) => {
  // The saved sign-in, and a browser that plays HLS itself, so the stream's address lands on the video element.
  if (!localStorage.getItem("plex90_saved_auth")) localStorage.setItem("plex90_saved_auth", JSON.stringify({ token: "t", serverUrl: url, serverName: "lab", backend: "plex", userToken: "t" }));
  const canPlay = HTMLMediaElement.prototype.canPlayType;
  HTMLMediaElement.prototype.canPlayType = function (t) { return /mpegurl|mp4/i.test(t) ? "probably" : canPlay.call(this, t); };
}, [api]);
const page = await ctx.newPage();
await page.goto(`${base}/plex-tuner.html`);
await page.waitForFunction(() => allItemsCache.length === 5 && !document.getElementById("loading-library").getClientRects().length, null, { timeout: 30000 });

/** The address the player is given for a title, under these settings. */
const play = (key, { audio = "__system__", subtitles = false, forget = false } = {}) => page.evaluate(async ([k, lang, subs, noTracks]) => {
  plexStreamCache.clear();
  audioLanguage = lang;
  subtitlesEnabled = subs;
  const ch = CHANNELS.find((c) => c.enabled) || CHANNELS[0];
  const item = { ...allItemsCache.find((i) => i.ratingKey === String(k)), offsetSeconds: 0 };
  const realFetch = window.fetch;
  if (noTracks) window.fetch = (u, o) => (/\/library\/metadata\/\d+\?/.test(String(u)) ? Promise.reject(new Error("no answer")) : realFetch(u, o));
  try { await playCurrentItem(item, ch); } finally { window.fetch = realFetch; }
  const src = new URL(document.getElementById("plex-video").getAttribute("src"));
  stopVideo();
  return { path: src.pathname, media: src.searchParams.get("mediaIndex"), audio: src.searchParams.get("audioStreamID"), sub: src.searchParams.get("subtitleStreamID") };
}, [key, audio, subtitles, forget]);
const transcoded = (r) => r.path.endsWith("/start.m3u8");

let r = await play(101);
check("the big file is listed second: the server is asked for the second file", transcoded(r) && r.media === "1", JSON.stringify(r));
check("the big file is listed second: the audio track is one of its own", r.audio === "big-eng", String(r.audio));
r = await play(101, { audio: "es" });
check("AUDIO LANGUAGE Spanish: the big file's Spanish track", r.media === "1" && r.audio === "big-spa", JSON.stringify(r));
r = await play(101, { subtitles: true });
check("subtitles on: the big file's subtitle track", r.media === "1" && r.sub === "big-sub", JSON.stringify(r));
r = await play(102);
check("the big file is listed first: the first file, as before", transcoded(r) && r.media === "0" && r.audio === "big-eng", JSON.stringify(r));
r = await play(103);
check("one file: the first file, as before", transcoded(r) && r.media === "0" && r.audio === "small-eng", JSON.stringify(r));
r = await play(104);
check("a playable big file that starts on English plays as it is", r.path === "/library/parts/104-bigmp4/file.mp4", JSON.stringify(r));
r = await play(105);
check("a playable small file listed first is not what the chosen file is judged by", transcoded(r) && r.media === "1", JSON.stringify(r));
r = await play(101, { forget: true });
check("the server does not say which tracks there are: the title still plays", transcoded(r) && r.media !== null, JSON.stringify(r));
await ctx.close();

await browser.close();
plex.close();
files.close();
if (failures.length) {
  console.error(`plex file version: ${failures.length} failed, ${passed} passed`);
  for (const f of failures) console.error(`  FAIL ${f}`);
  process.exit(1);
}
console.log(`plex file version: ${passed} checks passed`);
process.exit(0);
