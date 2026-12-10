// npm run check:build: build into a temporary folder and compare it, file by file, with
// the committed build in src/web. Fails when someone changed src/ui and did not run
// `npm run build`, or edited src/web by hand.
import { execFileSync } from "node:child_process"
import { mkdtempSync, readdirSync, readFileSync, rmSync, statSync } from "node:fs"
import { tmpdir } from "node:os"
import { join, relative } from "node:path"
import { UI, WEB, sourceHash } from "./sources.mjs"

const walk = (d) => readdirSync(d).flatMap((n) => (statSync(join(d, n)).isDirectory() ? walk(join(d, n)) : [join(d, n)]))
const list = (d) => walk(d).map((p) => relative(d, p)).filter((p) => p !== "build-stamp.json").sort()

const out = mkdtempSync(join(tmpdir(), "packline-ui-"))
let bad = []
try {
  execFileSync("npx", ["vite", "build", "--outDir", out, "--emptyOutDir", "--logLevel", "error"], { cwd: UI, stdio: "inherit" })
  const fresh = list(out)
  const committed = list(WEB)
  for (const f of new Set([...fresh, ...committed])) {
    if (!fresh.includes(f)) bad.push(`only in src/web: ${f}`)
    else if (!committed.includes(f)) bad.push(`missing from src/web: ${f}`)
    else if (!readFileSync(join(out, f)).equals(readFileSync(join(WEB, f)))) bad.push(`differs: ${f}`)
  }
  const stamp = JSON.parse(readFileSync(join(WEB, "build-stamp.json"), "utf8"))
  if (stamp.sha256 !== sourceHash()) bad.push("build-stamp.json does not match the source")
} finally {
  rmSync(out, { recursive: true, force: true })
}
if (bad.length) {
  console.error("src/web is out of date with src/ui. Run: cd src/ui && npm run build\n  " + bad.join("\n  "))
  process.exit(1)
}
console.log("src/web matches a fresh build of src/ui")
