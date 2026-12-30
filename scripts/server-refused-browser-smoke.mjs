#!/usr/bin/env node
/**
 * One Plex server that says no (401 or 403) must not sign the viewer out or empty the guide (web, Docker 1.0.28).
 *
 * Before: any 401/403 from one server (its library list, a section page) ended the whole read, the tab took it as "the login was
 * refused", forgot the sign-in and the saved guide, and said PLEX SESSION REJECTED. Every other server's titles went with it, and the
 * background paths (start-up and 6 hour check, RESCAN, a server switch) never updated while one server kept refusing.
 *
 * Now a refusing server is a server that failed: the others build the guide, the failed one counts like a server that is off (3 reads and
 * 24 hours, then 1 SERVER MISSING), and the saved sign-in goes only when plex.tv itself refuses the account's token. When every server
 * refuses and plex.tv is fine, the viewer is told so and the saved sign-in and guide stay.
 *
 * The real plex-tuner.html, headless, against two Plex-shaped stubs (each with a movie and a show library, the show holding 2 episodes) and a routed plex.tv.
 * Negative control: TUNER_ROOT=/path runs another checkout (origin/main), which must fail.
 * Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable `playwright`.
 * Run: `npm run test:server-refused`. Headless only. SHOTS=/dir also saves two screenshots (a guide built around a refusing server, and the screen
 * when every server refuses).
 */
import http from "node:http";
import { fileURLToPath } from "node:url";
import { readFileSync, existsSync, statSync } from "node:fs";
import { extname, join, normalize, resolve } from "node:path";

const { chromium } = await import(process.env.PLAYWRIGHT || "playwright");
const root = process.env.TUNER_ROOT ? resolve(process.env.TUNER_ROOT) : fileURLToPath(new URL("../", import.meta.url));

// How each stub answers: ok | list (library list 401) | list403 | page (movie section page 401) | episodes (episode lists 401) | all (everything 401) | off (everything 500, a server that is down).
const mode = { A: "ok", B: "ok" };
const reads = { A: 0, B: 0 };
const server = (key, machine, word, base) => http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  const url = new URL(req.url, "http://x");
  res.setHeader("Content-Type", "application/json");
  const m = mode[key];
  const say = (status) => { res.writeHead(status); res.end("{}"); };
  if (m === "all") return say(401);
  if (m === "off") return say(500);
  if (url.pathname === "/identity") return res.end(JSON.stringify({ MediaContainer: { machineIdentifier: machine, version: "1.43.4" } }));
  if (url.pathname === "/library/sections") {
    if (m === "list") return say(401);
    if (m === "list403") return say(403);
    return res.end(JSON.stringify({ MediaContainer: { size: 2, Directory: [{ key: "1", title: `${word} films`, type: "movie" }, { key: "2", title: `${word} shows`, type: "show" }] } }));
  }
  const meta = (o) => ({ addedAt: Math.floor(Date.now() / 1000), Genre: [{ tag: "Drama" }], summary: "", year: 2001, duration: 5400000, Media: [{ container: "mp4", videoResolution: "720", bitrate: 2000, videoCodec: "h264", audioCodec: "aac", Part: [{ key: `/library/parts/${o.ratingKey}/file.mp4` }] }], ...o });
  if (url.pathname === "/library/sections/1/all") {
    if (m === "page") return say(401);
    reads[key]++;
    const films = [1, 2, 3].map((n) => meta({ ratingKey: `${base}${n}`, title: `${word} ${n}`, type: "movie" }));
    return res.end(JSON.stringify({ MediaContainer: { size: films.length, totalSize: films.length, Metadata: films } }));
  }
  if (url.pathname === "/library/sections/2/all") {
    const shows = [meta({ ratingKey: `${base}9`, title: `${word} Show`, type: "show" })];
    return res.end(JSON.stringify({ MediaContainer: { size: 1, totalSize: 1, Metadata: shows } }));
  }
  if (/\/library\/metadata\/\d+\/allLeaves/.test(url.pathname)) {
    if (m === "episodes") return say(401);
    const eps = [1, 2].map((n) => meta({ ratingKey: `${base}9${n}`, title: `Ep ${n}`, type: "episode", parentIndex: 1, index: n, duration: 1500000 }));
    return res.end(JSON.stringify({ MediaContainer: { size: 2, totalSize: 2, Metadata: eps } }));
  }
  res.end(JSON.stringify({ MediaContainer: { size: 0 } }));
});
const plexA = server("A", "SRV-A", "Alpha", 10);
const plexB = server("B", "SRV-B", "Beta", 20);

const types = { ".html": "text/html", ".js": "text/javascript", ".cjs": "text/javascript", ".css": "text/css", ".json": "application/json", ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".woff2": "font/woff2" };
const files = http.createServer((req, res) => {
  const p = normalize(join(root, decodeURIComponent(req.url.split("?")[0])));
  if (!p.startsWith(root) || !existsSync(p) || statSync(p).isDirectory()) { res.writeHead(404); return res.end(); }
  let body = readFileSync(p);
  if (p.endsWith("plex-tuner.html")) body = body.toString().replace(/<script src="https:\/\/cdn\.jsdelivr\.net\/npm\/hls\.js[^>]*><\/script>/, "<script>window.Hls = { isSupported: () => false };</script>");
  res.writeHead(200, { "Content-Type": types[extname(p)] || "application/octet-stream" });
  res.end(body);
});
for (const s of [plexA, plexB, files]) await new Promise((r) => s.listen(0, "127.0.0.1", r));
const addr = { A: `http://127.0.0.1:${plexA.address().port}`, B: `http://127.0.0.1:${plexB.address().port}` };
const base = `http://127.0.0.1:${files.address().port}`;

// plex.tv: the account check (/api/v2/user) answers by `userAnswer`: ok | 401 | down | after1 (the first check, at page load, is fine; later ones are 401).
let userAnswer = "ok";
let userCalls = 0;
const resourcesJson = () => {
  const one = (name, id, tok, uri) => ({ name, provides: "server", clientIdentifier: id, accessToken: tok, owned: true, presence: true, connections: [{ uri, protocol: "http", local: true, relay: false }] });
  return [one("alpha", "SRV-A", "tokA", addr.A), one("beta", "SRV-B", "tokB", addr.B)];
};

let passed = 0;
const failures = [];
const check = (label, ok, detail = "") => { if (ok) passed += 1; else failures.push(`${label}${detail ? `: ${detail}` : ""}`); };
const browser = await chromium.launch({ headless: true });
process.on("uncaughtException", (e) => { console.log(`server refused: FAIL the page lacks what the scenario needs: ${String(e.message || e).split("\n")[0].slice(0, 200)}`); process.exit(1); });

const T0 = Date.parse("2026-12-30T12:00:00Z");
const cors = { "access-control-allow-origin": "*", "access-control-allow-headers": "*" };
async function newContext() {
  userCalls = 0;
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  await ctx.clock.setFixedTime(T0);
  await ctx.route((u) => !u.hostname.match(/^(127\.0\.0\.1|localhost)$/), async (route) => {
    const url = route.request().url();
    if (/^https:\/\/plex\.tv\/api\/v2\/resources/.test(url)) return route.fulfill({ status: 200, contentType: "application/json", headers: cors, body: JSON.stringify(resourcesJson()) });
    if (/^https:\/\/plex\.tv\/api\/v2\/user/.test(url)) {
      userCalls++;
      if (userAnswer === "down") return route.abort();
      if (userAnswer === "401" || (userAnswer === "after1" && userCalls > 1)) return route.fulfill({ status: 401, contentType: "application/json", headers: cors, body: "{}" });
      return route.fulfill({ status: 200, contentType: "application/json", headers: cors, body: "{}" });
    }
    return route.abort();
  });
  return ctx;
}
const session = () => ({
  two: [
    { name: "alpha", url: addr.A, token: "tokA", connections: [{ uri: addr.A }], machineIdentifier: "SRV-A" },
    { name: "beta", url: addr.B, token: "tokB", connections: [{ uri: addr.B }], machineIdentifier: "SRV-B" },
  ],
  found: [
    { name: "alpha", connections: [{ uri: addr.A, protocol: "http", local: true, relay: false }], accessToken: "tokA", owned: true, presence: true, machineIdentifier: "SRV-A" },
    { name: "beta", connections: [{ uri: addr.B, protocol: "http", local: true, relay: false }], accessToken: "tokB", owned: true, presence: true, machineIdentifier: "SRV-B" },
  ],
});
async function openTab(ctx) {
  const both = session();
  const page = await ctx.newPage();
  await page.addInitScript(([a, s]) => {
    if (!location.pathname.endsWith("plex-tuner.html")) return;
    if (!localStorage.getItem("plex90_saved_auth") && !localStorage.getItem("nx-test-signed-out")) localStorage.setItem("plex90_saved_auth", JSON.stringify(a));
    if (!localStorage.getItem("nostalgex_library_selection_seen")) localStorage.setItem("nostalgex_library_selection_seen", "1");
    if (!sessionStorage.getItem("nx-seeded")) {
      sessionStorage.setItem("nx-seeded", "1");
      sessionStorage.setItem("plex90_token", "tokA");
      sessionStorage.setItem("plex90_user_token", "tokU");
      sessionStorage.setItem("plex90_server_url", a.serverUrl);
      sessionStorage.setItem("plex90_server_name", a.serverName);
      sessionStorage.setItem("plex90_selected_servers", JSON.stringify(s.two));
      sessionStorage.setItem("plex90_discovered_servers", JSON.stringify(s.found));
    }
  }, [{ backend: "plex", token: "tokA", userToken: "tokU", serverUrl: addr.A, serverName: "alpha" }, both]);
  await page.goto(`${base}/plex-tuner.html`);
  await settled(page);
  return page;
}
const pause = (ms) => new Promise((r) => setTimeout(r, ms));
/** Waits until the first read ended: the guide has titles, or the error line shows, or a few seconds went by. */
const settled = async (page, ms = 25000) => {
  await page.waitForFunction(() => {
    const err = document.getElementById("plex-error-label");
    const loading = document.getElementById("loading-library");
    const ended = !loading || loading.style.display !== "flex";
    return ended && ((typeof allItemsCache !== "undefined" && allItemsCache.length > 0) || (err && err.style.display === "block"));
  }, null, { timeout: ms }).catch(() => {});
  await page.waitForTimeout(1200);
};
const view = (page) => page.evaluate(async () => {
  const c = await NostalgexStorage.libraryCache.load().catch(() => null);
  const n = (list, re) => list.filter((i) => re.test(i.title || "")).length;
  const sv = c ? c.items : [];
  const err = document.getElementById("plex-error-label");
  return {
    films: { alpha: n(allItemsCache, /^Alpha \d/), beta: n(allItemsCache, /^Beta \d/) },
    shows: { alpha: n(allItemsCache, /^Alpha Show/), beta: n(allItemsCache, /^Beta Show/) },
    saved: { alpha: n(sv, /^Alpha/), beta: n(sv, /^Beta/) },
    signedIn: !!localStorage.getItem("plex90_saved_auth") && !!sessionStorage.getItem("plex90_token"),
    savedLogin: !!localStorage.getItem("plex90_saved_auth"),
    error: err && err.style.display === "block" ? err.textContent : "",
    gaps: localStorage.getItem("nostalgex_scan_gaps") || "",
  };
});
const J = (v) => JSON.stringify(v);

// 1. A first read where one server refuses, in both orders and in each place it can: that server is a server that failed, the other builds the guide.
const places = [["list", "its library list (401)"], ["list403", "its library list (403)"], ["page", "a section page"], ["episodes", "an episode list"]];
for (const refuser of ["B", "A"]) {
  const other = refuser === "B" ? "alpha" : "beta";
  const gone = refuser === "B" ? "beta" : "alpha";
  for (const [place, label] of places) {
    mode.A = "ok"; mode.B = "ok"; mode[refuser] = place; userAnswer = "ok";
    const ctx = await newContext();
    const tab = await openTab(ctx);
    const v = await view(tab);
    if (process.env.SHOTS && refuser === "B" && place === "list") await tab.screenshot({ path: `${process.env.SHOTS}/one-server-refuses.png` });
    const tag = `server ${refuser} refuses ${label}`;
    check(`${tag}: the other server's films build the guide`, v.films[other] === 3 && v.shows[other] === 2, J(v));
    check(`${tag}: no error screen, the viewer is not told to sign in again`, v.error === "", v.error);
    check(`${tag}: the sign-in is kept`, v.signedIn === true, J({ signedIn: v.signedIn }));
    if (place !== "episodes") {
      check(`${tag}: the refusing server is counted as failed, like a server that is off`, new RegExp(`srv\\|SRV-${refuser}`).test(v.gaps), v.gaps.slice(0, 200));
      check(`${tag}: nothing of the refusing server is in the guide`, v.films[gone] === 0, J(v.films));
    } else {
      check(`${tag}: its films still load, the show whose episodes were refused is the gap`, v.films[gone] === 3 && v.shows[gone] === 0, J(v));
    }
    await ctx.close();
  }
}

// 2. Every server refuses.
// 2a. plex.tv says the account is fine: the real reason, the sign-in and the saved guide stay.
{
  mode.A = "ok"; mode.B = "ok"; userAnswer = "ok";
  const ctx = await newContext();
  const tab = await openTab(ctx);
  let v = await view(tab);
  check("all refuse: the first read (both answering) builds both servers", v.films.alpha === 3 && v.films.beta === 3 && v.saved.alpha > 0 && v.saved.beta > 0, J(v));
  mode.A = "all"; mode.B = "all";
  await tab.evaluate(() => rescanLibrary({ cause: "rescan" }).catch(() => {}));
  await tab.waitForTimeout(2500);
  v = await view(tab);
  check("all refuse (account fine, a rescan): the sign-in stays", v.signedIn === true, J(v));
  check("all refuse (account fine, a rescan): the guide and the saved guide stay", v.films.alpha === 3 && v.films.beta === 3 && v.saved.alpha > 0 && v.saved.beta > 0, J(v));
  // The viewer's own read from the start (nothing saved to fall back on): the reason is said.
  await tab.evaluate(() => { clearLibraryCache(); return fetchPlexLibrary(); });
  await tab.waitForTimeout(2500);
  v = await view(tab);
  check("all refuse (account fine, nothing saved): the error says the servers refused, not that the session was rejected", v.error !== "" && !/SESSION REJECTED/.test(v.error) && /REFUS|SAID NO/.test(v.error), v.error);
  if (process.env.SHOTS) {
    await tab.screenshot({ path: `${process.env.SHOTS}/every-server-refuses.png` });
    for (const [name, w, h] of [["phone", 390, 844], ["tablet", 820, 1180], ["tv-960x540", 960, 540]]) {
      await tab.setViewportSize({ width: w, height: h });
      await tab.waitForTimeout(400);
      await tab.screenshot({ path: `${process.env.SHOTS}/every-server-refuses-${name}.png` });
      const fits = await tab.evaluate(() => { const e = document.getElementById("plex-error-label").getBoundingClientRect(); return e.left >= 0 && e.right <= innerWidth + 1; });
      check(`every server refuses: the message fits at ${w}x${h}`, fits);
    }
  }
  check("all refuse (account fine, nothing saved): the line ends with what to do next", /RELOAD THE PAGE OR SIGN IN AGAIN$/.test(v.error), v.error);
  check("all refuse (account fine, nothing saved): the saved sign-in stays", v.savedLogin === true, J(v));
  await ctx.close();
}
// 2b. plex.tv refuses the account's token: that is a sign-in to forget.
{
  mode.A = "ok"; mode.B = "ok"; userAnswer = "after1";
  const ctx = await newContext();
  const tab = await openTab(ctx);
  mode.A = "all"; mode.B = "all";
  await tab.evaluate(() => { clearLibraryCache(); return fetchPlexLibrary(); });
  await tab.waitForTimeout(2500);
  const v = await view(tab);
  check("all refuse (plex.tv refuses the account): the sign-in is forgotten", v.savedLogin === false, J(v));
  check("all refuse (plex.tv refuses the account): the screen says to sign in again", /SIGN IN AGAIN/.test(v.error), v.error);
  await ctx.close();
}
// 2c. plex.tv cannot be reached while every server refuses: not proof of anything, the sign-in stays.
{
  mode.A = "ok"; mode.B = "ok"; userAnswer = "ok";
  const ctx = await newContext();
  const tab = await openTab(ctx);
  userAnswer = "down"; mode.A = "all"; mode.B = "all";
  await tab.evaluate(() => { clearLibraryCache(); return fetchPlexLibrary(); });
  await tab.waitForTimeout(2500);
  const v = await view(tab);
  check("all refuse (plex.tv unreachable): the saved sign-in stays", v.savedLogin === true, J(v));
  check("all refuse (plex.tv unreachable): not told the session was rejected", !/SESSION REJECTED/.test(v.error), v.error);
  check("all refuse (plex.tv unreachable): the line ends with what to do next", /RELOAD THE PAGE OR SIGN IN AGAIN$/.test(v.error) && /COULD NOT BE REACHED/.test(v.error), v.error);
  await ctx.close();
}

// 3. Reads behind a guide that is on screen, with one server refusing: it behaves exactly as a server that is off (the control).
async function afterTwoReads(how, state) {
  mode.A = "ok"; mode.B = "ok"; userAnswer = "ok";
  const ctx = await newContext();
  const tab = await openTab(ctx);
  mode.B = state;
  if (how === "background") await tab.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: false }).catch(() => {}));
  if (how === "rescan") await tab.evaluate(() => rescanLibrary({ cause: "rescan" }).catch(() => {}));
  if (how === "switch") await tab.evaluate(() => fetchLibraryFromServer({ background: true, buildAllChannels: true, cause: "server" }).catch(() => {}));
  await tab.waitForTimeout(3000);
  const v = await view(tab);
  await ctx.close();
  const { error, gaps, ...rest } = v;
  return { ...rest, gapsB: /srv\|SRV-B/.test(gaps) };
}
for (const how of ["background", "rescan", "switch"]) {
  const control = await afterTwoReads(how, "off");
  for (const state of ["list", "page"]) {
    const got = await afterTwoReads(how, state);
    check(`${how} read, server B refuses (${state}): the same as a server that is off`, J(got) === J(control), `${J(got)} vs control ${J(control)}`);
    check(`${how} read, server B refuses (${state}): signed in, the other server's titles in the guide`, got.signedIn === true && got.films.alpha === 3, J(got));
    check(`${how} read, server B refuses (${state}): counted as failed`, got.gapsB === true, J(got));
  }
  check(`${how} read, server B off (control): keeps what the saved guide had of B`, control.saved.beta > 0 && control.saved.alpha > 0, J(control));
}

// 4. A server that answers again is read again, and the count starts over.
{
  mode.A = "ok"; mode.B = "ok"; userAnswer = "ok";
  const ctx = await newContext();
  const tab = await openTab(ctx);
  mode.B = "list";
  await tab.evaluate(() => rescanLibrary({ cause: "rescan" }).catch(() => {}));
  await tab.waitForTimeout(2500);
  mode.B = "ok";
  await tab.evaluate(() => rescanLibrary({ cause: "rescan" }).catch(() => {}));
  await tab.waitForTimeout(3000);
  const v = await view(tab);
  check("server answers again: both servers are in the guide", v.films.alpha === 3 && v.films.beta === 3 && v.saved.beta > 0, J(v));
  check("server answers again: its failed count is gone", !/srv\|SRV-B/.test(v.gaps), v.gaps.slice(0, 160));
  await ctx.close();
}

await browser.close();
for (const s of [plexA, plexB, files]) s.close();
if (failures.length) {
  console.error(`server refused: ${failures.length} failed, ${passed} passed`);
  for (const f of failures) console.error(`  FAIL ${f}`);
  process.exit(1);
}
console.log(`server refused: ${passed} checks passed`);
process.exit(0);
