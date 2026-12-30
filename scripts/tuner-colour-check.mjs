#!/usr/bin/env node
/**
 * The web tuner's colours live in one place: tuner/tokens.css. Every page and stylesheet reads
 * them from there, so a colour is changed in one file and nothing else.
 *
 *   node scripts/tuner-colour-check.mjs [repoDir]
 *     Static, in npm test. Fails when a colour literal appears in plex-tuner.html, web-tuner.html,
 *     tuner/tuner.css, tuner/connect.css, tuner/signin.css, tuner/fonts.css or a script either
 *     page loads, unless the file is on the allowlist below. A literal is
 *       - a hex colour (#fff, #ffffff, #ffffff80), with or without a space before it (prop:#fff),
 *       - rgb(), rgba(), hsl(), hsla(), hwb(), lab(), lch(), oklab(), oklch() or color() with
 *         numbers in it (rgba(var(--x-rgb), 0.5) is a token at a strength, not a literal),
 *       - a CSS named colour, in any case, as a value in a stylesheet or in an inline style,
 *         a style string, a canvas style or an SVG attribute in a page or a script.
 *     Comments, url(...) and issue numbers like #315 are skipped.
 *     Also fails when a --nx-* token is used and not defined in tokens.css, when a defined token
 *     is never used (so the file cannot rot), and when a var(--name) with no fallback names nothing.
 */
import { existsSync, readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(process.argv[2] || join(here, ".."));

/**
 * Shared engine palettes: data the three apps agree on, pinned by goldens or ported to Roku and
 * the Apple TV. Allowed by value, so a new colour in the same file is still caught, and a value
 * listed here that the file no longer holds is reported too.
 */
export const ALLOW = {
  "scripts/nostalgex-weather-screens.js": {
    reason: "LOCAL WEATHER canvas artwork: the same drawing as the Apple TV and Roku screens",
    values: ["#ffffff", "#ffe500", "#ffb020", "#b9c3de", "#00d4ff", "rgba(255,45,180,0.85)", "rgba(185,195,222,0.7)", "rgba(185,195,222,0.38)", "rgba(10,10,26,0.78)", "rgba(0,212,255,0.95)", "rgba(0,212,255,0.45)", "#fff1a8", "#ff2db4", "#ff2244", "#eaf0ff", "#80879a", "#7a86ad", "#3a4670", "#141b33", "#0d0d20", "#0a9fcc", "#0a0f1e", "#0a0a1a", "#070c18"],
  },
  "scripts/nostalgex-weather.js": {
    reason: "weather channel colour and severity colours, shared with the Apple TV and Roku",
    values: ["#00d4ff", "#ffe500", "#ffb020", "#ff2db4", "#ff2244"],
  },
  "scripts/nostalgex-collections.js": {
    reason: "the MY COLLECTIONS colour palette, shared with the Apple TV and Roku",
    values: ["#ff6b81", "#f39c12", "#e74c3c", "#e67e22", "#a29bfe", "#9b59b6", "#3498db", "#2ecc71", "#1abc9c", "#00ced1"],
  },
};

const NAMED = ("aliceblue antiquewhite aqua aquamarine azure beige bisque black blanchedalmond blue blueviolet brown burlywood cadetblue chartreuse chocolate coral cornflowerblue cornsilk crimson cyan " +
  "darkblue darkcyan darkgoldenrod darkgray darkgreen darkgrey darkkhaki darkmagenta darkolivegreen darkorange darkorchid darkred darksalmon darkseagreen darkslateblue darkslategray darkslategrey " +
  "darkturquoise darkviolet deeppink deepskyblue dimgray dimgrey dodgerblue firebrick floralwhite forestgreen fuchsia gainsboro ghostwhite gold goldenrod gray green greenyellow grey honeydew hotpink " +
  "indianred indigo ivory khaki lavender lavenderblush lawngreen lemonchiffon lightblue lightcoral lightcyan lightgoldenrodyellow lightgray lightgreen lightgrey lightpink lightsalmon lightseagreen " +
  "lightskyblue lightslategray lightslategrey lightsteelblue lightyellow lime limegreen linen magenta maroon mediumaquamarine mediumblue mediumorchid mediumpurple mediumseagreen mediumslateblue " +
  "mediumspringgreen mediumturquoise mediumvioletred midnightblue mintcream mistyrose moccasin navajowhite navy oldlace olive olivedrab orange orangered orchid palegoldenrod palegreen paleturquoise " +
  "palevioletred papayawhip peachpuff peru pink plum powderblue purple rebeccapurple red rosybrown royalblue saddlebrown salmon sandybrown seagreen seashell sienna silver skyblue slateblue slategray " +
  "slategrey snow springgreen steelblue tan teal thistle tomato turquoise violet wheat white whitesmoke yellow yellowgreen").split(" ").join("|");

const HEX = "#(?:[0-9a-f]{8}|[0-9a-f]{6}|[0-9a-f]{4}|[0-9a-f]{3})(?![0-9a-z_-])";
const FN = "(?:rgba?|hsla?|hwb|lab|lch|oklab|oklch)\\(\\s*(?!var\\(|from\\b)[^)]*\\)|(?<![-\\w])color\\(\\s*(?!var\\()[^)]*\\)";
const NAME = `(?<![-\\w.#])(?:${NAMED})(?![-\\w(])`;
const COLOUR_PROP = /^(--|.*(color|colour|background|border|outline|fill|stroke|shadow|decoration|column-rule|filter|mask|caret|accent|scrollbar))/i;

/** Blank out comments and url(...) while keeping line numbers. */
export function strip(text, kind) {
  const blank = (m) => m.replace(/[^\n]/g, " ");
  let out = text.replace(/\/\*[\s\S]*?\*\//g, blank);
  if (kind !== "css") out = out.replace(/<!--[\s\S]*?-->/g, blank);
  if (kind === "js" || kind === "html") out = out.replace(/(^|[^:"'`\\])\/\/[^\n]*/g, (m, p) => p + blank(m.slice(p.length)));
  return out.replace(/url\([^)]*\)/g, blank);
}

const norm = (s) => s.toLowerCase().replace(/\s+/g, "");

/** Colour literals in a stylesheet: only declarations are read, never a selector (so #id selectors are not colours). */
function cssLiterals(text) {
  const hits = [];
  const src = strip(text, "css");
  let line = 1;
  let prev = 0;
  const cut = /[{};]/g;
  let m;
  while ((m = cut.exec(src))) {
    const seg = src.slice(prev, m.index);
    const lead = seg.match(/^\s*/)[0];
    const at = line + (lead.match(/\n/g) || []).length;
    line += (seg.match(/\n/g) || []).length;
    prev = m.index + 1;
    if (m[0] === "{") continue; // a selector or an at-rule prelude
    const colon = seg.indexOf(":");
    if (colon < 0) continue;
    const prop = seg.slice(0, colon).trim();
    const value = seg.slice(colon + 1).replace(/"[^"]*"|'[^']*'/g, (s) => " ".repeat(s.length));
    if (!COLOUR_PROP.test(prop)) continue;
    for (const re of [HEX, FN, NAME]) {
      for (const h of value.matchAll(new RegExp(re, "gi"))) {
        if (h[0].includes("var(")) continue;
        hits.push([at, norm(h[0])]);
      }
    }
  }
  return hits;
}

const unique = (hits) => [...new Map(hits.map((h) => [`${h[0]}|${h[1]}`, h])).values()];

/** Colour literals in a page or a script: hex and colour functions anywhere, a named colour where a style is being set. */
function codeLiterals(text, kind) {
  const hits = [];
  const lines = strip(text, kind).split("\n");
  const hex = new RegExp(`(?<![\\w&#/-])${HEX}`, "gi");
  const fn = new RegExp(FN, "gi");
  const styled = [
    new RegExp(`(?:^|[^\\w-])(?:color|background(?:-color)?|border(?:-[a-z]+)*|outline(?:-color)?|fill|stroke|stop-color|flood-color|text-shadow|box-shadow|caret-color)\\s*:\\s*[^;"'\`}]*?(${NAME})`, "gi"),
    new RegExp(`\\b[\\w.]*(?:color|fill|stroke|background|border|outline|shadow)\\w*['"]?\\s*[:=]\\s*['"\`](?:[^'"\`;]*\\s)?(${NAME})`, "gi"),
    new RegExp(`['"](?:fill|stroke|stop-color|flood-color|color|background(?:-color)?)['"]\\s*,\\s*['"](${NAME})`, "gi"),
    new RegExp(`\\b(?:fill|stroke|stop-color|flood-color|color)\\s*=\\s*["'](${NAME})`, "gi"),
  ];
  lines.forEach((line, i) => {
    for (const h of line.matchAll(hex)) hits.push([i + 1, norm(h[0])]);
    for (const h of line.matchAll(fn)) if (!h[0].includes("var(")) hits.push([i + 1, norm(h[0])]);
    for (const re of styled) for (const h of line.matchAll(re)) hits.push([i + 1, norm(h[1] || h[0]).slice(0, 40)]);
  });
  return unique(hits);
}

export function literals(text, kind) {
  return kind === "css" ? cssLiterals(text) : codeLiterals(text, kind);
}

function scriptsOf(html) {
  return [...html.matchAll(/<script\b[^>]*\ssrc="(scripts\/[^"]+)"/gi)].map((m) => m[1]);
}

const read = (dir, rel) => (existsSync(join(dir, rel)) ? readFileSync(join(dir, rel), "utf8") : "");

export function run(dir = root) {
  const problems = [];
  const pages = ["plex-tuner.html", "web-tuner.html"].filter((p) => existsSync(join(dir, p)));
  const sheets = ["tuner/tuner.css", "tuner/connect.css", "tuner/signin.css", "tuner/fonts.css"].filter((p) => existsSync(join(dir, p)));
  const scripts = [...new Set(pages.flatMap((p) => scriptsOf(read(dir, p))))].filter((s) => existsSync(join(dir, s)));
  const files = [...pages.map((p) => [p, "html"]), ...sheets.map((p) => [p, "css"]), ...scripts.map((p) => [p, "js"])];
  for (const [rel, kind] of files) {
    const found = literals(read(dir, rel), kind);
    const allow = ALLOW[rel];
    if (!allow) {
      for (const [line, what] of found) problems.push(`${rel}:${line}  colour literal ${what}`);
      continue;
    }
    const ok = new Set(allow.values);
    for (const [line, what] of found) if (!ok.has(what)) problems.push(`${rel}:${line}  colour literal ${what} is not one of the shared palette's (${allow.reason})`);
    const here = new Set(found.map((f) => f[1]));
    for (const v of ok) if (!here.has(v)) problems.push(`${rel}  allowed colour ${v} is no longer in the file: remove it from ALLOW`);
  }

  const tokens = read(dir, "tuner/tokens.css");
  const defined = new Set([...tokens.matchAll(/(--nx-[a-z0-9-]+)\s*:/g)].map((m) => m[1]));
  const sheetText = sheets.map((s) => read(dir, s));
  const pageText = pages.map((p) => read(dir, p));
  const scriptText = scripts.map((s) => read(dir, s));
  const everything = [...pageText, ...sheetText, tokens, ...scriptText].join("\n");
  const used = new Set([...everything.matchAll(/(--nx-[a-z0-9-]+)/g)].map((m) => m[1]));
  const reads = new Set([...pageText.join("\n").matchAll(/(--nx-[a-z0-9-]+)/g), ...sheetText.join("\n").matchAll(/var\((--nx-[a-z0-9-]+)/g), ...scriptText.join("\n").matchAll(/(--nx-[a-z0-9-]+)/g)].map((m) => m[1]));
  // tokens read through a built name (nxColor(`--nx-channel-extra-${i}`), '--nx-pixel-' + name) are matched by prefix
  const prefixes = [...(pageText.join("\n") + scriptText.join("\n")).matchAll(/(--nx-[a-z0-9-]*)(?:\$\{|['"]\s*\+)/g)].map((m) => m[1]);
  for (const t of used) if (!defined.has(t) && !t.endsWith("-") && !/--nx-(fs|vh|vw)\b/.test(t) && !isLayoutVar(t, dir, sheets, pages)) problems.push(`${t} is used and not defined in tuner/tokens.css`);
  for (const t of defined) {
    const viaTokens = [...tokens.matchAll(new RegExp(`var\\(${t}\\)`, "g"))].length > 0;
    if (!reads.has(t) && !viaTokens && !prefixes.some((p) => t.startsWith(p))) problems.push(`${t} is defined and never used`);
  }
  // Any var(--name) with no fallback must be defined somewhere (a legacy --cyan or --bg left behind would draw nothing, silently).
  const all = [...pageText, ...sheetText, tokens].join("\n");
  const defs = new Set([...all.matchAll(/(--[a-z0-9-]+)\s*:/g)].map((m) => m[1]).concat([...all.matchAll(/setProperty\(\s*['"](--[a-z0-9-]+)/g)].map((m) => m[1])));
  for (const m of all.matchAll(/var\((--[a-z0-9-]+)\s*\)/g)) if (!defs.has(m[1]) && !problems.some((p) => p.startsWith(m[1] + " "))) problems.push(`${m[1]} is used with no value and no fallback`);
  return problems;
}

/** --nx-* names that are not colours (sizes and so on) and are defined in a stylesheet or set from a page, not in tokens.css. */
function isLayoutVar(t, dir, sheets, pages) {
  return sheets.some((rel) => new RegExp(`${t}\\s*:`).test(read(dir, rel))) || pages.some((rel) => new RegExp(`setProperty\\(\\s*['"]${t}['"]`).test(read(dir, rel)));
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const problems = run();
  if (problems.length) {
    console.error(`tuner-colour-check: ${problems.length} problem(s)\n  ` + problems.join("\n  "));
    process.exit(1);
  }
  console.log("tuner-colour-check: no colour literal outside tuner/tokens.css; every token used and defined");
}
