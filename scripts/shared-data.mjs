// The shared config the tuner fetches. In public/ these are symlinks to the files at the root.
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

export const SHARED_DATA = ["channels.json", "channels-memberships.json", "franchises.json"];

/**
 * Throws when one of them in `dir` is not JSON. Git writes a symlink as a small text file holding its
 * target when the checkout has no symlinks, and a build that copies that file ships a tuner with no channels.
 */
export function checkSharedData(dir) {
  for (const file of SHARED_DATA) {
    const path = join(dir, file);
    if (!existsSync(path)) continue;   // a missing file is the caller's to judge
    try {
      JSON.parse(readFileSync(path, "utf8"));
    } catch {
      throw new Error(`${path} is not JSON. In public/ it is a symlink, and this checkout may have none: on Windows, `
        + "turn on Developer Mode, run `git config core.symlinks true`, delete the file and run `git checkout -- public`.");
    }
  }
}
