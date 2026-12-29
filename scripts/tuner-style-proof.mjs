#!/usr/bin/env node
/**
 * Before/after proof for a change to the web tuner's stylesheet: the same screens at the same sizes, from two checkouts,
 * pixel-compared. A change in where the colours live must change no pixel.
 *
 *   BEFORE=/path/to/old/checkout AFTER=/path/to/new/checkout PLAYWRIGHT=/path/to/playwright/index.mjs \
 *     node scripts/tuner-style-proof.mjs [outDir]
 *
 * It runs both against a Jellyfin-shaped server (the one guide-cursor-browser-smoke.mjs uses), with the clock pinned and animation
 * off, at phone, tablet, desktop and 960x540 (a TV browser), and saves before-/after- PNGs and a diff count per screen.
 * Exit 1 when any screen differs by more than TOLERANCE pixels (default 0). Headless only.
 */
import http from "node:http";
import { readFileSync, existsSync, statSync, mkdirSync, writeFileSync } from "node:fs";
import { extname, join, normalize } from "node:path";

const { chromium } = await import(process.env.PLAYWRIGHT || "playwright");
const BEFORE = process.env.BEFORE, AFTER = process.env.AFTER;
if (!BEFORE || !AFTER) { console.error("set BEFORE and AFTER to two tuner checkouts"); process.exit(2); }
const out = process.argv[2] || "tuner-style-proof";
mkdirSync(out, { recursive: true });
const TOLERANCE = Number(process.env.TOLERANCE || 0);

const TICKS = (min) => min * 60 * 10000000;
const MINUTES = [22, 45, 95, 8, 130, 60];
const items = Array.from({ length: 30 }, (_, i) => ({
  Id: `m${i}`, Name: `Family Day ${i}`, Type: "Movie", ProductionYear: 1986 + (i % 13), Genres: ["Family", "Comedy"], OfficialRating: "PG",
  RunTimeTicks: TICKS(MINUTES[i % MINUTES.length]), ProviderIds: {}, Studios: [], DateCreated: "2020-01-01T00:00:00.0000000Z", CommunityRating: 7.2,
  MediaSources: [{ Id: `ms${i}`, Container: "mp4", RunTimeTicks: TICKS(MINUTES[i % MINUTES.length]), Size: 2000000, SupportsDirectPlay: true,
    MediaStreams: [{ Type: "Video", Codec: "h264", Width: 1280, Height: 720, Index: 0, IsDefault: true }, { Type: "Audio", Codec: "aac", Channels: 2, Index: 1 }] }],
}));
const open = new Set();
const jellyfin = http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  const url = req.url;
  if (url.startsWith("/Videos/")) { open.add(res); res.on("close", () => open.delete(res)); return; }
  res.writeHead(200, { "Content-Type": "application/json" });
  if (url.startsWith("/System/Info/Public")) return res.end(JSON.stringify({ ServerName: "lab", Version: "10.10.7", ProductName: "Jellyfin Server", Id: "lab" }));
  if (url.startsWith("/UserViews")) return res.end(JSON.stringify({ Items: [{ Id: "lib1", Name: "Movies", CollectionType: "movies" }], TotalRecordCount: 1 }));
  if (url.includes("IncludeItemTypes=Movie")) {
    const q = new URL(url, "http://x").searchParams;
    const start = Number(q.get("StartIndex") || 0), limit = Number(q.get("Limit") || 200);
    return res.end(JSON.stringify({ Items: items.slice(start, start + limit), TotalRecordCount: items.length }));
  }
  res.end(JSON.stringify({ Items: [], TotalRecordCount: 0 }));
});
const types = { ".html": "text/html", ".js": "text/javascript", ".cjs": "text/javascript", ".css": "text/css", ".json": "application/json", ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".woff2": "font/woff2" };
const serve = (root) => http.createServer((req, res) => {
  const p = normalize(join(root, decodeURIComponent(req.url.split("?")[0])));
  if (!p.startsWith(root) || !existsSync(p) || statSync(p).isDirectory()) { res.writeHead(404); return res.end(); }
  let body = readFileSync(p);
  if (p.endsWith("plex-tuner.html")) body = Buffer.from(body.toString().replace(/<script src="https:\/\/cdn\.jsdelivr\.net\/npm\/hls\.js[^>]*><\/script>/, "<script>window.Hls = { isSupported: () => false };</script>"));
  res.writeHead(200, { "Content-Type": types[extname(p)] || "application/octet-stream" });
  res.end(body);
});
const listen = (s) => new Promise((r) => s.listen(0, "127.0.0.1", r));
const sb = serve(BEFORE.replace(/\/?$/, "/")), sa = serve(AFTER.replace(/\/?$/, "/"));
await Promise.all([listen(jellyfin), listen(sb), listen(sa)]);
const api = `http://127.0.0.1:${jellyfin.address().port}`;
const bases = { before: `http://127.0.0.1:${sb.address().port}`, after: `http://127.0.0.1:${sa.address().port}` };

const SIZES = { phone: { width: 390, height: 844 }, phoneLandscape: { width: 844, height: 390 }, tablet: { width: 820, height: 1180 }, desktop: { width: 1440, height: 900 }, tv: { width: 960, height: 540 } };
const at = new Date(Date.UTC(2026, 10, 16, 21 + 5, 7, 0));
const browser = await chromium.launch({ headless: true });

/** Screens: name -> async (page) that puts the tuner on it. */
const SCREENS = {
  guide: async () => {},
  "guide-down": async (page) => { await page.keyboard.press("ArrowDown"); await page.keyboard.press("ArrowDown"); await page.waitForTimeout(250); },
  "guide-right": async (page) => { await page.keyboard.press("ArrowRight"); await page.waitForTimeout(250); },
  settings: async (page) => { await page.evaluate(() => { showConfig(); }); await page.waitForTimeout(500); },
  "settings-playback": async (page) => { await page.evaluate(() => { showConfig(); switchConfigTab("general"); }); await page.waitForTimeout(500); },
  "settings-bundles": async (page) => { await page.evaluate(() => { showConfig(); switchConfigTab("bundles"); }); await page.waitForTimeout(500); },
  "settings-servers": async (page) => { await page.evaluate(() => { showConfig(); switchConfigTab("server"); }); await page.waitForTimeout(500); },
  "settings-keyboard": async (page) => { await page.evaluate(() => { showConfig(); switchConfigTab("help"); }); await page.waitForTimeout(500); },
  "settings-support": async (page) => { await page.evaluate(() => { showConfig(); switchConfigTab("support"); }); await page.waitForTimeout(500); },
  "settings-focus-row": async (page) => { await page.evaluate(() => { showConfig(); switchConfigTab("general", { enter: true }); }); await page.waitForTimeout(500); await page.keyboard.press("ArrowDown"); await page.waitForTimeout(250); },
};

const shot = async (base, size, screen, seeded) => {
  const ctx = await browser.newContext({ viewport: SIZES[size], deviceScaleFactor: size === "tv" ? 2 : 1, timezoneId: "America/New_York", reducedMotion: "reduce" });
  await ctx.route((u) => !u.hostname.match(/^(127\.0\.0\.1|localhost)$/), (route) => route.abort());
  await ctx.addInitScript(([url, seed]) => {
    if (!seed) return;
    if (location.pathname.endsWith("plex-tuner.html") && !sessionStorage.getItem("nx-seeded")) {
      sessionStorage.setItem("nx-seeded", "1");
      localStorage.setItem("plex90_saved_auth", JSON.stringify({ token: "t", serverUrl: url, serverName: "lab", backend: "jellyfin", jellyfinUserId: "u" }));
    }
  }, [api, seeded]);
  const page = await ctx.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(String(e).slice(0, 160)));
  await page.clock.install({ time: at });
  await page.goto(`${base}/plex-tuner.html`);
  if (seeded) {
    await page.waitForFunction(() => localStorage.getItem("nostalgex_completed_initial_load") === "1", null, { timeout: 30000 }).catch(() => {});
    await page.waitForTimeout(1200);
    await page.clock.setFixedTime(at);
    await page.evaluate(() => { document.body.focus(); rebuildAllSchedules(); if (!guideVisible) { showGuide(); appState = "guide"; } renderGrid(); updateGuideFocus(); });
    await page.waitForTimeout(300);
  } else await page.waitForTimeout(800);
  await page.addStyleTag({ content: "*,*::before,*::after{animation:none!important;transition:none!important;caret-color:transparent!important}" });
  if (SCREENS[screen]) await SCREENS[screen](page);
  await page.waitForTimeout(200);
  const png = await page.screenshot();
  await ctx.close();
  return { png, errors };
};

/** Count differing pixels between two PNGs in a page canvas (no image library is a dependency). */
const diffPage = await (await browser.newContext()).newPage();
const differ = async (a, b) => diffPage.evaluate(async ([x, y]) => {
  const load = (u) => new Promise((r) => { const i = new Image(); i.onload = () => r(i); i.src = u; });
  const [ia, ib] = await Promise.all([load("data:image/png;base64," + x), load("data:image/png;base64," + y)]);
  if (ia.width !== ib.width || ia.height !== ib.height) return { size: [ia.width, ia.height, ib.width, ib.height], n: -1 };
  const px = (im) => { const c = document.createElement("canvas"); c.width = im.width; c.height = im.height; const g = c.getContext("2d"); g.drawImage(im, 0, 0); return g.getImageData(0, 0, im.width, im.height).data; };
  const da = px(ia), db = px(ib);
  let n = 0, max = 0;
  for (let i = 0; i < da.length; i += 4) {
    const d = Math.max(Math.abs(da[i] - db[i]), Math.abs(da[i + 1] - db[i + 1]), Math.abs(da[i + 2] - db[i + 2]));
    if (d > 0) { n += 1; if (d > max) max = d; }
  }
  return { n, max };
}, [a.toString("base64"), b.toString("base64")]);

const only = process.env.ONLY ? process.env.ONLY.split(",") : null;
const results = [];
for (const size of Object.keys(SIZES)) {
  for (const screen of Object.keys(SCREENS)) {
    if (only && !only.includes(screen) && !only.includes(size)) continue;
    const b = await shot(bases.before, size, screen, true);
    const a = await shot(bases.after, size, screen, true);
    writeFileSync(join(out, `before-${size}-${screen}.png`), b.png);
    writeFileSync(join(out, `after-${size}-${screen}.png`), a.png);
    const d = await differ(b.png, a.png);
    results.push({ size, screen, ...d, errors: a.errors.filter((e) => !b.errors.includes(e)) });
    console.log(`${d.n === 0 ? "same " : "DIFF "} ${size.padEnd(14)} ${screen.padEnd(20)} ${d.n === 0 ? "" : JSON.stringify(d)}${a.errors.length ? "  errors: " + a.errors.join(" | ") : ""}`);
  }
}
// The sign-in screen: no saved server.
for (const size of Object.keys(SIZES)) {
  if (only && !only.includes("signin") && !only.includes(size)) continue;
  const b = await shot(bases.before, size, "signin", false);
  const a = await shot(bases.after, size, "signin", false);
  writeFileSync(join(out, `before-${size}-signin.png`), b.png);
  writeFileSync(join(out, `after-${size}-signin.png`), a.png);
  const d = await differ(b.png, a.png);
  results.push({ size, screen: "signin", ...d });
  console.log(`${d.n === 0 ? "same " : "DIFF "} ${size.padEnd(14)} ${"signin".padEnd(20)} ${d.n === 0 ? "" : JSON.stringify(d)}`);
}
writeFileSync(join(out, "results.json"), JSON.stringify(results, null, 1));
await browser.close();
for (const s of [jellyfin, sb, sa]) s.close();
const bad = results.filter((r) => r.n < 0 || r.n > TOLERANCE || (r.errors && r.errors.length));
console.log(`\n${results.length - bad.length}/${results.length} screens identical${bad.length ? `; ${bad.length} differ` : ""}`);
process.exit(bad.length ? 1 : 0);
