#!/usr/bin/env node
/**
 * KEEP THE SCREEN AWAKE ON CH 299 (Trello N-099): the rule and the holder in scripts/nostalgex-screen-awake.js, without a page.
 * The page wiring is checked by `npm run test:open-on-weather:browser`.
 *
 * Run: `npm run test:screen-awake`.
 */
import { strictEqual } from "node:assert/strict";
import "./nostalgex-screen-awake.js";

const SA = globalThis.NostalgexScreenAwake;
let passed = 0;
const failures = [];
const pending = [];
function check(label, fn) {
  const p = Promise.resolve().then(fn).then(() => { passed += 1; }, (e) => { failures.push(`${label}: ${e.message}`); });
  pending.push(p);
  return p;
}
const tick = () => new Promise((r) => setTimeout(r, 0));

/** A navigator whose wake lock gives out sentinels we can count, take back and refuse. */
function fakeNav() {
  const log = { requests: 0, active: new Set(), mode: "ok", gate: null };
  const nav = {
    wakeLock: {
      async request(type) {
        log.requests += 1;
        strictEqual(type, "screen");
        if (log.gate) await log.gate;
        if (log.mode === "reject") throw new DOMException("not allowed", "NotAllowedError");
        if (log.mode === "throw") throw new Error("boom");
        const s = new EventTarget();
        s.released = false;
        s.release = async () => { if (s.released) return; s.released = true; log.active.delete(s); s.dispatchEvent(new Event("release")); };
        log.active.add(s);
        return s;
      },
    },
  };
  return { nav, log };
}

// ── The rule ──
check("held while CH 299 is on screen: the channel is up, the tab is visible, the sleep timer has not ended it", () => {
  strictEqual(SA.wanted({ onWeather: true, visible: true, sleepEnded: false }), true);
  strictEqual(SA.wanted({ onWeather: true, visible: true }), true);
});
check("not held on any other channel", () => strictEqual(SA.wanted({ onWeather: false, visible: true, sleepEnded: false }), false));
check("not held while the tab is hidden", () => strictEqual(SA.wanted({ onWeather: true, visible: false, sleepEnded: false }), false));
check("not held once the sleep timer has ended playback", () => strictEqual(SA.wanted({ onWeather: true, visible: true, sleepEnded: true }), false));
check("nothing known is not held", () => {
  strictEqual(SA.wanted(), false);
  strictEqual(SA.wanted({}), false);
  strictEqual(SA.wanted(null), false);
  strictEqual(SA.wanted({ onWeather: "yes", visible: 1 }), false);
});

// ── The holder ──
await check("set(true) asks for one 'screen' lock, and held() says so", async () => {
  const { nav, log } = fakeNav();
  const h = SA.createHolder(nav);
  strictEqual(h.supported, true);
  strictEqual(h.held(), false);
  h.set(true);
  await tick();
  strictEqual(log.requests, 1);
  strictEqual(log.active.size, 1);
  strictEqual(h.held(), true);
});
await check("asking again keeps the one lock", async () => {
  const { nav, log } = fakeNav();
  const h = SA.createHolder(nav);
  for (let i = 0; i < 5; i++) { h.set(true); await tick(); }
  strictEqual(log.requests, 1);
  strictEqual(log.active.size, 1);
});
await check("set(false) lets it go", async () => {
  const { nav, log } = fakeNav();
  const h = SA.createHolder(nav);
  h.set(true); await tick();
  h.set(false); await tick();
  strictEqual(log.active.size, 0);
  strictEqual(h.held(), false);
  h.set(false); await tick();   // letting go twice is fine
  strictEqual(log.active.size, 0);
});
await check("a channel change and back takes a fresh lock", async () => {
  const { nav, log } = fakeNav();
  const h = SA.createHolder(nav);
  h.set(true); await tick();
  h.set(false); await tick();
  h.set(true); await tick();
  strictEqual(log.requests, 2);
  strictEqual(log.active.size, 1);
});
await check("a lock the system takes back (a hidden tab) is forgotten, and the next set(true) takes one again", async () => {
  const { nav, log } = fakeNav();
  const h = SA.createHolder(nav);
  h.set(true); await tick();
  for (const s of [...log.active]) await s.release();   // the browser's own release
  strictEqual(h.held(), false);
  h.set(true); await tick();
  strictEqual(log.requests, 2);
  strictEqual(h.held(), true);
});
await check("an answer that arrives after the page let go is let go of, not kept", async () => {
  const { nav, log } = fakeNav();
  let open;
  log.gate = new Promise((r) => { open = r; });
  const h = SA.createHolder(nav);
  h.set(true);
  h.set(false);
  open(); await tick(); await tick();
  strictEqual(log.active.size, 0);
  strictEqual(h.held(), false);
});
await check("changing the answer back while a request is still out keeps that one lock", async () => {
  const { nav, log } = fakeNav();
  let open;
  log.gate = new Promise((r) => { open = r; });
  const h = SA.createHolder(nav);
  h.set(true);
  h.set(false);
  h.set(true);
  open(); await tick(); await tick();
  strictEqual(log.requests, 1);
  strictEqual(log.active.size, 1);
  strictEqual(h.held(), true);
});
await check("a refused request is quiet, and a later set(true) tries again", async () => {
  const { nav, log } = fakeNav();
  log.mode = "reject";
  const h = SA.createHolder(nav);
  h.set(true); await tick(); await tick();
  strictEqual(h.held(), false);
  log.mode = "ok";
  h.set(true); await tick();
  strictEqual(log.requests, 2);
  strictEqual(h.held(), true);
});
await check("a request that throws outright is quiet too", async () => {
  const nav = { wakeLock: { request() { throw new Error("sync boom"); } } };
  const h = SA.createHolder(nav);
  h.set(true); await tick();
  strictEqual(h.held(), false);
  h.set(false);
});
await check("no Wake Lock API (an older TV browser, or plain http): nothing happens and nothing throws", async () => {
  for (const nav of [undefined, null, {}, { wakeLock: null }, { wakeLock: {} }, { wakeLock: { request: 5 } }]) {
    const h = SA.createHolder(nav);
    strictEqual(h.supported, false);
    h.set(true); h.set(false); h.set(true);
    await tick();
    strictEqual(h.held(), false);
  }
});
await check("a navigator whose wakeLock getter throws is the same as none", async () => {
  const nav = {};
  Object.defineProperty(nav, "wakeLock", { get() { throw new Error("blocked"); } });
  const h = SA.createHolder(nav);
  strictEqual(h.supported, false);
  h.set(true);
  strictEqual(h.held(), false);
});
await check("a sentinel without events or release() still does not throw", async () => {
  const nav = { wakeLock: { request: async () => ({}) } };
  const h = SA.createHolder(nav);
  h.set(true); await tick();
  h.set(false); await tick();
});

await Promise.all(pending);
if (failures.length) {
  console.error(`screen-awake: ${failures.length} failed, ${passed} passed`);
  for (const f of failures) console.error("  " + f);
  process.exit(1);
}
console.log(`screen-awake: ${passed} passed`);
