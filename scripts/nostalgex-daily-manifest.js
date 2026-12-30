// Daily 24h EPG manifests — mirrors tvOS DailyManifestScheduler (unplayed-first per day).
//
// PARITY CONTRACT with tvOS (the Apple TV is the reference)
//   Nostalgex/Nostalgex/Models/SchedulePoolOrdering.swift
//   Nostalgex/Nostalgex/Services/DailyManifestScheduler.swift
//   Nostalgex/Nostalgex/Services/DailyManifestStore.swift
//   Nostalgex/Nostalgex/Models/ChannelSchedule.swift (guide window, conflicts)
//   Nostalgex/Nostalgex/App/AppState+Schedule.swift, AppState+Playback.swift (tune, next pick)
//
// The running order for a given (pool, channelId, local day) is reproduced
// bit-for-bit here: same splitmix64 seeding, same xorshift64 stream, same
// Swift-stdlib shuffle (Lemire nearly-divisionless bounded draw), same grouping
// key, same premiere promotion, same sequel grouping, same golden-ratio filler
// offset. So is what airs: scripts/schedule-parity-golden.json is generated from
// NostalgexTests/ScheduleParityTests.swift and npm run test:schedule-parity checks
// this file against it byte for byte.
//
// The order depends on the pool's order, so the pool must be in library order as
// the server lists it, never shuffled, with minutes truncated (minutesFromPlexMs,
// minutesFromTicks), as the Apple TV's loaders build it.
//
// A day is packed for the whole lineup at once (setLineup, packLineupDay): channels
// in priority order, each in its own running order except that a programme another
// channel already has on in the same slot waits for a later one (pickCandidate,
// LOOKAHEAD). What is stored stays put. So which channels are in the guide is an
// input too: two devices with the same library, lineup and history air the same day.
//
// FILM ROTATION and the SAME-DAY RULE (I-158, schema 6): a channel of films offers its films a slice a day, so alone on the guide
// none comes back within L-1 days (rotateFilms, the exact rules below at "Film rotation"), and a film is not put on a channel when
// another has it on the same day while one of the next LOOKAHEAD (not past tomorrow's slice, a cap that exists only while the
// same-day rule is on) is free of both slot and day (pickCandidate, dayRange). Both apply only to a film-only channel
// (isFilmOnlyPool: the rotation test below, short pools of one slice included): a channel that mixes films and shows, and a
// channel of shows, is packed by the same rules as before. Their days can still shift, because a film channel earlier in the
// lineup now airs different films at different times. Two switches, setFilmRotation and setSameDayRule, both on. The ports must give
// the same answers: scripts/film-rotation-golden.json (the hash, the slices, the orders) and the film-rotation cases of
// scripts/schedule-parity-golden.json (a whole lineup's days, with each switch off in turn).
//
// KNOWN REMAINING DIFFERENCES (deliberate, they never change what airs):
//  1. `poolFingerprint` is a cheap string hash here vs SHA-256 on tvOS. It only
//     decides whether a *locally cached* manifest is still valid; it never feeds
//     the ordering. Caches are per-device anyway.
//  2. Cache storage is localStorage keyed by serverKey, not the tvOS
//     Application Support files keyed by credential fingerprint. Same role,
//     different medium. Like the Apple TV's, a day is packed with what this
//     device stored for the day before, so two devices with different histories
//     can air different days.
//  3. `localDayNumber` uses Math.floor where Swift uses Int() truncation. Identical
//     for every post-1970 timestamp; they would only diverge before the epoch.
//  4. A channel off the guide packs against the lineup's day kept in memory once it is
//     known (occupancyMemo), where the Apple TV reads the stored days again. Same answer;
//     the page builds every channel, enabled or not, and the re-read cost ten times more.
(function (global) {
  'use strict';

  const MANIFEST_PREFIX = 'plex90_manifest_';
  // 2: the schedule follows the Apple TV's (pools in library order, minutes truncated), so a
  // day stored by an older tuner is packed again rather than aired the old way until midnight.
  // 3: the lineup's days are packed together, so one title is never on two channels at once.
  // A day stored by an older tuner is packed again once, from what aired the day before.
  // 5: CLASSIC RERUNS airs two consecutive episodes of a show, not any two (EPISODE ORDER, I-103).
  // 6: FILM ROTATION and the SAME-DAY RULE (I-158). A day stored by an older tuner is packed again once.
  const SCHEMA_VERSION = 6;

  /**
   * How far down its running order a channel looks for a programme no other channel has on
   * in the same slot. Mirrors DailyManifestScheduler.lookahead.
   */
  const LOOKAHEAD = 8;

  /** How far behind the guide the player may fall at a natural end before the next programme joins where the clock is. As AppState.naturalEndCatchUpSeconds. */
  const NATURAL_END_CATCH_UP_SECONDS = 10;
  const MASK64 = 0xFFFFFFFFFFFFFFFFn;

  /** Mirrors `splitmix64` in SchedulePoolOrdering.swift. */
  function splitmix64(x) {
    let z = (BigInt(x) + 0x9E3779B97F4A7C15n) & MASK64;
    z = ((z ^ (z >> 30n)) * 0xBF58476D1CE4E5B9n) & MASK64;
    z = ((z ^ (z >> 27n)) * 0x94D049BB133111EBn) & MASK64;
    z = (z ^ (z >> 31n)) & MASK64;
    return z;
  }

  /**
   * Mirrors Swift `SeededRNG`: splitmix64-seeded xorshift64.
   * `boundedNext` mirrors the Swift stdlib's
   * `RandomNumberGenerator.next(upperBound:)` (Lemire nearly-divisionless), which
   * `Array.shuffle(using:)` calls. Both are required for bit-identical shuffles —
   * the previous implementation iterated splitmix64 and used a float draw, which
   * produced a completely different order from tvOS.
   */
  function makeSeededRNG(seed) {
    let state = splitmix64(seed);
    if (state === 0n) state = 1n;
    function next() {
      state = (state ^ ((state << 13n) & MASK64)) & MASK64;
      state = state ^ (state >> 7n);
      state = (state ^ ((state << 17n) & MASK64)) & MASK64;
      return state;
    }
    function boundedNext(upperBound) {
      const u = BigInt(upperBound);
      let m = next() * u;
      let low = m & MASK64;
      if (low < u) {
        const t = ((0n - u) & MASK64) % u;
        while (low < t) {
          m = next() * u;
          low = m & MASK64;
        }
      }
      return Number(m >> 64n);
    }
    return { next, boundedNext };
  }

  /** Mirrors Swift stdlib `MutableCollection.shuffle(using:)`. In place. */
  function swiftShuffle(arr, rng) {
    let amount = arr.length;
    let currentIndex = 0;
    while (amount > 1) {
      const random = rng.boundedNext(amount);
      amount -= 1;
      const j = currentIndex + random;
      const tmp = arr[currentIndex];
      arr[currentIndex] = arr[j];
      arr[j] = tmp;
      currentIndex += 1;
    }
    return arr;
  }

  // EPISODE ORDER (I-103): 'classic' (two episodes of a show back to back, the default and the schedule every
  // release before it made) or 'shuffle' (one at a time). Mirrors EpisodeOrder in the Apple TV app.
  let episodeOrder = 'classic';
  function setEpisodeOrder(order) {
    episodeOrder = order === 'shuffle' ? 'shuffle' : 'classic';
  }
  function getEpisodeOrder() { return episodeOrder; }
  // Added to a day's pool fingerprint so a day packed under another order is packed again; nothing for 'classic'.
  function episodeOrderSuffix() { return episodeOrder === 'classic' ? '' : `|order=${episodeOrder}`; }

  // FILM ROTATION and the SAME-DAY RULE (I-158): two separate switches, both on. A platform that packs a day too slowly with the
  // same-day rule leaves it off (setSameDayRule(false)); a day packed with a switch off is packed again when it changes
  // (the fingerprint carries the off switches, nothing when both are on).
  //   Rotation: a channel of films offers a slice of them a day (rotationSlices below).
  //   Same-day: a film is not put on a channel the same day another channel already has it on, while one of the first LOOKAHEAD
  //   programmes waiting (none due after tomorrow) is not on another channel that day (pickCandidate). Films only; episodes keep today's rules.
  let filmRotation = true;
  let sameDayRule = true;
  function setFilmRotation(on) { filmRotation = Boolean(on); }
  function getFilmRotation() { return filmRotation; }
  function setSameDayRule(on) { sameDayRule = Boolean(on); }
  function getSameDayRule() { return sameDayRule; }
  function schedulingSwitchesSuffix() { return (filmRotation ? '' : '|rot=off') + (sameDayRule ? '' : '|sd=off'); }

  /**
   * Season and episode from an item's `seTag` ("S01E04", "E04", "S02"); a missing half reads as 0.
   * Null when the item carries neither. Mirrors SchedulePoolOrdering.seriesNumber.
   */
  function seriesNumber(item) {
    const tag = item && item.seTag;
    if (!tag) return null;
    const m = /^(?:S([0-9]+))?(?:E([0-9]+))?$/.exec(tag);
    if (!m || (m[1] === undefined && m[2] === undefined)) return null;
    return { season: m[1] === undefined ? 0 : parseInt(m[1], 10), episode: m[2] === undefined ? 0 : parseInt(m[2], 10) };
  }

  /**
   * The name a stored day, and everything compared with one, knows a title by. A Plex ratingKey is only unique on its own server,
   * so the server is part of it; Jellyfin and Emby items carry no server id and keep theirs. Mirrors PlexAPIService.compositeID.
   */
  function itemID(item) {
    return item.serverID ? `${item.serverID}:${item.ratingKey}` : item.ratingKey;
  }

  /**
   * Which show an episode belongs to: the server's id for the show (`showKey`: Plex grandparentRatingKey,
   * Jellyfin and Emby SeriesId) where the item has one, else the title and year. A film is its own group.
   * Mirrors SchedulePoolOrdering.showIdentity.
   */
  function showIdentity(item) {
    if (item.type !== 'episode') return `movie_${item.ratingKey}`;
    if (item.showKey != null && item.showKey !== '') return `show_${item.showKey}`;
    return `title_${item.title}|${item.year ? item.year : ''}`;
  }

  /**
   * One show's episodes with a second copy of the same season and episode left out; the first in the
   * library's order airs. Only a tag with both a season and an episode says two items are one episode.
   * Mirrors SchedulePoolOrdering.withoutSecondCopies.
   */
  function withoutSecondCopies(episodes) {
    if (episodes.length < 2) return episodes;
    const seen = new Set();
    return episodes.filter((item) => {
      const tag = item.seTag || '';
      if (item.type !== 'episode' || !tag.includes('S') || !tag.includes('E')) return true;
      const n = seriesNumber(item);
      if (!n) return true;
      const k = `${n.season}x${n.episode}`;
      if (seen.has(k)) return false;
      seen.add(k);
      return true;
    });
  }

  /** The pairs in a day's ordering as it will air: the first's id to the second's. Mirrors SchedulePoolOrdering.pairs. */
  function pairsIn(ordered, follows) {
    const out = new Map();
    let i = 0;
    while (i + 1 < ordered.length) {
      if (follows.get(itemID(ordered[i])) === itemID(ordered[i + 1])) {
        out.set(itemID(ordered[i]), itemID(ordered[i + 1]));
        i += 2;
      } else {
        i += 1;
      }
    }
    return out;
  }

  /** One show's episodes in series order; the unnumbered after the numbered, ties in the order they came. */
  function inSeriesOrder(episodes) {
    return episodes
      .map((item, index) => ({ item, index, number: seriesNumber(item) }))
      .sort((a, b) => {
        if (a.number && b.number) {
          if (a.number.season !== b.number.season) return a.number.season - b.number.season;
          if (a.number.episode !== b.number.episode) return a.number.episode - b.number.episode;
          return a.index - b.index;
        }
        if (a.number) return -1;
        if (b.number) return 1;
        return a.index - b.index;
      })
      .map((x) => x.item);
  }

  /**
   * For each episode in `pool`, the id of the one after it in its show's series order; the last is
   * followed by the first. A show with one episode has no entry. Mirrors SchedulePoolOrdering.seriesNext.
   */
  function seriesNext(pool) {
    const groups = new Map();
    for (const item of pool) {
      if (item.type !== 'episode') continue;
      const key = showIdentity(item);
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key).push(item);
    }
    const next = new Map();
    for (const group of groups.values()) {
      if (group.length < 2) continue;
      const ordered = inSeriesOrder(withoutSecondCopies(group));
      if (ordered.length < 2) continue;
      ordered.forEach((item, i) => next.set(itemID(item), itemID(ordered[(i + 1) % ordered.length])));
    }
    return next;
  }

  /**
   * Interleave items by show for the day (EPISODE ORDER, I-103). Mirrors SchedulePoolOrdering.interleaveByShow.
   * 'classic': each show's episodes in series order from a random spot, two consecutive ones back to back
   * (`next` says which follows which in the whole pool; an episode whose neighbour is missing airs alone).
   * 'shuffle': each show's episodes in random order, one at a time. A title alone in its group draws nothing
   * from the generator.
   */
  function interleaveByShow(items, seed, dayNumber, order = 'classic', next = null) {
    if (items.length <= 1) return items.slice();

    const groups = new Map();
    for (const item of items) {
      const key = showIdentity(item);
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key).push(item);
    }

    const rng = makeSeededRNG(BigInt(Math.abs(seed) + 1) + BigInt(dayNumber));

    const classic = order !== 'shuffle';
    const follows = classic ? (next || seriesNext(items)) : new Map();
    const orderedGroups = [];
    for (const all of groups.values()) {
      // A second copy of an episode does not air, under either order.
      const list = withoutSecondCopies(all);
      if (list.length < 2) { orderedGroups.push(list); continue; }
      if (classic) {
        const ordered = inSeriesOrder(list);
        const start = rng.boundedNext(ordered.length);
        orderedGroups.push(ordered.slice(start).concat(ordered.slice(0, start)));
      } else {
        orderedGroups.push(swiftShuffle(list, rng));
      }
    }
    swiftShuffle(orderedGroups, rng);

    const result = [];
    const positions = orderedGroups.map(() => 0);
    let groupIndex = 0;
    let exhausted = 0;

    while (exhausted < orderedGroups.length) {
      let attempts = 0;
      while (positions[groupIndex] >= orderedGroups[groupIndex].length) {
        groupIndex = (groupIndex + 1) % orderedGroups.length;
        attempts++;
        if (attempts > orderedGroups.length) break;
      }
      if (attempts > orderedGroups.length) break;

      const group = orderedGroups[groupIndex];
      const pos = positions[groupIndex];
      const take = classic && pos + 1 < group.length && follows.get(itemID(group[pos])) === itemID(group[pos + 1]) ? 2 : 1;
      for (let i = 0; i < take; i++) result.push(group[pos + i]);
      positions[groupIndex] = pos + take;
      if (positions[groupIndex] >= group.length) exhausted++;

      groupIndex = (groupIndex + 1) % orderedGroups.length;
    }

    return result;
  }

  // ── Film rotation (I-158) ────────────────────────────────────────────────
  // What it does, honestly: a channel whose films are cut into L slices (a slice is about a day of airtime) airs one slice's worth of
  // films a day, in a cycle of L days. Alone on the guide, no film comes back within L-1 days of airing. That is a promise about the
  // order the channel offers, not about the guide: a few films skip a cycle (a day's airtime is not exactly a slice, and a film
  // that does not fit is passed over for a later one); adding or removing one film of the pool can move every slice boundary after
  // it, so a film can come back early or late once; and a channel that is not left alone (FRESH, the premiere channels, which
  // put a week's additions first on any day, and the holiday channels, whose pools change by the day) gets no real guarantee.
  // The same-day rule below is what keeps channels that share films from airing one on the same day.
  //
  // THE EXACT ALGORITHM, for the ports (Swift, Kotlin, BrightScript). All whole numbers, 64-bit wherever one is made (h * 257 + c, the
  // splitmix64 steps, cum * L and the same-day score below all pass 32 bits); a shift is an unsigned shift; text is hashed by its
  // UTF-16 code units (a character outside the BMP is its two surrogates, each one a unit).
  //   Applies when: the pool has 2 or more items and every item with duration > 0 has type 'movie', and nothing else counts. The pool
  //     is already limited to items with a duration above 0 (the lineup and getManifestBlocks drop the rest before anything is
  //     packed), so the 2 is counted among those. That
  //     includes music videos (they are 'movie' items whose librarySource is 'musicVideo'), so a HIGH ROTATION channel of clips
  //     rotates like a channel of films (measured on made-up clips: under 2 days of clips, L = 1, nothing changes; 6 days of clips, the
  //     shortest gap between two airings of a clip goes from 2 days to 6, and the median from 4 to 6). One item that is an
  //     episode, with a duration, leaves the whole channel as it was.
  //   channelId   the channel's number as plain decimal text ("40"): no sign, no leading space or zero.
  //   duration    the item's `duration` field: whole minutes, floored (never the exact seconds). seconds(item) = duration * 60.
  //   hash(s)     h = 7; for each UTF-16 code unit c of s: h = (h * 257 + c) mod 2147483647.
  //   scramble(s) splitmix64(hash(s)) >> 33 (unsigned; a 31-bit number; splitmix64 is the generator the daily shuffle is seeded with)
  //   1. Items are grouped. A film with a sequel mark is grouped with the other parts of its story (the same story text); every
  //      other item is a group of its own. The group's key text is "<channelId>|#<story>" for a story (a story with one part in the
  //      pool included) and "<channelId>|<ratingKey>" for a single item: the item's own ratingKey (the server's id for the title:
  //      Plex's ratingKey, the Jellyfin or Emby Id), never with a server id in front. Platforms stamp server ids differently (the
  //      web leaves Jellyfin and Emby items without one), so the hash text leaves it out and every platform cuts the same slices
  //      from the same library; two films that share a number on two servers are one group and share a slice, which costs
  //      nothing. The slices are still looked up by the full item id. So all the parts of a story share one slice. The mark, exactly
  //      (sequelMark; the same test groupSequelParts makes): the item's type is 'movie' and its title matches
  //          /^(.*?)[\s:,-]+(?:part|pt\.?)\s*([0-9]{1,2})\s*$/i
  //      with the part a decimal number of one or two digits (so "Part 100" is not a mark) and the story = group 1 lower-cased and
  //      trimmed, which must not be empty ("Part 1" alone is no mark). Details a port must copy: \s is the JavaScript class, exactly
  //      these 25 code points: tab, LF, VT, FF, CR, space, U+00A0, U+1680, U+2000 to U+200A, U+2028, U+2029, U+202F, U+205F, U+3000
  //      and U+FEFF (U+0085, NEL, is not in it, nor is U+180E); "." refuses only LF, CR, U+2028 and U+2029; the "i" flag folds case as JavaScript does without the "u" flag; lower-casing is the full Unicode,
  //      locale-free String.prototype.toLowerCase (a capital sigma at the end of a word becomes the final sigma, U+0130 becomes
  //      "i" and a combining dot, whatever the device's language); trim is the JavaScript trim (every Unicode space and line
  //      terminator at both ends). scripts/film-rotation-golden.json lists titles and the story each gives.
  //   2. Groups are sorted by (scramble(key text), the index in the pool of the group's first item) ascending. Inside a group the
  //      items keep the pool's order.
  //   3. total = the sum of seconds(item) over the pool; L = max(1, floor(total / 86400)). With L = 1 the channel is left as it was.
  //   4. Walking the groups in that order with cum = the seconds before the group: every item of the group is in slice
  //      floor(cum * L / total). (Then cum grows by the group's seconds.)
  //   5. due(item) = ((slice - day) mod L + L) mod L, with day = rotationDayNumber(the day's local midnight): the days since
  //      1970-01-01 of the LOCAL CALENDAR DATE (year, month, day read in the viewer's zone, then counted as if UTC), so every date is
  //      its own number, also where the clocks change. It is always the Gregorian date, whatever calendar the device is set to
  //      (a Buddhist, Hebrew or Japanese-era calendar changes the year's name, never the number of days). Today's slice is due 0,
  //      tomorrow's due 1, and so on.
  //   6. The day's order (the daily shuffle interleaveByShow gives) is cut into L stacks by due and joined, due 0 first, each stack
  //      keeping the daily shuffle's order. So inside a slice the order still changes every day.
  // The slices depend on the pool, so nothing is stored.
  const ROTATION_P = 2147483647;
  function rotationHash(text) {
    let h = 7;
    for (let i = 0; i < text.length; i++) h = (h * 257 + text.charCodeAt(i)) % ROTATION_P;
    return h;
  }
  function rotationScramble(text) { return Number(splitmix64(rotationHash(text)) >> 33n); }

  /** Days since 1970-01-01 of the local calendar date of `dayStartSec` (the day's local midnight). Not localDayNumber: that floors the
   *  UTC instant of local midnight, which gives one number to two dates where the clocks go forward (London, 2027-03-28 and 29). */
  function rotationDayNumber(dayStartSec) {
    const d = new Date(dayStartSec * 1000);
    return Math.floor(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / 86400000);
  }

  /** The rotation test: 2 or more items, and every item with a duration above 0 is a 'movie' (music videos included). The same
   *  test decides which channels the same-day rule applies to, short pools (L = 1) too. */
  function isFilmOnlyPool(pool) {
    return pool.length >= 2 && pool.every((i) => !((i.duration || 0) > 0) || i.type === 'movie');
  }

  const rotationCache = new WeakMap();
  /** { slices: Map itemID -> slice, L } for a film-only pool, or null when rotation does not apply. Cached on the pool array. The
   *  hash text of a single film is its ratingKey, without the server id (see 1. above); the map is keyed by the full itemID. */
  function rotationSlices(pool, channelId) {
    if (pool.length < 2) return null;
    let perChannel = rotationCache.get(pool);
    if (perChannel && perChannel.has(channelId)) return perChannel.get(channelId);
    let result = null;
    if (isFilmOnlyPool(pool)) {
      const groups = new Map();   // key text -> { text, members, first, seconds }
      pool.forEach((item, index) => {
        const mark = sequelMark(item);
        const text = mark ? `${channelId}|#${mark.base}` : `${channelId}|${item.ratingKey}`;
        let g = groups.get(text);
        if (!g) { g = { text, members: [], first: index, seconds: 0, key: rotationScramble(text) }; groups.set(text, g); }
        g.members.push(item);
        g.seconds += (item.duration || 0) * 60;
      });
      const ordered = [...groups.values()].sort((a, b) => (a.key - b.key) || (a.first - b.first));
      let total = 0;
      for (const g of ordered) total += g.seconds;
      const L = Math.max(1, Math.floor(total / 86400));
      if (total > 0 && L > 1) {
        const slices = new Map();
        let cum = 0;
        for (const g of ordered) {
          const slice = Math.floor(cum * L / total);
          for (const item of g.members) slices.set(itemID(item), slice);
          cum += g.seconds;
        }
        result = { slices, L };
      }
    }
    if (!perChannel) { perChannel = new Map(); rotationCache.set(pool, perChannel); }
    perChannel.set(channelId, result);
    return result;
  }

  /** `ordered` (the day's order) with today's slice first, then tomorrow's, and so on; unchanged where rotation does not apply. */
  function rotateFilms(ordered, pool, channelId, dayNumber) {
    if (!filmRotation || ordered.length < 2) return ordered;
    const r = rotationSlices(pool, channelId);
    if (!r) return ordered;
    const stacks = Array.from({ length: r.L }, () => []);
    for (const item of ordered) {
      const slice = r.slices.has(itemID(item)) ? r.slices.get(itemID(item)) : 0;
      stacks[(((slice - dayNumber) % r.L) + r.L) % r.L].push(item);
    }
    return [].concat(...stacks);
  }

  /** How many days from `dayNumber` an item's slice comes up (0 today, 1 tomorrow), or null where rotation does not apply. */
  function rotationDue(pool, channelId, dayNumber) {
    if (!filmRotation) return null;
    const r = rotationSlices(pool, channelId);
    if (!r) return null;
    return (item) => (((r.slices.has(itemID(item)) ? r.slices.get(itemID(item)) : 0) - dayNumber) % r.L + r.L) % r.L;
  }

  // ── Recently-added priority ("premieres") ────────────────────────────────
  // Mirrors SchedulePoolOrdering.promoteRecentlyAdded.

  /** A week of recency earns priority placement. */
  const PREMIERE_WINDOW_SECONDS = 7 * 86400;
  /** 7 PM: where the premiere window starts (prime time, not midnight). */
  const PREMIERE_ANCHOR_SECONDS = 19 * 3600;
  /**
   * 19:00-24:00 in 15-minute steps. A constant anchor put a film added to six
   * channels at 19:00 on all six, so the guide showed it six times in the same
   * slot. Slots are derived per (channel, item) instead.
   */
  const PREMIERE_SPREAD_SECONDS = 5 * 3600;
  const PREMIERE_SLOT_SECONDS = 15 * 60;

  /** Mirrors SchedulePoolOrdering.premiereOffset: FNV-1a over the ratingKey, murmur3 finalizer. */
  function premiereOffset(channelId, ratingKey) {
    const slots = BigInt(Math.max(1, Math.floor(PREMIERE_SPREAD_SECONDS / PREMIERE_SLOT_SECONDS)));
    let x = (BigInt.asUintN(64, BigInt(channelId)) + 0x9E3779B97F4A7C15n) & MASK64;
    for (const byte of new TextEncoder().encode(ratingKey)) {
      x = ((x ^ BigInt(byte)) * 0x00000100000001B3n) & MASK64;
    }
    x = x ^ (x >> 33n);
    x = (x * 0xFF51AFD7ED558CCDn) & MASK64;
    x = x ^ (x >> 33n);
    return PREMIERE_ANCHOR_SECONDS + Number(x % slots) * PREMIERE_SLOT_SECONDS;
  }

  function promoteRecentlyAdded(items, dayStartUnix, channelId, windowSeconds) {
    if (items.length <= 1) return items;
    const window = windowSeconds == null ? PREMIERE_WINDOW_SECONDS : windowSeconds;
    const cutoff = dayStartUnix - window;
    const isRecent = (i) => (i.addedAt || 0) > 0 && (i.addedAt || 0) >= cutoff;
    const recent = items.filter(isRecent);
    if (!recent.length || recent.length >= items.length) return items;
    const rest = items.filter((i) => !isRecent(i));

    // Ascending by target so earlier premieres are placed first; the cumulative
    // walk below then counts the ones already inserted, and two premieres an hour
    // apart stay an hour apart instead of stacking. ratingKey breaks ties.
    const targets = recent.map((item) => ({ item, offset: premiereOffset(channelId, item.ratingKey) }));
    targets.sort((a, b) => {
      if (a.offset !== b.offset) return a.offset - b.offset;
      return a.item.ratingKey < b.item.ratingKey ? -1 : a.item.ratingKey > b.item.ratingKey ? 1 : 0;
    });

    const out = rest.slice();
    for (const target of targets) {
      let insertAt = out.length;
      let cumulativeSeconds = 0;
      for (let index = 0; index < out.length; index++) {
        if (cumulativeSeconds >= target.offset) { insertAt = index; break; }
        cumulativeSeconds += (out[index].duration || 0) * 60;
      }
      out.splice(insertAt, 0, target.item);
    }
    return out;
  }

  // ── Sequel-part adjacency ────────────────────────────────────────────────
  // Mirrors SchedulePoolOrdering.groupSequelParts. Anchored to the END of the
  // title so mid-title words never match.
  const SEQUEL_MARKER = /^(.*?)[\s:,-]+(?:part|pt\.?)\s*([0-9]{1,2})\s*$/i;

  function groupSequelParts(items) {
    if (items.length <= 1) return items;

    const marked = [];
    for (let index = 0; index < items.length; index++) {
      const it = items[index];
      if (it.type !== 'movie') continue;
      const match = SEQUEL_MARKER.exec(it.title || '');
      if (!match) continue;
      const ordinal = parseInt(match[2], 10);
      if (!Number.isFinite(ordinal)) continue;
      const base = match[1].toLowerCase().trim();
      if (!base) continue;
      marked.push({ index, base, ordinal });
    }

    const groups = new Map();
    for (const mark of marked) {
      if (!groups.has(mark.base)) groups.set(mark.base, []);
      groups.get(mark.base).push(mark);
    }
    // Only real multi-part stories move; a lone "Part 2" stays put.
    const families = [...groups.values()].filter((f) => f.length > 1);
    if (!families.length) return items;

    const pulled = new Set();
    const insertions = new Map();
    for (const family of families) {
      const anchor = Math.min(...family.map((m) => m.index));
      const ordered = family
        .slice()
        .sort((a, b) => a.ordinal - b.ordinal)
        .map((m) => items[m.index]);
      for (const member of family) pulled.add(member.index);
      insertions.set(anchor, ordered);
    }

    const result = [];
    for (let index = 0; index < items.length; index++) {
      if (insertions.has(index)) result.push(...insertions.get(index));
      else if (!pulled.has(index)) result.push(items[index]);
    }
    return result;
  }

  function localDayKey(dateMs) {
    const d = new Date(dateMs);
    const y = d.getFullYear();
    const m = String(d.getMonth() + 1).padStart(2, '0');
    const day = String(d.getDate()).padStart(2, '0');
    return `${y}-${m}-${day}`;
  }

  function startOfLocalDayMs(dateMs) {
    const d = new Date(dateMs);
    d.setHours(0, 0, 0, 0);
    return d.getTime();
  }

  /**
   * The start of the local day after the one containing `dateMs`.
   *
   * Where the clocks change a day is 23 or 25 hours long (23.5 or 24.5 on Lord Howe), so
   * midnight plus 86,400 s lands an hour short of the next midnight when they go back and an
   * hour into the next day when they go forward. 36 hours after a day's start is always inside
   * the next day, and that day's start is the answer, even where midnight itself is skipped
   * (Santiago, Havana, Beirut). Mirrors DailyManifestStore.startOfNextLocalDay.
   */
  function startOfNextLocalDayMs(dateMs) {
    return startOfLocalDayMs(startOfLocalDayMs(dateMs) + 36 * 3600000);
  }

  /**
   * The key of the local day before the one containing `dateMs`. 12 hours before a day's
   * start is always inside the day before; 24 hours before the day after the clocks go
   * forward is two days back. Mirrors DailyManifestStore.previousLocalDayKey.
   */
  function previousLocalDayKey(dateMs) {
    return localDayKey(startOfLocalDayMs(dateMs) - 12 * 3600000);
  }

  /** Seconds in the local day containing `sec`: 86,400 except on the days the clocks change. */
  function localDayLengthSec(sec) {
    const start = startOfLocalDayMs(sec * 1000);
    return (startOfNextLocalDayMs(start) - start) / 1000;
  }

  function localDayNumber(dateMs) {
    return Math.floor(startOfLocalDayMs(dateMs) / 86400000);
  }

  /**
   * How long the schedule gives a programme, in seconds: the file's real runtime rounded up to a whole second, so the slot and the
   * file end together and nothing is cut at a boundary (#315). The servers floor a runtime to whole minutes (`duration`), which
   * left a file 0 to 59 s past its slot. An item with no real runtime (a library saved before one was kept), or one that
   * disagrees with `duration` by a minute or more (a bad value), gets `duration` minutes, as every build before did. Mirrors
   * PlexMediaItem.slotSeconds. `exactDurationSeconds` is the Plex duration in ms / 1000, or Jellyfin and Emby RunTimeTicks / 1e7.
   */
  function slotSeconds(item) {
    const minutes = ((item && item.duration) || 0) * 60;
    const exact = item ? item.exactDurationSeconds : undefined;
    if (typeof exact === 'number' && Number.isFinite(exact) && exact >= 1 && Math.abs(exact - minutes) < 61) {
      return Math.ceil(exact);
    }
    return minutes;
  }

  // The keys of the pool, and how many of its items carry a usable runtime: a day packed while a library had no runtimes
  // (a saved one, before the rescan behind the guide) is packed again once they arrive, not kept until midnight.
  // With titles from one server the keys are the bare ratingKeys, as they were before the server was part of a title's id, so a day
  // stored then is kept.
  function poolFingerprint(pool) {
    const severalServers = new Set(pool.map(i => i.serverID || '')).size > 1;
    const keys = pool.map(severalServers ? itemID : i => i.ratingKey).sort().join(',');
    let h = 0;
    for (let i = 0; i < keys.length; i++) {
      h = ((h << 5) - h + keys.charCodeAt(i)) | 0;
    }
    const withRuntime = pool.reduce((n, i) => n + (slotSeconds(i) !== (i.duration || 0) * 60 || Number.isFinite(i.exactDurationSeconds) ? 1 : 0), 0);
    return `${h}r${withRuntime}${episodeOrderSuffix()}${schedulingSwitchesSuffix()}`;
  }

  /**
   * A stored day's blocks under the ids of today's pool: one stored before the server was part of a title's id has bare ratingKeys.
   * Where two servers share one, it is the title that aired under it then, the later in the pool.
   */
  function withItemIDs(blocks, pool) {
    const ids = new Map(pool.map(i => [i.ratingKey, itemID(i)]));
    return blocks.map(b => (ids.has(b.ratingKey) ? { ...b, ratingKey: ids.get(b.ratingKey) } : b));
  }

  function storageKey(serverKey, channelId, dayKey) {
    return `${MANIFEST_PREFIX}${serverKey}_${channelId}_${dayKey}`;
  }

  function loadManifest(serverKey, channelId, dayKey, poolFP) {
    try {
      const raw = localStorage.getItem(storageKey(serverKey, channelId, dayKey));
      if (!raw) return null;
      const manifest = JSON.parse(raw);
      if (manifest.schemaVersion !== SCHEMA_VERSION || manifest.poolFingerprint !== poolFP) return null;
      return manifest;
    } catch {
      return null;
    }
  }

  function saveManifest(serverKey, manifest) {
    try {
      localStorage.setItem(
        storageKey(serverKey, manifest.channelId, manifest.dayKey),
        JSON.stringify(manifest)
      );
    } catch { /* quota */ }
  }

  // ── Across channels: one title on one channel at a time ─────────────────
  // Mirrors DailyManifestScheduler's lineup packing and ScheduleOccupancy.

  /**
   * What the other channels have on, by title: key -> [{ ch, s, e, gated }]. `overlap` is
   * the seconds of [s, e) that some other channel already airs the title for. A time-gated
   * channel asks with `skipGated`: it gives way to the rest of the lineup, never to another
   * time-gated one, so its day can't depend on the hour that one was first built. Mirrors
   * ScheduleOccupancy.
   */
  function makeOccupancy() {
    const byKey = new Map();
    return {
      add(channelId, ratingKey, s, e, gated) {
        if (!(e > s)) return;
        let list = byKey.get(ratingKey);
        if (!list) { list = []; byKey.set(ratingKey, list); }
        list.push({ ch: channelId, s, e, gated: Boolean(gated) });
      },
      overlap(ratingKey, s, e, channelId, skipGated) {
        const list = byKey.get(ratingKey);
        if (!list) return 0;
        let sec = 0;
        for (const x of list) {
          if (x.ch === channelId || (skipGated && x.gated)) continue;
          const lo = Math.max(s, x.s), hi = Math.min(e, x.e);
          if (hi > lo) sec += hi - lo;
        }
        return sec;
      },
    };
  }

  /** The story and part of a multi-part film ("... Part 2"), or null. Same test as groupSequelParts. */
  function sequelMark(item) {
    if (!item || item.type !== 'movie') return null;
    const match = SEQUEL_MARKER.exec(item.title || '');
    if (!match) return null;
    const ordinal = parseInt(match[2], 10);
    if (!Number.isFinite(ordinal)) return null;
    const base = match[1].toLowerCase().trim();
    return base ? { base, ordinal } : null;
  }

  /** A later part may not jump ahead of an earlier part of the same story still waiting before it. */
  function waitsForEarlierPart(queue, i) {
    const mark = sequelMark(queue[i]);
    if (!mark) return false;
    for (let k = 0; k < i; k++) {
      const other = sequelMark(queue[k]);
      if (other && other.base === mark.base && other.ordinal < mark.ordinal) return true;
    }
    return false;
  }

  /**
   * Which of the first LOOKAHEAD programmes in `queue` airs at `t`: the first one no other
   * channel has on during its slot; failing that, -1 when `mustFit` (the caller has
   * something else to try), else the one that overlaps least (the earliest of those).
   * `playSec(i)` is how long candidate i would run from `t`. `avoidKey` (the title that just
   * played here) is passed over while there is anything else, and a later part of a story
   * never goes ahead of an earlier one waiting before it. With no occupancy, or nothing on
   * elsewhere, this is always 0: the channel's own order. Mirrors
   * DailyManifestScheduler.pickCandidate.
   * SAME-DAY RULE (I-158): with `dayRange` ([startSec, endSec] of the local day), a film that is on another channel some time that
   * day does not count as free: the first of the window free of both goes; failing that (and not `mustFit`) the one with the
   * least overlap in this slot, then the least on the day, the earliest of those. Only a film-only channel (isFilmOnlyPool) has a
   * `dayRange`; episodes never wait for it. The score is the slot's overlap seconds * 1000000 plus the day's overlap seconds capped
   * at 999999 (64 bits). With `dueOf` (a channel the rotation applies to, L of 2 or more, and only while the same-day rule is on:
   * `dueOf` is made from `dayRange`) the window skips a film that is due 2 or more days on, the first of the queue excepted, and
   * when nothing in it is free the least overlap airs (`mustFit` is not asked for: the filler loop would leave the rotation).
   * With the rotation on and the same-day rule off there is no `dueOf`, so no cap on the window, and the filler loop can still take over.
   */
  function pickCandidate(queue, t, playSec, occupancy, channelId, avoidKey, mustFit, skipGated, keepShowOrder = false, avoidShow = null, dayRange = null, dueOf = null) {
    const n = Math.min(LOOKAHEAD, queue.length);
    let best = -1;
    let bestOverlap = Infinity;
    for (let i = 0; i < n; i++) {
      const item = queue[i];
      if (n > 1 && avoidKey != null && itemID(item) === avoidKey) continue;
      if (i > 0 && waitsForEarlierPart(queue, i)) continue;
      // SAME-DAY RULE on a rotating channel: the window never reaches a film whose slice is after tomorrow's (due 2 or more). Reaching
      // for a film not on another channel today wore the rotation down on the channels packed last.
      if (dueOf && i > 0 && dueOf(item) > 1) continue;
      // CLASSIC RERUNS (I-103): an episode never goes ahead of an earlier one of its show waiting before it.
      if (keepShowOrder && i > 0 && item.type === 'episode') {
        const show = showIdentity(item);
        let earlier = false;
        for (let k = 0; k < i; k++) if (queue[k].type === 'episode' && showIdentity(queue[k]) === show) { earlier = true; break; }
        if (earlier) continue;
      }
      // The show that just had its turn is passed over; the caller asks again without it when nothing else fits.
      if (avoidShow != null && item.type === 'episode' && showIdentity(item) === avoidShow) continue;
      const ov = occupancy ? occupancy.overlap(itemID(item), t, t + playSec(i), channelId, skipGated) : 0;
      // SAME-DAY RULE: a film that is on another channel some time today counts as overlapping too, but less than any overlap in
      // this slot (a slot's seconds weigh 1000000 each; the day's are capped under one of them).
      let cov = ov * 1000000;
      if (dayRange && item.type !== 'episode') cov += Math.min(999999, occupancy.overlap(itemID(item), dayRange[0], dayRange[1], channelId, skipGated));
      if (cov === 0) return i;
      if (cov < bestOverlap) { bestOverlap = cov; best = i; }
    }
    // A rotating channel does not hand over to the filler loop (which holds the whole pool and ignores the slices): of the window's
    // films it takes the one that overlaps least.
    if (mustFit && !dueOf) return -1;
    return best >= 0 ? best : 0;
  }

  function packDay(pool, dayStartSec, dayNumber, channelId, yesterdayAired, isPremiereChannel, yesterdayLastRatingKey, occupancy, gated, runsOverUntilSec) {
    // As long as the local day, so a 25-hour day has no empty last hour and a 23-hour day
    // doesn't run an hour into tomorrow. Same end as DailyManifestScheduler.blocks passes in.
    const dayEndSec = dayStartSec + localDayLengthSec(dayStartSec);
    const totalPoolSec = pool.reduce((s, i) => s + (i.duration || 0) * 60, 0);
    if (totalPoolSec <= 0) return [];

    const unplayed = pool.filter(i => !yesterdayAired.has(itemID(i)));
    // Interleave for variety, then slot this week's additions at the prime-time
    // anchor so they air while people are watching, then reunite multi-part
    // stories — in that order, so a just-added Part 1 drags its Part 2 with it.
    // Same nesting as DailyManifestScheduler.packDay.
    // Premiere promotion is per-channel on purpose: promoting a new arrival on
    // every channel that carries it made one film premiere on five channels at
    // the same moment. Mirrors DailyManifestScheduler.packDay.
    // EPISODE ORDER (I-103), read once so one day is one order. Mirrors DailyManifestScheduler.packDay.
    const order = episodeOrder;
    const classic = order === 'classic';
    const follows = classic ? seriesNext(pool) : new Map();
    const byKey = new Map(pool.map((i) => [itemID(i), i]));
    const blocks = [];
    // SAME-DAY RULE (I-158): only on a film-only channel (isFilmOnlyPool, short pools too). A channel that mixes films and shows, or
    // is all shows, is packed by the same rules as before the rule (its days can still shift, because the film channels earlier in
    // the lineup air different films at different times).
    const dayRange = sameDayRule && occupancy && isFilmOnlyPool(pool) ? [dayStartSec, dayEndSec] : null;
    // FILM ROTATION: the day the slices are counted from is the local calendar date (rotationDayNumber), not `dayNumber`, which the
    // daily shuffle's seeds keep using as they were.
    const rotationDay = rotationDayNumber(dayStartSec);
    // The look-ahead cap at tomorrow's slice (dueOf) exists only while the same-day rule is on: with the rotation on and the rule off
    // there is no cap, and the filler loop can still take over from a rotating channel.
    const dueOf = dayRange ? rotationDue(pool, channelId, rotationDay) : null;
    // What airs next from `queue`. Under 'classic' the second of a pair airs straight after the first, wherever a
    // programme picked ahead of the pair left it in the queue and whatever another channel has on; and once a show
    // has had its turn, another title goes next while one is waiting that fits. Mirrors packDay's pickNext.
    const pickNext = (queue, pairs, t, avoidKey, mustFit) => {
      const lastKey = blocks.length ? blocks[blocks.length - 1].ratingKey : null;
      const last = lastKey == null ? null : byKey.get(lastKey);
      const playFor = (i) => slotSeconds(queue[i]);
      if (classic && last && pairs.has(lastKey)) {
        const second = pairs.get(lastKey);
        const n = Math.min(LOOKAHEAD, queue.length);
        for (let j = 0; j < n; j++) if (itemID(queue[j]) === second) return j;
      }
      if (classic && last && last.type === 'episode') {
        const other = pickCandidate(queue, t, playFor, occupancy, channelId, avoidKey, true, gated, true, showIdentity(last), dayRange, dueOf);
        if (other >= 0) return other;
      }
      return pickCandidate(queue, t, playFor, occupancy, channelId, avoidKey, mustFit, gated, classic, null, dayRange, dueOf);
    };
    // FILM ROTATION (I-158): a film-only channel's day starts with today's slice of its films; premiere promotion and sequel
    // grouping then work on that order, as they did on the interleaved one.
    const interleaved = rotateFilms(interleaveByShow(unplayed, channelId, dayNumber, order, follows), pool, channelId, rotationDay);
    const promoted = isPremiereChannel
      ? promoteRecentlyAdded(interleaved, dayStartSec, channelId)
      : interleaved;
    const unplayedOrdered = groupSequelParts(promoted);

    // Cross-day seam: this function only sees one day at a time, so without this
    // guard whatever leads off today has no idea it might be the exact title that
    // finished seconds before midnight.
    if (yesterdayLastRatingKey && unplayedOrdered.length > 1 &&
        itemID(unplayedOrdered[0]) === yesterdayLastRatingKey) {
      unplayedOrdered.push(unplayedOrdered.shift());
    }
    const primaryPairs = classic ? pairsIn(unplayedOrdered, follows) : new Map();
    // The day starts when the programme running over midnight from yesterday ends: it plays to its own end (#315), so nothing of
    // today's may be on air under it. Missing, or before midnight, is the start of the day. Mirrors packDay's runsOverUntil.
    let t = Math.max(dayStartSec, runsOverUntilSec || dayStartSec);

    // In the channel's order, except that a programme another channel has on in the same
    // slot waits for a later one (pickCandidate). It stays in the queue, so it still airs
    // today if the day has room, and counts as unplayed tomorrow if not. When nothing
    // waiting fits, the day goes on with the filler loop below, which holds the whole pool.
    const queue = unplayedOrdered.filter((item) => (item.duration || 0) > 0);
    while (queue.length && t < dayEndSec) {
      const j = pickNext(queue, primaryPairs, t, null, true);
      if (j < 0) break;
      const item = queue.splice(j, 1)[0];
      const dur = slotSeconds(item);
      blocks.push({ ratingKey: itemID(item), startSec: t, endSec: t + dur });
      t += dur;
    }

    if (t < dayEndSec) {
      // Filler loop: no premiere promotion on tvOS either — sequels only.
      const orderedFull = groupSequelParts(interleaveByShow(pool, channelId, dayNumber + 1, order, follows));
      const goldenShift = Math.floor(totalPoolSec * 0.6180339887);
      const offsetSec = (dayNumber * goldenShift) % totalPoolSec;

      // The cycle's start is found in minutes, as before (and as the Apple TV does): it only picks where the loop begins.
      let elapsed = 0;
      let cycleIndex = 0;
      for (let i = 0; i < orderedFull.length; i++) {
        const d = (orderedFull[i].duration || 0) * 60;
        if (elapsed + d > offsetSec) {
          cycleIndex = i;
          break;
        }
        elapsed += d;
      }

      // Wraparound seam: the cycle can land on the very item that just played.
      if (orderedFull.length > 1) {
        const lastPlayed = blocks.length ? blocks[blocks.length - 1].ratingKey : yesterdayLastRatingKey;
        if (lastPlayed && itemID(orderedFull[cycleIndex]) === lastPlayed) {
          cycleIndex = (cycleIndex + 1) % orderedFull.length;
        }
      }

      // The loop as a queue from the cycle's start: what airs goes to the back, so with
      // nothing on elsewhere this is the cycle in order. Every programme airs whole, from its start to its own end,
      // including the one that runs past midnight and the first of the day (#315): the day's cut and a part-way start
      // were cut files short.
      const loop = orderedFull.slice(cycleIndex).concat(orderedFull.slice(0, cycleIndex))
        .filter((item) => (item.duration || 0) > 0);
      const loopPairs = classic ? pairsIn(loop, follows) : new Map();
      while (t < dayEndSec && loop.length) {
        const playFor = (i) => slotSeconds(loop[i]);
        const lastKey = blocks.length ? blocks[blocks.length - 1].ratingKey : yesterdayLastRatingKey;
        const j = pickNext(loop, loopPairs, t, lastKey, false);
        const playSec = playFor(j);
        const item = loop.splice(j, 1)[0];
        loop.push(item);
        blocks.push({ ratingKey: itemID(item), startSec: t, endSec: t + playSec });
        t += playSec;
      }
    }

    return blocks;
  }

  /**
   * Packs one local day for the lineup's channels whose day isn't stored yet, together, so
   * no title is on two of them at once. Channels pack in priority order (lineupPriority):
   * each one's day is its own running order (packDay) except where a programme is already on
   * another channel in that slot. Days already stored, and the programmes that run over
   * from the day before, are fixed: what airs now never moves because another channel's
   * pool changed. Writes every day it packs. Mirrors DailyManifestScheduler.packLineupDay.
   *
   * `entries`: [{ channel, pool }] with pools already valid (duration > 0, non-empty).
   * `extra`: one more { channel, pool } that is not in the guide, packed after the lineup
   * against it and seen by nothing, or null. Returns channel id -> its day's blocks, stored
   * or packed now.
   */
  function packLineupDay(entries, extra, atMs, serverKey) {
    const dayStartSec = Math.floor(startOfLocalDayMs(atMs) / 1000);
    const dayKey = localDayKey(atMs);
    const dayNumber = localDayNumber(atMs);
    const yesterdayKey = previousLocalDayKey(atMs);
    // The day, and which channels the guide holds: a channel switched on or off (a package,
    // a franchise, any path that flips `enabled`) changes the key, so the memo can't outlive
    // the lineup it was made from.
    const memoKey = `${serverKey}|${dayKey}|${entries.map((e) => e.channel.id).sort((a, b) => a - b).join(',')}`;
    // A channel off the guide, when the lineup's day is already known: pack it against that
    // and nothing else. The page builds every channel, enabled or not, and reading the
    // lineup's stored days again for each one cost ten times the whole lineup's pack.
    if (extra && occupancyMemo && occupancyMemo.key === memoKey && occupancyMemo.generation === lineupGeneration) {
      const prev = withItemIDs(storedBlocks(serverKey, extra.channel.id, yesterdayKey), extra.pool);
      const packed = packDay(extra.pool, dayStartSec, dayNumber, extra.channel.id, new Set(prev.map((b) => b.ratingKey)),
                             Boolean(extra.channel.isPremiereChannel), prev.length ? prev[prev.length - 1].ratingKey : null,
                             occupancyMemo.occupancy, isGated(extra.channel), lastEnd(prev));
      saveManifest(serverKey, { schemaVersion: SCHEMA_VERSION, channelId: extra.channel.id, dayKey,
        poolFingerprint: poolFingerprint(extra.pool), blocks: packed });
      return new Map([[extra.channel.id, packed]]);
    }
    const occupancy = makeOccupancy();
    const toPack = [];
    const packedBy = new Map();
    const all = sortByLineupPriority(entries);
    if (extra) all.push(extra);
    const yesterday = new Map();
    for (const entry of all) {
      const id = entry.channel.id;
      const prev = withItemIDs(storedBlocks(serverKey, id, yesterdayKey), entry.pool);
      yesterday.set(id, prev);
      // What runs past midnight from yesterday is on air today too (the guide's channels'
      // only: one off the guide is seen by nothing).
      if (entry !== extra) for (const b of prev) if (b.endSec > dayStartSec) occupancy.add(id, b.ratingKey, b.startSec, b.endSec, isGated(entry.channel));
    }
    for (const entry of all) {
      const fp = poolFingerprint(entry.pool);
      const cached = loadManifest(serverKey, entry.channel.id, dayKey, fp);
      if (cached) {
        const blocks = withItemIDs(cached.blocks, entry.pool);
        if (entry !== extra) for (const b of blocks) occupancy.add(entry.channel.id, b.ratingKey, b.startSec, b.endSec, isGated(entry.channel));
        packedBy.set(entry.channel.id, blocks);
      } else {
        toPack.push({ entry, fp });
      }
    }
    for (const { entry, fp } of toPack) {
      const { channel, pool } = entry;
      const prev = yesterday.get(channel.id);
      const aired = new Set(prev.map((b) => b.ratingKey));
      const last = prev.length ? prev[prev.length - 1].ratingKey : null;
      const packed = packDay(pool, dayStartSec, dayNumber, channel.id, aired,
                             Boolean(channel.isPremiereChannel), last, occupancy, isGated(channel), lastEnd(prev));
      saveManifest(serverKey, { schemaVersion: SCHEMA_VERSION, channelId: channel.id, dayKey, poolFingerprint: fp, blocks: packed });
      packedBy.set(channel.id, packed);
      if (entry !== extra) {
        for (const b of packed) occupancy.add(channel.id, b.ratingKey, b.startSec, b.endSec, isGated(channel));
        lineupGeneration += 1;
      }
    }
    // Everything the guide's channels air this day, for the next channel off the guide. The
    // memo goes stale the moment one of them is packed again (lineupGeneration).
    occupancyMemo = { key: memoKey, generation: lineupGeneration, occupancy };
    return packedBy;
  }

  /** When the last of a stored day's blocks ends (the programme that runs over midnight ends here), or 0 for a day with none. */
  function lastEnd(blocks) {
    let end = 0;
    for (const b of blocks) if (b.endSec > end) end = b.endSec;
    return end;
  }

  // The lineup's day as packLineupDay last saw it, for channels off the guide only.
  let occupancyMemo = null;
  let lineupGeneration = 0;

  /**
   * The order channels claim programmes in: channels whose pool changes with the hour
   * (timeRestrictions) last, so the others' days never depend on when a device first built
   * them; then by channel id, so the lowest keeps a title, as resolveConflicts does. Stable.
   * Mirrors DailyManifestScheduler.lineupPriority.
   */
  function sortByLineupPriority(entries) {
    const rank = (e) => (isGated(e.channel) ? 1 : 0);
    return entries.slice().sort((a, b) => (rank(a) - rank(b)) || (a.channel.id - b.channel.id));
  }

  /** A channel whose pool changes with the hour (timeRestrictions). Mirrors Channel.timeRestrictions != nil. */
  function isGated(channel) {
    return Boolean(channel && channel.timeRestrictions);
  }

  /** The stored day's blocks, whatever version stored them ([] if none). */
  function storedBlocks(serverKey, channelId, dayKey) {
    try {
      const raw = localStorage.getItem(storageKey(serverKey, channelId, dayKey));
      if (!raw) return [];
      return JSON.parse(raw).blocks || [];
    } catch {
      return [];
    }
  }

  // The guide's channels with the pools they air from, for packing a day across them:
  // a function returning [{ channel, pool }], or an array. Unset, a channel packs alone.
  let lineupSource = null;

  /** Registers the guide's lineup ({ channel, pool } pairs, or a function returning them). */
  function setLineup(source) {
    lineupSource = source || null;
    occupancyMemo = null;
  }

  function currentLineup() {
    const raw = typeof lineupSource === 'function' ? lineupSource() : lineupSource;
    const seen = new Set();
    const out = [];
    for (const entry of raw || []) {
      if (!entry || !entry.channel || seen.has(entry.channel.id)) continue;
      seen.add(entry.channel.id);
      const pool = (entry.pool || []).filter((i) => i && (i.duration || 0) > 0);
      if (pool.length) out.push({ channel: entry.channel, pool });
    }
    return out;
  }

  function resolveBlocks(storedBlocks, pool) {
    const lookup = new Map(pool.map(i => [itemID(i), i]));
    return withItemIDs(storedBlocks, pool)
      .map(b => {
        const item = lookup.get(b.ratingKey);
        if (!item) return null;
        return { item, startSec: b.startSec, endSec: b.endSec };
      })
      .filter(Boolean);
  }

  function getManifestBlocks(channel, pool, atMs, serverKey) {
    const validPool = pool.filter(i => i && (i.duration || 0) > 0);
    if (!validPool.length) return [];

    const dayStartSec = Math.floor(startOfLocalDayMs(atMs) / 1000);
    const dayKey = localDayKey(atMs);
    const poolFP = poolFingerprint(validPool);
    const channelId = channel.id;

    const cached = loadManifest(serverKey, channelId, dayKey, poolFP);
    if (cached) return resolveBlocks(cached.blocks, validPool);

    // Not stored: pack the day for the whole lineup at once. This channel takes its place
    // in the lineup with the pool it was asked with; one the guide doesn't carry packs after
    // the lineup, against it, so it never changes what the guide's channels air.
    const lineup = currentLineup();
    const at = lineup.findIndex((e) => e.channel.id === channelId);
    const self = { channel, pool: validPool };
    if (at >= 0) lineup[at] = self;

    const packed = packLineupDay(lineup, at >= 0 ? null : self, atMs, serverKey).get(channelId);
    return resolveBlocks(packed || [], validPool);
  }

  // ── What airs: the guide's schedule, cross-channel conflicts, the next pick ──
  // Mirrors ChannelScheduleBuilder (Models/ChannelSchedule.swift) and
  // AppState.advanceToNextItem (App/AppState+Playback.swift). The Apple TV is the
  // reference; scripts/schedule-parity-golden.json holds the two to the same answers.

  /** Minutes from a Plex duration in ms, as PlexAPIService does: integer division, truncated. */
  function minutesFromPlexMs(ms) {
    const n = Number(ms) || 0;
    return n > 0 ? Math.floor(n / 60000) : 0;
  }

  /** Minutes from Jellyfin or Emby RunTimeTicks (100 ns), as JellyfinAPIService.minutes(fromTicks:). */
  function minutesFromTicks(ticks) {
    const n = Number(ticks) || 0;
    return n > 0 ? Math.floor(n / 600000000) : 0;
  }

  /** The Plex duration (ms) in seconds, the file's real runtime for the slot (#315), or undefined with none. As PlexAPIService keeps it. */
  function exactSecondsFromPlexMs(ms) {
    const n = Number(ms) || 0;
    return n > 0 ? n / 1000 : undefined;
  }

  /** The Jellyfin or Emby RunTimeTicks (100 ns) in seconds, as JellyfinAPIService.seconds(fromTicks:), or undefined with none. */
  function exactSecondsFromTicks(ticks) {
    const n = Number(ticks) || 0;
    return n > 0 ? n / 10000000 : undefined;
  }

  /**
   * Unix seconds from a Jellyfin or Emby DateCreated, as JellyfinAPIService.unixSeconds(fromISO:).
   * 0 when it doesn't parse: an unreadable date reads as "not recent", never "added now".
   */
  function unixSecondsFromISO(iso) {
    if (!iso) return 0;
    const ms = Date.parse(iso);
    return Number.isNaN(ms) ? 0 : Math.floor(ms / 1000);
  }

  /**
   * Every block of each local day from the day of `fromSec` to the day of `toSec` that
   * overlaps [fromSec, toSec), in start order. Mirrors DailyManifestScheduler.blocksInRange,
   * which builds each day from one hour after its midnight.
   */
  function blocksInRange(channel, pool, fromSec, toSec, serverKey) {
    const result = [];
    // The programme running over midnight from yesterday is on air until it ends, and today's day starts after it (packDay's
    // runsOverUntil): without it the guide would show today's first programme under a file that is still playing its last
    // minutes. Yesterday's stored day only; one that was never packed has no such programme. Mirrors blocksInRange.
    const overRows = storedBlocks(serverKey, channel.id, previousLocalDayKey(fromSec * 1000)).filter((b) => b.endSec > fromSec);
    if (overRows.length) {
      for (const b of resolveBlocks(overRows, pool)) if (b.endSec > fromSec && b.startSec < toSec) result.push(b);
    }
    let cursor = startOfLocalDayMs(fromSec * 1000);
    const endDay = startOfLocalDayMs(toSec * 1000);
    while (cursor <= endDay) {
      for (const b of getManifestBlocks(channel, pool, cursor + 3600000, serverKey)) {
        if (b.endSec > fromSec && b.startSec < toSec) result.push(b);
      }
      // calendar.date(byAdding: .day, value: 1, to: cursor): the same clock time a day on.
      const next = new Date(cursor);
      next.setDate(next.getDate() + 1);
      cursor = next.getTime();
    }
    return result.sort((a, b) => a.startSec - b.startSec);
  }

  /**
   * The guide's view of a channel at `nowSec` (seconds, may be fractional): a 24-hour window
   * from the current half hour, what is on now, what is next and how far in. Mirrors
   * ChannelScheduleBuilder.buildSchedule. Returns null when the channel has nothing.
   */
  function buildSchedule(channel, pool, nowSec, serverKey) {
    const nowUnix = Math.floor(nowSec);
    const windowStart = Math.floor(nowUnix / 1800) * 1800;
    const windowEnd = windowStart + 86400;
    const dayBlocks = blocksInRange(channel, pool, windowStart, windowEnd, serverKey);
    if (!dayBlocks.length) return null;
    const entries = [];
    let nowPlaying = null;
    for (const b of dayBlocks) {
      if (!(b.endSec > windowStart && b.startSec < windowEnd)) continue;
      const isNow = b.startSec <= nowSec && b.endSec > nowSec;
      const entry = { id: `${itemID(b.item)}_${b.startSec}`, item: b.item, startSec: b.startSec, endSec: b.endSec,
        isNowPlaying: isNow, isConflict: false };
      entries.push(entry);
      if (isNow) nowPlaying = entry;
    }
    if (!nowPlaying) nowPlaying = entries.find((e) => e.startSec <= nowSec && e.endSec > nowSec) || null;
    const nowIdx = entries.findIndex((e) => e.isNowPlaying);
    const upNext = nowIdx >= 0 && nowIdx + 1 < entries.length ? entries[nowIdx + 1] : null;
    let progress = 0;
    let elapsedSeconds = 0;
    if (nowPlaying) {
      const elapsed = nowSec - nowPlaying.startSec;
      const dur = nowPlaying.endSec - nowPlaying.startSec;
      progress = dur > 0 ? elapsed / dur : 0;
      elapsedSeconds = Math.max(0, Math.trunc(elapsed));
    }
    return { entries, nowPlaying, upNext, progress, elapsedSeconds };
  }

  /** Mirrors ChannelSchedule.isCurrent: the schedule still describes what is on at `nowSec`. */
  function scheduleIsCurrent(schedule, nowSec) {
    const np = schedule && schedule.nowPlaying;
    return Boolean(np) && np.startSec <= nowSec && nowSec < np.endSec;
  }

  /**
   * Seconds into what is on now, from the clock, capped at the programme's length. Mirrors
   * ChannelSchedule.livePlayback(at:).elapsedSeconds. null when nothing is on.
   */
  function liveElapsedSeconds(schedule, nowSec) {
    const np = schedule && schedule.nowPlaying;
    if (!np) return null;
    const total = Math.max(1, slotSeconds(np.item));
    return Math.max(0, Math.min(total, Math.trunc(nowSec - np.startSec)));
  }

  /**
   * What tuning to a channel plays, and from where. Mirrors AppState.selectChannel: the
   * guide's schedule (`precomputed`, may be null) only while it still describes what is on,
   * otherwise one built now; the offset from the clock. A channel the guide shows giving way
   * to a lower one still plays the title it gave way with, as on the Apple TV, because the
   * schedule shown for it starts in the future. Returns { item, seekSeconds }, or null where
   * the Apple TV would pick at random (no schedule, or nothing on).
   */
  function tuneIn(channel, pool, precomputed, nowSec, serverKey) {
    const usable = precomputed && scheduleIsCurrent(precomputed, nowSec) ? precomputed : null;
    const schedule = usable || buildSchedule(channel, pool, nowSec, serverKey);
    if (!schedule || !schedule.nowPlaying) return null;
    const live = liveElapsedSeconds(schedule, nowSec);
    return { item: schedule.nowPlaying.item, seekSeconds: live == null ? schedule.elapsedSeconds : live };
  }

  /**
   * One title on two channels at once: the lowest channel id keeps it, every other channel
   * shows its next programme as now playing, from its start. One pass, as on the Apple TV:
   * a channel moved on is not checked again. `schedules` is a Map of channel id to the
   * result of buildSchedule; it is changed in place. Mirrors ChannelScheduleBuilder.resolveConflicts.
   */
  function resolveConflicts(schedules) {
    const byItem = new Map();
    for (const [channelId, schedule] of schedules) {
      if (!schedule || !schedule.nowPlaying) continue;
      const key = schedule.nowPlaying.item.ratingKey;
      if (!byItem.has(key)) byItem.set(key, []);
      byItem.get(key).push(channelId);
    }
    for (const ids of byItem.values()) {
      if (ids.length < 2) continue;
      const losers = [...ids].sort((a, b) => a - b).slice(1);
      for (const id of losers) {
        const old = schedules.get(id);
        const entries = old.entries.slice();
        const i = entries.findIndex((e) => e.isNowPlaying);
        if (i >= 0) entries[i] = { ...entries[i], isNowPlaying: false, isConflict: true };
        if (old.upNext) {
          const nowPlaying = { ...old.upNext, isNowPlaying: true, isConflict: false };
          const j = entries.findIndex((e) => e.id === old.upNext.id);
          const upNext = j >= 0 && j + 1 < entries.length ? entries[j + 1] : null;
          schedules.set(id, { entries, nowPlaying, upNext, progress: 0, elapsedSeconds: 0 });
        } else {
          schedules.set(id, { ...old, entries });
        }
      }
    }
    return schedules;
  }

  /**
   * The first other channel (in `channels` order) whose programme now is `item`, or null.
   * `channels` are { channel, pool } pairs. Mirrors ChannelScheduleBuilder.findConflict.
   */
  function findConflict(item, excludingChannelId, channels, nowSec, serverKey) {
    for (const { channel, pool } of channels) {
      if (channel.id === excludingChannelId) continue;
      const schedule = buildSchedule(channel, pool, nowSec, serverKey);
      if (schedule && schedule.nowPlaying && schedule.nowPlaying.item.ratingKey === item.ratingKey) return channel.id;
    }
    return null;
  }

  /**
   * What a channel plays next when its programme ends, and from where. Mirrors
   * AppState.advanceToNextItem: the schedule's programme if it has moved on, otherwise the
   * next one; never the title another channel has on right now (skip one entry); from 0 on
   * a natural end. Returns { item, seekSeconds }, or null where the Apple TV would pick at
   * random (no schedule).
   *
   * `catchUp` (the page passes true; the parity golden does not, because the Apple TV's schedule builder has no player): at a
   * natural end that finds the guide NATURAL_END_CATCH_UP_SECONDS or more into the programme it is about to start, the next
   * programme joins where the clock is instead of at 0 (#315). The next file takes a second or two to load, which the clock
   * keeps counting, so without it the player falls further behind the guide at every boundary. Its opening seconds go, never
   * the end of anything. Mirrors AppState.advanceToNextItem.
   */
  function advancePick(channel, pool, prevRatingKey, nowSec, channels, serverKey, fromNaturalEnd = true, catchUp = false) {
    const schedule = buildSchedule(channel, pool, nowSec, serverKey);
    if (!schedule) return null;
    const moved = (schedule.nowPlaying ? schedule.nowPlaying.item.ratingKey : null) !== (prevRatingKey ?? null);
    let pick = moved
      ? (schedule.nowPlaying ? schedule.nowPlaying.item : null)
      : ((schedule.upNext && schedule.upNext.item) || (schedule.nowPlaying ? schedule.nowPlaying.item : null));
    let seekSeconds = moved && pick && !fromNaturalEnd ? schedule.elapsedSeconds : 0;
    if (catchUp && fromNaturalEnd && moved && pick && schedule.nowPlaying && pick.ratingKey === schedule.nowPlaying.item.ratingKey
        && schedule.elapsedSeconds >= NATURAL_END_CATCH_UP_SECONDS) {
      seekSeconds = schedule.elapsedSeconds;
    }
    if (pick && findConflict(pick, channel.id, channels, nowSec, serverKey) != null) {
      const idx = schedule.entries.findIndex((e) => e.item.ratingKey === pick.ratingKey);
      if (idx >= 0 && idx + 1 < schedule.entries.length) {
        pick = schedule.entries[idx + 1].item;
        seekSeconds = 0;
      }
    }
    return pick ? { item: pick, seekSeconds } : null;
  }

  /**
   * Forgets the stored days of a server. `keepDayKey` (a refresh of the library passes yesterday's) spares one day: the programme
   * running over midnight from yesterday is on air from yesterday's stored day, and a refresh in that window must not blank it
   * (#315). Everything else, today included, is packed again from the new pool.
   */
  function clearManifests(serverKey, { keepDayKey } = {}) {
    try {
      const prefix = `${MANIFEST_PREFIX}${serverKey}_`;
      const toRemove = [];
      for (let i = 0; i < localStorage.length; i++) {
        const key = localStorage.key(i);
        if (key && key.startsWith(prefix) && !(keepDayKey && key.endsWith(`_${keepDayKey}`))) toRemove.push(key);
      }
      toRemove.forEach(k => localStorage.removeItem(k));
      occupancyMemo = null;
      lineupGeneration += 1;
    } catch { /* ignore */ }
  }

  const api = {
    getManifestBlocks,
    setLineup,
    blocksInRange,
    buildSchedule,
    scheduleIsCurrent,
    liveElapsedSeconds,
    tuneIn,
    resolveConflicts,
    findConflict,
    advancePick,
    NATURAL_END_CATCH_UP_SECONDS,
    minutesFromPlexMs,
    minutesFromTicks,
    exactSecondsFromPlexMs,
    exactSecondsFromTicks,
    unixSecondsFromISO,
    clearManifests,
    interleaveByShow,
    pickCandidate,
    seriesNumber,
    inSeriesOrder,
    seriesNext,
    showIdentity,
    withoutSecondCopies,
    setEpisodeOrder,
    getEpisodeOrder,
    setFilmRotation,
    getFilmRotation,
    setSameDayRule,
    getSameDayRule,
    rotationSlices,
    rotationDayNumber,
    rotationDue,
    rotateFilms,
    rotationHashForTest: rotationHash,
    sequelMarkForTest: sequelMark,
    rotationScrambleForTest: rotationScramble,
    promoteRecentlyAdded,
    premiereOffset,
    groupSequelParts,
    packDay,
    slotSeconds,
    localDayNumber,
    localDayKey,
    startOfLocalDayMs,
    startOfNextLocalDayMs,
    previousLocalDayKey,
  };

  global.NostalgexDailyManifest = api;
  // Node (tests/devtools) — the browser keeps loading this as a plain script.
  if (typeof module !== 'undefined' && typeof module.exports !== 'undefined') {
    module.exports = api;
  }
})(typeof window !== 'undefined' ? window : globalThis);
