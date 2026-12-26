// Notes where every second of a recording sits inside its file, so playlists can point at byte ranges.
import { readFileSync, writeFileSync } from "node:fs"

const events = { path: 11, door: 9, gate: 10, garden: 22, pool: 0 }
const cameras = {}
for (const [name, event] of Object.entries(events)) {
  const file = readFileSync(`public/media/hls/${name}.mp4`)
  const fragments = []
  let init = 0
  for (let at = 0; at < file.length;) {
    const size = file.readUInt32BE(at), type = file.toString("latin1", at + 4, at + 8)
    if (type === "moof") {
      if (!fragments.length) init = at
      fragments.push([at, size])
    } else if (type === "mdat") fragments.at(-1)[1] += size
    at += size
  }
  cameras[name] = { event, init, fragments }
}
writeFileSync("data/recordings.json", JSON.stringify(cameras))
console.log(Object.entries(cameras).map(([name, { fragments }]) => `${name}: ${fragments.length} s`).join(", "))
