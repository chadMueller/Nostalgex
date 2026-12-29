#!/usr/bin/env node
/**
 * FILM ROTATION and the SAME-DAY RULE (I-158), scripts/nostalgex-daily-manifest.js. What the ports (Swift, Kotlin,
 * BrightScript) must reproduce is in scripts/film-rotation-golden.json: the hash, the scramble, the slices of three pools
 * and the order the rotation gives on three days. This holds the engine to that file, then to the properties:
 *
 *   1. The golden vectors (hash, scramble, slices, orders). `--write` writes the file from the engine.
 *   2. The slices cut the films into L stacks at least a day long, each film in exactly one.
 *   3. Alone on a lineup, a film channel's day opens from today's slice, every day, and no film airs twice in a day.
 *   4. A mixed channel (any episode in the pool) and a channel of one slice are packed as they were; a mixed channel that shares
 *      all its films with a film channel airs the same days with both switches on as with both off (the same-day rule is for
 *      film-only channels).
 *   5. Both switches off is the packing every build before aired (the Apple TV's golden "off" case is held to it too).
 *   6. The same-day rule: two channels with most of their films in common air fewer of the same film in a day, and
 *      the rule never leaves a channel without a programme (the day is still full).
 *   7. A day stored by schema 5 is packed again.
 *   8. The promise: alone, no film comes back within L-1 days.
 *   9. A story in parts ("... Part 2") is one slice, and each part airs once a cycle.
 *  10. Five channels sharing films, both switches on: the same-day rule does not wear the rotation down on the channel packed last.
 *  11. London, where the clocks go forward on 2027-03-28: every date is its own day number, and the rotation moves a slice a day.
 * (The cost of both switches is measured by hand, not here: a timing check does not belong in the suite.)
 */
import { readFileSync, writeFileSync } from "node:fs";
import { loadEngine } from "./schedule-parity-dump.mjs";

process.env.TZ = "America/New_York";
const goldenPath = new URL("film-rotation-golden.json", import.meta.url);
let passed = 0;
const failures = [];
const check = (label, ok, detail = "") => { if (ok) passed++; else failures.push(`${label}${detail ? `: ${detail}` : ""}`); };
const { M, store } = loadEngine();

// ── 1. The vectors ───────────────────────────────────────────────────────────────────────────────
const HASH_TEXTS = ["", "40|5001", "7|abc-123", "62|1", "62|2", "62|3", "201|9f1c2e5a7b3d4c6e8f0a1b2c3d4e5f60", "1|a:100", "44|#the long way part", "44|#caf\u00e9 \u00fcber",
  "44|#caf\u00e9\u00a0\u00fcber", "44|#\u03bf\u03b4\u03bf\u03c2", "44|#\u03bf\u03b4\u03bf\u03a3", "44|#\ud83c\udfac clip", "44|#i\u0307stanbul"];
// Titles and the story (lower-cased, trimmed) and part the sequel mark finds in each, or null: the spec's regex and its Unicode corners.
const STORY_TITLES = ["The Long Way: Part 2", "The Long Way\u00a0Part 3", "Caf\u00e9 \u00dcber - PART 1", "\u039f\u0394\u039f\u03a3: Part 2", "\u0130stanbul Part 1",
  "\ud83c\udfac Clip - PT 12", "Film Pt. 7", "Film Pt.7", "Trailing Part 2\u00a0", "Part 1", "  Part 1", "Film Part 100", "Film Part 007", "Film Part\uff12",
  "Two\nLines Part 2", "Part 1 Part 2", "Film (Part 2)", "Film: Part", "Spacey\ufeff Part 2", "Film,Part 2",
  // U+0085 (NEL) is no space for \s or trim() and "." takes it; U+180E is no space either; U+2003 is one.
  "Film\u0085Part 2", "A\u0085B Part 2", "\u0085Film Part 2", "Film\u180e Part 2", "Film\u2003Part 2"];
const film = (id, minutes, title = `Film ${id}`) => ({ ratingKey: id, title, type: "movie", duration: minutes, addedAt: 0 });
function pools() {
  const a = [];
  for (let i = 0; i < 36; i++) a.push(film(String(5001 + i), 95 + ((i * 29) % 56)));
  const b = [];
  for (let i = 0; i < 12; i++) b.push(film(`x${i}`, 120));          // equal runtimes, a tie-prone pool: 1440 minutes, one slice
  const c = [];
  for (let i = 0; i < 60; i++) c.push(film(`g-${i * 7919 % 1000}`, 60 + (i % 5) * 31));   // 5 slices, ids out of order
  // Stories in parts: four sagas of 2 to 4 parts among 40 single films. Each saga is one slice.
  const d = [];
  for (let i = 0; i < 40; i++) d.push(film(`m${i}`, 90 + (i % 6) * 12));
  const sagas = [["The Long Way", 4], ["Café Über", 3], ["Dune Runner", 2], ["Night Shift", 4]];
  sagas.forEach(([name, parts], s) => { for (let p = 1; p <= parts; p++) d.splice(3 + s * 9 + p, 0, film(`saga${s}-${p}`, 100 + p * 7, `${name}: Part ${p}`)); });
  d.push(film("solo-2", 97, "Solo Quest: Part 2"));   // a lone part: still a story, key text "44|#solo quest"
  // Two stories that look alike: "Café" with é (U+00E9) and with e plus a combining accent (U+0301). Strings compare code
  // unit for code unit, so they are two stories, two groups; Swift's String calls them equal, so a port must key on code units.
  // On channel 50 the two parts land in different slices; a port that made them one story would cut two items differently.
  const e = [];
  for (let i = 0; i < 30; i++) e.push(film(`n${i}`, 100 + (i % 4) * 15));
  e.splice(4, 0, film("cafe-nfc", 104, "Caf\u00e9 Noir: Part 1"));
  e.splice(21, 0, film("cafe-nfd", 111, "Cafe\u0301 Noir: Part 2"));
  return [{ name: "thirty-six films, three slices", channelId: 40, pool: a }, { name: "twelve equal films, one slice", channelId: 41, pool: b }, { name: "sixty films, ids out of order", channelId: 9, pool: c },
    { name: "forty films and four stories in parts", channelId: 44, pool: d },
    { name: "thirty films and two stories that differ only in how the accent is written", channelId: 50, pool: e }];
}
const DAYS = [20450, 20451, 20452, 20453];
function vectors() {
  M.setFilmRotation(true);
  const out = {
    _about: [
      "FILM ROTATION (I-158): what every platform must reproduce, bit for bit. Written by scripts/nostalgex-film-rotation-smoke.mjs --write from the web engine",
      "until the Apple TV's code writes it. The algorithm is in the comment above rotationHash in scripts/nostalgex-daily-manifest.js.",
      "hash: text -> hash(text), the 31-bit scramble (splitmix64(hash) >> 33).",
      "stories: a movie's title -> the story (lower-cased, trimmed) and the part its sequel mark gives, or null, null: the regex and its Unicode corners.",
      "pools: channelId, items as [id, minutes, title] (in library order; the title is what the sequel mark reads), L (the slices), slices id -> slice, and orders: for each day number, the ids of the pool in library order",
      "after rotateFilms (the pool's own order standing in for the daily shuffle), so only the rotation shows.",
    ],
    hash: HASH_TEXTS.map((t) => [t, M.rotationHashForTest(t), M.rotationScrambleForTest(t)]),
    stories: STORY_TITLES.map((t) => { const m = M.sequelMarkForTest({ type: "movie", title: t }); return [t, m ? m.base : null, m ? m.ordinal : null]; }),
    pools: pools().map(({ name, channelId, pool }) => {
      const r = M.rotationSlices(pool, channelId);
      const order = {};
      for (const d of DAYS) order[d] = M.rotateFilms(pool, pool, channelId, d).map((i) => i.ratingKey);
      return { name, channelId, items: pool.map((i) => [i.ratingKey, i.duration, i.title]), L: r ? r.L : 1, slices: r ? Object.fromEntries(r.slices) : null, orders: order };
    }),
  };
  return out;
}
if (process.argv.includes("--write")) {
  writeFileSync(goldenPath, JSON.stringify(vectors(), null, 1) + "\n");
  console.log("wrote scripts/film-rotation-golden.json");
  process.exit(0);
}
{
  const want = JSON.parse(readFileSync(goldenPath, "utf8"));
  const got = JSON.parse(JSON.stringify(vectors()));
  check("hash and scramble vectors", JSON.stringify(got.hash) === JSON.stringify(want.hash));
  check("sequel marks: the story and part of each title", JSON.stringify(got.stories) === JSON.stringify(want.stories));
  for (let i = 0; i < want.pools.length; i++) {
    check(`slices: ${want.pools[i].name}`, JSON.stringify(got.pools[i].slices) === JSON.stringify(want.pools[i].slices) && got.pools[i].L === want.pools[i].L);
    check(`orders: ${want.pools[i].name}`, JSON.stringify(got.pools[i].orders) === JSON.stringify(want.pools[i].orders));
  }
}

{
  // The composed and decomposed "café" are two groups: each is keyed by its own text, so they sit apart in the cut order.
  const { channelId, pool } = pools()[4];
  const keys = [...M.rotationSlices(pool, channelId).slices.keys()];
  const a = keys.indexOf("cafe-nfc"), b = keys.indexOf("cafe-nfd");
  const r = M.rotationSlices(pool, channelId);
  check("a composed and a decomposed story are two stories", a >= 0 && b >= 0 && Math.abs(a - b) !== 1
    && r.slices.get("cafe-nfc") !== r.slices.get("cafe-nfd"), `${a} ${b}`);
}

{
  // A single film's hash text is its ratingKey, without the server id: the same pool with and without server ids gives the same
  // slices (the web leaves Jellyfin and Emby items without one, the Apple TV stamps them), still keyed by the full item id.
  const served = (server, n) => ({ ratingKey: String(5001 + n), serverID: server, title: `Film ${n}`, type: "movie", duration: 120, addedAt: 0 });
  const withServer = Array.from({ length: 30 }, (_, n) => served("abc", n));
  const without = Array.from({ length: 30 }, (_, n) => served(undefined, n));
  const a = M.rotationSlices(withServer, 40), b = M.rotationSlices(without, 40);
  const byKey = (r, pool, id) => JSON.stringify(pool.map((i) => [i.ratingKey, r.slices.get(id(i))]));
  check("the same slices with and without server ids", a && b && a.L === b.L
    && byKey(a, withServer, (i) => `abc:${i.ratingKey}`) === byKey(b, without, (i) => i.ratingKey)
    && a.slices.has("abc:5001") && !a.slices.has("5001"));
  // Two films with one ratingKey on two servers: one group (one slice), an entry each.
  const twin = [...Array.from({ length: 30 }, (_, n) => served("a", n)), served("b", 0)];
  const t = M.rotationSlices(twin, 41);
  check("one ratingKey on two servers: an entry each, one slice", t && t.slices.size === twin.length
    && t.slices.has("a:5001") && t.slices.get("a:5001") === t.slices.get("b:5001"));
}

// ── 2. The slices ────────────────────────────────────────────────────────────────────────────────
for (const { name, channelId, pool } of pools()) {
  const r = M.rotationSlices(pool, channelId);
  const total = pool.reduce((s, i) => s + i.duration * 60, 0);
  const L = Math.max(1, Math.floor(total / 86400));
  if (L === 1) { check(`${name}: one slice means rotation does not apply`, r === null); continue; }
  check(`${name}: ${L} slices`, r && r.L === L);
  const sec = new Array(L).fill(0);
  for (const i of pool) sec[r.slices.get(i.ratingKey)] += i.duration * 60;
  const longest = Math.max(...pool.map((i) => i.duration * 60));
  check(`${name}: every film in one slice, every slice about total/L (a day or more, less one film)`, pool.every((i) => r.slices.has(i.ratingKey)) && sec.every((s) => s >= 86400 - longest), sec.join());
}

// ── 3. One channel alone ─────────────────────────────────────────────────────────────────────────
const DAY0 = new Date(2026, 11, 7, 12, 0, 0).getTime();
const dayMs = (n) => DAY0 + n * 86400000;
function packAlone(pool, channelId, n, sk, opts = {}) {
  M.setFilmRotation(opts.rotation !== false);
  M.setSameDayRule(opts.sameDay !== false);
  M.setLineup([{ channel: { id: channelId }, pool }]);
  const out = [];
  for (let d = 0; d <= n; d++) out.push(M.getManifestBlocks({ id: channelId }, pool, dayMs(d), sk).map((b) => b.item.ratingKey));
  return out;
}
{
  const { channelId, pool } = pools()[0];
  const days = packAlone(pool, channelId, 5, "rot-alone");
  const r = M.rotationSlices(pool, channelId);
  const dayNumber = (n) => { const d = new Date(dayMs(n)); return Math.floor(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / 86400000); };
  days.forEach((keys, n) => {
    check(`alone, day ${n}: no film twice in a day`, new Set(keys).size === keys.length);
    const want = ((dayNumber(n)) % r.L);
    const firstSlice = r.slices.get(keys[0]);
    check(`alone, day ${n}: opens from today's slice (${want})`, firstSlice === want, `opened from slice ${firstSlice}`);
  });
}

// ── 4. Mixed and one-slice channels are as they were ─────────────────────────────────────────────
{
  const { pool } = pools()[0];
  const eps = [];
  for (let e = 0; e < 6; e++) eps.push({ ratingKey: `e${e}`, title: `Show ${e}`, type: "episode", showKey: "s1", duration: 22, addedAt: 0, seTag: `S01E0${e + 1}` });
  const mixed = [...pool, ...eps];
  const on = packAlone(mixed, 43, 3, "mixed-on");
  const off = packAlone(mixed, 43, 3, "mixed-off", { rotation: false, sameDay: false });
  check("a mixed channel is packed as it was", JSON.stringify(on) === JSON.stringify(off));
  check("a mixed channel has no slices", M.rotationSlices(mixed, 43) === null);
  const small = pools()[1];
  const a = packAlone(small.pool, 41, 3, "small-on");
  const b = packAlone(small.pool, 41, 3, "small-off", { rotation: false, sameDay: false });
  check("a channel of one slice is packed as it was", JSON.stringify(a) === JSON.stringify(b));
}

// A mixed channel that shares every one of its films with a film channel: the film channel is first in the lineup, so the mixed
// channel packs against its day. With both switches on it airs the days it airs with both off: episodes are not pushed ahead of the
// films the other channel has on (the same-day rule is for film-only channels, short pools of one slice included). The first day only:
// from the second on, the film channel itself avoids the films the mixed channel's night run-over has on (it is a film channel, the rule
// is meant to), and the mixed channel packs against that.
{
  const shared = [];
  for (let i = 0; i < 6; i++) shared.push(film(`sh${i}`, 120));       // 720 minutes: one slice, so the film channel is not rotated
  const eps = [];
  for (let e = 0; e < 20; e++) eps.push({ ratingKey: `se${e}`, title: `Show ${e % 4}`, type: "episode", showKey: `s${e % 4}`, duration: 30, addedAt: 0, seTag: `S01E${String(e + 1).padStart(2, "0")}` });
  const mixed = [...shared, ...eps];
  const run = (on, sk) => {
    M.setFilmRotation(on); M.setSameDayRule(on);
    M.setLineup([{ channel: { id: 50 }, pool: shared }, { channel: { id: 51 }, pool: mixed }]);
    const days = [];
    for (let d = 0; d < 1; d++) days.push(M.getManifestBlocks({ id: 51 }, mixed, dayMs(d), sk).map((b) => b.item.ratingKey));
    return days;
  };
  const on = run(true, "mixed-share-on");
  const off = run(false, "mixed-share-off");
  check("a mixed channel sharing all its films with a film channel airs the same days with both switches on and off", JSON.stringify(on) === JSON.stringify(off));
  const filmShare = (days) => days.reduce((n, day) => n + day.filter((k) => k.startsWith("sh")).length, 0) / days.reduce((n, day) => n + day.length, 0);
  check("that mixed channel still airs films (not only episodes)", filmShare(on) > 0.15, `${(filmShare(on) * 100).toFixed(0)}% of its programmes`);
}

// ── 5. Switches ──────────────────────────────────────────────────────────────────────────────────
{
  const { pool, channelId } = pools()[0];
  const rot = packAlone(pool, channelId, 3, "sw-rot");
  const off = packAlone(pool, channelId, 3, "sw-off", { rotation: false, sameDay: false });
  check("rotation off changes a film channel's day", JSON.stringify(rot) !== JSON.stringify(off));
  M.setFilmRotation(true); M.setSameDayRule(true);
  check("the switches read back", M.getFilmRotation() === true && M.getSameDayRule() === true);
  M.setSameDayRule(false);
  const fpOff = M.getSameDayRule();
  M.setSameDayRule(true);
  check("the same-day switch is readable off", fpOff === false);
}

// ── 6. The same-day rule ─────────────────────────────────────────────────────────────────────────
function lineupDay(sameDay, sk) {
  const films = [];
  for (let i = 0; i < 60; i++) films.push(film(`d${i}`, 100 + (i % 7) * 9));
  const mk = (id, a, b) => ({ channel: { id }, pool: films.slice(a, b) });
  // Four channels over 60 films, each holding 45 of them: most of every channel's films are on the others.
  const lineup = [mk(20, 0, 45), mk(21, 5, 50), mk(22, 10, 55), mk(23, 15, 60)];
  M.setFilmRotation(false);
  M.setSameDayRule(sameDay);
  M.setLineup(lineup);
  const day = lineup.map(({ channel, pool }) => M.getManifestBlocks(channel, pool, dayMs(0), sk).map((b) => b.item.ratingKey));
  const count = new Map();
  for (const keys of day) for (const k of keys) count.set(k, (count.get(k) || 0) + 1);
  return { day, doubled: [...count.values()].filter((n) => n > 1).length, airings: [...count.values()].reduce((s, n) => s + n, 0) };
}
{
  const off = lineupDay(false, "sd-off");
  const on = lineupDay(true, "sd-on");
  check("same-day rule: fewer films on two channels in a day", on.doubled < off.doubled, `off ${off.doubled}, on ${on.doubled}`);
  check("same-day rule: every channel still has a full day", on.day.every((keys) => keys.length >= 10), on.day.map((k) => k.length).join());
}

// ── 7. Schema 5 days are packed again ────────────────────────────────────────────────────────────
{
  const { pool, channelId } = pools()[0];
  M.setFilmRotation(true); M.setSameDayRule(true);
  M.setLineup([{ channel: { id: channelId }, pool }]);
  const sk = "schema";
  const fresh = M.getManifestBlocks({ id: channelId }, pool, dayMs(0), sk).map((b) => b.item.ratingKey);
  const key = [...store.keys()].find((k) => k.includes(`${sk}_${channelId}_`) && !k.includes("undefined"));
  const stored = JSON.parse(store.get(key));
  check("a stored day carries schema 6", stored.schemaVersion === 6);
  stored.schemaVersion = 5;
  stored.blocks = stored.blocks.slice().reverse().map((b, i) => ({ ...b, startSec: stored.blocks[i].startSec, endSec: stored.blocks[i].endSec }));
  store.set(key, JSON.stringify(stored));
  const again = M.getManifestBlocks({ id: channelId }, pool, dayMs(0), sk).map((b) => b.item.ratingKey);
  check("a day stored under schema 5 is packed again", JSON.stringify(again) === JSON.stringify(fresh));
}

// ── 8. The promise: alone, no film comes back within L-1 days ───────────────────────────────────────
// What each airing's day-before knowledge is: the channel alone, 40 days. A few films skip a cycle (they are passed over for a later one),
// which makes a gap longer, never shorter.
{
  for (const idx of [0, 2, 3]) {
    const { name, channelId, pool } = pools()[idx];
    const L = M.rotationSlices(pool, channelId).L;
    const days = packAlone(pool, channelId, 40, `promise-${idx}`);
    const last = new Map();
    let shortest = Infinity, airings = 0, skipped = 0;
    days.forEach((keys, n) => {
      for (const k of keys) {
        airings++;
        if (last.has(k)) { const gap = n - last.get(k); shortest = Math.min(shortest, gap); if (gap > L) skipped++; }
        last.set(k, n);
      }
    });
    check(`${name} (L ${L}): alone, no film comes back within ${L - 1} days`, shortest >= L - 1, `shortest gap ${shortest} days`);
    console.log(`  ${name}: L ${L}, shortest gap ${shortest}, ${skipped} of ${airings} airings came back after more than L days`);
  }
}

// ── 9. A story in parts is one slice ─────────────────────────────────────────────────────────────
{
  const { pool, channelId } = pools()[3];
  const r = M.rotationSlices(pool, channelId);
  for (const s of [0, 1, 2, 3]) {
    const parts = pool.filter((i) => i.ratingKey.startsWith(`saga${s}-`));
    const slices = new Set(parts.map((i) => r.slices.get(i.ratingKey)));
    check(`story ${s}: its ${parts.length} parts share one slice`, slices.size === 1, [...slices].join());
  }
  // The sequel grouping pulls the parts of a story together on the day; with one slice they come on the same day, once a cycle.
  const days = packAlone(pool, channelId, 40, "sagas");
  const count = new Map();
  days.forEach((keys) => { for (const k of keys) count.set(k, (count.get(k) || 0) + 1); });
  const L = r.L;
  const single = [...count].filter(([k]) => !k.startsWith("saga")).map(([, n]) => n);
  const sagaCounts = [...count].filter(([k]) => k.startsWith("saga")).map(([, n]) => n);
  const maxPerCycle = Math.ceil(41 / L) + 1;
  check("each part airs about once a cycle, like any film (not twice)", Math.max(...sagaCounts) <= maxPerCycle && Math.max(...sagaCounts) <= Math.max(...single) + 1, `parts ${Math.max(...sagaCounts)} of at most ${maxPerCycle}, films ${Math.max(...single)} (L ${L})`);
  const sameDay = [0, 1, 2, 3].every((s) => {
    const keys = pool.filter((i) => i.ratingKey.startsWith(`saga${s}-`)).map((i) => i.ratingKey);
    return days.every((day) => { const n = keys.filter((k) => day.includes(k)).length; return n === 0 || n === keys.length; });
  });
  check("a story's parts air on the same day, all or none", sameDay);
}

// ── 10. Five channels sharing films, both switches on ──────────────────────────────────────────────
// A channel packed last used to be worn down by the same-day rule: it reached past tomorrow's slice for a film free of the other channels
// and aired films back within days (31 in 13 days in the measurement that found it, with rotation alone 0).
{
  const lib = [];
  for (let i = 0; i < 260; i++) lib.push(film(`v${i}`, 85 + ((i * 17) % 11) * 9));
  const chans = [0, 1, 2, 3, 4].map((c) => ({ channel: { id: 60 + c }, pool: lib.filter((_, i) => (i * 7 + c * 13) % 10 < 7) }));   // 70% of the library each
  const run = (rotation, sameDay, sk) => {
    M.setFilmRotation(rotation); M.setSameDayRule(sameDay); M.setLineup(chans);
    const days = [];
    for (let d = 0; d < 36; d++) days.push(chans.map(({ channel, pool }) => M.getManifestBlocks(channel, pool, dayMs(d), sk).map((b) => b.item.ratingKey)));
    return days;
  };
  const measure = (days) => chans.map(({ channel, pool }, c) => {
    const L = M.rotationSlices(pool, channel.id).L;
    const last = new Map();
    let back = 0, airings = 0;
    days.forEach((day, n) => { for (const k of day[c]) { airings++; if (last.has(k) && n - last.get(k) < L - 1) back++; last.set(k, n); } });
    const double = days.reduce((sum, day) => { const seen = new Map(); day.forEach((keys) => keys.forEach((k) => seen.set(k, (seen.get(k) || 0) + 1))); return sum + [...seen.values()].filter((n) => n > 1).length; }, 0);
    return { L, back, airings, double };
  });
  const rotOnly = measure(run(true, false, "five-rot"));
  const both = measure(run(true, true, "five-both"));
  const sdOnly = measure(run(false, true, "five-sd"));
  const doubles = (m) => m[0].double;
  console.log(`  five channels, L ${both.map((m) => m.L).join("/")}: back inside L-1 days, rotation only ${rotOnly.map((m) => m.back).join("/")}, both ${both.map((m) => m.back).join("/")}; films doubled in a day: same-day only ${doubles(sdOnly)}, both ${doubles(both)}, rotation only ${doubles(rotOnly)}`);
  const worstBoth = Math.max(...both.map((m) => m.back / m.airings));
  check("five channels, both on: no channel is worn down (under 3% of its airings back inside L-1 days)", worstBoth < 0.03, `${(worstBoth * 100).toFixed(1)}%`);
  check("five channels, both on: the last channel is no worse than the first", both[4].back <= both[0].back + 5, `${both[0].back} vs ${both[4].back}`);
  check("five channels: both on air fewer of one film on two channels in a day than rotation alone", doubles(both) < doubles(rotOnly), `${doubles(both)} vs ${doubles(rotOnly)}`);
}

// ── 11. London, where the clocks go forward on 2027-03-28 ───────────────────────────────────────────
{
  const saved = process.env.TZ;
  process.env.TZ = "Europe/London";
  try {
    const midnight = (y, m, d) => Math.floor(new Date(y, m - 1, d, 0, 0, 0).getTime() / 1000);
    const nums = [26, 27, 28, 29, 30].map((d) => M.rotationDayNumber(midnight(2027, 3, d)));
    check("London: each date from 2027-03-26 to 30 has its own rotation day number, one more than the day before", nums.every((n, i) => i === 0 || n === nums[i - 1] + 1), nums.join());
    const old = [28, 29].map((d) => M.localDayNumber(new Date(2027, 2, d, 12).getTime()));
    check("London: localDayNumber, which the shuffle's seeds keep, gives the two dates one number (why the rotation does not use it)", old[0] === old[1], old.join());
    const { pool, channelId } = pools()[0];
    M.setFilmRotation(true); M.setSameDayRule(true); M.setLineup([{ channel: { id: channelId }, pool }]);
    const r = M.rotationSlices(pool, channelId);
    const opens = [26, 27, 28, 29, 30, 31].map((d) => r.slices.get(M.getManifestBlocks({ id: channelId }, pool, new Date(2027, 2, d, 12).getTime(), "london")[0].item.ratingKey));
    check("London: the first film of each day comes from the slice that date is due, across the change", opens.every((o, i) => o === ((nums[0] + i) % r.L + r.L) % r.L), `opened from ${opens.join()}; due ${[0, 1, 2, 3, 4, 5].map((i) => (nums[0] + i) % r.L).join()}`);
  } finally {
    if (saved === undefined) delete process.env.TZ; else process.env.TZ = saved;
  }
}

console.log(`film rotation smoke: ${passed} passed${failures.length ? `, ${failures.length} failed` : ""}`);
for (const f of failures) console.log(`  FAIL ${f}`);
process.exit(failures.length ? 1 : 0);
