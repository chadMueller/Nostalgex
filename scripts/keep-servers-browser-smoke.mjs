#!/usr/bin/env node
/**
 * The servers a viewer has switched on are kept across sessions and shared by every tab (web/keep-servers).
 *
 * Before: which servers were on lived in sessionStorage, and the saved login named one server. A bookmark, a new tab or a restarted browser came
 * back with that one server: the next read (24 hours on, or the daily check) dropped every other server's titles from the guide, and a server that
 * had been switched off came back. A second tab that still had the old list brought a switched-off server back by reading and saving it.
 *
 * Now the choice (ids and names only, never an address or a token) is saved in localStorage, written wherever the session's list is written and
 * removed with the sign-in; a new session finds the addresses again through plex.tv with the saved account token; an open tab takes the shared
 * choice before it reads, and a read that finds it changed under it saves nothing. While plex.tv cannot say where a chosen server is, nothing
 * automatic reads, so the smaller set never replaces the saved guide. A visit that signed in before this takes the servers from the saved guide.
 *
 * The real plex-tuner.html, headless, against two Plex-shaped stubs and a plex.tv that is routed (it answers, answers 401, or is unreachable).
 * Each scenario is a fresh browser context. Negative control: TUNER_ROOT=/path runs another checkout (origin/main), which must fail.
 *
 * Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable `playwright`.
 * Run: `npm run test:keep-servers`. Headless only.
 */
import http from "node:http";
import { fileURLToPath } from "node:url";
import { readFileSync, existsSync, statSync } from "node:fs";
import { extname, join, normalize, resolve } from "node:path";

const { chromium } = await import(process.env.PLAYWRIGHT || "playwright");
const root = process.env.TUNER_ROOT ? resolve(process.env.TUNER_ROOT) : fileURLToPath(new URL("../", import.meta.url));

// ── The servers: A holds 3 films ("Alpha n"), B holds 3 ("Beta n"). Reads counts how often each was asked for its list of titles. ──
const reads = { A: 0, B: 0 };
const server = (key, machine, word, base) => http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  const url = new URL(req.url, "http://x");
  res.setHeader("Content-Type", "application/json");
  if (url.pathname === "/identity") return res.end(JSON.stringify({ MediaContainer: { machineIdentifier: machine, version: "1.43.4" } }));
  if (url.pathname === "/library/sections") return res.end(JSON.stringify({ MediaContainer: { size: 1, Directory: [{ key: "1", title: `${word} films`, type: "movie" }] } }));
  if (url.pathname === "/library/sections/1/all") {
    reads[key]++;
    const films = [1, 2, 3].map((n) => ({ ratingKey: `${base}${n}`, title: `${word} ${n}`, summary: "", year: 2001, duration: 5400000, type: "movie", addedAt: Math.floor(Date.now() / 1000), Genre: [{ tag: "Drama" }],
      Media: [{ container: "mp4", videoResolution: "720", bitrate: 2000, videoCodec: "h264", audioCodec: "aac", Part: [{ key: `/library/parts/${base}${n}/file.mp4` }] }] }));
    return res.end(JSON.stringify({ MediaContainer: { size: films.length, totalSize: films.length, Metadata: films } }));
  }
  res.end(JSON.stringify({ MediaContainer: { size: 0 } }));
});
const plexA = server("A", "SRV-A", "Alpha", 10);
const plexB = server("B", "SRV-B", "Beta", 20);
// A one-server Jellyfin-shaped stub: three films.
const jellyfin = http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  const u = new URL(req.url, "http://x");
  res.setHeader("Content-Type", "application/json");
  if (req.url.startsWith("/System/Info/Public")) return res.end(JSON.stringify({ ServerName: "lab", Version: "10.11.11", ProductName: "Jellyfin Server", Id: "lab" }));
  if (u.pathname === "/UserViews") return res.end(JSON.stringify({ Items: [{ Id: "lib-mov", Name: "Films", CollectionType: "movies" }], TotalRecordCount: 1 }));
  if (u.pathname === "/Items") {
    const list = [1, 2, 3].map((i) => ({ Id: `m${i}`, Name: `Jelly ${i}`, Type: "Movie", ProductionYear: 2001, Genres: ["Drama"], OfficialRating: "PG", RunTimeTicks: 54e9, ProviderIds: {}, DateCreated: "2024-01-01T00:00:00Z",
      MediaSources: [{ Id: `m${i}`, Container: "mp4", RunTimeTicks: 54e9, MediaStreams: [{ Type: "Video", Codec: "h264", Height: 720, Index: 0 }, { Type: "Audio", Codec: "aac", Index: 1 }] }] }));
    return res.end(JSON.stringify({ Items: list, TotalRecordCount: list.length }));
  }
  res.end(JSON.stringify({ Items: [], TotalRecordCount: 0 }));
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
for (const s of [plexA, plexB, jellyfin, files]) await new Promise((r) => s.listen(0, "127.0.0.1", r));
const addr = { A: `http://127.0.0.1:${plexA.address().port}`, B: `http://127.0.0.1:${plexB.address().port}`, J: `http://127.0.0.1:${jellyfin.address().port}` };
const base = `http://127.0.0.1:${files.address().port}`;

// ── plex.tv, routed: "ok" lists both servers, "noB" lists only A, "down" is unreachable, "401" refuses the login. ──
let plexTv = "ok";
const resourcesJson = () => {
  const one = (name, id, tok, uri) => ({ name, provides: "server", clientIdentifier: id, accessToken: tok, owned: true, presence: true, connections: [{ uri, protocol: "http", local: true, relay: false, address: "127.0.0.1" }] });
  return [one("alpha", "SRV-A", "tokA", addr.A), ...(plexTv === "noB" ? [] : [one("beta", "SRV-B", "tokB", addr.B)])];
};

let passed = 0;
const failures = [];
const check = (label, ok, detail = "") => { if (ok) passed += 1; else failures.push(`${label}${detail ? `: ${detail}` : ""}`); };
const browser = await chromium.launch({ headless: true });
// A page that lacks something a scenario calls (main has no toggleServerInSettings) is a failed check, not a crash.
process.on("uncaughtException", (e) => { console.log(`keep servers: FAIL the page lacks what the scenario needs: ${String(e.message || e).split("\n")[0].slice(0, 200)}`); console.log(`keep servers: ${failures.length + 1} failed, ${passed} passed`); for (const f of failures) console.log(`  FAIL ${f}`.slice(0, 300)); process.exit(1); });

const T0 = Date.parse("2026-12-30T12:00:00Z");
const HOUR = 3600000;

async function newContext(at = T0) {
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  await ctx.clock.setFixedTime(at);
  await ctx.route((u) => !u.hostname.match(/^(127\.0\.0\.1|localhost)$/), async (route) => {
    const url = route.request().url();
    if (/^https:\/\/plex\.tv\/api\/v2\/resources/.test(url)) {
      if (plexTv === "down") return route.abort();
      if (plexTv === "401") return route.fulfill({ status: 401, contentType: "application/json", headers: { "access-control-allow-origin": "*" }, body: "{}" });
      return route.fulfill({ status: 200, contentType: "application/json", headers: { "access-control-allow-origin": "*", "access-control-allow-headers": "*" }, body: JSON.stringify(resourcesJson()) });
    }
    if (/^https:\/\/plex\.tv\/api\/v2\/user/.test(url)) {
      if (plexTv === "down") return route.abort();
      if (plexTv === "401") return route.fulfill({ status: 401, contentType: "application/json", headers: { "access-control-allow-origin": "*" }, body: "{}" });
      return route.fulfill({ status: 200, contentType: "application/json", headers: { "access-control-allow-origin": "*", "access-control-allow-headers": "*" }, body: "{}" });
    }
    return route.abort();
  });
  return ctx;
}

/** The session a visit that picked both servers has: the sign-in (what the landing page saves), the picked servers, the list plex.tv gave. */
const bothSession = () => ({
  two: [
    { name: "alpha", url: addr.A, token: "tokA", connections: [{ uri: addr.A }], machineIdentifier: "SRV-A" },
    { name: "beta", url: addr.B, token: "tokB", connections: [{ uri: addr.B }], machineIdentifier: "SRV-B" },
  ],
  found: [
    { name: "alpha", connections: [{ uri: addr.A, protocol: "http", local: true, relay: false }], accessToken: "tokA", owned: true, presence: true, machineIdentifier: "SRV-A" },
    { name: "beta", connections: [{ uri: addr.B, protocol: "http", local: true, relay: false }], accessToken: "tokB", owned: true, presence: true, machineIdentifier: "SRV-B" },
  ],
});

/** A tab. `session`: the sessionStorage a tab that was in the middle of a session has (the picked servers); none for a new tab or a restarted browser. */
async function openTab(ctx, { session = false, backend = "plex", wait = true } = {}) {
  const auth = backend === "plex"
    ? { backend: "plex", token: "tokA", userToken: "tokU", serverUrl: addr.A, serverName: "alpha" }
    : { backend, token: "t", serverUrl: addr.J, serverName: "lab", jellyfinUserId: "u" };
  const both = bothSession();
  const page = await ctx.newPage();
  await page.addInitScript(([a, s, kind]) => {
    if (!location.pathname.endsWith("plex-tuner.html")) return;
    if (!localStorage.getItem("plex90_saved_auth") && !localStorage.getItem("nx-test-signed-out")) localStorage.setItem("plex90_saved_auth", JSON.stringify(a));
    // A first setup shows CHOOSE YOUR LIBRARIES and waits for CONTINUE; these visits are about the servers, so the choice has been confirmed already.
    if (!localStorage.getItem("nostalgex_library_selection_seen") && !localStorage.getItem("nx-test-signed-out")) localStorage.setItem("nostalgex_library_selection_seen", "1");
    if (s && !sessionStorage.getItem("nx-seeded")) {
      sessionStorage.setItem("nx-seeded", "1");
      sessionStorage.setItem("plex90_token", "tokA");
      sessionStorage.setItem("plex90_user_token", "tokU");
      sessionStorage.setItem("plex90_server_url", a.serverUrl);
      sessionStorage.setItem("plex90_server_name", a.serverName);
      sessionStorage.setItem("plex90_selected_servers", JSON.stringify(s.two));
      sessionStorage.setItem("plex90_discovered_servers", JSON.stringify(s.found));
    }
  }, [auth, session ? both : null, backend]);
  await page.goto(`${base}/plex-tuner.html`);
  if (wait) await settled(page);
  return page;
}
const settled = async (page, min = 1) => {
  await page.waitForFunction((n) => typeof allItemsCache !== "undefined" && allItemsCache.length >= n && document.getElementById("loading-library").style.display !== "flex", min, { timeout: 60000 }).catch(() => {});
  await page.waitForTimeout(800);
};
const pause = (ms) => new Promise((r) => setTimeout(r, ms));
/** Waits for a stub to be asked for its titles `n` more times than it has been, or gives up. */
const readsReach = async (key, n, ms = 25000) => { const end = Date.now() + ms; while (Date.now() < end && reads[key] < n) await pause(100); return reads[key] >= n; };
const view = (page) => page.evaluate(async () => {
  const c = await NostalgexStorage.libraryCache.load().catch(() => null);
  const n = (list, re) => list.filter((i) => re.test(i.title || "")).length;
  const sv = c ? c.items : [];
  return {
    screen: { alpha: n(allItemsCache, /^Alpha/), beta: n(allItemsCache, /^Beta/) },
    saved: { alpha: n(sv, /^Alpha/), beta: n(sv, /^Beta/), incomplete: !!c && c.incomplete === true },
    servers: selectedServers.map((s) => s.machineIdentifier || s.name),
    missing: typeof serversMissing === "undefined" ? ["page has no serversMissing"] : serversMissing.map((m) => `${m.id}:${m.why}`),   // main has none: a failed check, not a throw
    choice: (JSON.parse(localStorage.getItem("nostalgex_servers_on") || "null") || { servers: [] }).servers.map((s) => s.id),
  };
});
const choiceText = (page) => page.evaluate(() => localStorage.getItem("nostalgex_servers_on"));
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
/** Waits for a background read to have saved: both libraries for `wantBeta`, or none of the second. */
// Asked from here: waitForFunction does not wait for an async condition (the promise itself counts as true).
const untilSaved = async (page, test, ms = 25000) => {
  const end = Date.now() + ms;
  for (;;) {
    const c = await page.evaluate(() => NostalgexStorage.libraryCache.load().then((v) => (v ? { all: v.items.length, alpha: v.items.filter((i) => /^Alpha/.test(i.title || "")).length, beta: v.items.filter((i) => /^Beta/.test(i.title || "")).length } : null)).catch(() => null)).catch(() => null);
    if (c && test(c)) return true;
    if (Date.now() >= end) return false;
    await pause(100);
  }
};
const saves = async (page, wantBeta, ms = 25000) => await untilSaved(page, (c) => (wantBeta ? c.beta === 3 : c.beta === 0), ms)
  // The save comes before the end of the read; what the page says about it comes after.
  && page.waitForFunction(() => !/UPDATING/.test((document.getElementById("cfg-load-status-title") || {}).textContent || ""), null, { timeout: ms }).then(() => true).catch(() => false);

// A first visit that picked both servers. Leaves a saved guide of both and the choice in localStorage.
async function twoServerVisit(ctx, label) {
  plexTv = "ok"; reads.A = 0; reads.B = 0;
  const page = await openTab(ctx, { session: true });
  await readsReach("A", 1); await readsReach("B", 1);
  await page.waitForTimeout(1500);
  const v = await view(page);
  check(`${label}: the first visit reads both servers into the guide`, v.screen.alpha === 3 && v.screen.beta === 3 && v.saved.beta === 3, JSON.stringify(v));
  return page;
}

// 1. A new session 25 hours later (a bookmark, a new tab, a restarted TV browser): both servers are still on.
{
  const ctx = await newContext();
  const first = await twoServerVisit(ctx, "two servers");
  check("two servers: the choice is saved as ids and names only", (await choiceText(first)) === JSON.stringify({ servers: [{ id: "SRV-A", name: "alpha" }, { id: "SRV-B", name: "beta" }] }), await choiceText(first));
  const readsBefore = reads.A;
  await first.close();
  await ctx.clock.setFixedTime(T0 + 25 * HOUR);
  const tab = await openTab(ctx);
  await readsReach("A", readsBefore + 1);
  await saves(tab, true);
  const v = await view(tab);
  check("two servers: a new session 25 hours on reads both servers", v.servers.length === 2 && v.servers.includes("SRV-A") && v.servers.includes("SRV-B"), JSON.stringify(v));
  check("two servers: the guide still holds the second server's titles", v.screen.alpha === 3 && v.screen.beta === 3, JSON.stringify(v.screen));
  check("two servers: and so does the saved guide", v.saved.alpha === 3 && v.saved.beta === 3, JSON.stringify(v.saved));
  const beta = await tab.evaluate(() => { const it = allItemsCache.find((i) => /^Beta/.test(i.title)); return it ? { url: it.serverUrl, token: it.serverToken, open: !!openInTarget(it) } : null; });
  check("two servers: a title of the second server plays from its own address and token (found again through plex.tv)", beta && beta.url === addr.B && beta.token === "tokB", JSON.stringify(beta));
  check("two servers: and OPEN IN PLEX knows its server", beta && beta.open === true, JSON.stringify(beta));
  const tokens = await tab.evaluate(() => localStorage.getItem("nostalgex_servers_on"));
  check("two servers: no address or token went into the saved choice", !/tok|http|127\.0/.test(tokens || ""), tokens);
  await ctx.close();
}

// 2. The first server (the one signed in with) is switched off, then a new session: it stays off.
{
  const ctx = await newContext();
  const first = await twoServerVisit(ctx, "main off");
  await first.evaluate(() => toggleServerInSettings("SRV-A", "alpha"));
  await readsReach("B", 2);
  await untilSaved(first, (c) => c.all === 3 && c.alpha === 0);
  const v1 = await view(first);
  check("main off: switched off here, the guide and the saved guide hold only the second server", v1.screen.alpha === 0 && v1.saved.alpha === 0 && v1.saved.beta === 3, JSON.stringify(v1));
  check("main off: the choice says so", same(v1.choice, ["SRV-B"]), JSON.stringify(v1.choice));
  const readsA = reads.A, readsB = reads.B;
  await first.close();
  await ctx.clock.setFixedTime(T0 + 25 * HOUR);
  const tab = await openTab(ctx);
  await readsReach("B", readsB + 1);
  await saves(tab, true).then(() => {});
  await tab.waitForTimeout(1500);
  const v = await view(tab);
  check("main off: a new session reads the second server only", same(v.servers, ["SRV-B"]), JSON.stringify(v.servers));
  check("main off: the switched-off server is not asked", reads.A === readsA, `${readsA} -> ${reads.A}`);
  check("main off: and does not come back into the guide or the saved guide", v.screen.alpha === 0 && v.saved.alpha === 0 && v.saved.beta === 3, JSON.stringify(v));
  await ctx.close();
}

// 3. A visit that signed in before the choice was kept (no saved choice): the servers come from the saved guide, and the guide does not shrink.
for (const tvMode of ["ok", "down"]) {
  const ctx = await newContext();
  const first = await twoServerVisit(ctx, `first visit (plex.tv ${tvMode})`);
  await first.evaluate(() => localStorage.removeItem("nostalgex_servers_on"));   // as if the choice had never been kept
  const readsBefore = reads.A;
  await first.close();
  await ctx.clock.setFixedTime(T0 + 25 * HOUR);
  plexTv = tvMode;
  const tab = await openTab(ctx);
  if (tvMode === "ok") { await readsReach("A", readsBefore + 1); await saves(tab, true); } else await tab.waitForTimeout(5000);
  const v = await view(tab);
  check(`first visit (plex.tv ${tvMode}): the guide does not shrink`, v.screen.alpha === 3 && v.screen.beta === 3 && v.saved.alpha === 3 && v.saved.beta === 3, JSON.stringify(v));
  if (tvMode === "ok") {
    check("first visit: the servers were taken from the saved guide and kept", v.servers.length === 2 && same(v.choice.slice().sort(), ["SRV-A", "SRV-B"]), JSON.stringify({ s: v.servers, c: v.choice }));
  } else {
    check("first visit (plex.tv down): nothing read automatically", reads.A === readsBefore, `${readsBefore} -> ${reads.A}`);
    check("first visit (plex.tv down): the second server is known to be missing, not dropped", v.missing.length === 1 && v.missing[0].startsWith("SRV-B:unknown"), JSON.stringify(v.missing));
  }
  await ctx.close();
}
plexTv = "ok";

// 4. plex.tv unreachable in a new session: no startup read, no check, RESCAN counts the server as failed and saves nothing smaller; and when plex.tv is back the full list is read.
{
  const ctx = await newContext();
  const first = await twoServerVisit(ctx, "plex.tv down");
  const readsA = reads.A, readsB = reads.B;
  await first.close();
  await ctx.clock.setFixedTime(T0 + 25 * HOUR);
  plexTv = "down";
  const tab = await openTab(ctx);
  await tab.waitForTimeout(5000);
  let v = await view(tab);
  check("plex.tv down: the saved guide is shown whole", v.screen.alpha === 3 && v.screen.beta === 3, JSON.stringify(v.screen));
  check("plex.tv down: nothing read at start-up, though the guide is 25 hours old", reads.A === readsA && reads.B === readsB, `A ${readsA} -> ${reads.A}, B ${readsB} -> ${reads.B}`);
  await ctx.clock.setFixedTime(T0 + 32 * HOUR);
  await tab.evaluate(() => refreshLibraryIfChanged());
  await tab.waitForTimeout(2500);
  check("plex.tv down: the check 7 hours on reads nothing either", reads.A === readsA && reads.B === readsB, `A ${readsA} -> ${reads.A}`);
  check("plex.tv down: the saved guide is untouched", (await view(tab)).saved.beta === 3);
  await tab.evaluate(() => rescanLibrary({ cause: "rescan" }).catch(() => {}));
  await readsReach("A", readsA + 1);
  await tab.waitForTimeout(3500);
  v = await view(tab);
  check("plex.tv down: RESCAN reads what it can", reads.A === readsA + 1 && reads.B === readsB, `A ${readsA} -> ${reads.A}`);
  check("plex.tv down: RESCAN does not replace the saved guide with the smaller one", v.saved.alpha === 3 && v.saved.beta === 3, JSON.stringify(v.saved));
  const gaps = await tab.evaluate(() => localStorage.getItem("nostalgex_scan_gaps") || "");
  check("plex.tv down: the missing server is counted as failed, under the usual rules", /srv\|SRV-B/.test(gaps), gaps.slice(0, 160));
  // plex.tv answers again (five minutes on): the tab finds the server and the next read is whole.
  plexTv = "ok";
  await ctx.clock.setFixedTime(T0 + 32 * HOUR + 10 * 60000);
  await tab.evaluate(() => syncServerChoice());
  v = await view(tab);
  check("plex.tv back: the server is found again", v.servers.length === 2 && v.missing.length === 0, JSON.stringify({ s: v.servers, m: v.missing }));
  await tab.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {}));
  await saves(tab, true);
  v = await view(tab);
  check("plex.tv back: the read that follows holds both servers", v.screen.beta === 3 && v.saved.alpha === 3 && v.saved.beta === 3, JSON.stringify(v));
  await ctx.close();
}
plexTv = "ok";

// 5. Two tabs, one server switched off in the first: the second does not bring it back.
{
  const ctx = await newContext();
  const tab1 = await twoServerVisit(ctx, "two tabs");
  const tab2 = await openTab(ctx);   // a second tab: a new session, found the servers again from the choice
  const v2 = await view(tab2);
  check("two tabs: the second tab starts with both servers", v2.servers.length === 2, JSON.stringify(v2.servers));
  await tab1.evaluate(() => toggleServerInSettings("SRV-B", "beta"));
  await untilSaved(tab1, (c) => c.all === 3 && c.beta === 0);
  await tab2.waitForTimeout(1500);
  const v2b = await view(tab2);
  check("two tabs: the second tab takes the shared choice before it reads", same(v2b.servers, ["SRV-A"]), JSON.stringify(v2b.servers));
  const readsB = reads.B;
  await tab2.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {}));
  await tab2.waitForTimeout(3500);
  const vs = await view(tab1);
  check("two tabs: the second tab's read does not ask the switched-off server", reads.B === readsB, `${readsB} -> ${reads.B}`);
  check("two tabs: nor does the saved guide get it back", vs.saved.beta === 0 && vs.saved.alpha === 3, JSON.stringify(vs.saved));
  // And the other order: a read that began with the old choice stops when the choice changes under it.
  await ctx.close();
}

// 6. Sign-out and a refused login clear the choice.
{
  const ctx = await newContext();
  const first = await twoServerVisit(ctx, "sign-out");
  check("sign-out: the choice is saved before", (await choiceText(first)) !== null);
  await first.evaluate(() => signOut());
  check("sign-out: it is gone after", (await choiceText(first)) === null, String(await choiceText(first)));
  await ctx.close();
}
{
  const ctx = await newContext();
  const first = await twoServerVisit(ctx, "refused login");
  await first.close();
  plexTv = "401";
  const tab = await openTab(ctx, { wait: false });
  await tab.waitForTimeout(3000);
  check("refused login: the choice goes with the login", (await choiceText(tab)) === null, String(await choiceText(tab)));
  plexTv = "ok";
  await ctx.close();
}

// 6b. Sign-out in one tab removes the login and the choice, and another open tab does not write them back.
{
  const ctx = await newContext();
  const tab1 = await twoServerVisit(ctx, "sign-out in one tab");
  const tab2 = await openTab(ctx);
  check("sign-out in one tab: the other tab has both servers", (await view(tab2)).servers.length === 2);
  await tab1.evaluate(() => signOut());
  await tab2.waitForTimeout(600);
  const gone = await tab2.evaluate(() => ({ choice: localStorage.getItem("nostalgex_servers_on"), login: localStorage.getItem("plex90_saved_auth") }));
  check("sign-out in one tab: the login and the choice are gone", gone.choice === null && gone.login === null, JSON.stringify(gone));
  await tab2.evaluate(() => toggleServerInSettings("SRV-B", "beta").catch(() => {}));   // the other tab changes its servers after that
  await tab2.waitForTimeout(1500);
  const after = await tab2.evaluate(() => ({ choice: localStorage.getItem("nostalgex_servers_on"), login: localStorage.getItem("plex90_saved_auth") }));
  check("sign-out in one tab: the other tab does not write the choice or the login back", after.choice === null && after.login === null, JSON.stringify(after));
  await ctx.close();
}

// 7. A server plex.tv does not list any more is counted as a failed one (the usual 3 reads and 24 hours) and the guide does not shrink at once;
// when it is given up on, it also leaves the saved choice, so "1 SERVER MISSING" does not stay for ever. Nothing is removed when plex.tv did
// not answer, and never the last server.
{
  const ctx = await newContext();
  const first = await twoServerVisit(ctx, "gone server");
  const readsA = reads.A;
  await first.close();
  await ctx.clock.setFixedTime(T0 + 25 * HOUR);
  plexTv = "noB";
  const tab = await openTab(ctx);
  await readsReach("A", readsA + 1);
  await tab.waitForTimeout(3500);
  const v = await view(tab);
  check("gone server: it is remembered as missing, not dropped", v.missing.length === 1 && v.missing[0].startsWith("SRV-B:gone"), JSON.stringify(v.missing));
  check("gone server: the first read that loses it does not replace the saved guide", v.saved.alpha === 3 && v.saved.beta === 3, JSON.stringify(v.saved));
  check("gone server: and the choice still names it (3 reads and 24 hours are not up)", v.choice.includes("SRV-B"), JSON.stringify(v.choice));
  plexTv = "ok";
  await ctx.close();
}
const GAPS = (at) => JSON.stringify({ "srv|SRV-B": { n: 3, first: at - 10 * HOUR, last: at } });   // 3 failed reads, the first long over 24 hours ago
for (const mode of ["noB", "down"]) {
  const gone = mode === "noB";
  const label = gone ? "gone server given up" : "plex.tv down, server given up";
  const ctx = await newContext();
  const first = await twoServerVisit(ctx, label);
  await first.evaluate((g) => localStorage.setItem("nostalgex_scan_gaps", g), GAPS(T0));
  const readsA = reads.A;
  await first.close();
  await ctx.clock.setFixedTime(T0 + 25 * HOUR);
  plexTv = mode;
  const tab = await openTab(ctx);
  if (gone) { await readsReach("A", readsA + 1); await saves(tab, false); } else { await tab.waitForTimeout(3000); await tab.evaluate(() => rescanLibrary({ cause: "rescan" }).catch(() => {})); await readsReach("A", readsA + 1); await tab.waitForTimeout(3500); }
  let v = await view(tab);
  const line = await tab.evaluate(() => (document.getElementById("cfg-load-status-title") || {}).textContent || "");
  check(`${label}: the read that gives it up is saved without it`, v.saved.alpha === 3 && v.saved.beta === 0, JSON.stringify(v.saved));
  check(`${label}: and says 1 SERVER MISSING once`, /1 SERVER MISSING/.test(line), line);
  if (gone) {
    check(`${label}: the server leaves the saved choice`, same(v.choice, ["SRV-A"]) && v.missing.length === 0, JSON.stringify({ c: v.choice, m: v.missing }));
    // The next read says nothing is missing.
    await ctx.clock.setFixedTime(T0 + 52 * HOUR);
    const tab2 = await openTab(ctx, { wait: false });
    await readsReach("A", reads.A + 1).catch(() => {});
    await tab2.waitForTimeout(5000);
    const line2 = await tab2.evaluate(() => (document.getElementById("cfg-load-status-title") || {}).textContent || "");
    check(`${label}: the next read does not say a server is missing`, !/MISSING/.test(line2) && same((await view(tab2)).choice, ["SRV-A"]), `${line2} ${JSON.stringify((await view(tab2)).choice)}`);
  } else {
    check(`${label}: but plex.tv did not answer, so nothing is removed from the choice`, v.choice.includes("SRV-B") && v.choice.includes("SRV-A"), JSON.stringify(v.choice));
    check(`${label}: and the server is still counted as one that could not be found`, v.missing.length === 1 && v.missing[0].startsWith("SRV-B:unknown"), JSON.stringify(v.missing));
  }
  plexTv = "ok";
  await ctx.close();
}
{
  // Never the last server.
  const ctx = await newContext();
  const tab = await twoServerVisit(ctx, "last server");
  const kept = await tab.evaluate(() => { selectedServers = []; serversMissing = [{ id: "SRV-B", name: "beta", why: "gone" }]; dropGoneServers(["SRV-B"]); return serversMissing.length; });
  check("last server: a given-up server that is the only one left is not removed", kept === 1, String(kept));
  await ctx.close();
}

// 8. Signing in at the server picker (an account with several servers) saves the login and the choice: a new session is signed in with both.
{
  const ctx = await newContext();
  const page = await ctx.newPage();
  await page.addInitScript(() => {
    if (!location.pathname.endsWith("plex-tuner.html") || sessionStorage.getItem("nx-seeded")) return;
    sessionStorage.setItem("nx-seeded", "1");
    sessionStorage.setItem("plex90_token", "tokU");
    sessionStorage.setItem("plex90_pick_server", "1");
  });
  await page.goto(`${base}/plex-tuner.html`);
  await page.waitForFunction(() => typeof discoveredServers !== "undefined" && discoveredServers.length === 2, null, { timeout: 15000 }).catch(() => {});
  await page.evaluate(() => { selectedServerIndices = new Set([0, 1]); confirmMultiServerSelection(); });
  await page.waitForFunction(() => !!localStorage.getItem("nostalgex_servers_on"), null, { timeout: 15000 }).catch(() => {});
  const auth = await page.evaluate(() => JSON.parse(localStorage.getItem("plex90_saved_auth") || "null"));
  check("picker sign-in: the login is saved, as the landing page saves a one-server login", auth && auth.backend === "plex" && auth.serverUrl === addr.A && auth.userToken === "tokU", JSON.stringify(auth && { b: auth.backend, u: auth.serverUrl }));
  await page.close();
  const tab = await ctx.newPage();
  await tab.goto(`${base}/plex-tuner.html`);
  await tab.waitForFunction(() => typeof selectedServers !== "undefined" && selectedServers.length === 2, null, { timeout: 15000 }).catch(() => {});
  const ids = await tab.evaluate(() => selectedServers.map((s) => s.machineIdentifier));
  check("picker sign-in: a new tab comes back with both servers", ids.length === 2 && ids.includes("SRV-A") && ids.includes("SRV-B"), JSON.stringify(ids));
  await ctx.close();
}

// 9. Jellyfin and Emby (one server) keep nothing and do not ask plex.tv.
{
  const ctx = await newContext();
  let asked = 0;
  ctx.on("request", (r) => { if (/plex\.tv/.test(r.url())) asked++; });
  const tab = await openTab(ctx, { backend: "jellyfin" });
  await settled(tab, 3);
  const n = await tab.evaluate(() => allItemsCache.length);
  check("jellyfin: the library loads as before", n >= 3, String(n));
  check("jellyfin: no choice of servers is kept", (await choiceText(tab)) === null, String(await choiceText(tab)));
  check("jellyfin: plex.tv is not asked", asked === 0, String(asked));
  await ctx.close();
}

await browser.close();
for (const s of [plexA, plexB, jellyfin, files]) s.close();
if (failures.length) {
  console.error(`keep servers: ${failures.length} failed, ${passed} passed`);
  for (const f of failures) console.error(`  FAIL ${f}`);
  process.exit(1);
}
console.log(`keep servers: ${passed} checks passed`);
process.exit(0);
