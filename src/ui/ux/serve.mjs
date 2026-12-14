// A small static server for the UX checks and screenshots: the committed build in
// src/web at /packline/ (as IRIS serves it) and the API answers from fixtures/api.json,
// so nothing needs the SCO container. Assets go out gzipped, as Packline.API sends them.
//   node ux/serve.mjs [port]
import { createServer } from "node:http"
import { readFileSync, existsSync } from "node:fs"
import { gzipSync } from "node:zlib"
import { join, dirname } from "node:path"
import { fileURLToPath } from "node:url"

const HERE = dirname(fileURLToPath(import.meta.url))
export const WEB = join(HERE, "..", "..", "web")
const API = JSON.parse(readFileSync(join(HERE, "fixtures", "api.json"), "utf8")).routes
const TYPES = { js: "text/javascript", css: "text/css", html: "text/html; charset=utf-8", json: "application/json" }

/** keep: remember the issues closed and opened again (Done, Not done, a logged call) and
 * give them that status in later board answers, as SCO does; off, nothing is kept. */
export function serve(port = 0, { keep = false } = {}) {
  const status = new Map()
  const server = createServer((req, res) => {
    const url = new URL(req.url, "http://x")
    let path = url.pathname.replace(/^\/packline\/?/, "")
    if (!url.pathname.startsWith("/packline")) {
      res.writeHead(302, { Location: "/packline/" }).end()
      return
    }
    if (path === "" || path === "index.html" || path.startsWith("assets/")) {
      const file = join(WEB, path || "index.html")
      if (path.includes("..") || !existsSync(file)) return res.writeHead(404).end()
      const body = readFileSync(file)
      const gz = /gzip/.test(req.headers["accept-encoding"] ?? "") && !file.endsWith(".html")
      res.writeHead(200, {
        "Content-Type": TYPES[file.split(".").pop()] ?? "application/octet-stream",
        ...(gz ? { "Content-Encoding": "gzip", Vary: "Accept-Encoding" } : {}),
      })
      return res.end(gz ? gzipSync(body) : body)
    }
    // Writes back to SCO: answered as Packline.API does, nothing is kept.
    if (req.method === "POST") {
      const m = path.match(/^issues\/([^/]+)\/(done|undo)$/) ?? path.match(/^suppliers\/([^/]+)\/(call)$/)
      if (m) {
        const uid = m[2] === "call" ? `DO-2026-12-11-call-${decodeURIComponent(m[1])}` : decodeURIComponent(m[1])
        const answer = () => {
          if (keep) status.set(uid, m[2] === "undo" ? "open" : "closed")
          res.writeHead(200, { "Content-Type": "application/json" })
          res.end(JSON.stringify({ uid, status: m[2] === "undo" ? "open" : "closed", note: m[2] === "call" ? "Call logged by Sam." : "" }))
        }
        // A call takes a moment, as SCO does: long enough for a double click to land twice.
        return m[2] === "call" ? void setTimeout(answer, 300) : answer()
      }
    }
    // Who is signed in: the screens are checked as Sam.
    if (path === "me") return res.writeHead(200, { "Content-Type": "application/json" }).end(JSON.stringify({ user: "sam" }))
    const key = path + url.search
    let body = API[key] ?? API[path]
    if (keep && path === "board" && body && status.size) {
      // The server's own answer for these closed issues when the fixtures hold one
      // (make-fixtures.py: board.calls_logged), else the plain board with their status.
      const closed = [...status].filter(([, v]) => v === "closed").map(([k]) => k).sort().join(",")
      body = structuredClone(API[`board@closed:${closed}`] ?? body)
      for (const a of body.actionItems) if (status.has(a.uid)) a.status = status.get(a.uid)
    }
    res.writeHead(body ? 200 : 404, { "Content-Type": "application/json" })
    res.end(JSON.stringify(body ?? { error: `no fixture for ${key}` }))
  })
  return new Promise((ok) => server.listen(port, "127.0.0.1", () => ok(server)))
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const s = await serve(Number(process.argv[2] ?? 4173))
  console.log(`http://127.0.0.1:${s.address().port}/packline/`)
}
