#!/usr/bin/env node
/**
 * Settings on a phone held sideways (under 701px wide, landscape), in the real plex-tuner.html (headless) with Playwright.
 *
 * The rows used to scroll under the fixed CLOSE button, so a tap meant for an ON button closed Settings, and the heading touched the
 * top edge. The tab strip is now pinned at the top with CLOSE above it. This opens Settings at four landscape sizes, scrolls each tab
 * and checks that the point under CLOSE is CLOSE itself, that no tab runs under it, and that the heading keeps room above it.
 *
 * Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable `playwright`.
 * Run: `npm run test:settings-close-landscape`.
 */
import http from "node:http";
import { fileURLToPath } from "node:url";
import { readFileSync, existsSync, statSync } from "node:fs";
import { extname, join, normalize } from "node:path";

const { chromium } = await import(process.env.PLAYWRIGHT || "playwright");
const root = fileURLToPath(new URL("../", import.meta.url));
const types = { ".html": "text/html", ".js": "text/javascript", ".cjs": "text/javascript", ".css": "text/css", ".json": "application/json", ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".woff2": "font/woff2" };
const srv = http.createServer((req, res) => {
  let p = decodeURIComponent(req.url.split("?")[0]);
  if (p === "/") p = "/plex-tuner.html";
  const f = normalize(join(root, p));
  if (!f.startsWith(root) || !existsSync(f) || !statSync(f).isFile()) { res.writeHead(404); return res.end(); }
  res.writeHead(200, { "Content-Type": types[extname(f)] || "application/octet-stream" });
  res.end(readFileSync(f));
}).listen(0);
const port = srv.address().port;

let passed = 0, failed = 0;
const check = (ok, msg) => { if (ok) passed++; else { failed++; console.log("FAIL", msg); } };

const browser = await chromium.launch({ headless: true });
for (const [w, h] of [[667, 375], [568, 320], [640, 360], [700, 400]]) {
  const ctx = await browser.newContext({ viewport: { width: w, height: h }, deviceScaleFactor: 2, hasTouch: true });
  const page = await ctx.newPage();
  await page.goto(`http://localhost:${port}/plex-tuner.html`);
  await page.waitForTimeout(1200);
  await page.evaluate(() => showConfig());
  await page.waitForTimeout(500);
  const measure = () => page.evaluate(() => {
    const close = document.querySelector(".config-close");
    const cb = close.getBoundingClientRect();
    const hits = [];
    for (const fx of [0.1, 0.5, 0.9]) for (const fy of [0.1, 0.5, 0.9]) {
      const e = document.elementFromPoint(cb.left + cb.width * fx, cb.top + cb.height * fy);
      if (e !== close && !close.contains(e)) hits.push(((e && (e.id || e.className)) || "none").toString().slice(0, 30));
    }
    const tabUnder = [...document.querySelectorAll(".config-tab")].some((t) => { const b = t.getBoundingClientRect(); return b.right > cb.left && b.left < cb.right && b.bottom > cb.top && b.top < cb.bottom; });
    const sub = document.querySelector(".config-sub");
    return { hits, tabUnder, subPad: parseFloat(getComputedStyle(sub).paddingTop) };
  });
  let m = await measure();
  check(m.hits.length === 0, `${w}x${h} top: something else paints over CLOSE (${m.hits.join(",")})`);
  check(!m.tabUnder, `${w}x${h} top: a tab runs under CLOSE`);
  check(m.subPad >= 8, `${w}x${h}: the heading touches the top edge (padding ${m.subPad})`);
  for (const tab of ["tab-server", "tab-general", "tab-bundles"]) {
    await page.evaluate((id) => document.getElementById(id) && document.getElementById(id).click(), tab);
    await page.waitForTimeout(250);
    for (const frac of [0.33, 0.66, 1]) {
      await page.evaluate((f) => { const p = document.querySelector(".config-panel"); p.scrollTop = (p.scrollHeight - p.clientHeight) * f; }, frac);
      await page.waitForTimeout(120);
      m = await measure();
      check(m.hits.length === 0, `${w}x${h} ${tab} at ${frac}: something else paints over CLOSE (${m.hits.join(",")})`);
      check(!m.tabUnder, `${w}x${h} ${tab} at ${frac}: a tab runs under CLOSE`);
    }
    await page.evaluate(() => { document.querySelector(".config-panel").scrollTop = 0; });
  }
  // The pinned strip stays at the top while the panel is scrolled.
  await page.evaluate(() => document.getElementById("tab-general") && document.getElementById("tab-general").click());
  await page.waitForTimeout(200);
  await page.evaluate(() => { const p = document.querySelector(".config-panel"); p.scrollTop = p.scrollHeight; });
  await page.waitForTimeout(150);
  const stripTop = await page.evaluate(() => Math.round(document.querySelector(".config-tabs").getBoundingClientRect().top));
  check(stripTop === 0, `${w}x${h}: the tab strip is not pinned to the top once scrolled (top ${stripTop})`);
  await ctx.close();
}
await browser.close();
srv.close();
console.log(`${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
