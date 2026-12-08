#!/usr/bin/env node
/**
 * The CAN'T REACH YOUR SERVER screen on the web tuner's connect page (the Apple TV's, ConnectHelp.swift), on the
 * real page, headless.
 *
 * 1. Plex, on the hosted page (served from an https address): an approved sign-in whose servers don't answer shows the
 *    screen for each case (your own server didn't answer, only a shared one, nothing on the account, plex.tv's list
 *    failed), with the Apple TV's words. TRY AGAIN looks again with no new code (one code was made, ever) and goes on
 *    when the server answers. BACK drops the held token. The token is in memory only: never in either storage.
 * 2. Jellyfin and Emby: an address that doesn't answer shows the screen with the reason, the address typed and the
 *    steps. On the hosted page the "use http://" step is the https one. TRY AGAIN checks the same address again and
 *    goes on when it answers; BACK is the address screen with the address kept. A server that answered but isn't
 *    Jellyfin, and the browser's own block on an http address, keep their one amber line and don't get the screen.
 * 3. The same on a page served over http (the Docker tuner), where the steps are the Apple TV's.
 * 4. The fit at 390x844, 768x1024, 1280x800 and 960x540 at device pixel ratio 2 with a mouse (a TV browser): nothing
 *    runs off the side, TRY AGAIN and BACK are on screen, and every control is a button that a click reaches.
 * 5. The keyboard: TRY AGAIN has focus first, Enter retries, Escape is BACK.
 *
 * Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable `playwright`.
 * TUNER_ROOT=/path runs another tree (dist-selfhost/). SHOTS=/dir saves a screenshot of each screen.
 * Run: `npm run test:unreachable-help:browser`. Headless only.
 */
import http from "node:http";
import { fileURLToPath } from "node:url";
import { readFileSync, existsSync, statSync } from "node:fs";
import { extname, join, normalize, resolve } from "node:path";

const { chromium } = await import(process.env.PLAYWRIGHT || "playwright");
const root = process.env.TUNER_ROOT ? resolve(process.env.TUNER_ROOT) : fileURLToPath(new URL("../", import.meta.url));
const HOSTED_ORIGIN = "https://hosted.nostalgex.test";
const SHOTS = process.env.SHOTS || "";
await import("./nostalgex-signin.js");
const S = globalThis.NostalgexSignIn;

// ── A Jellyfin-shaped server that can be taken down ──
let down = false;
let publicInfoAsked = 0;
const media = http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  if (down) return req.socket.destroy();
  const json = (body) => { res.writeHead(200, { "Content-Type": "application/json" }); res.end(typeof body === "string" ? body : JSON.stringify(body)); };
  if (req.url.startsWith("/System/Info/Public")) { publicInfoAsked++; return json({ ServerName: "lab", Version: "10.10.7", ProductName: "Jellyfin Server", Id: "lab" }); }
  if (req.url.startsWith("/QuickConnect/Enabled")) return json("false");
  if (req.url.startsWith("/Users/Public")) return json("[]");
  json({});
});
const notJellyfin = http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.writeHead(200, { "Content-Type": "text/html" });
  res.end("<html>a web page</html>");
});
const types = { ".html": "text/html", ".js": "text/javascript", ".cjs": "text/javascript", ".css": "text/css", ".json": "application/json", ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".woff2": "font/woff2", ".ttf": "font/ttf" };
const files = http.createServer((req, res) => {
  let p = normalize(join(root, decodeURIComponent(req.url.split("?")[0])));
  if (!extname(p) && existsSync(p + ".html")) p += ".html";
  if (!p.startsWith(root) || !existsSync(p) || statSync(p).isDirectory()) { res.writeHead(404); return res.end(); }
  res.writeHead(200, { "Content-Type": types[extname(p)] || "application/octet-stream" });
  res.end(readFileSync(p));
});
await new Promise((r) => media.listen(0, "127.0.0.1", r));
await new Promise((r) => notJellyfin.listen(0, "127.0.0.1", r));
await new Promise((r) => files.listen(0, "127.0.0.1", r));
const api = `127.0.0.1:${media.address().port}`;
const wrong = `127.0.0.1:${notJellyfin.address().port}`;
const base = `http://127.0.0.1:${files.address().port}`;

let passed = 0;
const failures = [];
const check = (label, ok, detail = "") => { if (ok) passed += 1; else failures.push(`${label}${detail ? `: ${detail}` : ""}`); };

const browser = await chromium.launch({ headless: true });

// ── What plex.tv and the Plex server say, per scenario ──
const plex = { pins: 0, resources: "none", serverUp: false, resourceCalls: 0, delayMs: 0 };
const PLEX_SERVER = (owned) => ({ name: "Den", provides: "server", owned, accessToken: "server-token", connections: [{ uri: "https://den.plex.test:32400", protocol: "https", local: false, relay: false }] });
function plexResources() {
  switch (plex.resources) {
    case "none": return [];
    case "own": return [PLEX_SERVER(true)];
    case "shared": return [PLEX_SERVER(false)];
    default: return null;   // the request fails
  }
}
const CORS = { "access-control-allow-origin": "*", "access-control-allow-headers": "*" };
/** Every address that isn't this machine: plex.tv, the Plex server, a typed https name, the hosted origin. */
async function context(opts) {
  const ctx = await browser.newContext(opts);
  await ctx.route((u) => !/^(127\.0\.0\.1|localhost)$/.test(u.hostname), async (route) => {
    const req = route.request();
    const u = new URL(req.url());
    const json = (body, status = 200) => route.fulfill({ status, headers: { ...CORS, "content-type": "application/json" }, body: JSON.stringify(body) });
    if (req.method() === "OPTIONS") return route.fulfill({ status: 204, headers: CORS });
    if (u.origin === HOSTED_ORIGIN) {
      if (u.pathname === "/plex-tuner.html") return route.fulfill({ status: 200, contentType: "text/html", body: "<!doctype html><title>tuner</title><p id=landed>landed</p>" });
      return route.fulfill({ response: await route.fetch({ url: `${base}${u.pathname}${u.search}` }) });
    }
    if (u.hostname === "plex.tv") {
      if (u.pathname === "/api/v2/pins" && req.method() === "POST") { plex.pins++; return json({ id: 7, code: "ABCD" }); }
      if (u.pathname === "/api/v2/pins/7") return json({ id: 7, code: "ABCD", authToken: "ACCOUNT-TOKEN" });
      if (u.pathname === "/api/v2/resources") {
        plex.resourceCalls++;
        if (plex.delayMs) await new Promise((r) => setTimeout(r, plex.delayMs));
        const list = plexResources();
        return list ? json(list) : route.abort();
      }
    }
    if (u.hostname === "den.plex.test" && u.pathname === "/identity") return plex.serverUp ? json({ MediaContainer: {} }) : route.abort();
    // A typed https name: the media server, when it is up and the test says this name is it.
    if (u.hostname === "media.example.com") {
      if (!plex.mediaNameUp) return route.abort();
      const forwarded = await route.fetch({ url: `http://${api}${u.pathname}${u.search}` });
      return route.fulfill({ response: forwarded, headers: { ...forwarded.headers(), ...CORS } });
    }
    return route.abort();
  });
  ctx.addInitScript(() => { window.__landed = null; });
  return ctx;
}
plex.mediaNameUp = false;

const text = (page, sel) => page.evaluate((s) => { const e = document.querySelector(s); return e ? e.textContent : null; }, sel);
const shown = (page) => page.evaluate(() => [...document.querySelectorAll("#signin [data-screen]")].filter((s) => !s.hidden).map((s) => s.dataset.screen));
const helpOn = async (page) => page.evaluate(() => {
  const box = document.getElementById("help-box");
  if (!box || box.hidden) return null;
  return { title: document.getElementById("help-title").textContent, lead: document.getElementById("help-lead").textContent,
    address: document.getElementById("help-address").hidden ? null : document.getElementById("help-address").textContent,
    steps: [...document.querySelectorAll("#help-steps li")].map((li) => li.textContent), footer: document.getElementById("help-footer").textContent,
    focus: document.activeElement && document.activeElement.id,
    buttons: [...box.querySelectorAll("button")].map((b) => b.textContent) };
});
async function waitHelp(page, ms = 8000) {
  await page.waitForFunction(() => { const b = document.getElementById("help-box"); return b && !b.hidden && document.getElementById("help-title").textContent; }, null, { timeout: ms });
}
async function storageHas(page, needle) {
  return page.evaluate((n) => JSON.stringify([Object.entries(localStorage), Object.entries(sessionStorage)]).includes(n), needle);
}
async function shot(page, name) { if (SHOTS) await page.screenshot({ path: `${SHOTS}/${name}.png` }); }

async function newPage(origin, opts = { viewport: { width: 960, height: 540 }, deviceScaleFactor: 2 }) {
  const ctx = await context(opts);
  const page = await ctx.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(String(e).slice(0, 160)));
  await page.goto(`${origin}/web-tuner.html`);
  await page.waitForSelector("#connect-btn", { state: "visible" });
  return { ctx, page, errors };
}
async function signInToPlex(page) {
  await page.click("#connect-btn");
  await waitHelp(page, 15000);   // the code is polled every 2 s
}
const guide = (problem, protocol) => S.connectHelp(problem, { protocol });

// ── 1: Plex, hosted ──
const PLEX_CASES = [
  { name: "your server didn't answer", resources: "own", problem: S.plexProblem(1, 1) },
  { name: "only a shared server", resources: "shared", problem: S.plexProblem(1, 0) },
  { name: "nothing on the account", resources: "none", problem: S.plexProblem(0, 0) },
  { name: "plex.tv's list failed", resources: "fail", problem: { type: "plexTVUnreachable" } },
];
for (const c of PLEX_CASES) {
  plex.pins = 0; plex.resources = c.resources; plex.serverUp = false;
  const { ctx, page, errors } = await newPage(HOSTED_ORIGIN);
  await signInToPlex(page);
  const want = guide(c.problem, "https:");
  const got = await helpOn(page);
  check(`Plex, ${c.name}: the screen is the Apple TV's`, got && got.title === want.title && got.lead === want.lead && JSON.stringify(got.steps) === JSON.stringify(want.steps) && got.footer === want.footer, JSON.stringify(got));
  check(`Plex, ${c.name}: no address line`, got && got.address === null);
  check(`Plex, ${c.name}: TRY AGAIN has focus, then BACK`, got && got.focus === "help-retry" && JSON.stringify(got.buttons) === JSON.stringify(["TRY AGAIN", "BACK"]), JSON.stringify(got && [got.focus, got.buttons]));
  check(`Plex, ${c.name}: the token is in memory only`, !(await storageHas(page, "ACCOUNT-TOKEN")) && (await page.evaluate(() => heldPlexToken)) === "ACCOUNT-TOKEN");
  await shot(page, `plex-${c.name.replace(/[^a-z]+/gi, "-").toLowerCase()}`);

  // TRY AGAIN: the same sign-in, looked for again, with no new code.
  const before = plex.resourceCalls;
  await page.click("#help-retry");
  await waitHelp(page);
  check(`Plex, ${c.name}: TRY AGAIN looks again`, plex.resourceCalls === before + 1, `${plex.resourceCalls - before} calls`);
  check(`Plex, ${c.name}: no new code was asked for`, plex.pins === 1, `${plex.pins} codes`);
  check(`Plex, ${c.name}: and it is still the same screen`, (await helpOn(page)).title === want.title);

  // BACK drops the token and is the start screen.
  await page.click("#help-back");
  check(`Plex, ${c.name}: BACK is the start screen`, (await shown(page)).join() === "picker", (await shown(page)).join());
  check(`Plex, ${c.name}: BACK drops the held token`, (await page.evaluate(() => heldPlexToken)) === null);
  check(`Plex, ${c.name}: no page errors`, errors.length === 0, errors.join(" | "));
  await ctx.close();
}

// TRY AGAIN goes on when the server answers.
{
  plex.pins = 0; plex.resources = "own"; plex.serverUp = false;
  const { ctx, page, errors } = await newPage(HOSTED_ORIGIN);
  await signInToPlex(page);
  plex.serverUp = true;
  await page.click("#help-retry");
  await page.waitForURL(/plex-tuner\.html/, { timeout: 10000 });
  check("Plex: TRY AGAIN goes on to the tuner once the server answers", true);
  check("Plex: one code made the whole way", plex.pins === 1, String(plex.pins));
  const kept = await page.evaluate(() => ({ url: sessionStorage.getItem("plex90_server_url"), token: sessionStorage.getItem("plex90_user_token") }));
  check("Plex: the sign-in is saved as before", kept.url === "https://den.plex.test:32400" && kept.token === "ACCOUNT-TOKEN", JSON.stringify(kept));
  check("Plex: no page errors", errors.length === 0, errors.join(" | "));
  await ctx.close();
}

// CANCEL while looking again is the start screen, with the token gone, and a late answer doesn't pull the page back.
{
  plex.pins = 0; plex.resources = "own"; plex.serverUp = false; plex.delayMs = 0;
  const { ctx, page, errors } = await newPage(HOSTED_ORIGIN);
  await signInToPlex(page);
  plex.delayMs = 1500;
  await page.click("#help-retry");
  check("Plex: TRY AGAIN shows the looking screen", (await shown(page)).join() === "checking" && (await text(page, "#checking-status")) === S.COPY.plexFinding, (await shown(page)).join());
  await page.click("#checking-cancel");
  check("Plex: CANCEL is the start screen", (await shown(page)).join() === "picker");
  check("Plex: CANCEL drops the held token", (await page.evaluate(() => heldPlexToken)) === null);
  await page.waitForTimeout(2200);
  check("Plex: the late answer doesn't change the screen", (await shown(page)).join() === "picker", (await shown(page)).join());
  plex.delayMs = 0;
  check("Plex: no page errors", errors.length === 0, errors.join(" | "));
  await ctx.close();
}

// ── 5: the keyboard on the Plex screen ──
{
  plex.pins = 0; plex.resources = "own"; plex.serverUp = false;
  const { ctx, page } = await newPage(HOSTED_ORIGIN);
  await signInToPlex(page);
  check("keyboard: TRY AGAIN has focus first", (await helpOn(page)).focus === "help-retry");
  await page.keyboard.press("Tab");
  check("keyboard: Tab goes to BACK", (await page.evaluate(() => document.activeElement.id)) === "help-back");
  await page.keyboard.press("Escape");
  check("keyboard: Escape is BACK", (await shown(page)).join() === "picker");
  await ctx.close();
}

// ── 2: Jellyfin and Emby on the hosted page ──
async function toAddress(page, kind) {
  await page.click(kind === "emby" ? "#connect-emby-btn" : "#connect-jellyfin-btn");
  await page.waitForSelector("#address-input", { state: "visible", timeout: 5000 });
}
for (const kind of ["jellyfin", "emby"]) {
  plex.mediaNameUp = false;
  const { ctx, page, errors } = await newPage(HOSTED_ORIGIN);
  await toAddress(page, kind);
  await page.fill("#address-input", "media.example.com");
  await page.click("#address-connect");
  await waitHelp(page);
  const got = await helpOn(page);
  const want = guide({ type: "serverUnreachable", kind, reason: S.COPY.nothingAnswered, address: "media.example.com" }, "https:");
  check(`${kind}, hosted: the screen is the Apple TV's, with the https step`, got && got.title === want.title && got.lead === want.lead && JSON.stringify(got.steps) === JSON.stringify(want.steps) && got.footer === want.footer, JSON.stringify(got));
  check(`${kind}, hosted: it shows the address that was typed`, got && got.address === "media.example.com", JSON.stringify(got && got.address));
  check(`${kind}, hosted: TRY AGAIN has focus first`, got && got.focus === "help-retry");
  await shot(page, `${kind}-hosted-unreachable`);

  // TRY AGAIN checks the same address again, and goes on when it answers.
  plex.mediaNameUp = true;
  await page.click("#help-retry");
  await page.waitForSelector("#signin-user", { state: "visible", timeout: 8000 });
  check(`${kind}, hosted: TRY AGAIN goes on to sign in once it answers`, (await shown(page)).join() === "signin", (await shown(page)).join());
  await ctx.close();

  // BACK is the address screen with the address kept.
  plex.mediaNameUp = false;
  const again = await newPage(HOSTED_ORIGIN);
  await toAddress(again.page, kind);
  await again.page.fill("#address-input", "media.example.com");
  await again.page.click("#address-connect");
  await waitHelp(again.page);
  await again.page.click("#help-back");
  check(`${kind}, hosted: BACK is the address screen`, (await shown(again.page)).join() === "address", (await shown(again.page)).join());
  check(`${kind}, hosted: and the address is still there to fix`, (await again.page.inputValue("#address-input")) === "media.example.com");
  check(`${kind}, hosted: no page errors`, errors.length === 0 && again.errors.length === 0, errors.concat(again.errors).join(" | "));
  await again.ctx.close();
}

// What stays one amber line: the browser's block, on the address screen.
for (const blocked of [{ address: "http://192.168.1.10:8096", line: S.COPY.localFromSecure }, { address: "http://media.example.com:8096", line: S.COPY.mixedContent }]) {
  const { ctx, page } = await newPage(HOSTED_ORIGIN);
  await toAddress(page, "jellyfin");
  await page.fill("#address-input", blocked.address);
  await page.click("#address-connect");
  await page.waitForFunction(() => { const w = document.getElementById("address-warn"); return w && !w.hidden && w.textContent.trim(); }, null, { timeout: 8000 });
  check(`hosted, ${blocked.address}: the browser's block keeps its one line`, (await shown(page)).join() === "address" && (await text(page, "#address-warn")) === blocked.line, (await shown(page)).join());
  await ctx.close();
}

// ── 3: a page served over http (Docker): the Apple TV's steps ──
async function toTypedAddress(page, kind) {
  await page.click(kind === "emby" ? "#connect-emby-btn" : "#connect-jellyfin-btn");
  await page.waitForSelector("#find-type-btn", { state: "visible", timeout: 8000 });
  await page.waitForFunction(() => document.getElementById("find-btn").textContent === "SEARCH AGAIN", null, { timeout: 8000 });
  await page.click("#find-type-btn");
  await page.waitForSelector("#address-input", { state: "visible" });
}
{
  down = true;
  const { ctx, page, errors } = await newPage(base);
  await toTypedAddress(page, "jellyfin");
  await page.fill("#address-input", api);
  await page.click("#address-connect");
  await waitHelp(page);
  const got = await helpOn(page);
  const want = guide({ type: "serverUnreachable", kind: "jellyfin", reason: S.COPY.nothingAnswered, address: api }, "http:");
  check("Jellyfin, http page: the screen is the Apple TV's, with its http step", got && got.title === want.title && got.lead === want.lead && JSON.stringify(got.steps) === JSON.stringify(want.steps) && got.footer === want.footer, JSON.stringify(got));
  check("Jellyfin, http page: it shows the address that was typed", got && got.address === api);
  check("Jellyfin, http page: the http step is the Apple TV's", got && got.steps[2] === "Use http:// unless you set up HTTPS.");
  await shot(page, "jellyfin-http-unreachable");
  down = false;
  const asked = publicInfoAsked;
  await page.click("#help-retry");
  await page.waitForSelector("#signin-user", { state: "visible", timeout: 8000 });
  check("Jellyfin, http page: TRY AGAIN asks the same address again and goes on", publicInfoAsked > asked && (await shown(page)).join() === "signin");
  check("Jellyfin, http page: no page errors", errors.length === 0, errors.join(" | "));
  await ctx.close();
}
{
  // Something answered at that address but it isn't Jellyfin or Emby: one line, not the screen.
  const { ctx, page } = await newPage(base);
  await toTypedAddress(page, "jellyfin");
  await page.fill("#address-input", wrong);
  await page.click("#address-connect");
  await page.waitForFunction(() => { const w = document.getElementById("address-warn"); return w && !w.hidden && w.textContent.trim(); }, null, { timeout: 8000 });
  check("a server that isn't Jellyfin or Emby keeps its one line", (await shown(page)).join() === "address" && (await text(page, "#address-warn")) === S.COPY.notAServer, (await shown(page)).join());
  await ctx.close();
}
{
  // Nothing at that address (a port nothing listens on), then a keyboard retry and an Escape.
  const { ctx, page } = await newPage(base);
  await toTypedAddress(page, "emby");
  await page.fill("#address-input", "127.0.0.1:9");
  await page.keyboard.press("Enter");
  await waitHelp(page);
  check("Emby, http page: nothing listening is the screen", (await helpOn(page)).title === "CAN'T REACH YOUR EMBY SERVER");
  await page.keyboard.press("Escape");
  check("Emby, http page: Escape is BACK, to the address screen", (await shown(page)).join() === "address");
  await ctx.close();
}

// ── 4: the fit ──
const SIZES = [
  { name: "390x844 phone", opts: { viewport: { width: 390, height: 844 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true } },
  { name: "768x1024 tablet", opts: { viewport: { width: 768, height: 1024 }, deviceScaleFactor: 2 } },
  { name: "1280x800 desktop", opts: { viewport: { width: 1280, height: 800 } } },
  { name: "960x540 at DPR 2 (TV browser)", opts: { viewport: { width: 960, height: 540 }, deviceScaleFactor: 2 } },
];
for (const size of SIZES) {
  for (const which of ["plex", "address"]) {
    const where = `${size.name}, ${which === "plex" ? "Plex (your server)" : "an address, hosted"}`;
    plex.pins = 0; plex.resources = "own"; plex.serverUp = false; plex.mediaNameUp = false;
    const { ctx, page, errors } = await newPage(HOSTED_ORIGIN, size.opts);
    if (which === "plex") await signInToPlex(page);
    else { await toAddress(page, "jellyfin"); await page.fill("#address-input", "media.example.com"); await page.click("#address-connect"); await waitHelp(page); }
    const m = await page.evaluate(() => {
      const se = document.scrollingElement;
      const box = document.getElementById("help-box");
      const r = (el) => { const b = el.getBoundingClientRect(); return { top: b.top, bottom: b.bottom, left: b.left, right: b.right }; };
      const retry = document.getElementById("help-retry");
      const back = document.getElementById("help-back");
      return { vw: window.innerWidth, vh: window.innerHeight, scrollH: se.scrollWidth - se.clientWidth, scrollV: se.scrollHeight - se.clientHeight,
        retry: r(retry), back: r(back), box: r(box), steps: [...document.querySelectorAll("#help-steps li")].map(r),
        list: getComputedStyle(document.getElementById("help-steps")).listStyleType, marker: getComputedStyle(document.querySelector("#help-steps li"), "::before").content };
    });
    check(`${where}: nothing runs off the side`, m.scrollH <= 1 && m.box.left >= -1 && m.box.right <= m.vw + 1 && m.steps.every((s) => s.right <= m.vw + 1), JSON.stringify({ scrollH: m.scrollH, box: m.box, vw: m.vw }));
    check(`${where}: the steps are numbered`, m.marker !== "none" && m.marker !== "normal", m.marker);
    await shot(page, `${which === "plex" ? "plex" : "address"}-${size.name.split(" ")[0]}`);
    // Every control is a button a click reaches, even if it takes a scroll to see it.
    await page.locator("#help-back").scrollIntoViewIfNeeded();
    const reach = await page.evaluate(() => { const b = document.getElementById("help-back").getBoundingClientRect(); return b.top >= 0 && b.bottom <= window.innerHeight + 1; });
    check(`${where}: BACK is reachable on screen`, reach);
    if (size.name.startsWith("960")) {
      await page.evaluate(() => window.scrollTo(0, 0));
      const top = await page.evaluate(() => { const b = document.getElementById("help-retry").getBoundingClientRect(); return { bottom: b.bottom, vh: window.innerHeight }; });
      check(`${where}: TRY AGAIN is on the first screen at 960x540`, top.bottom <= top.vh + 1, JSON.stringify(top));
    }
    check(`${where}: no page errors`, errors.length === 0, errors.join(" | "));
    await ctx.close();
  }
}

await browser.close();
media.close();
notJellyfin.close();
files.close();
if (failures.length) {
  console.error(`unreachable-help browser: ${failures.length} failed, ${passed} passed`);
  for (const f of failures) console.error(`  FAIL ${f}`);
  process.exit(1);
}
console.log(`unreachable-help browser: ${passed} checks passed`);
process.exit(0);
