import { cameras, loadBytes, now, recordings, second, templates, visits } from "./world.js"
import { configFor } from "./state.js"
import { stats } from "./stats.js"

const files = new Map()

/** A camera's file, cut into single frames. Every second has 25 of them. */
function frames(name) {
  if (!files.has(name)) {
    const file = loadBytes(`live/${name}.mp4`), parts = []
    let init = 0
    for (let at = 0; at < file.length;) {
      const size = file.readUInt32BE(at), type = file.toString("latin1", at + 4, at + 8)
      if (type === "moof") {
        if (!parts.length) init = at
        const next = file.readUInt32BE(at + size)
        parts.push(file.subarray(at, at + size + next))
        at += size + next
      } else if (type === "mfra") break
      else at += size
    }
    const codec = file.indexOf("avcC") + 5
    files.set(name, { init: file.subarray(0, init), parts, codec: `avc1.${file.toString("hex", codec, codec + 3)}` })
  }
  return files.get(name)
}

/** The same frame with its place in the endless stream written into it. */
function retimed(part, sequence, time) {
  const copy = Buffer.from(part)
  copy.writeUInt32BE(sequence, copy.indexOf("mfhd") + 8)
  const at = copy.indexOf("tfdt") + 4
  if (copy[at] === 1) copy.writeBigUInt64BE(BigInt(time), at + 4)
  else copy.writeUInt32BE(time, at + 4)
  return copy
}

function timescale(init) {
  const at = init.indexOf("mdhd") + 4
  return init.readUInt32BE(at + (init[at] === 1 ? 20 : 12))
}

/** Speaks go2rtc's MSE protocol: the codec, the file header, then one message per frame. */
export function video(ws, request) {
  const name = new URL(request.url, "http://demo").searchParams.get("src")
  const refuse = (value) => ws.send(JSON.stringify({ type: "error", value }))
  ws.on("message", (message) => {
    let asked
    try { asked = JSON.parse(message) } catch { return }
    if (asked.type !== "mse") return refuse("webrtc: not available")
    if (!cameras.includes(name)) return refuse("mse: stream not found")
    const { init, parts, codec } = frames(name), step = timescale(init) / 25
    ws.send(JSON.stringify({ type: "mse", value: `video/mp4; codecs="${codec}"` }))
    ws.send(init)
    // Begin with the last second so there's a picture right away.
    const began = Math.floor(now()) - 1
    let sent = 0
    const timer = setInterval(() => {
      if (ws.bufferedAmount > 4_000_000) return ws.close()
      const due = Math.floor((now() - began) * 25)
      for (; sent < due; sent++) {
        const part = parts[second(name, began + Math.floor(sent / 25)) * 25 + (sent % 25)]
        if (part) ws.send(retimed(part, sent + 1, sent * step))
      }
    }, 40)
    ws.on("close", () => clearInterval(timer))
  })
}

/** All cameras in one MPEG-1 picture, as Frigate sends it. */
export function birdseye(ws) {
  if (!files.has("birdseye")) files.set("birdseye", loadBytes("live/birdseye.ts"))
  const file = files.get("birdseye"), rate = file.length / 30
  const began = now()
  let sent = 0
  const timer = setInterval(() => {
    const due = Math.floor(((now() - began) * rate) / 188) * 188
    while (sent < due) {
      const at = sent % file.length, end = Math.min(at + (due - sent), file.length)
      ws.send(file.subarray(at, end))
      sent += end - at
    }
  }, 80)
  ws.on("close", () => clearInterval(timer))
}

const active = (camera, time) => visits(time, time + 0.1).filter((v) => v.camera === camera)

/** Frigate's own socket: camera states, numbers for the System page, and news about objects. */
export function events(ws, request, state) {
  const send = (topic, payload) => ws.readyState === 1 && ws.send(JSON.stringify({ topic, payload: typeof payload === "string" ? payload : JSON.stringify(payload) }))
  const object = (v) => ({ id: v.id, label: templates[v.camera].label, sub_label: null, stationary: false, score: templates[v.camera].score, area: 40000, ratio: 0.5 })
  const activity = () => {
    const config = configFor(state, request)
    send("camera_activity", Object.fromEntries(Object.keys(config.cameras).map((name) => {
      const camera = config.cameras[name], own = state.toggles[name] ?? {}, objects = active(name, now()).map(object)
      const on = (key, fallback) => own[key] ?? fallback
      return [name, {
        motion: objects.length > 0 || name === "pool", objects, audio_detections: [],
        config: {
          enabled: on("enabled", camera.enabled !== false), detect: on("detect", true), record: on("recordings", true), snapshots: on("snapshots", true), audio: on("audio", false),
          audio_transcription: false, notifications: on("notifications", false), notifications_suspended: own.suspended ?? 0, autotracking: false,
          alerts: on("review_alerts", true), detections: on("review_detections", true), object_descriptions: false, review_descriptions: false,
        },
      }]
    })))
  }
  let before = new Set()
  const look = () => {
    const current = visits(now(), now() + 0.1), ids = new Set(current.map((v) => v.id))
    for (const v of current) if (!before.has(v.id)) {
      send("events", { type: "new", before: {}, after: { ...object(v), camera: v.camera, start_time: v.start, end_time: null, false_positive: false } })
      send("reviews", { type: "new", before: {}, after: { id: `${v.id}-review`, camera: v.camera, severity: templates[v.camera].severity, start_time: v.start, end_time: null } })
      send(`${v.camera}/motion`, "ON")
    }
    for (const id of before) if (!ids.has(id)) {
      const camera = id.split("-")[1]
      send("events", { type: "end", before: {}, after: { id, camera, label: templates[camera].label, end_time: now() } })
      send("reviews", { type: "end", before: {}, after: { id: `${id}-review`, camera } })
      send(`${camera}/motion`, "OFF")
    }
    before = ids
  }
  ws.on("message", (raw) => {
    let message
    try { message = JSON.parse(raw) } catch { return }
    const { topic = "", payload = "" } = message
    const [camera, key, set] = topic.split("/")
    if (topic === "onConnect") { activity(); send("stats", stats(now())); look() }
    else if (topic === "modelState") send("model_state", {})
    else if (topic === "jobState") send("job_state", {})
    else if (topic === "embeddingsReindexProgress") send("embeddings_reindex_progress", {})
    else if (topic === "audioTranscriptionState") send("audio_transcription_state", "idle")
    else if (topic === "restart") ws.close(1012)
    else if (cameras.includes(camera) && set === "set") {
      const own = (state.toggles[camera] ??= {})
      own[key] = payload === "ON" || payload === "OFF" ? payload === "ON" : payload
      send(`${camera}/${key}/state`, String(payload))
    } else if (cameras.includes(camera) && set === "suspend") {
      const own = (state.toggles[camera] ??= {})
      own.suspended = +payload ? Math.floor(now() + payload * 60) : 0
      send(`${camera}/notifications/suspended`, String(own.suspended))
    }
  })
  const timers = [setInterval(look, 1000), setInterval(() => send("stats", stats(now())), 15000), setInterval(() => ws.ping(), 20000)]
  ws.on("close", () => timers.forEach(clearInterval))
}
