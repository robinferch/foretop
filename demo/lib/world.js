// The make-believe household. Everything follows from the clock, so any instance gives the same answer
// and there's always something recent to look at.
import { readFileSync } from "node:fs"
import { join } from "node:path"

const data = join(process.cwd(), "data")
export const load = (name) => JSON.parse(readFileSync(join(data, name), "utf8"))
export const loadBytes = (name) => readFileSync(join(data, name))

export const recordings = load("recordings.json")
export const templates = load("templates.json")
export const cameras = ["path", "door", "gate", "garden", "pool"]
export const now = () => Date.now() / 1000
export const historyDays = 3

const words = {
  en: {
    names: { path: "Front Path", door: "Front Door", gate: "Side Gate", garden: "Garden", pool: "Pool" },
    groups: { Front: "Front", Back: "Back" },
    walkway: "Walkway",
    text: {
      path: ["Courier on the path", "A courier in a red cap walks up the front path with a parcel and checks a phone."],
      door: ["Delivery at the door", "Someone in a blue shirt rings at the front door and hands over a parcel."],
      gate: ["Parcel handed over", "A courier hands a parcel to a woman in a green shirt at the side gate."],
      garden: ["Cat on the fence", "A tortoiseshell cat with a collar sits on the garden fence and looks around."],
    },
    export: "Delivery at the front door", case: "Missing parcel", caseText: "Clips for the delivery company.",
    refused: "The demo server can't do this. On a real Frigate server it works.",
  },
  de: {
    names: { path: "Vorgarten", door: "Haustür", gate: "Seitentor", garden: "Garten", pool: "Pool" },
    groups: { Front: "Vorne", Back: "Hinten" },
    walkway: "Gehweg",
    text: {
      path: ["Kurier auf dem Gehweg", "Ein Kurier mit roter Kappe kommt mit einem Paket den Weg entlang und schaut auf sein Handy."],
      door: ["Lieferung an der Haustür", "Jemand im blauen Hemd klingelt an der Haustür und übergibt ein Paket."],
      gate: ["Paket übergeben", "Ein Kurier übergibt am Seitentor ein Paket an eine Frau in grüner Bluse."],
      garden: ["Katze auf dem Zaun", "Eine dreifarbige Katze mit Halsband sitzt auf dem Gartenzaun und schaut sich um."],
    },
    export: "Lieferung an der Haustür", case: "Verschwundenes Paket", caseText: "Clips für den Paketdienst.",
    refused: "Das kann der Demo-Server nicht. Auf einem echten Frigate-Server funktioniert es.",
  },
}
export const language = (request) => (/^de/i.test(request.headers["accept-language"] ?? "") ? "de" : "en")
export const wording = (request) => words[language(request)]

const scatter = (n) => { const x = Math.sin(n * 12.9898) * 43758.5453; return x - Math.floor(x) }

/** Extra visits, so pictures for the App Store can be taken without waiting. Only local.mjs adds any. */
export const staged = []

/** Visits that overlap [from, to], oldest first. A courier comes about every 100 minutes, the cat about every two hours. */
export function visits(from, to) {
  const found = []
  const add = (camera, start) => {
    const end = start + recordings[camera].event
    // Nobody arrives while someone is already there.
    if (end > from && start < to && !found.some((v) => v.camera === camera && v.start < end && v.end > start)) found.push({ camera, start, end, id: `${start.toFixed(6)}-${camera}` })
  }
  for (let n = Math.floor(from / 6000) - 1; n * 6000 < to; n++) {
    const start = n * 6000 + Math.floor(scatter(n) * 4500)
    add("path", start)
    add("door", start + 17)
    if (scatter(n + 0.5) > 0.4) add("gate", start + 74)
  }
  for (let n = Math.floor(from / 7200) - 1; n * 7200 < to; n++) add("garden", n * 7200 + Math.floor(scatter(n + 0.25) * 6500))
  for (const { camera, start } of staged) add(camera, start)
  return found.sort((a, b) => a.start - b.start)
}

/** The visit an object or review ID belongs to. */
export function visit(id) {
  const [, start, camera] = /^(\d+(?:\.\d+)?)-(\w+?)(?:-review)?$/.exec(id) ?? []
  return start && visits(+start - 1, +start + 1).find((v) => v.camera === camera && Math.abs(v.start - start) < 0.01)
}

/** A second of the visit that shows it well. It differs between visits, so lists don't look the same everywhere. */
export const highlight = (v) => ({ path: [2, 4, 5, 7], door: [3, 5, 6, 7], gate: [2, 4, 6, 7], garden: [2, 7, 12, 18] })[v.camera][Math.floor(scatter(v.start) * 4)]

/** Which second of the camera's file shows this moment. */
export function second(camera, time, known) {
  const { event, fragments } = recordings[camera]
  const t = Math.floor(time)
  const current = (known ?? visits(t, t + 1)).find((v) => v.camera === camera && v.start <= t && t < v.end)
  return current ? t - current.start : event + (t % (fragments.length - event))
}

export const oldest = () => Math.floor(now() / 86400 - historyDays) * 86400
