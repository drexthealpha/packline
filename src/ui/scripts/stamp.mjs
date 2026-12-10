// After `vite build`: record which source the files in src/web were built from.
import { writeFileSync } from "node:fs"
import { join } from "node:path"
import { WEB, sourceFiles, sourceHash } from "./sources.mjs"

const stamp = { builtFrom: "src/ui", files: sourceFiles().length, sha256: sourceHash() }
writeFileSync(join(WEB, "build-stamp.json"), JSON.stringify(stamp, null, 2) + "\n")
console.log(`src/web/build-stamp.json: ${stamp.files} source files, ${stamp.sha256.slice(0, 12)}`)
