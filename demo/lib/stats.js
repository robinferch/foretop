import { cameras, load, visits } from "./world.js"

const base = load("stats.json")
const wave = (time, seed, size) => (Math.sin(time / 47 + seed) + Math.sin(time / 13 + seed * 2)) * size
const round = (value, digits = 1) => +value.toFixed(digits)

/** The recorded numbers, moving a little, and busier while someone is in view. */
export function stats(time) {
  const value = JSON.parse(JSON.stringify(base))
  const busy = new Set(visits(time, time + 0.1).map((v) => v.camera))
  cameras.forEach((name, n) => {
    const camera = value.cameras[name]
    Object.assign(camera, { camera_fps: 5, process_fps: 5, skipped_fps: 0, detection_fps: round(busy.has(name) ? 9 + wave(time, n, 1) : Math.max(0, 0.8 + wave(time, n, 0.5))), stalls_last_hour: 0, reconnects_last_hour: 0, connection_quality: "excellent" })
  })
  value.camera_fps = value.process_fps = 25
  value.skipped_fps = 0
  value.detection_fps = round(cameras.reduce((sum, name) => sum + value.cameras[name].detection_fps, 0))
  value.detectors = { cpu: { ...value.detectors.cpu, inference_speed: round(11.4 + wave(time, 1, 0.6), 2), cpu: String(round(38 + wave(time, 2, 5))) } }
  value.cpu_usages["frigate.full_system"] = { cpu: String(round(21 + wave(time, 3, 3))), mem: "38.4" }
  value.embeddings = { ...value.embeddings, image_embedding_speed: round(62 + wave(time, 4, 4)), text_embedding_speed: 41.2 }
  value.service.uptime = Math.floor(time % (86400 * 9)) + 86400 * 3
  value.service.last_updated = Math.floor(time)
  const disk = { total: 953674, used: 61220, free: 892454, mount_type: "ext4" }
  value.service.storage["/media/frigate/recordings"] = disk
  value.service.storage["/media/frigate/clips"] = disk
  return value
}
