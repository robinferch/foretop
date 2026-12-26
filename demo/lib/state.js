// What a visitor changed. It lives as long as the function instance, which is long enough to try things out.
import { load, wording } from "./world.js"

const base = load("config.json")
const states = new Map()
const clone = (value) => JSON.parse(JSON.stringify(value))

export function stateFor(name) {
  if (!states.has(name)) {
    states.set(name, {
      config: clone(base), changes: new Map(), reviewed: new Map(), deleted: new Set(), exports: [], cases: [], removedExports: new Set(),
      users: [{ username: "reviewer", role: "admin" }, { username: "guest", role: "viewer" }], toggles: {}, searches: new Map(), words: wording,
    })
  }
  return states.get(name)
}

/** Applies a settings change the way Frigate does: nested keys are merged and an empty text removes a key. */
export function merge(target, change) {
  for (const [key, value] of Object.entries(change)) {
    if (["__proto__", "constructor", "prototype"].includes(key)) continue
    if (value === "") delete target[key]
    else if (value && typeof value === "object" && !Array.isArray(value)) {
      if (!target[key] || typeof target[key] !== "object" || Array.isArray(target[key])) target[key] = {}
      merge(target[key], value)
    } else target[key] = value
  }
}

/** The configuration with names in the visitor's language, unless they changed them. */
export function configFor(state, request) {
  const words = wording(request), config = clone(state.config)
  for (const [name, camera] of Object.entries(config.cameras)) {
    if (camera.friendly_name === base.cameras[name]?.friendly_name) camera.friendly_name = words.names[name] ?? camera.friendly_name
    if (camera.zones?.walkway) camera.zones.walkway.friendly_name = words.walkway
  }
  config.camera_groups = Object.fromEntries(Object.entries(config.camera_groups ?? {}).map(([name, group]) => [words.groups[name] ?? name, group]))
  return config
}
