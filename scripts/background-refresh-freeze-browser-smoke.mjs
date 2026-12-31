#!/usr/bin/env node
/**
 * Reading the library again behind the guide neither freezes the page nor leaves it with half of each library, in the real plex-tuner.html
 * (headless).
 *
 * Six hours after the last read (and at RESCAN LIBRARY) the page reads the library again while the viewer watches, and gives the page back
 * between blocks of titles. The channels were given their new pools one at a time as that went on, so the guide had some channels of the new
 * library and some of the old, and a sign-out in the middle left the new library behind.
 *
 *   1. The titles filtered in one go, between two turns of the page, stay under one whole channel. The page's clock is moved by the work done
 *      (a millisecond for 128 titles), so a fast, a slow and a busy machine give the same answer.
 *   2. Until the new pools are ready the guide keeps all the old ones, and then has all the new ones: never some of each.
 *   3. The pools are the ones a single pass over the library makes, in the same order, and a title added on the server is in them.
 *   4. A channel can be changed while it runs, and stays changed.
 *   5. A sign-out while it runs ends it: nothing of that library is put back.
 *
 * Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable `playwright`.
 * Run: `npm run test:background-refresh-freeze`.
 */
import http from "node:http";
import { fileURLToPath } from "node:url";
import { readFileSync, existsSync, statSync } from "node:fs";
import { extname, join, normalize } from "node:path";

const { chromium } = await import(process.env.PLAYWRIGHT || "playwright");
const root = fileURLToPath(new URL("../", import.meta.url));
const N = 12000;
const GENRES = ["Action", "Comedy", "Drama", "Thriller", "Horror", "Romance", "Science Fiction", "Adventure", "Animation", "Family", "Crime", "Mystery", "War", "Western", "Documentary"];
const CERTS = ["G", "PG", "PG-13", "R"];
const film = (i) => ({
  ratingKey: String(1000 + i), title: `Film ${i}`, summary: "A story about a small town.", year: 1950 + (i % 75), duration: (80 + (i % 60)) * 60000, type: "movie",
  addedAt: 1600000000 + i, contentRating: CERTS[i % 4], rating: 5 + (i % 5), Genre: [{ tag: GENRES[i % 15] }, { tag: GENRES[(i * 7 + 1) % 15] }],
  Media: [{ container: "mp4", videoResolution: "720", bitrate: 2000, videoCodec: "h264", audioCodec: "aac", Part: [{ key: `/library/parts/${i}/file.mp4` }] }],
});
let total = N, changedAt = 1;
const plex = http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  const u = new URL(req.url, "http://x");
  const json = (o) => { res.setHeader("Content-Type", "application/json"); res.end(JSON.stringify(o)); };
  if (u.pathname === "/identity") return json({ MediaContainer: { machineIdentifier: "stub", version: "1.43.4" } });
  if (u.pathname === "/library/sections") return json({ MediaContainer: { Directory: [{ key: "1", title: "Movies", type: "movie", updatedAt: changedAt }] } });
  if (u.pathname === "/library/sections/1/all") {
    const start = Number(u.searchParams.get("X-Plex-Container-Start") || 0), size = Number(u.searchParams.get("X-Plex-Container-Size") || total);
    const rows = [];
    for (let i = start; i < Math.min(total, start + size); i++) rows.push(film(i));
    return json({ MediaContainer: { size: rows.length, totalSize: total, Metadata: rows } });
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
try {
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 } });
  await ctx.route((u) => !u.hostname.match(/^(127\.0\.0\.1|localhost)$/), (route) => route.abort());
  await ctx.addInitScript((url) => {
    if (!location.pathname.endsWith("plex-tuner.html") || sessionStorage.getItem("nx-seeded")) return;
    sessionStorage.setItem("nx-seeded", "1");
    localStorage.setItem("nostalgex_library_selection_seen", "1");
    localStorage.setItem("plex90_saved_auth", JSON.stringify({ token: "t", serverUrl: url, serverName: "stub", backend: "plex", userToken: "t" }));
  }, plexUrl);
  const page = await ctx.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(String(e).slice(0, 200)));
  await page.goto(`http://127.0.0.1:${files.address().port}/plex-tuner.html`);
  await page.waitForFunction((n) => typeof allItemsCache !== "undefined" && allItemsCache.length >= n * 0.95
    && CHANNELS.filter((c) => c.enabled && !c.weather && c.schedule && c.schedule[0]).length > 5, N, { timeout: 60000 });
  await page.waitForTimeout(3000);

  // What the page is asked for from here on: the titles put through the shared filter between two turns of a timer, and at each turn
  // which of the pools still hold the old library's titles (every read makes its own objects; the arrays are copied at any redraw).
  await page.evaluate(() => {
    window.playCurrentItem = async () => {};
    const CF = globalThis.NostalgexChannelFilter;
    const real = CF.filterPool;
    window.__run = null;
    const clock = performance.now.bind(performance);
    performance.now = () => (window.__run ? window.__run.t0 + (window.__run.all + window.__run.go) / 128 : clock());
    // A channel of the lineup has an id; the short pass that counts titles for Settings' suggestions has none and is not what this is about.
    CF.filterPool = function (items, channel, opts) { if (window.__run && channel.id != null) window.__run.go += items.length; return real.call(this, items, channel, opts); };
    const turn = new MessageChannel();
    turn.port1.onmessage = () => {
      const r = window.__run;
      if (!r) return;
      r.most = Math.max(r.most, r.go); r.all += r.go; r.go = 0; r.turns += 1;
      const old = r.pools.filter(([ch, first]) => ch.itemPool[0] === first).length;
      if (old > 0 && old < r.pools.length) r.mixed += 1;
      if (old === r.pools.length) r.keptTurns += 1;
      if (r.onTurn) r.onTurn(r);
      turn.port2.postMessage(0);
    };
    window.__watch = (onTurn) => {
      const pools = allChannelsUnfiltered.filter((ch) => ch.rules && !isRuntimeChannel(ch) && ch.itemPool && ch.itemPool.length).map((ch) => [ch, ch.itemPool[0]]);
      window.__run = { t0: clock(), go: 0, most: 0, all: 0, turns: 0, mixed: 0, keptTurns: 0, pools, onTurn };
      turn.port2.postMessage(0);
      return window.__run;
    };
  });

  // 1 to 4. A title is added, and the library is read again behind the guide.
  total = N + 1; changedAt = 2;
  const seen = await page.evaluate(async () => {
    const on = getEnabledChannels().filter((c) => !c.weather && c.schedule[0]);
    currentChannel = null;
    switchChannel(on[0].id, true);
    let changedTo = null;
    const r = window.__watch((run) => {
      if (changedTo === null && run.all > 0) { changedTo = on[1].id; tuneFromGuide(on[1].id); }
    });
    await fetchLibraryFromServer({ background: true, buildAllChannels: true });
    window.__run = null;
    const keys = (list) => list.map((i) => i.ratingKey).join();
    const differ = [];
    let compared = 0;
    for (const ch of allChannelsUnfiltered) {
      if (isRuntimeChannel(ch) || !ch.rules) continue;
      compared += 1;
      if (keys(filterItems(allItemsCache, ch.rules, ch.id, ch.category)) !== keys(rulePoolOf(ch))) differ.push(ch.name);
    }
    return { most: r.most, all: r.all, turns: r.turns, mixed: r.mixed, keptTurns: r.keptTurns, pools: r.pools.length, compared, differ, titles: allItemsCache.length,
      changedTo, now: currentChannel, added: allChannelsUnfiltered.some((ch) => (ch.itemPool || []).some((i) => i.title === `Film ${allItemsCache.length - 1}`)) };
  });
  check("the library was read again and put through the channels", seen.titles === N + 1 && seen.all > N * 50, JSON.stringify([seen.titles, seen.all]));
  check(`less than one whole channel (${N} titles) is filtered without giving the page back`, seen.most < N, String(seen.most));
  check("until the new pools are ready the guide keeps the old ones, never some of each", seen.pools > 20 && seen.keptTurns > 0 && seen.mixed === 0, `${seen.mixed} turns with some of each, ${seen.keptTurns} with the old`);
  check(`every pool is the one a single pass makes, in its order (${seen.compared} channels)`, seen.compared > 50 && seen.differ.length === 0, seen.differ.slice(0, 5).join());
  check("the title added on the server is on a channel", seen.added);
  check("a channel changed while it ran stays changed", seen.changedTo !== null && seen.now === seen.changedTo, `${seen.changedTo} ${seen.now}`);

  // 5. A sign-out in the middle of the filtering.
  total = N + 2; changedAt = 3;
  const out = await page.evaluate(async () => {
    let at = null;
    window.__watch((run) => { if (at === null && run.all > 0) { at = run.all; signOut(); } });
    const result = await fetchLibraryFromServer({ background: true, buildAllChannels: true }).catch((e) => `threw ${e.message}`);
    window.__run = null;
    await new Promise((r) => setTimeout(r, 300));
    return { at, result: result === undefined ? "ended" : String(result).slice(0, 80), titles: allItemsCache.length, connected: plexConnected, filled: allChannelsUnfiltered.filter((ch) => ch.rules && CHANNELS.includes(ch) && (ch.itemPool || []).length).length };
  }).catch((e) => ({ at: 0, result: `page: ${String(e.message).split("\n")[0]}` }));
  check("a sign-out while it runs ends it, and the library is not put back", out.at > 0 && out.result === "ended" && out.titles === N + 1 && out.filled === 0 && out.connected === false, JSON.stringify(out));
  check("no page errors", errors.length === 0, errors.join(" | "));
  await ctx.close();
} catch (err) {
  failures.push(`flow stopped: ${String(err.message || err).split("\n")[0]}`);
} finally {
  await browser.close(); plex.close(); files.close();
}
if (failures.length) { console.error(`background refresh freeze: ${failures.length} failed, ${passed} passed`); for (const f of failures) console.error("  FAIL " + f); process.exit(1); }
console.log(`background refresh freeze: ${passed} checks passed`);
process.exit(0);
