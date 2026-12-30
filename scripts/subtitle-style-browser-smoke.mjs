#!/usr/bin/env node
/**
 * SUBTITLE LOOK (Trello I-111) in the real plex-tuner.html, headless Chromium, against a Jellyfin-shaped stub (so the player is up).
 * Subtitles the page draws are clean white text with a dark outline and no black box, the same on every platform, with no setting.
 *
 * It records two plain scenes in the page itself (a canvas stream, no fixture files), plays each in the tuner's own <video>, attaches a
 * WebVTT <track> as the page does for an external subtitle, and checks:
 *   - the page's stylesheet has the rule: `#plex-video::cue` with a transparent background, white text, eight 1px outline offsets plus a
 *     soft shadow, and no font-size (the browser's own size stays);
 *   - what is drawn, in the 16:9 box and in the 4:3 retro box, over a LIGHT scene and a DARK one: white text pixels are there, dark
 *     outline pixels are there, and there is no box: against the same page with the rule taken out (the browser's default black box),
 *     the dark area behind a line over the light scene is far smaller;
 *   - no setting was added (no new switch for it in Settings).
 * A burned-in Plex subtitle is part of the picture and is not drawn by the page, so there is nothing to style there.
 *
 * SHOTS=/dir saves the captures. Needs Playwright (not a dependency): PLAYWRIGHT=/path/to/playwright/index.mjs, or a resolvable
 * `playwright`. Run: `npm run test:subtitle-style:browser`. Headless only.
 */
import http from "node:http";
import { fileURLToPath } from "node:url";
import { readFileSync, existsSync, statSync, mkdirSync, writeFileSync } from "node:fs";
import { extname, join, normalize } from "node:path";

const { chromium } = await import(process.env.PLAYWRIGHT || "playwright");
const root = fileURLToPath(new URL("../", import.meta.url));
const shots = process.env.SHOTS || "";
if (shots) mkdirSync(shots, { recursive: true });

// ── A stub library: 600 films ───────────────────────────────────────────────────
const GENRES = ["Action", "Comedy", "Drama", "Thriller", "Horror", "Romance", "Science Fiction", "Adventure", "Animation", "Family", "Crime", "Mystery", "War", "Western", "Documentary", "Fantasy"];
const CERTS = ["G", "PG", "PG-13", "R", "PG", "PG-13"];
const films = Array.from({ length: 600 }, (_, i) => {
  const ticks = (85 + (i % 40)) * 60 * 10000000;
  return {
    Id: `film${i}`, Name: `Film ${i}`, Type: "Movie", ProductionYear: 1960 + (i % 62), Genres: [GENRES[i % GENRES.length], GENRES[(i * 7 + 3) % GENRES.length]],
    OfficialRating: CERTS[i % CERTS.length], CommunityRating: 5 + (i % 40) / 10, RunTimeTicks: ticks, ProviderIds: { Tmdb: String(1000 + i) }, Studios: [],
    DateCreated: "2020-01-01T00:00:00.0000000Z", Overview: "A film.",
    MediaSources: [{ Id: `ms${i}`, Container: "mp4", Bitrate: 4000000, RunTimeTicks: ticks, Size: 2000000, SupportsDirectPlay: true,
      MediaStreams: [{ Type: "Video", Codec: "h264", Width: 1280, Height: 720, Index: 0, IsDefault: true }, { Type: "Audio", Codec: "aac", Language: "eng", Channels: 2, Index: 1, IsDefault: true }] }],
  };
});
const jellyfin = http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "*");
  if (req.method === "OPTIONS") { res.writeHead(204); return res.end(); }
  res.writeHead(200, { "Content-Type": "application/json" });
  const url = req.url;
  if (url.startsWith("/System/Info/Public")) return res.end(JSON.stringify({ ServerName: "lab", Version: "10.11.11", ProductName: "Jellyfin Server", Id: "lab" }));
  if (url.startsWith("/UserViews")) return res.end(JSON.stringify({ Items: [{ Id: "lib1", Name: "Movies", CollectionType: "movies" }], TotalRecordCount: 1 }));
  if (url.includes("IncludeItemTypes=Movie")) {
    const u = new URL(url, "http://x");
    const start = Number(u.searchParams.get("StartIndex") || 0);
    const limit = Number(u.searchParams.get("Limit") || films.length);
    return res.end(JSON.stringify({ Items: films.slice(start, start + limit), TotalRecordCount: films.length }));
  }
  res.end(JSON.stringify({ Items: [], TotalRecordCount: 0 }));
});
const types = { ".html": "text/html", ".js": "text/javascript", ".cjs": "text/javascript", ".css": "text/css", ".json": "application/json", ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".woff2": "font/woff2", ".m4a": "audio/mp4", ".mp3": "audio/mpeg" };
const files = http.createServer((req, res) => {
  const p = normalize(join(root, decodeURIComponent(req.url.split("?")[0]).replace(/^\/weather\//, "/public/weather/")));
  if (!p.startsWith(root) || !existsSync(p) || statSync(p).isDirectory()) { res.writeHead(404); return res.end(); }
  let body = readFileSync(p);
  if (p.endsWith("plex-tuner.html")) {
    if (process.env.NX_TUNER_HTML) body = readFileSync(process.env.NX_TUNER_HTML);
    body = body.toString().replace(/<script src="https:\/\/cdn\.jsdelivr\.net\/npm\/hls\.js[^>]*><\/script>/, "<script>window.Hls = { isSupported: () => false };</script>");
  }
  res.writeHead(200, { "Content-Type": types[extname(p)] || "application/octet-stream" });
  res.end(body);
});
await new Promise((r) => jellyfin.listen(0, "127.0.0.1", r));
await new Promise((r) => files.listen(0, "127.0.0.1", r));
const api = `http://127.0.0.1:${jellyfin.address().port}`;
const base = `http://127.0.0.1:${files.address().port}`;

let passed = 0;
const failures = [];
const check = (label, ok, detail = "") => { if (ok) passed += 1; else failures.push(`${label}${detail ? `: ${detail}` : ""}`); };

const browser = await chromium.launch({ headless: true });

const ctx = await browser.newContext({ viewport: { width: 1280, height: 720 } });
await ctx.route((u) => !u.hostname.match(/^(127\.0\.0\.1|localhost)$/), (route) => route.abort());
await ctx.addInitScript((url) => {
  if (location.pathname.endsWith("plex-tuner.html") && !sessionStorage.getItem("nx-seeded")) {
    sessionStorage.setItem("nx-seeded", "1");
    localStorage.setItem("plex90_saved_auth", JSON.stringify({ token: "t", serverUrl: url, serverName: "lab", backend: "jellyfin", jellyfinUserId: "u" }));
  }
}, api);
const page = await ctx.newPage();
const errors = [];
page.on("pageerror", (e) => errors.push(String(e).slice(0, 160)));
await page.goto(`${base}/plex-tuner.html`);
await page.waitForFunction(() => localStorage.getItem("nostalgex_completed_initial_load") === "1" && typeof currentChannel !== "undefined" && currentChannel !== null, null, { timeout: 45000 }).catch(() => {});
await page.waitForTimeout(800);

// ── The rule in the page's own stylesheet ──
const rule = await page.evaluate(() => {
  for (const sheet of document.styleSheets) {
    let rules; try { rules = sheet.cssRules; } catch (e) { continue; }
    // The colours are tokens (tuner/tokens.css): read each value with its variables resolved, as the browser paints it.
    const root = getComputedStyle(document.documentElement);
    const resolve = (v) => v.replace(/var\((--[\w-]+)\)/g, (_, n) => root.getPropertyValue(n).trim());
    for (const r of rules) if (r.selectorText === "#plex-video::cue") return { text: r.cssText, style: Object.fromEntries([...r.style].map((k) => [k, resolve(r.style.getPropertyValue(k))])) };
  }
  return null;
});
check("the stylesheet has a #plex-video::cue rule", !!rule);
if (rule) {
  const st = rule.style;
  check("transparent background", /^(transparent|rgba\(0, 0, 0, 0\))$/.test(st["background-color"] || ""), st["background-color"]);
  check("white text", /^(#fff|#ffffff|white|rgb\(255, 255, 255\))$/i.test(st["color"] || ""), st["color"]);
  const shadows = (st["text-shadow"] || "").split(/,(?![^(]*\))/).map((x) => x.trim());
  check("eight 1px offsets in black make the outline", shadows.filter((x) => /(^|\s)-?1px\s+-?1px\s+0|(^|\s)0(px)?\s+-?1px\s+0|(^|\s)-?1px\s+0(px)?\s+0/.test(x) && /(#000|rgb\(0, 0, 0\)|black)/i.test(x)).length === 8, st["text-shadow"]);
  check("and a soft shadow behind them", shadows.some((x) => /rgba\(0, 0, 0, 0?\.\d+\)/.test(x) && /\d+px\s+\d+px\s*$|\d+px\s+\d+px\s+rgba/.test(x.replace(/rgba\([^)]*\)/, "rgba"))), st["text-shadow"]);
  check("no font size: the existing size stays", !("font-size" in st) && !("font" in st));
}
check("no setting was added for it (no subtitle-style row in Settings)", await page.evaluate(() => !/subtitle (look|style)|caption (look|style)|cue/i.test(document.getElementById("config-main").textContent)));

// ── What is drawn ──
// Two 1-second scenes recorded from a canvas in the page, so no fixture files are needed.
const scenes = await page.evaluate(async () => {
  const make = async (color) => {
    const c = document.createElement("canvas"); c.width = 640; c.height = 360;
    const g = c.getContext("2d"); g.fillStyle = color; g.fillRect(0, 0, 640, 360);
    const stream = c.captureStream(10);
    const rec = new MediaRecorder(stream, { mimeType: "video/webm;codecs=vp8" });
    const chunks = []; rec.ondataavailable = (e) => chunks.push(e.data);
    const done = new Promise((r) => { rec.onstop = r; });
    rec.start();
    const t0 = performance.now();
    while (performance.now() - t0 < 1200) { g.fillStyle = color; g.fillRect(0, 0, 640, 360); await new Promise((r) => setTimeout(r, 50)); }
    rec.stop(); await done;
    return URL.createObjectURL(new Blob(chunks, { type: "video/webm" }));
  };
  window.__scenes = { light: await make("#c9c9c9"), dark: await make("#101010") };
  return Object.keys(window.__scenes);
});
check("two scenes recorded", scenes.length === 2);

const VTT = "WEBVTT\n\n00:00:00.000 --> 99:00:00.000\nI told you not to open that door.\nNow it is too late.\n";
async function showCue(scene) {
  await page.evaluate(async ([sceneName, vtt]) => {
    const v = document.getElementById("plex-video");
    // Take the player's own video over: no playback of the stub library, one looping scene, one track, as loadSubtitleForCurrentItem attaches it.
    try { stopVideo(); clearVideoError(); } catch (e) {}
    // The stub library cannot serve a film, so the page's "couldn't play this file" card sits over the player; this test is about the cue, not that card.
    if (!document.getElementById("nx-test-hide")) { const st = document.createElement("style"); st.id = "nx-test-hide"; st.textContent = "#channel-display, #static-overlay { display: none !important; }"; document.head.appendChild(st); }
    document.querySelectorAll("#plex-video track").forEach((t) => t.remove());
    v.muted = true; v.loop = true; v.removeAttribute("poster");
    v.src = window.__scenes[sceneName];
    const track = document.createElement("track");
    track.kind = "subtitles"; track.label = "EN"; track.srclang = "en"; track.default = true;
    track.src = URL.createObjectURL(new Blob([vtt], { type: "text/vtt" }));
    v.appendChild(track);
    await v.play().catch(() => {});
    await new Promise((r) => { track.addEventListener("load", r, { once: true }); setTimeout(r, 1500); });
    track.track.mode = "showing";
  }, [scene, VTT]);
  await page.waitForTimeout(700);
}
/** Count what a screenshot of the video holds in its lower third: white text, dark outline/box, and the rest. */
async function ink(label) {
  const el = await page.$("#plex-video");
  const buf = await el.screenshot();
  if (shots) writeFileSync(`${shots}/${label}.png`, buf);
  const p2 = await ctx.newPage();
  const r = await p2.evaluate(async (b64) => {
    const img = new Image(); img.src = "data:image/png;base64," + b64; await img.decode();
    const c = document.createElement("canvas"); c.width = img.width; c.height = img.height;
    const g = c.getContext("2d"); g.drawImage(img, 0, 0);
    const y0 = Math.floor(img.height * 0.62), h = img.height - y0;
    // The middle 60% of the width: a 16:9 scene in a wider box leaves black bars at the sides, and the caption is centred.
    const x0c = Math.floor(img.width * 0.2), wc = Math.floor(img.width * 0.6);
    const d = g.getImageData(x0c, y0, wc, h).data;
    // The scene's own level is the median; what differs from it by more than 40 is the caption (text, outline or box).
    const lum = new Float32Array(d.length / 4);
    for (let i = 0; i < lum.length; i++) lum[i] = (d[i * 4] + d[i * 4 + 1] + d[i * 4 + 2]) / 3;
    const sorted = Array.from(lum).sort((a, b) => a - b);
    const scene = sorted[sorted.length >> 1];
    let white = 0, dark = 0, other = 0, x0 = 1e9, x1 = -1, yy0 = 1e9, yy1 = -1;
    for (let i = 0; i < lum.length; i++) {
      const l = lum[i];
      if (l >= 232 && scene < 232) white++; else if (l <= 60 && scene > 60) dark++; else other++;
      if (Math.abs(l - scene) > 40) { const x = i % wc, y = (i / wc) | 0; if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < yy0) yy0 = y; if (y > yy1) yy1 = y; }
    }
    const bbox = x1 < 0 ? 0 : (x1 - x0 + 1) * (yy1 - yy0 + 1);
    // "Dark share" is how much of the caption's own rectangle is dark: a box fills it, an outline leaves the letters and the gaps alone.
    return { white, dark, other, scene: Math.round(scene), bbox, darkShare: bbox ? +(dark / bbox).toFixed(2) : 0, w: img.width, h: img.height };
  }, buf.toString("base64"));
  await p2.close();
  return r;
}
async function withRule(on) {
  return page.evaluate((keep) => {
    for (const sheet of document.styleSheets) {
      let rules; try { rules = sheet.cssRules; } catch (e) { continue; }
      for (let i = 0; i < rules.length; i++) {
        if (rules[i].selectorText === "#plex-video::cue") {
          if (!keep) { window.__cueRule = { sheet, text: rules[i].cssText, i }; sheet.deleteRule(i); } 
          return true;
        }
      }
    }
    if (keep && window.__cueRule) { window.__cueRule.sheet.insertRule(window.__cueRule.text, window.__cueRule.i); window.__cueRule = null; return true; }
    return false;
  }, on);
}

for (const [box, retro] of [["16x9", false], ["4x3", true]]) {
  await page.evaluate((r) => { document.body.classList.toggle("retro-mode", r); }, retro);
  await page.waitForTimeout(400);
  for (const scene of ["light", "dark"]) {
    await showCue(scene);
    const mine = await ink(`${box}-${scene}-new-style`);
    check(`${box} ${scene}: the player box is ${retro ? "4:3" : "the wide box"}`, retro ? Math.abs(mine.w / mine.h - 4 / 3) < 0.05 : mine.w / mine.h > 1.5, `${mine.w}x${mine.h}`);
    check(`${box} ${scene}: white text is drawn`, mine.white > 100, JSON.stringify(mine));
    if (scene === "light") {
      check(`${box} light: the outline is drawn (dark pixels around the letters)`, mine.dark > 150 && mine.darkShare >= 0.03, JSON.stringify(mine));
      await withRule(false);
      await page.waitForTimeout(400);
      const box0 = await ink(`${box}-light-browser-default-box`);
      await withRule(true);
      await page.waitForTimeout(400);
      check(`${box} light: with the rule out the browser draws its black box (control): a third or more of the caption's rectangle is dark`, box0.darkShare > 0.3, JSON.stringify(box0));
      check(`${box} light: with the rule there is no box: under a fifth of the caption's rectangle is dark, and at least three times less than with the box`, mine.darkShare < 0.2 && mine.darkShare * 3 <= box0.darkShare, JSON.stringify({ mine, box0 }));
    } else {
      check(`${box} dark: the scene stays dark around the text, no lighter patch`, mine.scene < 40 && mine.white > 100, JSON.stringify(mine));
    }
  }
}
check("no page errors", errors.length === 0, errors.join(" | "));

await browser.close();
jellyfin.closeAllConnections?.(); files.closeAllConnections?.(); jellyfin.close(); files.close();
if (failures.length) {
  console.error(`subtitle style (browser): ${failures.length} failed, ${passed} passed`);
  for (const f of failures) console.error("  FAIL " + f);
  process.exit(1);
}
console.log(`subtitle style (browser): ${passed} checks passed`);
