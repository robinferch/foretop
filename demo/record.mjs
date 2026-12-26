// Copies what a real Frigate found in the sample scenes: `docker compose -f recorder/compose.yml up -d`, wait two minutes, `node record.mjs`.
import { mkdirSync, writeFileSync } from "node:fs"

const server = "http://127.0.0.1:15100/api"
const get = async (path) => (await fetch(`${server}/${path}`, { headers: { "x-cache-bypass": "1" } })).json()
const save = (name, value) => writeFileSync(`data/${name}.json`, JSON.stringify(value))
const severity = { path: "detection", door: "alert", gate: "alert", garden: "detection" }

const events = await get("events?limit=200&in_progress=0")
const templates = {}
mkdirSync("public/media/objects", { recursive: true })
for (const camera of Object.keys(severity)) {
  const event = events.filter((e) => e.camera === camera && e.end_time).sort((a, b) => b.data.top_score - a.data.top_score || b.start_time - a.start_time)[0]
  if (!event) throw new Error(`${camera}: nothing seen yet`)
  const from = event.start_time - 0.6
  const timeline = await get(`timeline?source_id=${event.id}`)
  const data = { ...event.data, path_data: (event.data.path_data ?? []).map(([point, time]) => [point, time - from]), snapshot_frame_time: event.data.snapshot_frame_time - from }
  templates[camera] = {
    label: event.label, severity: severity[camera], zones: event.zones, score: event.data.top_score, data,
    timeline: timeline.map((entry) => ({ class_type: entry.class_type, source: entry.source, offset: entry.timestamp - from, data: entry.data })),
  }
  for (const [file, path] of Object.entries({ "snapshot.jpg": "snapshot.jpg?bbox=1&quality=90", "clean.webp": "snapshot-clean.webp", "thumbnail.webp": "thumbnail.webp" })) {
    const answer = await fetch(`${server}/events/${event.id}/${path}`)
    if (!answer.ok) throw new Error(`${camera} ${file}: ${answer.status}`)
    writeFileSync(`public/media/objects/${camera}-${file}`, Buffer.from(await answer.arrayBuffer()))
  }
  console.log(camera, event.label, event.data.top_score, `${timeline.length} steps`)
}
save("templates", templates)
save("config", await get("config"))
save("schema", await get("config/schema.json"))
save("stats", await get("stats"))
save("raw", await get("config/raw"))
save("raw_paths", await get("config/raw_paths"))
save("audio_labels", await get("audio_labels"))
