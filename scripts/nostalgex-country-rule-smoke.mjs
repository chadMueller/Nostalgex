// The `countries` channel rule against scripts/country-golden.json, the cases every engine runs
// (docs/COUNTRY-RULE.md). Run: node scripts/nostalgex-country-rule-smoke.mjs
import { createRequire } from "node:module";
import { readFileSync } from "node:fs";
import { strictEqual, deepStrictEqual } from "node:assert";

const require = createRequire(import.meta.url);
const F = require("./nostalgex-channel-filter.cjs");
const golden = JSON.parse(readFileSync(new URL("./country-golden.json", import.meta.url), "utf8"));

let n = 0;
const check = (label, fn) => {
  try { fn(); n++; } catch (e) { console.error("FAIL:", label); throw e; }
};

check("the embedded table is the golden table", () => strictEqual(F.countryTable, golden.table));
for (const [raw, code] of Object.entries(golden.names)) {
  check(`name ${JSON.stringify(raw)}`, () => strictEqual(F.countryCode(raw), code));
}
for (const c of golden.cases) {
  const item = { type: c.type, title: "T", genres: ["Drama"], countries: c.server, enrichment: { originCountries: c.tmdbOrigin } };
  check(c.name, () => strictEqual(F.countriesMatch(item, c.rule), c.expect));
  // The same verdict through itemPasses: a channel whose only other rule is the type.
  const channel = { id: 9001, rules: { type: c.type, countries: c.rule } };
  check(c.name + " (itemPasses)", () => strictEqual(!!F.itemPasses(item, channel), c.expect));
}
// The addOns guard: which add-ons an engine merges.
for (const c of golden.addOns) {
  const merged = F.withAddOns({ channels: [], bundles: [], exclusiveRules: [], addOns: [c.addOn] }, c.supported);
  check("addOn: " + c.name, () => strictEqual(merged.channels.some((ch) => ch.id === c.addOn.channels[0].id), c.merged));
}
// A channel without the rule is unchanged.
check("no rule, no gate", () => deepStrictEqual(F.itemPasses({ type: "movie", title: "T", genres: [] }, { id: 1, rules: { type: "movie" } }), { pass: true, via: "rules" }));
console.log(`country rule: ${n} checks passed`);
