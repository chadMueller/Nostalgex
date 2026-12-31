#!/usr/bin/env node
/**
 * A click on a guide row counts when the guide is redrawn while the button is down, in the real plex-tuner.html (headless).
 *
 * A channel change draws the guide again twice within a second, and so do a programme change, a library read behind the guide and the pools that
 * move after launch. Each draw replaces every row. A browser makes a click only when the button goes down and up on the same element, so a press
 * that had a draw in the middle did nothing: the second of two quick channel picks was often lost.
 *
 *   1. A press with a redraw in the middle tunes the row that was pressed, with a mouse, and a tap does with a touch screen.
 *   2. The redraw is not lost: it is done once the button is up.
 *   3. A press that never ends (the button let go where the page cannot see it) does not hold the guide back for good.
 *   4. The right button holds nothing back.
 *
 * Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable `playwright`.
 * Run: `npm run test:guide-click-redraw`.
 */
import http from "node:http";
import { fileURLToPath } from "node:url";
import { readFileSync, existsSync, statSync } from "node:fs";
import { extname, join, normalize } from "node:path";

const { chromium } = await import(process.env.PLAYWRIGHT || "playwright");
const root = fileURLToPath(new URL("../", import.meta.url));
const GENRES = ["Action", "Comedy", "Drama", "Thriller", "Horror", "Romance", "Science Fiction", "Adventure", "Animation", "Family"];
const film = (i) => ({
  ratingKey: String(1000 + i), title: `Film ${i}`, summary: "", year: 1950 + (i % 75), duration: (80 + (i % 60)) * 60000, type: "movie", addedAt: 1600000000 + i,
  contentRating: ["G", "PG", "PG-13", "R"][i % 4], Genre: [{ tag: GENRES[i % 10] }, { tag: GENRES[(i * 7 + 1) % 10] }],
  Media: [{ container: "mp4", videoResolution: "720", bitrate: 2000, videoCodec: "h264", audioCodec: "aac", Part: [{ key: `/library/parts/${i}/file.mp4` }] }],
});
const library = Array.from({ length: 900 }, (_, i) => film(i));
const state = { sectionsStatus: 200, identity: true };
const plex = http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  const u = new URL(req.url, "http://x");
  const json = (o) => { res.setHeader("Content-Type", "application/json"); res.end(JSON.stringify(o)); };
  if (u.pathname === "/identity") return state.identity ? json({ MediaContainer: { machineIdentifier: "stub-machine", version: "1.43.4" } }) : (res.writeHead(503), res.end());
  if (u.pathname === "/library/sections") {
    if (state.sectionsStatus !== 200) { res.writeHead(state.sectionsStatus); return res.end("{}"); }
    return json({ MediaContainer: { Directory: [{ key: "1", title: "Movies", type: "movie", updatedAt: 1 }] } });
  }
  if (u.pathname === "/library/sections/1/all") {
    const start = Number(u.searchParams.get("X-Plex-Container-Start") || 0), size = Number(u.searchParams.get("X-Plex-Container-Size") || library.length);
    const rows = library.slice(start, start + size);
    return json({ MediaContainer: { size: rows.length, totalSize: library.length, Metadata: rows } });
  }
  if (u.pathname.includes("/transcode/") || u.pathname.startsWith("/library/parts/")) { res.writeHead(404); return res.end(); }
  return json({ MediaContainer: { size: 0, Metadata: [] } });
});
await new Promise((r) => plex.listen(0, "127.0.0.1", r));
const plexUrl = `http://127.0.0.1:${plex.address().port}`;

const types = { ".html": "text/html", ".js": "text/javascript", ".cjs": "text/javascript", ".css": "text/css", ".json": "application/json", ".svg": "image/svg+xml", ".woff2": "font/woff2" };
const files = http.createServer((req, res) => {
  const p = normalize(join(root, decodeURIComponent(req.url.split("?")[0])));
  if (!p.startsWith(root) || !existsSync(p) || statSync(p).isDirectory()) { res.writeHead(404); return res.end(); }
  let body = readFileSync(p);
  if (p.endsWith("plex-tuner.html")) {
    body = body.toString().replace(/<script src="https:\/\/cdn\.jsdelivr\.net\/npm\/hls\.js[^>]*><\/script>/, "<script>window.Hls = { isSupported: () => false };</script>")
      .replace(/%VITE_[A-Z_]+%/g, "");
  }
  res.writeHead(200, { "Content-Type": types[extname(p)] || "application/octet-stream" });
  res.end(body);
});
await new Promise((r) => files.listen(0, "127.0.0.1", r));

let passed = 0;
const failures = [];
const check = (label, ok, detail = "") => { if (ok) passed += 1; else failures.push(`${label}${detail ? `: ${detail}` : ""}`); };

const browser = await chromium.launch({ headless: true });
const errors = [];
/** The tuner, signed in as a saved login leaves it (one server, whose id was never kept), with the guide up. */
async function open(options = {}) {
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, ...options });
  await ctx.route((u) => !u.hostname.match(/^(127\.0\.0\.1|localhost)$/), (route) => route.abort());
  await ctx.addInitScript((url) => {
    if (!location.pathname.endsWith("plex-tuner.html") || sessionStorage.getItem("nx-seeded")) return;
    sessionStorage.setItem("nx-seeded", "1");
    localStorage.setItem("nostalgex_library_selection_seen", "1");
    localStorage.setItem("plex90_saved_auth", JSON.stringify({ token: "t", serverUrl: url, serverName: "stub", backend: "plex", userToken: "t" }));
  }, plexUrl);
  const page = await ctx.newPage();
  page.on("pageerror", (e) => errors.push(String(e).slice(0, 200)));
  await page.goto(`http://127.0.0.1:${files.address().port}/plex-tuner.html`);
  await page.waitForFunction(() => typeof allItemsCache !== "undefined" && allItemsCache.length === 900 && currentChannel
    && CHANNELS.filter((c) => c.enabled && !c.weather && c.schedule && c.schedule[0]).length > 5, null, { timeout: 30000 });
  await page.evaluate(() => { playCurrentItem = async () => {}; });
  return { ctx, page };
}

try {
  const { ctx, page } = await open();
  // The guide drawn as the page draws it after a channel change, and how often it was.
  const target = (p = page) => p.evaluate(() => {
    const row = [...document.querySelectorAll("#grid-body .grid-row[data-channel-id]")].find((r) => {
      const b = r.getBoundingClientRect();
      return Number(r.dataset.channelId) && Number(r.dataset.channelId) !== currentChannel && b.top > 0 && b.bottom < innerHeight;
    });
    const b = row.getBoundingClientRect();
    return { id: Number(row.dataset.channelId), x: b.left + 60, y: b.top + b.height / 2 };
  });
  const quiet = (p = page) => p.waitForTimeout(1500);   // past the draws a channel change makes
  const redrawn = () => page.evaluate(() => !document.querySelector("#grid-body .grid-row[data-mark]"));
  const mark = () => page.evaluate(() => { document.querySelector("#grid-body .grid-row").dataset.mark = "1"; });

  for (let round = 1; round <= 3; round++) {
    await quiet();
    const t = await target();
    await mark();
    await page.mouse.move(t.x, t.y);
    await page.mouse.down();
    await page.evaluate(() => renderActiveGuide());
    await page.waitForTimeout(250);
    const kept = !(await redrawn());
    await page.mouse.up();
    const now = await page.evaluate(() => currentChannel);
    check(`press ${round}: the pressed row is tuned`, now === t.id, `${now}, not ${t.id}`);
    check(`press ${round}: the rows stay while the button is down`, kept);
    await page.waitForTimeout(400);
    check(`press ${round}: the redraw comes when the button is up`, await redrawn());
  }

  // The same with nothing tuned by it: a press that ends somewhere else on the page.
  await quiet();
  let t = await target();
  await mark();
  await page.mouse.move(t.x, t.y);
  await page.mouse.down();
  await page.evaluate(() => renderActiveGuide());
  await page.waitForTimeout(250);
  await page.mouse.move(5, 5);
  await page.mouse.up();
  await page.waitForTimeout(250);
  check("let go somewhere else: the redraw comes", await redrawn());

  // The button goes down and the page never hears of it again.
  await mark();
  await page.evaluate(() => {
    document.querySelector("#grid-body .grid-row").dispatchEvent(new PointerEvent("pointerdown", { bubbles: true, button: 0, pointerId: 77 }));
    renderActiveGuide();
  });
  await page.waitForTimeout(500);
  check("a press that has not ended holds the redraw", !(await redrawn()));
  await page.waitForTimeout(3300);
  check("a press that never ends does not hold it for good", await redrawn());

  // The right button makes no click.
  await mark();
  t = await target();
  await page.mouse.move(t.x, t.y);
  await page.mouse.down({ button: "right" });
  await page.evaluate(() => renderActiveGuide());
  await page.waitForTimeout(250);
  check("the right button holds nothing back", await redrawn());
  await page.mouse.up({ button: "right" });
  await ctx.close();

  // A finger: the same press, as a touch screen sends it.
  const touch = await open({ hasTouch: true, viewport: { width: 960, height: 540 } });
  await quiet(touch.page);
  const f = await target(touch.page);
  const cdp = await touch.ctx.newCDPSession(touch.page);
  await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: f.x, y: f.y }] });
  await touch.page.evaluate(() => renderActiveGuide());
  await touch.page.waitForTimeout(250);
  await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
  await touch.page.waitForTimeout(500);
  const tapped = await touch.page.evaluate(() => currentChannel);
  check("a tap with a redraw in the middle tunes the row", tapped === f.id, `${tapped}, not ${f.id}`);
  await touch.ctx.close();
  check("no page errors", errors.length === 0, errors.join(" | "));
} catch (err) {
  failures.push(`flow stopped: ${String(err.message || err).split("\n")[0]}`);
} finally {
  await browser.close(); plex.close(); files.close();
}
if (failures.length) { console.error(`guide click redraw: ${failures.length} failed, ${passed} passed`); for (const f of failures) console.error("  FAIL " + f); process.exit(1); }
console.log(`guide click redraw: ${passed} checks passed`);
process.exit(0);
