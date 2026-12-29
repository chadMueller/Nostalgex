#!/usr/bin/env node
/**
 * A package with a country channel (THE TELLY) switched on after the library's enrichment pass: the records the
 * shared cache had with no origin countries are read again from TMDB, and the channels refiltered, in the same
 * session. The pass itself reads them again only while such a channel is already in the guide
 * (docs/COUNTRY-RULE.md, section 5), and THE TELLY is off by default.
 *
 * Runs the tuner's own toggleBundle, runEnrichment and refetchOriginsForGuide (lifted out of plex-tuner.html) with
 * the real scripts/nostalgex-enrichment.js; the network, the guide and the DOM are fixtures.
 * Run: `npm run test:country-origin-refetch`. NX_TUNER=<path> runs it against another copy of the page.
 */
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';

const root = new URL('../', import.meta.url);
const tuner = readFileSync(process.env.NX_TUNER || new URL('plex-tuner.html', root), 'utf8');
const enrichmentModule = readFileSync(new URL('scripts/nostalgex-enrichment.js', root), 'utf8');
function between(start, end) {
  const a = tuner.indexOf(start), b = tuner.indexOf(end, a);
  assert(a >= 0 && b > a, `production source anchors: ${start}`);
  return tuner.slice(a, b);
}
const settle = async () => { for (let i = 0; i < 200; i++) await new Promise((r) => setImmediate(r)); };

const SUPABASE = 'https://db.example';
const RELAY = 'https://relay.example/api/tmdb';
// Two British shows whose shared rows were written before origin countries were kept, and one US show.
const library = [
  { ratingKey: '1', type: 'episode', title: 'Peep Show', tmdbID: '815', genres: ['Comedy'] },
  { ratingKey: '2', type: 'episode', title: 'Spaced', tmdbID: '2241', genres: ['Comedy'] },
  { ratingKey: '3', type: 'episode', title: 'Seinfeld', tmdbID: '1400', genres: ['Comedy'] },
];
const origin = { 815: ['GB'], 2241: ['GB'], 1400: ['US'] };

function page() {
  const calls = { relay: [], omdb: 0, refilters: 0 };
  async function fetch(url) {
    const u = String(url);
    if (u.startsWith(`${SUPABASE}/rest/v1/media_enrichments?tmdb_id=`)) {
      const ids = u.match(/in\.\(([^)]*)\)/)[1].split(',');
      const rows = ids.map((id) => ({ tmdb_id: Number(id), media_type: 'tv', keywords: ['sitcom'], networks: [], production_companies: [], tmdb_genres: ['Comedy'], fetched_at: '2026-10-01T00:00:00Z' }));
      return { status: 200, ok: true, json: async () => rows };
    }
    if (u.startsWith(`${SUPABASE}/rest/v1/media_enrichments`)) return { status: 201, ok: true, json: async () => [] };
    if (u.startsWith(RELAY) && u.includes('path=tv/')) {
      const id = u.match(/path=tv\/(\d+)/)[1];
      calls.relay.push(id);
      return { status: 200, ok: true, json: async () => ({ id: Number(id), origin_country: origin[id], keywords: { results: [] } }) };
    }
    if (u.startsWith(RELAY)) { calls.omdb++; return { status: 404, ok: false, json: async () => null }; }
    throw new Error(`unexpected fetch ${u}`);
  }
  const sandbox = {
    console: { log() {}, warn: (...a) => { throw new Error(`warned: ${a.join(' ')}`); }, error: console.error },
    fetch, setTimeout, clearTimeout, Promise, Map, Set, Date, Math, JSON, Array, Object, String, Number,
    location: { hostname: 'tuner.example', origin: 'https://tuner.example' },
    document: { getElementById: () => null },
    localStorage: { getItem: () => null, setItem() {} },
  };
  sandbox.globalThis = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(enrichmentModule, sandbox);
  const EN = sandbox.NostalgexEnrichment;
  EN.configFromPage = () => ({ relayURL: RELAY, supabaseURL: SUPABASE, anonKey: 'anon', clientValue: 'web' });
  EN.indexedDBCache = () => EN.memoryCache();

  const glue = `
    const FRANCHISES_BUNDLE_ID = 'franchises';
    let allItemsCache = items;
    let currentChannel = null;
    let enabledBundleIDs = new Set(['nostalgex']);
    let bundles = [
      { id: 'nostalgex', channelIDs: [1] },
      { id: 'the-telly', channelIDs: [426] },
    ];
    let allChannelsUnfiltered = [
      { id: 1, name: 'COMEDY', enabled: true, rules: { genres: ['Comedy'] } },
      { id: 426, name: 'BRITCOM', enabled: true, rules: { genres: ['Comedy'], countries: ['GB', 'IE', 'AU', 'NZ'] } },
    ];
    const CHANNELS = [];
    function applyBundleFilter() {
      const on = new Set(bundles.filter(b => enabledBundleIDs.has(b.id)).flatMap(b => b.channelIDs));
      CHANNELS.length = 0;
      allChannelsUnfiltered.filter(ch => on.has(ch.id)).forEach(ch => CHANNELS.push(ch));
    }
    function saveBundlePreferences() {}
    function rebuildPoolsForBundle() {}
    function refreshDynamicChannels() {}
    function renderBundleList() {}
    function renderConfig() {}
    function renderActiveGuide() {}
    function switchChannel() {}
    function restoreCollectionsFromCache() {}
    async function scanServerCollections() {}
    async function refilterChannelsWithEnrichment() { calls.refilters++; }
    applyBundleFilter();
  `;
  const code = glue
    + between('function toggleBundle(', 'function rebuildPoolsForBundle(')
    + between('let libraryExtrasGeneration', 'function poolMemberKey(')
    + `;({ toggleBundle, startLibraryExtras, records: () => enrichmentRecords, run: () => (typeof enrichmentRun === 'undefined' ? null : enrichmentRun),
          channels: () => JSON.stringify(CHANNELS.map(c => c.id)) })`;
  sandbox.items = library.map((it) => ({ ...it }));
  sandbox.calls = calls;
  const api = vm.runInContext(code, sandbox);
  return { api, calls, items: sandbox.items };
}

let passed = 0;

{
  // THE TELLY is off: the pass reads the shared rows and asks TMDB nothing (no country channel in the guide).
  const { api, calls } = page();
  assert.equal(api.channels(), '[1]');
  api.startLibraryExtras(library.map((it) => ({ ...it })));
  await api.run();
  await settle();
  assert.deepEqual(calls.relay, [], 'with no country channel in the guide, no record is read again');
  assert.equal([...api.records().values()].filter((e) => e.originCountries === null).length, 3);
  passed++;

  // Switched on in the same session: the three rows with no origin are read again, then the channels refiltered.
  const before = calls.refilters;
  api.toggleBundle('the-telly');
  assert.equal(api.channels(), '[1,426]');
  await api.run();
  await settle();
  assert.deepEqual([...calls.relay].sort(), ['1400', '2241', '815'], 'switching THE TELLY on reads the rows with no origin again');
  const rec = api.records();
  assert.deepEqual([...rec.get('tv:815').originCountries], ['GB']);
  assert.deepEqual([...rec.get('tv:1400').originCountries], ['US']);
  assert.ok(calls.refilters > before, 'the channels are refiltered with the new origins');
  assert.equal(calls.omdb, 0, 'the origin refetch asks OMDb nothing');
  passed++;

  // Off and on again: every record has its origin now, so nothing is asked twice.
  api.toggleBundle('the-telly');
  api.toggleBundle('the-telly');
  await api.run();
  await settle();
  assert.equal(calls.relay.length, 3, 'a second switch-on asks TMDB nothing more');
  passed++;
}

{
  // Switched on while the pass is still running: the refetch waits for it, and nothing is read twice.
  const { api, calls } = page();
  api.startLibraryExtras(library.map((it) => ({ ...it })));
  api.toggleBundle('the-telly');
  await api.run();
  await settle();
  assert.deepEqual([...calls.relay].sort(), ['1400', '2241', '815'], 'each title read once');
  assert.ok([...api.records().values()].every((e) => Array.isArray(e.originCountries)));
  passed++;
}

console.log(`country origin refetch smoke: ${passed} checks passed`);
