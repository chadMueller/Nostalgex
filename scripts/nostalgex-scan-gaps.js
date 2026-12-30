// What a library read could not get, and what the guide does about it (I-162, GitHub #393).
// A show whose episodes fail to load used to come back as an empty list: the read ended whole, the guide was saved without the show
// and nothing said so. Now the read asks that show once more at the end of its library, counts what is still missing, keeps what the
// saved guide had of it, and says so in the GUIDE READY line.
// PARITY with Android (android/engine/.../ScanGaps.kt, 7ca091ae). The header's words are in nostalgex-library-load.js (incompleteLine),
// the same as Android's, approved by Chad 2026-12-29: GUIDE READY: 36 TITLES, 2 SHOWS MISSING.
// Not ported: Android's address recovery, its carry of a failed library or server, and its GapStreak. The web counts a library that did not
// answer the way it counts a show (noteGaps, keyed 'lib|<server address>' and the library's name): it is not saved and, behind a guide on
// screen, not shown until the library has failed 3 reads and 24 hours; then the read is saved without it and the header says 1 LIBRARY
// MISSING. Its saved titles are not carried (the web's items do not say which library they came from).
// A show that always fails must not keep the guide "incomplete" for ever (a page load reads an incomplete guide again, and keeps the
// episodes it had of the show): noteGaps counts the reads that failed it, per server and show. Until the show has failed GAP_GIVE_UP_READS
// reads and GAP_GIVE_UP_MS has passed since the first failure, its saved episodes are kept and the read is saved as incomplete; after
// that the show is dropped, counted as missing in the header, and the read is saved as whole, so the normal schedule applies again.
// Reads less than GAP_RETRY_MS apart count as one, so reloading the page cannot use the failures up. The same hour is how old an
// incomplete save has to be before a page load reads again (loadLibraryCache in plex-tuner.html).
// The Roku engine copies this file's rules: a retry once at the end of the library, a pass that stops after RETRY_GIVE_UP failures in
// a row, and a carry keyed by the show.
(function (global) {
  'use strict';

  /** Failures in a row after which the second pass stops: the server is still down, asking the rest only keeps it busy. */
  const RETRY_GIVE_UP = 4;
  /** A pause before the second pass, so a server that was struggling has a moment (Plex asks two shows at a time, Jellyfin and Emby one). */
  const RETRY_PAUSE_MS = 2000;
  const PLEX_RETRY_BATCH = 2;
  const MEDIABROWSER_RETRY_BATCH = 1;
  /** Reads closer together than this count once, and a page load leaves an incomplete guide alone for this long (an hour). */
  const GAP_RETRY_MS = 3600 * 1000;
  /** A show is given up on after this many failed reads (counted at least GAP_RETRY_MS apart) ... */
  const GAP_GIVE_UP_READS = 3;
  /** ... and this long (24 hours) after its first failure, whichever comes last. */
  const GAP_GIVE_UP_MS = 24 * 3600 * 1000;
  /** What is remembered about a show that has not failed again for this long (30 days) is forgotten: it was deleted, or it loads. */
  const GAP_FORGET_MS = 30 * 24 * 3600 * 1000;

  const sleepFor = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

  /**
   * What a read could not get. `shows` are the ones that failed twice; `libraries` the ones that failed or came back short.
   * `state` is what earlier reads remember (noteGaps): the shows in it are watched, so a read that loads one can say so (markLoaded).
   */
  function createGaps(state) {
    return { shows: [], libraries: [], tracked: new Set(Object.keys(state || {})), loaded: new Set() };
  }
  /** `serverKey` is the server's machineIdentifier where there is one, else its address: a move from local to remote keeps the show. */
  function addShow(gaps, serverKey, showKey, title) { gaps.shows.push({ serverUrl: String(serverKey || ''), showKey: String(showKey), title: String(title || '') }); }
  function addLibrary(gaps, name) { gaps.libraries.push(String(name || '')); }
  const showId = (serverKey, showKey) => `${serverKey || ''}|${showKey}`;
  /** A show of the read that loaded (first or second try): forgotten by noteGaps, its count starts again if it fails later. */
  function markLoaded(gaps, serverKey, showKey) {
    const id = showId(serverKey, showKey);
    if (gaps.tracked.has(id)) gaps.loaded.add(id);
  }
  /** Where an item came from: the server's machineIdentifier (serverID) where it had one, else its address. */
  const serverOfItem = (item) => item.serverID || item.serverUrl || '';

  /**
   * The read is over: remember which shows failed it. `state` is { showId: { n, first, last } } from earlier reads (n failed reads,
   * the time of the first failure, the time of the last counted read), `now` is milliseconds. A read counts for a show only when the
   * last counted read was GAP_RETRY_MS or more ago. A show that loaded is forgotten; one not asked this read (its library was lost)
   * is kept, for GAP_FORGET_MS. Returns { state, expired }: the new state, and the ids of the shows to give up on now (they have
   * failed GAP_GIVE_UP_READS reads and GAP_GIVE_UP_MS has passed since the first): not carried, counted missing, the read whole.
   */
  function noteGaps(state, gaps, now) {
    const next = {};
    const expired = new Set();
    for (const [id, entry] of Object.entries(state || {})) {
      if (gaps.loaded && gaps.loaded.has(id)) continue;
      if (!entry || !(now - entry.last < GAP_FORGET_MS)) continue;
      next[id] = entry;
    }
    for (const show of gaps.shows) {
      const id = showId(show.serverUrl, show.showKey);
      const prev = next[id];
      if (!prev) next[id] = { n: 1, first: now, last: now };
      else if (now - prev.last >= GAP_RETRY_MS) next[id] = { n: prev.n + 1, first: prev.first, last: now };
      const e = next[id];
      if (e.n >= GAP_GIVE_UP_READS && now - e.first >= GAP_GIVE_UP_MS) expired.add(id);
    }
    return { state: next, expired };
  }

  /**
   * The second pass over the shows of one library that failed the first time.
   *   failed   [{ show, at }]: the show, and where in the library's running order its episodes go (an index into the items read so far)
   *   readShow (show) => the show's episodes, or null when they could not be read; never throws
   * Asks `batch` shows at a time after a pause, and stops once `giveUp` have failed in a row (a show that was not asked stays missing).
   * Returns { found, still }: found[i] is the episodes of failed[i] or null, still is the failed entries that are missing.
   */
  async function retryFailedShows(failed, readShow, options = {}) {
    const batch = Math.max(1, options.batch || 1);
    const giveUp = options.giveUp || RETRY_GIVE_UP;
    const pauseMs = options.pauseMs == null ? RETRY_PAUSE_MS : options.pauseMs;
    const sleep = options.sleep || sleepFor;
    const found = new Array(failed.length).fill(null);
    if (!failed.length) return { found, still: [] };
    if (pauseMs > 0) await sleep(pauseMs);
    let inARow = 0;
    let next = 0;
    while (next < failed.length && inARow < giveUp) {
      if (options.isAbandoned && options.isAbandoned()) break;
      const upTo = Math.min(next + batch, failed.length);
      const results = await Promise.all(failed.slice(next, upTo).map((entry) => readShow(entry.show)));
      results.forEach((episodes, offset) => {
        if (episodes == null) inARow++;
        else { found[next + offset] = episodes; inARow = 0; }
      });
      next = upTo;
      if (options.onTried) options.onTried();
    }
    return { found, still: failed.filter((_, i) => found[i] == null) };
  }

  /**
   * Puts the shows read on the second try back where they were in the library, so the running order the schedule reads has not
   * moved: from the last place back, so the places before it are still right. `items` is changed in place.
   */
  function placeRetried(items, failed, found) {
    for (let i = failed.length - 1; i >= 0; i--) {
      if (found[i] && found[i].length) items.splice(failed[i].at, 0, ...found[i]);
    }
    return items;
  }

  /**
   * A read that lost shows keeps what the saved guide had of them: the saved episodes of a failed show (exact, by the show's key and
   * server) that this read did not return. They go where they were: after the saved item that came before them and is in the read.
   * Returns { items, missing }: the guide, and the gaps still missing from it (a show whose saved episodes were kept is not).
   */
  function carryShows(saved, read, gaps, expired) {
    if (!gaps || !gaps.shows.length || !saved || !saved.length) return { items: read, missing: gaps };
    // A show given up on (noteGaps) is not carried: its saved episodes leave the guide, and it is counted missing.
    const missed = new Set(gaps.shows.map((s) => showId(s.serverUrl, s.showKey)).filter((id) => !(expired && expired.has(id))));
    const keyOf = (item) => `${serverOfItem(item)}|${item.ratingKey}`;
    const readKeys = new Set(read.map(keyOf));
    const pending = new Map();   // the key of the item a carried run follows ('' for the start) -> the carried items
    const carriedShows = new Set();
    let anchor = '';
    let carried = 0;
    for (const item of saved) {
      const key = keyOf(item);
      if (readKeys.has(key)) { anchor = key; continue; }
      if (item.type !== 'episode' || item.showKey == null) continue;
      const id = showId(serverOfItem(item), item.showKey);
      if (!missed.has(id)) continue;
      if (!pending.has(anchor)) pending.set(anchor, []);
      pending.get(anchor).push(item);
      carriedShows.add(id);
      carried++;
    }
    if (!carried) return { items: read, missing: gaps };
    const out = [];
    if (pending.has('')) out.push(...pending.get(''));
    for (const item of read) {
      out.push(item);
      const after = pending.get(keyOf(item));
      if (after) out.push(...after);
    }
    const missing = { shows: gaps.shows.filter((s) => !carriedShows.has(showId(s.serverUrl, s.showKey))), libraries: gaps.libraries.slice() };
    return { items: out, missing };
  }

  const api = {
    RETRY_GIVE_UP, RETRY_PAUSE_MS, PLEX_RETRY_BATCH, MEDIABROWSER_RETRY_BATCH,
    GAP_RETRY_MS, GAP_GIVE_UP_READS, GAP_GIVE_UP_MS, GAP_FORGET_MS,
    createGaps, addShow, addLibrary, showId, markLoaded, noteGaps, retryFailedShows, placeRetried, carryShows,
  };
  global.NostalgexScanGaps = api;
  if (typeof module !== 'undefined' && typeof module.exports !== 'undefined') module.exports = api;
})(typeof window !== 'undefined' ? window : globalThis);
