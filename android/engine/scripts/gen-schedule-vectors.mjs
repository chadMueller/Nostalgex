// The web tuner's schedule engine (scripts/nostalgex-daily-manifest.js) over the Roku port's fixtures
// (roku/tests/gen-vectors.mjs): the day's ordering under each EPISODE ORDER, pickCandidate's two rules,
// whole packed days and the fingerprints. EpisodeOrderVectorTest compares the Kotlin engine with these.
// Run by the engine's `genScheduleVectors` task before its tests. Needs node.
//
// The Roku generator writes all of its vector files, into roku/tests/vectors (git-ignored); this keeps
// only the schedule part, so the two ports are held to one set of answers, never two copies of the fixtures.
import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(here, "../../..");
const out = process.argv[2];
if (!out) throw new Error("usage: gen-schedule-vectors.mjs <out.json>");
execFileSync("node", [resolve(repoRoot, "roku/tests/gen-vectors.mjs")], { cwd: repoRoot, stdio: ["ignore", "ignore", "inherit"] });
const all = JSON.parse(readFileSync(resolve(repoRoot, "roku/tests/vectors/schedule.json"), "utf8"));
const vectors = { fixtures: all.fixtures, order: all.order, packDay: all.packDay, episodeOrder: all.episodeOrder };
mkdirSync(dirname(out), { recursive: true });
writeFileSync(out, JSON.stringify(vectors, null, 1));
console.log(`schedule vectors: ${Object.keys(vectors.episodeOrder.interleave).length} interleaves, ${vectors.episodeOrder.pick.length} picks, ${vectors.episodeOrder.packDay.length} packed days under an order, ${vectors.packDay.length} packed days`);
