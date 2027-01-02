#!/usr/bin/env node
/**
 * OPEN IN PLEX is offered to a viewer who signed in on the start page or came back with a saved login, in the real plex-tuner.html (headless).
 *
 * The link needs the server's id. plex.tv gives it when the servers are chosen in the tuner, but the start page's sign-in and a saved login keep
 * only the address, so for them the button was never there. The server answers its own id at /identity, and the page asks for it, as it already
 * asks a Jellyfin or Emby server for its id. It sends the token: without it the browser does not let the page read the answer.
 *
 *   1. With a saved login the button comes up, for that server and the title on screen.
 *   2. A server that does not answer leaves it out, without an error, and is asked again no more than once a minute.
 *   3. The id is for the link only: the libraries a viewer switched off are kept under the server's name for such a login, and stay off.
 *
 * Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable `playwright`.
 * Run: `npm run test:open-in-plex`.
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
const hasToken = (req) => req.headers["x-plex-token"] === "t" || new URL(req.url, "http://x").searchParams.get("X-Plex-Token") === "t";
const plex = http.createServer((req, res) => {
  // As a real server: an answer to a request without the token can be read by Plex's own web app alone.
  res.setHeader("Access-Control-Allow-Origin", req.method === "OPTIONS" || hasToken(req) ? "*" : "https://app.plex.tv");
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
  const link = (page) => page.evaluate(() => {
    const a = document.getElementById("info-open-in");
    return { hidden: a.hidden, href: a.getAttribute("href"), text: a.textContent.trim(), key: shownInfoItem && String(shownInfoItem.ratingKey) };
  });
  {
    const { ctx, page } = await open();
    await page.waitForFunction(() => !document.getElementById("info-open-in").hidden, null, { timeout: 8000 }).catch(() => {});
    const got = await link(page);
    check("a saved login has the button", !got.hidden && got.text === "OPEN IN PLEX", JSON.stringify(got));
    check("it opens this title on this server", got.href === `https://app.plex.tv/desktop/#!/server/stub-machine/details?key=${encodeURIComponent(`/library/metadata/${got.key}`)}`, String(got.href));
    await page.waitForTimeout(1200);   // past the draws of the first tune
    const id = await page.evaluate(() => getEnabledChannels().find((x) => !x.weather && x.schedule[0] && x.id !== currentChannel).id);
    await page.click(`#grid-body .grid-row[data-channel-id="${id}"]`);
    const next = await page.evaluate((c) => String(CHANNELS.find((x) => x.id === c).schedule[0].ratingKey), id);
    await page.waitForTimeout(500);
    const after = await link(page);
    check("on another channel it opens that title", next !== got.key && String(after.href).endsWith(encodeURIComponent(`/library/metadata/${next}`)), `${after.href} for ${next}`);
    const ids = await page.evaluate(() => ({ kept: selectedServers.map((s) => s.machineIdentifier), under: NostalgexLibrarySelection.plexServerId(selectedServers[0]) }));
    check("the libraries are still kept under the server's name", ids.under === "stub" && ids.kept.join() === "", JSON.stringify(ids));
    await ctx.close();
  }
  {
    state.identity = false;
    const { ctx, page } = await open();
    let asked = 0;
    page.on("request", (r) => { if (r.url().endsWith("/identity")) asked += 1; });
    await page.waitForTimeout(3500);
    const got = await link(page);
    check("a server that does not answer: no button", got.hidden && !got.href, JSON.stringify(got));
    check("and it is not asked every second", asked <= 1, String(asked));
    await ctx.close();
  }
  check("no page errors", errors.length === 0, errors.join(" | "));
} catch (err) {
  failures.push(`flow stopped: ${String(err.message || err).split("\n")[0]}`);
} finally {
  await browser.close(); plex.close(); files.close();
}
if (failures.length) { console.error(`open in plex: ${failures.length} failed, ${passed} passed`); for (const f of failures) console.error("  FAIL " + f); process.exit(1); }
console.log(`open in plex: ${passed} checks passed`);
process.exit(0);
