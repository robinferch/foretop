// Answers like a Frigate 0.18 server, for trying Foretop without one. Changes are kept in memory for a while and then forgotten.
import { createHmac, timingSafeEqual } from "node:crypto"
import http from "node:http"
import { WebSocketServer } from "ws"
import { routes } from "../lib/routes.js"
import { events, video, birdseye } from "../lib/sockets.js"
import { stateFor } from "../lib/state.js"

const secret = process.env.DEMO_SECRET ?? "local"
const accounts = { reviewer: { password: process.env.DEMO_PASSWORD ?? "demo", role: "admin" }, guest: { password: process.env.DEMO_PASSWORD ?? "demo", role: "viewer" } }
const sign = (user) => createHmac("sha256", secret).update(user).digest("hex")
const same = (a, b) => a.length === b.length && timingSafeEqual(Buffer.from(a), Buffer.from(b))

/** The proxy address wants a header before it lets anyone through, like Cloudflare Access or Authelia would. */
function blocked(request) {
  const host = process.env.DEMO_PROXY_HOST
  if (!host || request.headers.host !== host) return false
  return !same(String(request.headers["x-demo-access"] ?? ""), process.env.DEMO_HEADER ?? "")
}

function user(request) {
  const [, name, signature] = /frigate_token=(\w+)\.(\w+)/.exec(request.headers.cookie ?? "") ?? []
  return name && accounts[name] && same(signature, sign(name)) ? { name, role: accounts[name].role } : null
}

function json(response, status, body, headers = {}) {
  response.writeHead(status, { "content-type": "application/json", "cache-control": "no-store", ...headers })
  response.end(JSON.stringify(body))
}

async function body(request) {
  const parts = []
  let size = 0
  for await (const part of request) {
    size += part.length
    if (size > 5_000_000) throw Object.assign(new Error("Too large"), { status: 413 })
    parts.push(part)
  }
  const text = Buffer.concat(parts).toString()
  if (!text || !/json/.test(request.headers["content-type"] ?? "json")) return text
  try { return JSON.parse(text) } catch { return text }
}

const server = http.createServer(async (request, response) => {
  try {
    const url = new URL(request.url, "http://demo")
    const path = decodeURIComponent(url.pathname)
    if (blocked(request)) {
      response.writeHead(403, { "content-type": "text/html" })
      return response.end("<!doctype html><title>Access denied</title><p>This address only lets requests with the right header through.")
    }
    if (path === "/api/login" && request.method === "POST") {
      const { user: name = "", password = "" } = await body(request)
      const account = accounts[name]
      if (!account || !same(String(password), account.password)) return json(response, 401, { message: "Login failed" })
      return json(response, 200, {}, { "set-cookie": `frigate_token=${name}.${sign(name)}; Path=/; HttpOnly; SameSite=Lax; Max-Age=86400${request.headers.host?.startsWith("127.") ? "" : "; Secure"}` })
    }
    const account = user(request)
    if (!account) return json(response, 401, { message: "Unauthorized" })
    if (path === "/api/logout") return json(response, 200, {}, { "set-cookie": "frigate_token=; Path=/; Max-Age=0" })

    const context = { request, response, url, query: url.searchParams, user: account, state: stateFor(account.name), json: (value, status = 200) => json(response, status, value) }
    for (const [method, pattern, handle, viewersToo] of routes) {
      if (method !== request.method) continue
      const match = pattern.exec(path)
      if (!match) continue
      if (method !== "GET" && account.role !== "admin" && !viewersToo) return json(response, 403, { success: false, message: "Access denied. Admin role required." })
      if (method !== "GET") context.body = await body(request)
      const answer = await handle(context, ...match.slice(1))
      if (response.writableEnded || response.headersSent) return
      if (answer === null) return json(response, 404, { success: false, message: "Not found" })
      return json(response, 200, answer ?? { success: true, message: "Done" })
    }
    json(response, request.method === "GET" ? 404 : 400, { success: false, message: context.state.words(request).refused })
  } catch (error) {
    console.error(error)
    if (!response.headersSent) json(response, error.status ?? 500, { success: false, message: "The demo server had a problem." })
  }
})

const sockets = new WebSocketServer({ noServer: true, maxPayload: 100_000 })
server.on("upgrade", (request, socket, head) => {
  const path = new URL(request.url, "http://demo").pathname
  const account = blocked(request) ? null : user(request)
  if (!account) return socket.end("HTTP/1.1 401 Unauthorized\r\nConnection: close\r\n\r\n")
  const open = path === "/ws" ? events : path === "/live/mse/api/ws" ? video : path === "/live/jsmpeg/birdseye" ? birdseye : null
  if (!open) return socket.end("HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n")
  sockets.handleUpgrade(request, socket, head, (ws) => open(ws, request, stateFor(account.name)))
})

export default server
