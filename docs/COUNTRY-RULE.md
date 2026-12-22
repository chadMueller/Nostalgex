# The `countries` channel rule

A channel rule that keeps a channel to titles from a list of countries, read from each title, never from the
device's location (a viewer in the US with a British library is the case it was asked for). It is what THE TELLY
bundle is built on. The web engine (`scripts/nostalgex-channel-filter.cjs`) is the reference for now; the other
engines port it from this file and the shared cases.

## 1. Shared cases

`scripts/country-golden.json`, run by every engine:

- `table`: the country name table (section 3), to be embedded verbatim.
- `names`: a raw server value and the code it must read as (`null` for unknown).
- `cases`: `type` (`episode` or `movie`), `server` (what the server lists for the title; for an episode, its show's),
  `tmdbOrigin` (enrichment `originCountries`), `rule` (`rules.countries`), `expect`.

Web: `node scripts/nostalgex-country-rule-smoke.mjs` (in `npm test`). Each port runs the same file in its own tests.

## 2. Semantics

`rules.countries` is a list of ISO 3166-1 alpha-2 codes, any case: `["GB", "IE", "AU", "NZ"]`.

- **A gate (AND).** It is checked before every way onto a channel: genres, keywords, title lists, studios, networks
  and the membership manifest. A channel with the rule takes a title only if the title passes the country test and
  whatever else the channel asks. An empty or missing list is no gate.
- **Shows (their episodes).** The countries the server lists for the show. If the server lists none it can read,
  TMDB's `origin_country` from enrichment. Matches when **any** of them is in the list. For shows, the country a
  server lists and TMDB's origin country agree in practice, so either source gives the same answer.
- **Films.** TMDB's `origin_country` from enrichment first; if there is none, the countries the server lists.
  Matches only when **every** one of them is in the list (a name the table cannot read counts as not in the list).
  Why stricter than "any production country": servers list a film's production countries, and a British or New
  Zealand studio is credited on many big US films shot there (The Dark Knight, Barbie, The Lord of the Rings).
  "Any production country" lets those in; "any TMDB origin country" still lets in US-led co-productions. "Every TMDB
  origin country" keeps the list to films like Paddington, the Bond films and Notting Hill.
- **No country anywhere: no match.** A title with no server country and no enrichment never passes a country gate.

## 3. Country names

Plex sends names in `Country` tags ("United Kingdom", "United States of America", "Republic of Korea"). Jellyfin and
Emby send names in `ProductionLocations`. Enrichment `originCountries` holds codes. One table reads them all:

- Source: TMDB `/configuration/countries` (`english_name`), plus aliases ("UK", "Great Britain", "England",
  "Scotland", "Wales", "Northern Ireland" to GB; "United States of America", "USA" to US; "Republic of Ireland" to IE;
  "Republic of Korea" to KR; "Russian Federation" to RU; "Hong Kong" to HK, and a few more).
- Format: `CODE:Name/Other name|CODE:...`. Match lower case, trimmed, runs of spaces collapsed. A bare code ("gb")
  matches its own code.
- Every engine embeds the `table` string from the golden file exactly; the cases check it.

## 4. Getting the country onto an item

- **Plex.** Movies and shows carry `Country` tags in the section listing (`/library/sections/N/all`). The listing
  gives at most two per title (the item's own page has all of them). Episodes carry none: take the show's, the way
  genres and studio are joined through `grandparentRatingKey` today. Nearly every film and show Plex has matched
  carries at least one.
- **Jellyfin and Emby.** `ProductionLocations` goes at the end of the `Fields=` list of the library item request.
  Every engine asks for the same list (the web tuner's `/Items` request, Roku `MediaBrowserLibrary.brs`, Android);
  they change together. On every Roku test run `roku/tests/gen-mediabrowser.mjs` builds
  `roku/tests/vectors/mediabrowser.json` from the web loader (not kept in git), and `MediaBrowserTests.brs` checks
  the Roku reader's items, `countries` included, against it. Episodes take their series'
  `ProductionLocations`. Not yet checked against a real Jellyfin or Emby library: the form of the value (names, as
  Jellyfin's TMDB provider writes them) comes from their source code.
- **The item field.** `item.countries`: the raw names in server order. Codes are worked out when the rule runs.

## 5. Enrichment (TMDB fallback)

The shared Supabase table `media_enrichments` already has `origin_countries text[]` (and `original_language text`),
both nullable, no check constraint. Most rows already have `origin_countries`; rows written before it was kept do not.

- Value: TMDB `origin_country` as upper case codes in TMDB's order; for a film with no `origin_country`, its
  `production_countries` codes. Write `[]` when TMDB has none, so the row is not fetched again for it.
- Writing it back is fine on every platform. One batch must not mix rows with and without the key (PostgREST refuses
  it, PGRST102): send rows grouped by the keys they carry, or always send the key.
- **Refresh for missing countries: yes, narrowly.** A row whose `origin_countries` is missing (null) is fetched again
  from TMDB, but only while a channel with a `countries` rule is in the viewer's guide, and through the normal
  enrichment queue at its normal pace. Without such a channel nothing changes. Shows mostly do not need it (the server
  country comes first); films do, because TMDB's origin comes first for them.
- **Known gap.** Not every engine has the refresh. One without it leaves a null row as it is, so a film on such a
  row falls back to the server's countries (the rule's own fallback) until something else refetches the row.

## 6. The live channels.json guard

Released apps fetch `https://www.nostalgex.app/channels.json`. A build that does not know `countries` drops the key
and the channel's other rules still run, so BRITCOM would fill with every comedy show (proven per platform, see the
dev log). Channels that need a new rule key therefore go in a top-level `addOns` list, which a build reads only when
it knows every key the add-on names:

```json
"addOns": [
  {
    "id": "the-telly",
    "requires": ["countries"],
    "bundles": [ { "id": "telly", "name": "THE TELLY", "description": "...", "channelIDs": [426, 427] } ],
    "channels": [ { "id": 426, "number": 140, "name": "BRITCOM", "...": "...", "rules": { "countries": ["GB"] } } ]
  }
]
```

- `requires`: rule keys. An engine merges the add-on (its `channels` after the file's channels, its `bundles` after
  the file's bundles, its optional `exclusiveRules` after the file's) only if every key in `requires` is one it
  implements. Otherwise it skips the whole add-on. An add-on whose `requires` is missing, not a list or empty is
  skipped too: every add-on must say what it needs. Each engine keeps its own list (web: `ADD_ON_KEYS` in
  `nostalgex-channel-filter.cjs`).
- Old builds ignore the unknown top-level key, so `formatVersion` stays 1 and they keep taking every other live
  update. An add-on channel's id and number are unique across the whole file, add-ons included.
- `scripts/channels-json-check.mjs` checks add-ons like the main lists, and lets an add-on channel use a rule key the
  Roku or Android filter does not know yet only if that key is in its `requires`.
- When every platform in the stores reads a key, its add-on can be folded into the main lists.
