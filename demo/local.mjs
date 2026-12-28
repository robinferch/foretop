// `npm start`: the demo on this computer, at http://127.0.0.1:15200. Sign in as reviewer / demo.
import { createReadStream, existsSync, statSync } from "node:fs"
import http from "node:http"
import { extname, join, normalize } from "node:path"
import app from "./api/server.js"
import { cameras, staged } from "./lib/world.js"

const types = { ".mp4": "video/mp4", ".jpg": "image/jpeg", ".webp": "image/webp", ".gif": "image/gif", ".html": "text/html" }
const server = http.createServer((request, response) => {
  const url = new URL(request.url, "http://local")
  if (url.pathname === "/stage") {
    // /stage?path=0&garden=-60 lets the courier arrive now and the cat a minute ago. "clear" forgets earlier ones.
    if (url.searchParams.has("clear")) staged.length = 0
    for (const [camera, offset] of url.searchParams) if (cameras.includes(camera)) staged.push({ camera, start: Math.floor(Date.now() / 1000) + +offset })
    return response.end(JSON.stringify(staged.map(({ camera, start }) => `${start.toFixed(6)}-${camera}`)))
  }
  const path = join("public", normalize(url.pathname))
  if (!path.startsWith("public/media/") || !existsSync(path)) return app.emit("request", request, response)
  const { size } = statSync(path), type = types[extname(path)] ?? "application/octet-stream"
  const [, from, to] = /bytes=(\d+)-(\d*)/.exec(request.headers.range ?? "") ?? []
  if (!from) { response.writeHead(200, { "content-type": type, "content-length": size, "accept-ranges": "bytes" }); return createReadStream(path).pipe(response) }
  const end = Math.min(to ? +to : size - 1, size - 1)
  response.writeHead(206, { "content-type": type, "content-range": `bytes ${from}-${end}/${size}`, "content-length": end - from + 1, "accept-ranges": "bytes" })
  createReadStream(path, { start: +from, end }).pipe(response)
})
server.on("upgrade", (...upgrade) => app.emit("upgrade", ...upgrade))
const port = +(process.env.PORT ?? 15200)
server.listen(port, "127.0.0.1", () => console.log(`http://127.0.0.1:${port}`))
