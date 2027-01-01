#!/usr/bin/env node
/**
 * Settings, the server list: turning a server on looks for its address first, which takes up to
 * 5 seconds, and nothing on screen says so.
 *
 * Before: a second press in that time added the server a second time, so every title on it was in
 * the library twice. And a sign-out in that time did not stop it: the server was added after the
 * sign-out, its library was read, saved in the browser and put in the guide.
 *
 * The real plex-tuner.html, headless, over two stub Plex servers.
 * Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable
 * `playwright`. Run: `npm run test:server-switch`.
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

/** A Plex server with one movie library. `state` can be changed while it runs. */
async function plexServer(id, films, state = {}) {
  const log = [];
  const server = http.createServer(async (req, res) => {
    res.setHeader("Access-Control-Allow-Origin", "*");
    res.setHeader("Access-Control-Allow-Headers", "*");
    if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
    const url = new URL(req.url, "http://x");
    log.push(url);
    res.setHeader("Content-Type", "application/json");
    const answer = (container) => res.end(JSON.stringify({ MediaContainer: container }));
    if (url.pathname === "/identity") {
      if (state.identityMs) await new Promise((r) => setTimeout(r, state.identityMs));
      return answer({ machineIdentifier: id, version: "1.43.4" });
    }
    if (url.pathname === "/library/sections") {
      if (state.sectionsStatus) { res.writeHead(state.sectionsStatus); return res.end("{}"); }
      return answer({ Directory: [{ key: "1", title: "Movies", type: "movie" }] });
    }
    if (url.pathname === "/library/sections/1/all") return answer({ size: films.length, totalSize: films.length, Metadata: films });
    return answer({ size: 0, Metadata: [] });
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  return { id, name: id.toUpperCase(), url: `http://127.0.0.1:${server.address().port}`, log, state, close: () => server.close() };
}
const film = (key, title, more = {}) => ({
  ratingKey: String(key), title, summary: "", year: 1988, duration: 5400000, type: "movie", viewCount: 5, addedAt: 1700000000,
  Genre: [{ tag: "Action" }],
  Media: [{ container: "mp4", videoResolution: "720", bitrate: 2000, videoCodec: "h264", audioCodec: "aac", Part: [{ key: `/library/parts/${key}/file.mp4` }] }],
  ...more,
});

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

/** Opens the tuner signed in to both servers, as in the tab they were chosen in. */
async function open(servers) {
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  await ctx.route((u) => !u.hostname.match(/^(127\.0\.0\.1|localhost)$/), (route) => route.abort());
  const chosen = servers.map((s) => ({ name: s.name, url: s.url, token: "t", connections: [{ uri: s.url, protocol: "http", local: true }], machineIdentifier: s.id }));
  await ctx.addInitScript(([list]) => {
    if (sessionStorage.getItem("nx-seeded")) return;
    sessionStorage.setItem("nx-seeded", "1");
    localStorage.setItem("nostalgex_library_selection_seen", "1");
    sessionStorage.setItem("plex90_token", "t");
    sessionStorage.setItem("plex90_server_url", list[0].url);
    sessionStorage.setItem("plex90_server_name", list[0].name);
    sessionStorage.setItem("plex90_selected_servers", JSON.stringify(list));
  }, [chosen]);
  const page = await ctx.newPage();
  const logs = [];
  page.on("console", (m) => logs.push(m.text()));
  await page.goto(`${base}/plex-tuner.html`);
  return { ctx, page, logs };
}

const a = await plexServer("server-a", Array.from({ length: 6 }, (_, i) => film(100 + i, `A ${i}`)));
const b = await plexServer("server-b", Array.from({ length: 4 }, (_, i) => film(200 + i, `B ${i}`)), { identityMs: 1200 });

/** Signed in to A alone, with B in the list of servers and off. */
async function signedInToA() {
  const opened = await open([a]);
  await opened.page.waitForFunction(() => allItemsCache.length === 6 && !document.getElementById("loading-library").getClientRects().length, null, { timeout: 30000 });
  await opened.page.evaluate((list) => {
    discoveredServers = list;
    updateConfigPlexStatus();
  }, [a, b].map((s) => ({ name: s.name, owned: true, presence: true, accessToken: "t", machineIdentifier: s.id, connections: [{ uri: s.url, protocol: "http", local: true, relay: false }] })));
  b.log.length = 0;
  return opened;
}
const press = (page) => page.evaluate(() => document.querySelectorAll("#cfg-server-list-items .cfg-row")[1].click());
const reads = () => b.log.filter((u) => u.pathname === "/library/sections/1/all").length;
const state = (page) => page.evaluate(() => ({
  servers: selectedServers.map((s) => s.name),
  items: allItemsCache.length,
  different: new Set(allItemsCache.map((i) => `${i.serverUrl}|${i.ratingKey}`)).size,
}));

{
  const { ctx, page } = await signedInToA();
  await press(page);
  await page.waitForFunction(() => allItemsCache.length > 6, null, { timeout: 20000 }).catch(() => {});
  const s = await state(page);
  check("one press: B is on, 10 films", s.servers.join() === "SERVER-A,SERVER-B" && s.items === 10, JSON.stringify(s));
  await press(page);
  await page.waitForFunction(() => allItemsCache.length === 6, null, { timeout: 20000 }).catch(() => {});
  const off = await state(page);
  check("pressed again once it is on: B is off, 6 films", off.servers.join() === "SERVER-A" && off.items === 6, JSON.stringify(off));
  await press(page);
  await page.waitForFunction(() => allItemsCache.length > 6, null, { timeout: 20000 }).catch(() => {});
  const on = await state(page);
  check("and on again", on.servers.join() === "SERVER-A,SERVER-B" && on.items === 10, JSON.stringify(on));
  await ctx.close();
}
{
  const { ctx, page } = await signedInToA();
  await press(page);
  await page.waitForTimeout(200);
  await press(page);
  await page.waitForFunction(() => allItemsCache.length > 6, null, { timeout: 20000 }).catch(() => {});
  await page.waitForTimeout(1500);
  const s = await state(page);
  check("two presses while it looks for the address: B is on once", s.servers.join() === "SERVER-A,SERVER-B", s.servers.join());
  check("two presses while it looks for the address: every film is there once", s.items === 10 && s.different === 10, JSON.stringify(s));
  await ctx.close();
}
{
  const { ctx, page } = await signedInToA();
  await press(page);
  await page.waitForTimeout(200);
  await page.evaluate(() => signOut());
  await page.waitForTimeout(3500);   // past the answer from B, and time for a scan
  const s = await page.evaluate(async () => ({
    servers: selectedServers.length, saved: !!(await NostalgexStorage.libraryCache.load().catch(() => null)),
    session: sessionStorage.getItem("plex90_selected_servers"), channel: currentChannel,
  }));
  check("signed out while it looks for the address: no server is on", s.servers === 0 && s.session === null, JSON.stringify(s));
  check("signed out while it looks for the address: B's library is not read", reads() === 0, String(reads()));
  check("signed out while it looks for the address: nothing is saved and no channel is on", s.saved === false && s.channel === null, JSON.stringify(s));
  await ctx.close();
}

await browser.close();
a.close(); b.close();
files.close();
if (failures.length) {
  console.error(`server switch: ${failures.length} failed, ${passed} passed`);
  for (const f of failures) console.error(`  FAIL ${f}`);
  process.exit(1);
}
console.log(`server switch: ${passed} checks passed`);
process.exit(0);
