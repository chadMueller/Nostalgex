#!/usr/bin/env node
/**
 * The account button in Settings does one thing per press.
 *
 * It had two click handlers, one in the HTML and one added by the script. SIGN OUT ran the first,
 * which signed out, and then the second, which saw nobody signed in and started a Plex sign-in: the
 * viewer who had just signed out, of Jellyfin too, was shown a plex.tv code. CONNECT WITH PLEX asked
 * plex.tv for two codes and went on asking about both.
 *
 * The real plex-tuner.html, headless, with a Jellyfin stub and a stub plex.tv.
 * Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable
 * `playwright`. Run: `npm run test:account-button`.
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

const movie = (i) => ({
  Id: `m${i}`, Name: `Movie ${i}`, Type: "Movie", ProductionYear: 1988, Genres: ["Action"], RunTimeTicks: 54000000000,
  ProviderIds: {}, Studios: [], DateCreated: "2020-01-01T00:00:00.0000000Z", UserData: { PlayCount: 5 },
  MediaSources: [{ Id: `m${i}`, Container: "mp4", MediaStreams: [{ Type: "Video", Codec: "h264", Index: 0 }] }],
});
const jellyfin = http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  const url = new URL(req.url, "http://x");
  res.setHeader("Content-Type", "application/json");
  if (url.pathname === "/System/Info/Public") return res.end(JSON.stringify({ ProductName: "Jellyfin Server", Version: "10.11.0", Id: "lab" }));
  if (url.pathname === "/UserViews") return res.end(JSON.stringify({ Items: [{ Id: "v1", Name: "Movies", CollectionType: "movies" }], TotalRecordCount: 1 }));
  if (url.pathname === "/Items" && url.searchParams.get("ParentId") === "v1") return res.end(JSON.stringify({ Items: Array.from({ length: 6 }, (_, i) => movie(i)), TotalRecordCount: 6 }));
  res.end(JSON.stringify({ Items: [], TotalRecordCount: 0 }));
});
await new Promise((r) => jellyfin.listen(0, "127.0.0.1", r));
const api = `http://127.0.0.1:${jellyfin.address().port}`;

async function open(signedIn) {
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  await ctx.route((u) => !u.hostname.match(/^(127\.0\.0\.1|localhost)$/), (route) => route.abort());
  const plexTv = { codes: 0, asked: new Set() };
  const headers = { "access-control-allow-origin": "*", "access-control-allow-headers": "*" };
  await ctx.route(/plex\.tv\/api\/v2\/pins/, (route) => {
    const req = route.request();
    if (req.method() === "OPTIONS") return route.fulfill({ status: 204, headers });
    if (req.method() === "POST") { plexTv.codes += 1; return route.fulfill({ status: 201, headers, contentType: "application/json", body: JSON.stringify({ id: plexTv.codes, code: `CODE${plexTv.codes}` }) }); }
    plexTv.asked.add(new URL(req.url()).pathname.split("/").pop());
    return route.fulfill({ status: 200, headers, contentType: "application/json", body: JSON.stringify({ authToken: null }) });
  });
  if (signedIn) {
    await ctx.addInitScript(([url]) => {
      if (sessionStorage.getItem("nx-seeded")) return;
      sessionStorage.setItem("nx-seeded", "1");
      localStorage.setItem("plex90_saved_auth", JSON.stringify({ token: "t", serverUrl: url, serverName: "lab", backend: "jellyfin", jellyfinUserId: "u" }));
    }, [api]);
  }
  const page = await ctx.newPage();
  await page.goto(`${base}/plex-tuner.html`);
  return { ctx, page, plexTv };
}
const accountButton = async (page) => {
  await page.evaluate(() => { showConfig(); switchConfigTab("server"); });
  await page.locator("#cfg-plex-btn").scrollIntoViewIfNeeded();
  return page.locator("#cfg-plex-btn");
};
const screen = (page) => page.evaluate(() => ({
  connected: plexConnected, saved: localStorage.getItem("plex90_saved_auth"),
  code: !!document.getElementById("plex-pin-block").getClientRects().length,
  connectButton: !!document.getElementById("plex-connect-btn").getClientRects().length,
}));

{
  const { ctx, page, plexTv } = await open(true);
  await page.waitForFunction(() => allItemsCache.length === 6 && !document.getElementById("loading-library").getClientRects().length, null, { timeout: 30000 });
  const button = await accountButton(page);
  check("signed in: the button says SIGN OUT", (await button.textContent()).trim() === "SIGN OUT", await button.textContent());
  await button.click();
  await page.waitForTimeout(1000);
  const s = await screen(page);
  check("SIGN OUT: signed out", s.connected === false && s.saved === null, JSON.stringify(s));
  check("SIGN OUT: plex.tv is not asked for a code", plexTv.codes === 0, `${plexTv.codes} asked for`);
  check("SIGN OUT: the connect screen shows, with no code on it", s.connectButton && !s.code, JSON.stringify(s));
  await ctx.close();
}
{
  const { ctx, page, plexTv } = await open(false);
  await page.waitForFunction(() => typeof plexConnected !== "undefined" && document.getElementById("plex-connect-btn").getClientRects().length > 0, null, { timeout: 30000 });
  const button = await accountButton(page);
  check("signed out: the button says CONNECT WITH PLEX", (await button.textContent()).trim() === "CONNECT WITH PLEX", await button.textContent());
  await button.click();
  await page.waitForTimeout(4800);   // two rounds of asking plex.tv whether the code was entered
  check("CONNECT WITH PLEX: one code is asked for", plexTv.codes === 1, `${plexTv.codes} asked for`);
  check("CONNECT WITH PLEX: only that code is asked about", [...plexTv.asked].join() === "1", [...plexTv.asked].join());
  await ctx.close();
}

await browser.close();
jellyfin.close();
files.close();
if (failures.length) {
  console.error(`account button: ${failures.length} failed, ${passed} passed`);
  for (const f of failures) console.error(`  FAIL ${f}`);
  process.exit(1);
}
console.log(`account button: ${passed} checks passed`);
process.exit(0);
