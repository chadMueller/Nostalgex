#!/usr/bin/env node
// Generate schedule golden vectors from upstream's own engine
// (scripts/nostalgex-daily-manifest.js), which upstream holds bit-identical to
// the Apple TV Swift. The BrightScript port must reproduce every vector; a
// divergence is a bug in the port, never a reason to regenerate.
//
//   node tests/gen-vectors.mjs            # write tests/vectors/{schedule,filter,lineup,franchise,enrichment,collections,mediabrowser,coverage,music-title,schedule-dst-zones}.json
//   node tests/gen-vectors.mjs --check    # fail if the file is stale
//
// Upstream: $NOSTALGEX_DIR, default the Nostalgex repo this port lives in
// (roku/..), so the vectors always come from the same tree as the data the
// port reads. tests/vectors/ is generated, git-ignored, and rewritten by
// tests/run.sh and scripts/deploy.sh --test on every run. It also gets byte
// copies of upstream's scripts/franchise-golden.json, franchise-lineup-golden.json,
// filter-golden.json, rating-golden.json, season-golden.json,
// schedule-dst-golden.json and schedule-parity-golden.json, which the Franchise,
// FranchiseLineup, FilterGolden, RatingGolden, Seasonal, ScheduleDSTGolden and
// ScheduleParityGolden tests read.
// Every number in the output fits a 32-bit Integer, and 64-bit values travel as
// hex strings, so the Roku's ParseJson reads them without loss.
// The filter's date rules run in local time; pin it so the vectors don't
// depend on where they were generated.
process.env.TZ = "UTC";
import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { filterVectors } from "./gen-filter.mjs";
import { lineupVectors } from "./gen-lineup.mjs";
import { franchiseVectors } from "./gen-franchise.mjs";
import { enrichmentVectors } from "./gen-enrichment.mjs";
import { collectionsVectors } from "./gen-collections.mjs";
import { mediaBrowserVectors } from "./gen-mediabrowser.mjs";
import { dstZones, parityZones } from "./gen-dst.mjs";
import { watchVectors } from "./gen-watch.mjs";
import { playbackInfoVectors } from "./gen-playback-info.mjs";
import { coverageVectors } from "./gen-coverage.mjs";
import { musicTitleVectors } from "./gen-music-title.mjs";
import { requirementsVectors } from "./gen-requirements.mjs";
import { guideTimeoutVectors } from "./gen-guide-timeout.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const upstream = resolve(process.env.NOSTALGEX_DIR || join(here, "..", ".."));
const out = join(here, "vectors", "schedule.json");
mkdirSync(join(here, "vectors"), { recursive: true });
const commit = execFileSync("git", ["-C", upstream, "rev-parse", "HEAD"]).toString().trim();
const engine = join(upstream, "scripts", "nostalgex-daily-manifest.js");
const source = readFileSync(engine, "utf8");

// The upstream module keeps its RNG private, so evaluate the file with a hook
// that exposes it. The RNG is checked on its own because a wrong 64-bit
// operation in the port shows up there first, and far more legibly.
const hooked = source.replace(
  "const api = {",
  "global.__nxRng = { splitmix64, makeSeededRNG, swiftShuffle, poolFingerprint, pairsIn };\n  const api = {",
);
if (hooked === source) throw new Error("upstream engine changed shape: no `const api = {`");
new Function("globalThis", "module", hooked)(globalThis, undefined);
const M = globalThis.NostalgexDailyManifest;
const R = globalThis.__nxRng;
const hex = (b) => BigInt.asUintN(64, b).toString(16).padStart(16, "0");
const ids = (arr) => arr.map((i) => i.ratingKey).join(",");
const blocks = (arr) => arr.map((b) => `${b.ratingKey}@${b.startSec}-${b.endSec}`).join(",");

// ── Fixture A: upstream's own smoke-test pool, with its Swift-made vectors ──
const poolA = [];
["Seinfeld", "Friends", "The Office"].forEach((show, si) => {
  for (let e = 1; e <= 5; e++) {
    poolA.push({ ratingKey: `e${si}${e}`, title: show, type: "episode", duration: 22, addedAt: 0 });
  }
});
[
  "Alien", "Mockingjay Part 2", "Heat", "Mockingjay Part 1", "Deathly Hallows: Part 2",
  "Jaws", "Deathly Hallows: Part 1", "Rocky", "Kill Bill Vol 1", "Dune",
].forEach((title, mi) => {
  poolA.push({ ratingKey: `m${mi}`, title, type: "movie", duration: 95 + mi * 3, addedAt: mi % 4 === 0 ? 1700000000 : 0 });
});
const DAY_START_A = 1700100000;

// Copied verbatim from upstream scripts/nostalgex-schedule-order-smoke.mjs. They were produced by the real Swift on
// Apple Swift 6.2.1 until 2026-11-19, when CLASSIC RERUNS changed to two consecutive episodes from a random spot
// (EPISODE ORDER, I-103) and the strings were written again from the engine, after the Apple TV's own answers
// (scripts/schedule-parity-golden.json) matched it byte for byte. These episodes carry no season or episode
// number, so series order is the order they are listed in.
const swift = {
  order: {
    "INTER:1:20000": "m7,m8,m3,e23,e24,m0,m4,m9,m2,e13,e14,m1,m5,m6,e03,e04,e25,e21,e15,e11,e05,e01,e22,e12,e02",
    "PROMO:1:20000": "m7,m3,e23,e24,m9,m2,e13,e14,m1,m5,m6,e03,e04,e25,e21,e15,e11,e05,e01,e22,e12,e02,m0,m4,m8",
    "SEQ:1:20000": "m7,m3,m1,e23,e24,m9,m2,e13,e14,m5,m6,m4,e03,e04,e25,e21,e15,e11,e05,e01,e22,e12,e02,m0,m8",
    "INTER:49:20431": "m0,m6,e03,e04,m5,e15,e11,e25,e21,m1,m7,m2,m4,m3,m9,m8,e05,e01,e12,e13,e22,e23,e02,e14,e24",
    "PROMO:49:20431": "m6,e03,e04,m5,e15,e11,e25,e21,m1,m7,m2,m3,m9,e05,e01,e12,e13,e22,e23,e02,e14,e24,m0,m8,m4",
    "SEQ:49:20431": "m6,m4,e03,e04,m5,e15,e11,e25,e21,m3,m1,m7,m2,m9,e05,e01,e12,e13,e22,e23,e02,e14,e24,m0,m8",
    "INTER:141:20500": "m2,m1,e25,e21,m6,m9,e04,e05,m3,m8,m7,e14,e15,m0,m5,m4,e22,e23,e01,e02,e11,e12,e24,e03,e13",
    "PROMO:141:20500": "m2,m1,e25,e21,m6,m9,e04,e05,m3,m7,e14,e15,m5,e22,e23,e01,e02,e11,e12,e24,e03,e13,m4,m8,m0",
    "SEQ:141:20500": "m2,m3,m1,e25,e21,m6,m4,m9,e04,e05,m7,e14,e15,m5,e22,e23,e01,e02,e11,e12,e24,e03,e13,m8,m0",
  },
  premiereOffset: {
    "1:m0": 72900, "1:m4": 79200, "1:m8": 81000, "1:e01": 84600,
    "49:m0": 68400, "49:m4": 85500, "49:m8": 78300, "49:e01": 76500,
    "223:m0": 83700, "223:m4": 73800, "223:m8": 69300, "223:e01": 72000,
  },
};
// The JS must still agree with Swift, or these vectors prove nothing.
for (const [seed, day] of [[1, 20000], [49, 20431], [141, 20500]]) {
  const a = M.interleaveByShow(poolA, seed, day);
  const b = M.promoteRecentlyAdded(a, DAY_START_A, seed);
  const c = M.groupSequelParts(b);
  for (const [k, v] of [["INTER", a], ["PROMO", b], ["SEQ", c]]) {
    if (swift.order[`${k}:${seed}:${day}`] !== ids(v)) throw new Error(`upstream JS disagrees with Swift at ${k}:${seed}:${day}`);
  }
}
for (const [key, want] of Object.entries(swift.premiereOffset)) {
  const [ch, rk] = key.split(":");
  if (M.premiereOffset(Number(ch), rk) !== want) throw new Error(`upstream JS disagrees with Swift on premiereOffset ${key}`);
}

// ── Fixture B: a broader pool that reaches every branch ────────────────────
// Shows of uneven length (the interleave's exhausted-group path), shows whose
// titles differ only in case (Swift groups case-sensitively), sequel families
// in every marker form plus decoys that must not move, a zero-length item, and
// premieres within, at and just outside the 7-day window.
const DAY_START_B = 1791262800; // 2026-10-06 00:00 at UTC-5
const DAY_B = 20732;
const WEEK = 7 * 86400;
const poolB = [];
const shows = [["Seinfeld", 9, 22], ["Friends", 4, 22], ["The Wire", 3, 58], ["Bluey", 12, 7], ["the wire", 2, 58], ["Cheers", 1, 25]];
let n = 100;
for (const [show, count, dur] of shows) {
  for (let e = 0; e < count; e++) {
    poolB.push({ ratingKey: String(n++), title: show, type: "episode", duration: dur + (e % 3), addedAt: 0 });
  }
}
const movies = [
  ["The Godfather", 175], ["Kill Bill: Vol. 2", 137], ["Dune: Part Two", 166], ["Dune Part 1", 155],
  ["Dune: Part 2", 166], ["Harry Potter and the Deathly Hallows - Part 1", 146],
  ["Harry Potter and the Deathly Hallows - Part 2", 130], ["Mockingjay Pt. 2", 137], ["Mockingjay pt 1", 123],
  ["Part 2", 90], ["Spare Parts 2", 83], ["Partly Cloudy", 6], ["Che: Part 10", 134], ["Che: Part 9", 135],
  ["Zero Length", 0], ["Alien", 117], ["Aliens", 137], ["Heat", 170], ["Jaws", 124], ["Rocky", 120],
  ["Ran", 162], ["Yojimbo", 110], ["Amélie", 122], ["Up", 96],
];
for (const [title, duration] of movies) {
  poolB.push({ ratingKey: String(n++), title, type: "movie", duration, addedAt: 0 });
}
const recent = { "109": DAY_START_B - 3600, "125": DAY_START_B - WEEK, "130": DAY_START_B - WEEK - 1, "133": DAY_START_B - 86400, "140": DAY_START_B - 2 * 86400 };
for (const it of poolB) if (recent[it.ratingKey]) it.addedAt = recent[it.ratingKey];

// ── Vectors ────────────────────────────────────────────────────────────────
const rng = {
  splitmix64: [0, 1, 2, 42, 20001, 20733, 2147483647].map((x) => ({ in: x, out: hex(R.splitmix64(x)) })),
  next: [1, 2, 20001, 21234].map((seed) => {
    const r = R.makeSeededRNG(BigInt(seed));
    return { seed, out: Array.from({ length: 8 }, () => hex(r.next())) };
  }),
  bounded: [[2, [2, 3, 7, 10, 100, 1000]], [20733, [5, 13, 64, 65, 2147483647, 1]]].map(([seed, bounds]) => {
    const r = R.makeSeededRNG(BigInt(seed));
    return { seed, bounds, out: bounds.map((b) => r.boundedNext(b)) };
  }),
};

const premiereOffset = {};
for (const ch of [1, 7, 49, 130, 223, 409, 2147483647]) {
  for (const rk of ["m0", "1", "100", "12345", "a1b2c3d4e5f6", "", "é", "ラ"]) {
    premiereOffset[`${ch}:${rk}`] = M.premiereOffset(ch, rk);
  }
}

const order = {};
for (const [seed, day] of [[1, 20000], [7, DAY_B], [49, DAY_B + 1], [130, DAY_B], [409, 25000], [2, 0]]) {
  const a = M.interleaveByShow(poolB, seed, day);
  const b = M.promoteRecentlyAdded(a, DAY_START_B, seed);
  order[`INTER:${seed}:${day}`] = ids(a);
  order[`PROMO:${seed}:${day}`] = ids(b);
  order[`SEQ:${seed}:${day}`] = ids(M.groupSequelParts(b));
  order[`SEQONLY:${seed}:${day}`] = ids(M.groupSequelParts(a));
}

// packDay over whole days: the unplayed pass, the golden-ratio filler loop,
// both seams, and premiere vs non-premiere channels.
const small = poolB.filter((i) => ["Bluey", "Cheers"].includes(i.title) || ["Up", "Ran", "Dune Part 1", "Dune: Part 2"].includes(i.title));
const single = [poolB.find((i) => i.title === "Heat")];
const aired = new Set(poolB.filter((_, k) => k % 3 === 0).map((i) => i.ratingKey));
const allAired = new Set(small.map((i) => i.ratingKey));
const packCases = [
  { name: "full-plain", pool: poolB, day: DAY_B, ch: 7, aired: [], premiere: false, last: null },
  { name: "full-premiere", pool: poolB, day: DAY_B, ch: 7, aired: [], premiere: true, last: null },
  { name: "full-premiere-ch130", pool: poolB, day: DAY_B, ch: 130, aired: [], premiere: true, last: null },
  { name: "yesterday-aired", pool: poolB, day: DAY_B + 1, ch: 49, aired: [...aired], premiere: true, last: null },
  { name: "small-filler", pool: small, day: DAY_B, ch: 7, aired: [], premiere: false, last: null },
  { name: "small-filler-nextday", pool: small, day: DAY_B + 1, ch: 7, aired: [], premiere: false, last: null },
  { name: "all-aired", pool: small, day: DAY_B, ch: 409, aired: [...allAired], premiere: false, last: null },
  { name: "single", pool: single, day: DAY_B, ch: 1, aired: [], premiere: false, last: null },
  { name: "single-aired", pool: single, day: DAY_B, ch: 1, aired: [single[0].ratingKey], premiere: false, last: single[0].ratingKey },
];
// Seam cases: yesterday closed on exactly what today would open with.
for (const base of [packCases[0], packCases[4], packCases[6]]) {
  const first = M.packDay(base.pool, DAY_START_B, base.day, base.ch, new Set(base.aired), base.premiere, null)[0].ratingKey;
  packCases.push({ ...base, name: `${base.name}-seam`, last: first });
}
// packDay ends the day after the local day's length (its localDayLengthSec),
// which the port takes as dayEnd, as the Swift does: 86,400 s here, in UTC.
const dayEndB = DAY_START_B + (M.startOfNextLocalDayMs(DAY_START_B * 1000) - M.startOfLocalDayMs(DAY_START_B * 1000)) / 1000;
const packDay = packCases.map((c) => ({
  name: c.name,
  pool: c.pool === poolB ? "B" : c.pool === small ? "small" : "single",
  dayStart: DAY_START_B,
  dayEnd: dayEndB,
  day: c.day,
  channel: c.ch,
  aired: c.aired,
  premiere: c.premiere,
  last: c.last,
  blocks: blocks(M.packDay(c.pool, DAY_START_B, c.day, c.ch, new Set(c.aired), c.premiere, c.last)),
}));

// ── Fixture C: EPISODE ORDER (I-103) ────────────────────────────────────────
// What the order reads: a show's id, season and episode tags in every form, two shows with one title (told apart
// by their ids, or by their years where there is no id), a show held twice, and films. The engine's answers under
// CLASSIC RERUNS and SHUFFLE; the Apple TV's own are in scripts/schedule-parity-golden.json and
// scripts/episode-order-golden.json, which the port also runs.
const poolC = [];
const epC = (show, showKey, key, seTag, extra = {}) => poolC.push({ ratingKey: key, title: show, type: "episode", duration: 22, addedAt: 0, ...(showKey ? { showKey } : {}), ...(seTag === null ? {} : { seTag }), ...extra });
// Alpha: two seasons of four, listed out of order. Bravo: episode numbers only, then a season-only tag and an untagged one.
for (const [k, tag] of [["a5", "S02E01"], ["a2", "S01E02"], ["a1", "S01E01"], ["a8", "S02E04"], ["a3", "S01E03"], ["a6", "S02E02"], ["a4", "S01E04"], ["a7", "S02E03"]]) epC("Alpha", "A", k, tag);
for (const [k, tag] of [["b3", "E03"], ["b1", "E01"], ["b4", "S02"], ["b2", "E02"], ["b5", ""]]) epC("Bravo", "B", k, tag);
// The Office: a remake, two shows with one title and their own ids. Dragnet: no ids, told apart by year.
for (const [sk, base] of [["O1", "o1"], ["O2", "o2"]]) for (let n = 1; n <= 3; n++) epC("The Office", sk, `${base}${n}`, `S01E0${n}`);
for (const [year, base] of [[1951, "d1"], [1967, "d2"]]) for (let n = 1; n <= 3; n++) epC("Dragnet", null, `${base}${n}`, `S01E0${n}`, { year });
// Echo: held twice under one id, two files for each of its first two episodes. Foxtrot: one episode, no tag at all.
for (const [k, tag] of [["e1", "S01E01"], ["e1b", "S01E01"], ["e2", "S01E02"], ["e2b", "S01E02"], ["e3", "S01E03"]]) epC("Echo", "E", k, tag);
epC("Foxtrot", "F", "f1", null);
for (const [k, title, dur] of [["fm1", "Film One", 95], ["fm2", "Film Two", 110], ["fm3", "Film Three", 101]]) poolC.push({ ratingKey: k, title, type: "movie", duration: dur, addedAt: 0 });
const keyed = (m) => [...m.entries()].map(([a, b]) => `${a}>${b}`).sort().join(",");
const groupOf = (show, showKey) => poolC.filter((i) => i.type === "episode" && i.title === show && (showKey === undefined || i.showKey === showKey));
const orderVectors = { seTags: {}, identity: {}, series: {}, dedupe: {}, next: {}, interleave: {}, pick: [], pairs: {}, packDay: [] };
for (const tag of ["S01E04", "E04", "S02", "S10E100", "", "x", "S01E", "E", "S0E0", "SE", "s01e01", "S01E02E03"]) {
  const n = M.seriesNumber({ seTag: tag });
  orderVectors.seTags[tag] = n ? `${n.season}x${n.episode}` : "none";
}
for (const it of [poolC[0], poolC[8], poolC.find((i) => i.ratingKey === "d11"), poolC.find((i) => i.ratingKey === "fm1"), poolC.find((i) => i.ratingKey === "f1")]) orderVectors.identity[it.ratingKey] = M.showIdentity(it);
orderVectors.series.alpha = ids(M.inSeriesOrder(groupOf("Alpha")));
orderVectors.series.bravo = ids(M.inSeriesOrder(groupOf("Bravo")));
orderVectors.dedupe.echo = ids(M.withoutSecondCopies(groupOf("Echo")));
orderVectors.next.pool = keyed(M.seriesNext(poolC));
orderVectors.next.film = keyed(M.seriesNext(poolC.filter((i) => i.type === "movie")));
// interleaveByShow under each order; `next` given and not.
for (const order of ["classic", "shuffle"]) {
  M.setEpisodeOrder(order);
  for (const [seed, day] of [[1, 20000], [7, DAY_B], [49, DAY_B + 1], [130, 25000]]) {
    orderVectors.interleave[`${order}:${seed}:${day}`] = ids(M.interleaveByShow(poolC, seed, day, order, order === "classic" ? M.seriesNext(poolC) : null));
  }
  const ord = M.interleaveByShow(poolC, 7, DAY_B, order, order === "classic" ? M.seriesNext(poolC) : null);
  orderVectors.pairs[order] = order === "classic" ? [...R.pairsIn(ord, M.seriesNext(poolC)).entries()].map(([a, b]) => `${a}>${b}`).join(",") : "";
}
M.setEpisodeOrder("classic");
// pickCandidate with no occupancy: the first the two rules leave. queue: a1 a2 b1 a3 fm1 ...
const qIds = ["a1", "a2", "b1", "a3", "fm1", "b2", "e1", "e2"];
const queueC = qIds.map((k) => poolC.find((i) => i.ratingKey === k));
for (const [name, keepShowOrder, avoidShow, start, avoidKey] of [
  ["plain", false, null, 0, null],
  ["keep order, at the head", true, null, 0, null],
  ["keep order, behind its own show", true, null, 1, null],
  ["avoid Alpha", false, "show_A", 0, null],
  ["keep order and avoid Alpha", true, "show_A", 0, null],
  ["avoid Bravo from the second", true, "show_B", 1, null],
  ["avoid a key", false, null, 0, "a1"],
]) {
  const q = queueC.slice(start);
  orderVectors.pick.push({ name, queue: q.map((i) => i.ratingKey), keepShowOrder, avoidShow, avoidKey, want: M.pickCandidate(q, 0, (i) => (q[i].duration || 0) * 60, null, 1, avoidKey, false, false, keepShowOrder, avoidShow) });
}
const packOrder = (order, c) => {
  M.setEpisodeOrder(order);
  const out = blocks(M.packDay(poolC, DAY_START_B, c.day, c.ch, new Set(c.aired), false, c.last));
  M.setEpisodeOrder("classic");
  return out;
};
for (const order of ["classic", "shuffle"]) {
  for (const c of [{ name: "day", day: DAY_B, ch: 7, aired: [], last: null }, { name: "next day", day: DAY_B + 1, ch: 7, aired: ["a1", "a2", "o11", "o12"], last: "a2" }, { name: "other channel", day: DAY_B, ch: 130, aired: [], last: null }]) {
    orderVectors.packDay.push({ name: `${order} ${c.name}`, order, dayStart: DAY_START_B, dayEnd: dayEndB, day: c.day, channel: c.ch, aired: c.aired, last: c.last, blocks: packOrder(order, c) });
  }
}
const fpPool = poolC.filter((i) => (i.duration || 0) > 0);
orderVectors.fingerprint = {};
for (const order of ["classic", "shuffle"]) { M.setEpisodeOrder(order); orderVectors.fingerprint[order] = R.poolFingerprint(fpPool); }
M.setEpisodeOrder("classic");

const vectors = {
  generatedBy: "tests/gen-vectors.mjs",
  upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "scripts/nostalgex-daily-manifest.js" },
  fixtures: {
    A: { dayStart: DAY_START_A, pool: poolA },
    B: { dayStart: DAY_START_B, pool: poolB },
    C: { dayStart: DAY_START_B, pool: poolC },
    small: { pool: small },
    single: { pool: single },
  },
  swift,
  rng,
  premiereOffset,
  order,
  packDay,
  episodeOrder: orderVectors,
};
const files = [
  [out, vectors],
  [join(here, "vectors", "filter.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-filter.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "scripts/nostalgex-channel-filter.cjs" },
    ...filterVectors(upstream),
  }],
  [join(here, "vectors", "lineup.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-lineup.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "plex-tuner.html, scripts/nostalgex-daily-manifest.js" },
    ...lineupVectors(upstream, M, poolB),
  }],
  [join(here, "vectors", "franchise.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-franchise.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "scripts/nostalgex-franchise-builder.js" },
    ...franchiseVectors(upstream),
  }],
  [join(here, "vectors", "enrichment.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-enrichment.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "scripts/nostalgex-enrichment.js" },
    ...enrichmentVectors(upstream),
  }],
  [join(here, "vectors", "collections.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-collections.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "scripts/nostalgex-collections.js" },
    ...(await collectionsVectors(upstream)),
  }],
  [join(here, "vectors", "mediabrowser.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-mediabrowser.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "plex-tuner.html fetchJellyfinLibraryFromServer" },
    ...(await mediaBrowserVectors(upstream)),
  }],
  [join(here, "vectors", "schedule-dst-zones.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-dst.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, source: "the tz database (Intl), for scripts/schedule-dst-golden.json's zones" },
    ...dstZones(upstream),
  }],
  [join(here, "vectors", "schedule-parity-zones.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-dst.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, source: "the tz database (Intl), for scripts/schedule-parity-golden.json's zones" },
    ...parityZones(upstream),
  }],
  [join(here, "vectors", "watch.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-watch.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "scripts/nostalgex-watch-state.js" },
    ...(await watchVectors(upstream)),
  }],
  [join(here, "vectors", "playback-info.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-playback-info.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "scripts/nostalgex-playback-info.js" },
    ...(await playbackInfoVectors(upstream)),
  }],
  [join(here, "vectors", "coverage.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-coverage.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "scripts/nostalgex-library-coverage.js, scripts/nostalgex-channel-filter.cjs itemPasses" },
    ...(await coverageVectors(upstream)),
  }],
  [join(here, "vectors", "music-title.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-music-title.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "scripts/nostalgex-music-brainz.js cleanTitle, parseTitle" },
    ...musicTitleVectors(upstream),
  }],
  [join(here, "vectors", "channel-needs.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-requirements.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "scripts/nostalgex-channel-requirements.js needsLine" },
    ...requirementsVectors(upstream),
  }],
  [join(here, "vectors", "guide-timeout.json"), {
    generatedBy: "tests/gen-vectors.mjs (tests/gen-guide-timeout.mjs)",
    upstream: { repo: "https://github.com/chadMueller/Nostalgex", commit, engine: "scripts/nostalgex-guide-timeout.js parse, next, label, seconds, isDue" },
    ...guideTimeoutVectors(upstream),
  }],
  // Upstream's own golden files, copied byte for byte: FranchiseTests.brs,
  // FilterGoldenTests.brs, RatingGoldenTests.brs, SeasonalTests.brs,
  // ScheduleDSTGoldenTests.brs, ScheduleParityGoldenTests.brs, ReportTests.brs
  // (watch-cleanup-golden.json), StreamQualityTests.brs, Utf8RepairTests.brs,
  // WatershedGoldenTests.brs, MediaBrowserTests.brs (jellyfin-library-golden.json),
  // MusicTitleGoldenTests.brs, ChannelsMissingTests.brs (channel-requirements-golden.json) and
  // AudioPickGoldenTests.brs (audio-pick-golden.json), GuideStripesTests.brs
  // (guide-stripe-colours-golden.json) and LibraryPickerGoldenTests.brs
  // (library-picker-golden.json) and WeatherTests.brs (weather-golden.json, and weather-places-meta.json from public/) and
  // CountryRuleTests.brs (country-golden.json) and FilmRotationTests.brs (film-rotation-golden.json) read them.
  ...["franchise-golden.json", "franchise-lineup-golden.json", "filter-golden.json", "rating-golden.json", "season-golden.json", "schedule-dst-golden.json", "schedule-parity-golden.json", "episode-order-golden.json", "film-rotation-golden.json", "watch-cleanup-golden.json", "stream-quality-golden.json", "utf8-repair-golden.json", "watershed-golden.json", "jellyfin-library-golden.json", "music-title-golden.json", "channel-requirements-golden.json", "audio-pick-golden.json", "guide-stripe-colours-golden.json", "library-picker-golden.json", "weather-golden.json", "country-golden.json"].map((g) =>
    [join(here, "vectors", g), readFileSync(join(upstream, "scripts", g), "utf8")]),
  // The place files' own index, for WeatherTests.brs: every time zone it names has to be in the zone table.
  [join(here, "vectors", "weather-places-meta.json"), readFileSync(join(upstream, "public", "weather", "places", "meta.json"), "utf8")],
];
let stale = false;
for (const [path, data] of files) {
  const text = typeof data === "string" ? data : JSON.stringify(data, null, 1) + "\n";
  if (process.argv.includes("--check")) {
    let current = null;
    try { current = readFileSync(path, "utf8"); } catch {}
    if (current !== text) {
      console.error(`stale: ${path} differs from upstream ${commit.slice(0, 7)}`);
      stale = true;
    }
  } else {
    writeFileSync(path, text);
    console.log(`wrote ${path} from upstream ${commit.slice(0, 7)}`);
  }
}
if (stale) process.exit(1);
if (process.argv.includes("--check")) console.log(`up to date with upstream ${commit.slice(0, 7)}`);
