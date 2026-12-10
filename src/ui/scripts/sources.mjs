// The files a build is made from, and one hash over them. tests/test_ui.py computes the
// same hash in Python, so a reviewer without Node can still tell the committed build in
// src/web matches the source.
import { createHash } from "node:crypto"
import { readdirSync, readFileSync, statSync } from "node:fs"
import { join, relative, sep } from "node:path"

export const UI = new URL("..", import.meta.url).pathname
export const WEB = join(UI, "..", "web")
const TOP = ["index.html", "package.json", "package-lock.json", "vite.config.ts", "tsconfig.json", "components.json"]

function walk(dir) {
  return readdirSync(dir).flatMap((n) => {
    const p = join(dir, n)
    return statSync(p).isDirectory() ? walk(p) : [p]
  })
}

export function sourceFiles() {
  return [...TOP.map((f) => join(UI, f)), ...walk(join(UI, "src"))]
    .map((p) => relative(UI, p).split(sep).join("/"))
    .sort()
}

export function sourceHash() {
  const h = createHash("sha256")
  for (const f of sourceFiles()) {
    const text = readFileSync(join(UI, f), "utf8").replace(/\r\n/g, "\n")
    h.update(f + "\0" + text + "\0")
  }
  return h.digest("hex")
}
