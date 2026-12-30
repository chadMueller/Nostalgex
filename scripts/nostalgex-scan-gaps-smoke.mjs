#!/usr/bin/env node
/**
 * What a library read could not get (I-162, GitHub #393): scripts/nostalgex-scan-gaps.js and the header's words in
 * scripts/nostalgex-library-load.js. The page itself, against stub servers, is scripts/show-failures-browser-smoke.mjs.
 *
 *   1. The second pass asks only the failed shows, in batches of the size given, after the pause, and stops once 4 have failed in a row.
 *   2. A show read on the second try goes back where the show was; several in one place keep their order.
 *   3. A read that lost shows keeps the saved episodes of those shows (by show and server), where they were, and counts only what is still missing.
 *   4. A show that always fails is given up on after 3 reads and 24 hours (a fake clock): reads under an hour apart count once, a show
 *      that loads is forgotten, a deleted one is not carried, and a move from one address to another keeps the show (by machineIdentifier).
 *   5. The words: GUIDE READY: 36 TITLES, 2 SHOWS MISSING, and the forms with one, a library, both.
 */
import "./nostalgex-scan-gaps.js";
import "./nostalgex-library-load.js";

const SG = globalThis.NostalgexScanGaps;
let passed = 0;
const failures = [];
const check = (label, ok, detail = "") => { if (ok) passed += 1; else failures.push(`${label}${detail ? `: ${detail}` : ""}`); };

// 1. The second pass.
{
  const failed = Array.from({ length: 10 }, (_, i) => ({ show: `s${i}`, at: i }));
  const asked = [];
  const slept = [];
  const dead = async (show) => { asked.push(show); return null; };
  const r = await SG.retryFailedShows(failed, dead, { batch: 2, sleep: async (ms) => { slept.push(ms); } });
  check("a pause comes before the second pass", slept.length === 1 && slept[0] === SG.RETRY_PAUSE_MS, JSON.stringify(slept));
  check("every show failing: it stops after 4 in a row (2 batches of 2)", asked.length === 4, String(asked.length));
  check("the shows not asked stay missing", r.still.length === 10 && r.found.every((f) => f === null));

  asked.length = 0;
  const r2 = await SG.retryFailedShows(failed, async (show) => { asked.push(show); return Number(show.slice(1)) % 2 ? null : [`${show}a`]; }, { batch: 2, pauseMs: 0 });
  check("a show that comes resets the count: all 10 are asked", asked.length === 10, String(asked.length));
  check("the even ones are found, the odd ones are still missing", r2.found.filter(Boolean).length === 5 && r2.still.map((f) => f.show).join() === "s1,s3,s5,s7,s9");

  asked.length = 0;
  // 3 failures, 1 found, then failures to the end: 4 in a row after the find stops it.
  const script = [null, null, null, ["ok"], null, null, null, null, null, null];
  const r3 = await SG.retryFailedShows(failed, async (show) => { asked.push(show); return script[asked.length - 1]; }, { batch: 1, pauseMs: 0 });
  check("one at a time: 3 failures, a find, then 4 failures stop it at the 8th ask", asked.length === 8 && r3.still.length === 9, String(asked.length));

  let aborted = false;
  asked.length = 0;
  const r4 = await SG.retryFailedShows(failed, async (show) => { asked.push(show); aborted = true; return ["x"]; }, { batch: 1, pauseMs: 0, isAbandoned: () => aborted });
  check("a pass the viewer gave up on stops, and keeps what it found", asked.length === 1 && r4.found[0] !== null);

  const none = await SG.retryFailedShows([], dead, { pauseMs: 5000, sleep: async () => { throw new Error("no pause for nothing to retry"); } });
  check("nothing failed: no pause, nothing asked", none.still.length === 0);
}

// 2. Back where the show was.
{
  const items = ["a1", "a2", "c1", "c2", "e1"];   // shows b and d failed: b went after a2, d after c2
  const failed = [{ show: "b", at: 2 }, { show: "d", at: 4 }];
  SG.placeRetried(items, failed, [["b1", "b2"], ["d1"]]);
  check("the second try's episodes are back in the show's place", items.join() === "a1,a2,b1,b2,c1,c2,d1,e1", items.join());
  const same = ["a1", "z1"];
  SG.placeRetried(same, [{ show: "b", at: 1 }, { show: "c", at: 1 }, { show: "d", at: 1 }], [["b1"], null, ["d1"]]);
  check("two shows that failed in one place keep their order, a show still missing leaves none", same.join() === "a1,b1,d1,z1", same.join());
}

// 3. The carry.
{
  const ep = (show, n, url = "http://srv") => ({ ratingKey: `${show}-${n}`, showKey: show, type: "episode", serverUrl: url });
  const saved = [ep("A", 1), ep("A", 2), ep("B", 1), ep("B", 2), ep("C", 1), { ratingKey: "m1", type: "movie", serverUrl: "http://srv" }, ep("D", 1)];
  const read = [ep("A", 1), ep("A", 2), ep("C", 1), { ratingKey: "m1", type: "movie", serverUrl: "http://srv" }];   // B and D failed
  const gaps = SG.createGaps();
  SG.addShow(gaps, "http://srv", "B", "Show B");
  SG.addShow(gaps, "http://srv", "D", "Show D");
  const merged = SG.carryShows(saved, read, gaps);
  check("the saved episodes of the failed shows are kept", merged.items.map((i) => i.ratingKey).join() === "A-1,A-2,B-1,B-2,C-1,m1,D-1", merged.items.map((i) => i.ratingKey).join());
  check("a show whose saved episodes were kept is not missing", merged.missing.shows.length === 0);

  const gaps2 = SG.createGaps();
  SG.addShow(gaps2, "http://srv", "B", "Show B");
  SG.addShow(gaps2, "http://srv", "NEW", "Never read");
  const merged2 = SG.carryShows(saved, read, gaps2);
  check("a show the saved guide never had is still missing, the other is kept", merged2.missing.shows.map((s) => s.showKey).join() === "NEW" && merged2.items.length === read.length + 2);

  const other = SG.createGaps();
  SG.addShow(other, "http://other", "B", "Show B");
  check("the same show key on another server carries nothing", SG.carryShows(saved, read, other).items === read);
  check("nothing saved: the read stands, all still missing", SG.carryShows([], read, gaps).items === read && SG.carryShows([], read, gaps).missing === gaps);
  const none = SG.createGaps();
  check("nothing failed: the read stands", SG.carryShows(saved, read, none).items === read);
  const items = SG.carryShows(saved, read, gaps).items;
  check("an item the read has is never doubled", new Set(items.map((i) => i.ratingKey)).size === items.length);
  const first = [ep("B", 1), ep("A", 1)];
  const lead = SG.carryShows(first, [ep("A", 1)], (() => { const g = SG.createGaps(); SG.addShow(g, "http://srv", "B", "b"); return g; })());
  check("a failed show that came first in the saved guide still comes first", lead.items.map((i) => i.ratingKey).join() === "B-1,A-1");
}

// 4. A show that always fails.
{
  const H = 3600 * 1000;
  const T0 = Date.UTC(2026, 11, 29, 9, 0, 0);
  const failing = (state, key, at, id = "SRV") => {
    const g = SG.createGaps(state);
    SG.addShow(g, id, key, key);
    return { gaps: g, ...SG.noteGaps(state, g, at) };
  };
  let st = {};
  let r = failing(st, "X", T0); st = r.state;
  check("the first failed read: 1 read, first and last now, not given up on", st["SRV|X"].n === 1 && st["SRV|X"].first === T0 && r.expired.size === 0);
  r = failing(st, "X", T0 + 10 * 60000); st = r.state;
  check("a read 10 minutes later (a page reload) does not add to the count", st["SRV|X"].n === 1 && st["SRV|X"].last === T0);
  r = failing(st, "X", T0 + 59 * 60000); st = r.state;
  check("59 minutes after the counted read still does not", st["SRV|X"].n === 1);
  r = failing(st, "X", T0 + 1 * H); st = r.state;
  check("an hour after it, it is the second read", st["SRV|X"].n === 2 && st["SRV|X"].first === T0);
  r = failing(st, "X", T0 + 2 * H); st = r.state;
  check("the third read is 3 failures, but 24 hours have not passed: kept, not given up on", st["SRV|X"].n === 3 && r.expired.size === 0);
  r = failing(st, "X", T0 + 23 * H + 59 * 60000); st = r.state;
  check("another read just under 24 hours after the first: counted, still not given up on", st["SRV|X"].n === 4 && r.expired.size === 0);
  r = failing(st, "X", T0 + 24 * H); st = r.state;
  check("24 hours after the first failure with 3 or more reads: given up on", r.expired.has("SRV|X"));
  r = failing(st, "X", T0 + 24 * H + 5 * 60000); st = r.state;
  check("and it stays given up on while it keeps failing", r.expired.has("SRV|X"));

  // 3 reads fast then silence: the 24 hours alone do not do it either (2 reads over 3 days).
  let a = failing({}, "Y", T0).state;
  const r2 = failing(a, "Y", T0 + 72 * H);
  check("2 reads three days apart: not 3 reads, so kept", r2.state["SRV|Y"].n === 2 && r2.expired.size === 0);

  // A show that loads is forgotten, and starts again if it fails later.
  const g = SG.createGaps(st);
  SG.markLoaded(g, "SRV", "X");
  check("a show the state does not know is not tracked", (() => { const q = SG.createGaps({}); SG.markLoaded(q, "SRV", "Z"); return q.loaded.size === 0; })());
  const cleared = SG.noteGaps(st, g, T0 + 30 * H);
  check("a show that loaded is forgotten", !("SRV|X" in cleared.state));
  const again = failing(cleared.state, "X", T0 + 31 * H);
  check("failing again after that starts at 1", again.state["SRV|X"].n === 1 && again.state["SRV|X"].first === T0 + 31 * H);

  // One show failing does not touch another's count; another server's show of the same key is another show.
  const two = SG.createGaps({});
  SG.addShow(two, "SRV", "A", "A"); SG.addShow(two, "OTHER", "A", "A");
  check("the same show key on two servers is two entries", Object.keys(SG.noteGaps({}, two, T0).state).sort().join() === "OTHER|A,SRV|A");
  // Not asked this read (its library was lost): kept; forgotten after a month.
  const keep = SG.noteGaps(st, SG.createGaps(st), T0 + 48 * H);
  check("a show not asked in this read keeps its count", keep.state["SRV|X"] && keep.state["SRV|X"].n === st["SRV|X"].n);
  const old = SG.noteGaps(st, SG.createGaps(st), T0 + SG.GAP_FORGET_MS + 25 * H);
  check("and is forgotten after 30 days (a show deleted from the server)", Object.keys(old.state).length === 0);

  // The carry: given up on is not carried, and counted missing.
  const ep = (show, n, extra = {}) => ({ ratingKey: `${show}-${n}`, showKey: show, type: "episode", serverUrl: "http://srv", serverID: "SRV", ...extra });
  const saved = [ep("A", 1), ep("X", 1), ep("X", 2), ep("B", 1)];
  const read = [ep("A", 1), ep("B", 1)];
  const gx = SG.createGaps({}); SG.addShow(gx, "SRV", "X", "X");
  const kept = SG.carryShows(saved, read, gx, new Set());
  const dropped = SG.carryShows(saved, read, gx, new Set(["SRV|X"]));
  check("a failed show is carried while it is not given up on", kept.items.length === 4 && kept.missing.shows.length === 0);
  check("given up on: its saved episodes leave the guide and it is counted missing", dropped.items.length === 2 && dropped.missing.shows.length === 1);
  // A show deleted from the server is not in the gaps (it is not listed), so it is not carried and leaves the guide.
  const gnone = SG.createGaps({}); SG.addShow(gnone, "SRV", "B", "B");
  const without = SG.carryShows(saved, [ep("A", 1)], gnone, new Set());
  check("a show that is no longer on the server (not a failure) is not carried", !without.items.some((i) => i.showKey === "X"));
  // A move from the local address to a remote one (same machineIdentifier): the saved episodes still match.
  const moved = [ep("A", 1, { serverUrl: "https://remote" }), ep("B", 1, { serverUrl: "https://remote" })];
  const gm = SG.createGaps({}); SG.addShow(gm, "SRV", "X", "X");
  const afterMove = SG.carryShows(saved, moved, gm, new Set());
  check("the saved episodes of a failed show are kept across a change of address (matched by machineIdentifier)", afterMove.items.map((i) => i.ratingKey).join() === "A-1,X-1,X-2,B-1", afterMove.items.map((i) => i.ratingKey).join());
}

// 5. The words.
{
  const LL = globalThis.NostalgexLibraryLoad;
  const text = (titles, shows, libraries) => LL.readyTexts({ titles, shows, libraries }).text;
  check("nothing missing: the line as it was", text(36, 0, 0) === "GUIDE READY: 36 TITLES", text(36, 0, 0));
  check("approved: GUIDE READY: 36 TITLES, 2 SHOWS MISSING", text(36, 2, 0) === "GUIDE READY: 36 TITLES, 2 SHOWS MISSING", text(36, 2, 0));
  check("one show", text(36, 1, 0) === "GUIDE READY: 36 TITLES, 1 SHOW MISSING", text(36, 1, 0));
  check("one library", text(36, 0, 1) === "GUIDE READY: 36 TITLES, 1 LIBRARY MISSING", text(36, 0, 1));
  check("libraries", text(36, 0, 2) === "GUIDE READY: 36 TITLES, 2 LIBRARIES MISSING", text(36, 0, 2));
  check("two kinds", text(36, 12, 1) === "GUIDE READY: 36 TITLES, 12 SHOWS AND 1 LIBRARY MISSING", text(36, 12, 1));
  check("one title, one show", text(1, 1, 0) === "GUIDE READY: 1 TITLE, 1 SHOW MISSING", text(1, 1, 0));
  const narrow = LL.readyTexts({ titles: 36, shows: 2, libraries: 0 });
  check("the shorter forms keep what is missing, which is cut last", /2 SHOWS MISSING$/.test(narrow.short) && /2 SHOWS MISSING$/.test(narrow.tiny), JSON.stringify(narrow));
}

console.log(`scan gaps: ${passed} checks passed${failures.length ? `, ${failures.length} failed` : ""}`);
for (const f of failures) console.log(`  FAIL ${f}`);
process.exit(failures.length ? 1 : 0);
