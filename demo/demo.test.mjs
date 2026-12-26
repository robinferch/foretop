// Needs `npm start` running, or DEMO_URL, DEMO_USER and DEMO_PASSWORD for a deployed demo.
import assert from "node:assert/strict"
import { test } from "node:test"
import WebSocket from "ws"

const base = process.env.DEMO_URL ?? "http://127.0.0.1:15200", now = Date.now() / 1000
const signIn = await fetch(`${base}/api/login`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ user: "reviewer", password: process.env.DEMO_PASSWORD ?? "demo" }) })
const cookie = signIn.headers.get("set-cookie")?.split(";")[0]
const get = (path, headers = {}) => fetch(base + path, { headers: { cookie, ...headers } })
const send = (method, path, body) => fetch(base + path, { method, headers: { cookie, "content-type": "application/json" }, body: JSON.stringify(body) })

test("signs in, and only with the right password", async () => {
  assert.equal(signIn.status, 200)
  assert.equal((await fetch(`${base}/api/config`)).status, 401)
  assert.equal((await fetch(`${base}/api/login`, { method: "POST", headers: { "content-type": "application/json" }, body: '{"user":"reviewer","password":"no"}' })).status, 401)
})

test("answers everything the app asks when it opens", async () => {
  const paths = ["version", "profile", "config", "config/schema.json", "config/raw", "config/raw_paths", "stats", "stats/history", "events?limit=5", "events/explore?limit=12", "events/search?query=cat", "review", "review/summary?timezone=Europe/Berlin",
    `review/activity/motion?after=${now - 7200}&before=${now}&scale=30`, `door/recordings?after=${now - 600}&before=${now}`, "recordings/summary?timezone=Europe/Berlin", `recordings/unavailable?after=${now - 900000}&before=${now}`, "recordings/storage",
    `preview/door/start/${now - 86400}/end/${now}`, `preview/door/start/${now - 600}/end/${now}/frames`, "exports", "cases", "jobs/export", "users", "faces", "profiles", "labels", "sub_labels", "audio_labels", "recognized_license_plates", "logs/frigate", "ffprobe?paths=camera:door", "keyframe_analysis?camera=door", "debug_replay/status", "vlm/monitor", "triggers/status/door", "door/ptz/info", "classification/attributes"]
  for (const path of paths) assert.equal((await get(`/api/${path}`)).status, 200, path)
})

test("has pictures and clips for what it lists", async () => {
  const [event] = await (await get("/api/events?limit=1&in_progress=0")).json(), [item] = await (await get("/api/review?limit=1")).json(), exports = await (await get("/api/exports")).json()
  const paths = [`/api/events/${event.id}/thumbnail.webp`, `/api/events/${event.id}/snapshot.jpg?bbox=1`, `/api/events/${event.id}/snapshot-clean.webp`, `/api/events/${event.id}/clip.mp4`, item.thumb_path.replace("/media/frigate", ""), `/api/review/${item.id}/preview?format=gif`, "/api/door/latest.jpg", "/api/pool/latest.webp", `/api/garden/recordings/${now - 90}/snapshot.jpg`, ...exports.flatMap((e) => [e.video_path.replace("/media/frigate", ""), e.thumb_path.replace("/media/frigate", "")])]
  for (const path of paths) {
    const answer = await get(path)
    assert.equal(answer.status, 200, path)
    assert.match(answer.headers.get("content-type"), /image|video/, path)
    await answer.arrayBuffer()
  }
})

test("plays an hour without gaps", async () => {
  const start = Math.floor(now / 3600) * 3600 - 3600, end = start + 3600
  const segments = await (await get(`/api/path/recordings?after=${start}&before=${end}`)).json()
  const text = await (await get(`/vod/path/start/${start}.0/end/${end}.0/index.m3u8`)).text()
  const length = [...text.matchAll(/#EXTINF:([\d.]+)/g)].reduce((sum, [, n]) => sum + +n, 0)
  assert.equal(length, 3600)
  assert.equal(segments.reduce((sum, s) => sum + s.end_time - s.start_time, 0), 3600)
})

test("speaks two languages", async () => {
  assert.equal((await (await get("/api/config", { "accept-language": "de-DE" })).json()).cameras.door.friendly_name, "Haustür")
  assert.equal((await (await get("/api/config")).json()).cameras.door.friendly_name, "Front Door")
})

test("remembers changes", async () => {
  const [event] = await (await get("/api/events?limit=1&in_progress=0")).json()
  await send("POST", `/api/events/${event.id}/sub_label`, { subLabel: "Tester" })
  assert.equal((await (await get(`/api/events/${event.id}`)).json()).sub_label, "Tester")
  await send("POST", `/api/events/${event.id}/sub_label`, { subLabel: "" })
  await send("PUT", "/api/config/set", { config_data: { cameras: { door: { friendly_name: "Porch" } } } })
  assert.equal((await (await get("/api/config")).json()).cameras.door.friendly_name, "Porch")
  await send("PUT", "/api/config/set", { config_data: { cameras: { door: { friendly_name: "Front Door" } } } })
  assert.equal((await send("PUT", "/api/reindex", {})).status, 400)
})

const listen = (path, first, seconds) => new Promise((resolve, reject) => {
  const socket = new WebSocket(base.replace("http", "ws") + path, { headers: { cookie } }), messages = []
  socket.on("open", () => first && socket.send(first))
  socket.on("message", (data, binary) => messages.push(binary ? data : JSON.parse(data)))
  socket.on("error", reject)
  setTimeout(() => { socket.close(); resolve(messages) }, seconds * 1000)
})

test("streams live video at normal speed", async () => {
  const [hello, header, ...frames] = await listen("/live/mse/api/ws?src=garden", '{"type":"mse","value":"avc1.640029"}', 5)
  assert.match(hello.value, /avc1\.64/)
  assert.equal(header.toString("latin1", 4, 8), "ftyp")
  assert.ok(frames.length > 90 && frames.length < 190, `${frames.length} frames`)
})

test("streams Birdseye and live news", async () => {
  const [pictures, news] = await Promise.all([listen("/live/jsmpeg/birdseye", null, 2), listen("/ws", '{"topic":"onConnect","payload":""}', 2)])
  assert.equal(pictures[0][0], 0x47)
  assert.ok(news.some((m) => m.topic === "camera_activity") && news.some((m) => m.topic === "stats"))
})
