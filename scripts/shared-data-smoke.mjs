#!/usr/bin/env node
/**
 * The builds stop when the shared config is not really there.
 *
 * public/channels.json, channels-memberships.json and franchises.json are symlinks. Git writes a
 * symlink as a small text file holding its target when a checkout has none (Git for Windows without
 * Developer Mode). The builds used to copy that file and pass, and the tuner had no channels.
 *
 * No browser, no network. Run: `npm run test:shared-data`.
 */
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import { join } from "node:path";
import { checkSharedData, SHARED_DATA } from "./shared-data.mjs";

let passed = 0;
const failures = [];
const check = (label, ok, detail = "") => { if (ok) passed += 1; else failures.push(`${label}${detail ? `: ${detail}` : ""}`); };
const problem = (dir) => { try { checkSharedData(dir); return null; } catch (err) { return String(err.message); } };

const dir = mkdtempSync(join(tmpdir(), "nx-shared-data-"));
const fill = () => { for (const f of SHARED_DATA) writeFileSync(join(dir, f), '{"version":1}'); };
try {
  fill();
  check("real files pass", problem(dir) === null, problem(dir));
  for (const f of SHARED_DATA) {
    fill();
    writeFileSync(join(dir, f), `../${f}`);
    const said = problem(dir);
    check(`${f} as a symlink written out as text is refused, by name, with what to do`, said !== null && said.includes(f) && said.includes("core.symlinks"), said);
  }
} finally {
  rmSync(dir, { recursive: true, force: true });
}
const here = fileURLToPath(new URL("../public", import.meta.url));
check("this checkout's own public/ passes", problem(here) === null, problem(here));

if (failures.length) {
  console.error(`shared data smoke: ${failures.length} failed, ${passed} passed`);
  for (const f of failures) console.error(`  FAIL ${f}`);
  process.exit(1);
}
console.log(`shared data smoke: ${passed} checks passed`);
