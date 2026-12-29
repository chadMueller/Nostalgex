#!/usr/bin/env node
/**
 * Two Plex servers whose titles share ids, in one guide (scripts/nostalgex-daily-manifest.js).
 *
 * A Plex ratingKey is a small number that is only unique on its own server, so a viewer with two servers has many titles that
 * share one. A stored day named its programmes by that number alone: every one of them came back as the title of the server read
 * last, in a slot cut to the other title's length. The Apple TV names a title by its server too (PlexAPIService.compositeID).
 *
 *   1. Both servers' titles air, and every slot is as long as the title in it.
 *   2. A title that aired yesterday counts as aired; the other server's title with the same number does not.
 *   3. With one server, and for an item with no server id, the day is what it was: the same titles at the same times.
 *   4. A day stored before this still finds its titles, so the programme on air over midnight is not lost on the day of the update,
 *      and the day after it is the one it would have been.
 *   5. With one server, a day stored before this is kept as it is, not packed again, and the channels go on from it as they would have:
 *      nothing repeats over midnight, and a title still on air on one channel is not put on another. With two it is packed again.
 *
 * No network. Run: `npm run test:schedule-two-servers`.
 */
import { readFileSync } from "node:fs";
import vm from "node:vm";

const source = readFileSync(new URL("./nostalgex-daily-manifest.js", import.meta.url), "utf8");
process.env.TZ = "UTC";
const store = new Map();
const sandbox = {
  console, TextEncoder,
  localStorage: {
    getItem: (k) => (store.has(k) ? store.get(k) : null), setItem: (k, v) => { store.set(k, String(v)); }, removeItem: (k) => { store.delete(k); },
    key: (i) => [...store.keys()][i] ?? null, get length() { return store.size; },
  },
};
sandbox.window = sandbox;
vm.runInContext(source, vm.createContext(sandbox));
const M = sandbox.NostalgexDailyManifest;

let passed = 0;
const failures = [];
const check = (label, ok, detail = "") => { if (ok) passed += 1; else failures.push(`${label}${detail ? `: ${detail}` : ""}`); };

const film = (server, key, minutes) => ({
  ratingKey: String(key), title: `${server || "Only"} ${key}`, type: "movie", duration: minutes, exactDurationSeconds: minutes * 60,
  year: 1990, genres: ["Action"], addedAt: 0, ...(server ? { serverID: server, serverUrl: `http://${server}.invalid` } : {}),
});
const keys = Array.from({ length: 30 }, (_, i) => i + 1);
const east = keys.map((k) => film("east", k, 80 + (k % 7)));
const west = keys.map((k) => film("west", k, 120 + (k % 11)));
const DAY = 86400;
const noon = Date.UTC(2026, 5, 10, 12) / 1000;
const day = (pool, at = noon) => M.getManifestBlocks({ id: 7, name: "TEST" }, pool, at * 1000, "s");
const airs = (blocks) => blocks.map((b) => `${b.startSec}-${b.endSec} ${b.item.title}`).join("\n");

// 1. Two servers.
{
  store.clear();
  const both = [...east, ...west];
  const blocks = day(both);
  const wrong = blocks.filter((b) => b.endSec - b.startSec !== b.item.exactDurationSeconds);
  check("every slot is as long as the title in it", blocks.length > 0 && wrong.length === 0, `${wrong.length} of ${blocks.length} are not`);
  const servers = new Set([0, 1, 2].flatMap((d) => day(both, noon + d * DAY)).map((b) => b.item.serverID));
  check("both servers' titles air", servers.size === 2, [...servers].join());
  check("read again from the stored day, it is the same day", airs(day(both)) === airs(blocks));
}
// 2. Yesterday's titles.
{
  store.clear();
  const both = [...east.slice(0, 9), ...west.slice(0, 9)];
  const first = day(both).map((b) => b.item.title);
  const second = day(both, noon + DAY).map((b) => b.item.title);
  const waiting = both.map((i) => i.title).filter((t) => !first.includes(t));
  check("titles left over from yesterday come first, the other server's with the same number among them",
    waiting.length > 0 && waiting.every((t) => second.slice(0, waiting.length).includes(t)), `${waiting} | ${second}`);
}
// 3. One server, and no server id.
{
  store.clear();
  const named = [0, 1].map((d) => airs(day(east, noon + d * DAY)).replaceAll("east", "Only"));
  store.clear();
  const bare = keys.map((k) => film("", k, 80 + (k % 7)));
  const plain = [0, 1].map((d) => airs(day(bare, noon + d * DAY)));
  check("one server airs the same day with and without its id", named.join() === plain.join());
  check("an item with no server id is stored by its number, as before", [...store.values()].every((v) => JSON.parse(v).blocks.every((b) => /^\d+$/.test(b.ratingKey))));
}
// 4. A day stored before the server was part of the name.
{
  store.clear();
  day(east);
  const next = airs(day(east, noon + DAY));
  store.clear();
  day(east);
  for (const [k, v] of store) {
    const saved = JSON.parse(v);
    saved.blocks.forEach((b) => { b.ratingKey = b.ratingKey.split(":").pop(); });
    store.set(k, JSON.stringify(saved));
  }
  const midnight = Date.UTC(2026, 5, 11) / 1000;
  const over = JSON.parse([...store.values()][0]).blocks.at(-1);
  check("the last programme of that day runs past midnight", over.endSec > midnight, `${over.endSec} ${midnight}`);
  const now = M.buildSchedule({ id: 7, name: "TEST" }, east, midnight + 60, "s").nowPlaying;
  check("just after midnight it is still on air", Boolean(now) && now.item.ratingKey === over.ratingKey, now ? now.item.title : "nothing on");
  check("and the day after it is the one it would have been", airs(day(east, noon + DAY)) === next);
}
// 5. A day stored before the update, read after it. An item with no server id is stored exactly as every item was then.
{
  const kept = () => JSON.stringify([...store].sort());
  const few = (list) => [list.slice(0, 7), list.slice(3, 10)];   // two channels with four titles in common, few enough to loop each day
  const lineup = (list, at, ids = [7, 8]) => {
    const [a, b] = few(list);
    M.setLineup([{ channel: { id: 7, name: "A" }, pool: a }, { channel: { id: 8, name: "B" }, pool: b }].filter((e) => ids.includes(e.channel.id)));
    return ids.map((id) => airs(M.getManifestBlocks({ id, name: "TEST" }, id === 7 ? a : b, at * 1000, "s")).replaceAll("east", "Only")).join("\n--\n");
  };
  const bare = keys.map((k) => film("", k, 80 + (k % 7)));
  const days = [1, 2, 3, 4, 5, 6];

  store.clear();
  const today = lineup(bare, noon);
  const before = kept();
  check("one server: the day stored before the update is what airs", lineup(east, noon) === today);
  check("one server: and it is not packed again", kept() === before);

  // Many days, so that a day that ends on a title the next would begin with is among them.
  const differ = [];
  for (const d of days) {
    store.clear();
    lineup(bare, noon + (d - 1) * DAY);
    const old = new Map(store);
    const would = lineup(bare, noon + d * DAY);
    store.clear();
    for (const [k, v] of old) store.set(k, v);
    if (lineup(east, noon + d * DAY) !== would) differ.push(d);
  }
  check("one server: the first day packed after the update is the one it would have been, on both channels", differ.length === 0, `not on day ${differ}`);

  // The update lands with one channel's day stored and the other's not.
  store.clear();
  lineup(bare, noon, [7]);
  const half = new Map(store);
  const would = lineup(bare, noon);
  store.clear();
  for (const [k, v] of half) store.set(k, v);
  check("one server: a channel packed beside a day stored before the update gives way to it", lineup(east, noon) === would);
  M.setLineup(null);

  // Two servers: the old day has the wrong titles in it, so it goes.
  store.clear();
  day([...bare, ...bare]);
  const mixed = kept();
  day([...east, ...west]);
  check("two servers: the day stored before the update is packed again", kept() !== mixed);
}

if (failures.length) { console.error(`schedule two servers smoke: ${failures.length} failed, ${passed} passed`); for (const f of failures) console.error("  FAIL " + f); process.exit(1); }
console.log(`schedule two servers smoke: ${passed} checks passed`);
