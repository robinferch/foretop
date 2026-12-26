import { cameras, highlight, historyDays, load, now, oldest, recordings, second, templates, visit, visits } from "./world.js"
import { configFor, merge } from "./state.js"
import { stats } from "./stats.js"

const schema = load("schema.json"), raw = load("raw.json"), rawPaths = load("raw_paths.json"), audioLabels = load("audio_labels.json")
const camera = `(${cameras.join("|")})`
const number = "(\\d+(?:\\.\\d+)?)"
const at = (pattern) => new RegExp(`^${pattern}$`)
const list = (query, name) => { const value = query.get(name); return !value || value === "all" ? null : value.split(",") }
const find = (query, name, fallback) => (query.get(name) ? +query.get(name) : fallback)
const redirect = ({ response }, location) => { response.writeHead(302, { location, "cache-control": "no-store" }); response.end() }
const done = (message) => ({ success: true, message })

// MARK: Objects and review items

function object({ state, request }, v) {
  const template = templates[v.camera], own = state.changes.get(v.id) ?? {}, running = v.end > now()
  const { description, recognized_license_plate, ...fields } = own
  return {
    id: v.id, camera: v.camera, label: template.label, zones: template.zones, start_time: v.start + 0.6, end_time: running ? null : v.end,
    has_clip: true, has_snapshot: true, plus_id: null, retain_indefinitely: false, sub_label: null, top_score: null, false_positive: null, box: null, thumbnail: null,
    ...fields,
    data: {
      ...template.data, max_severity: template.severity, snapshot_frame_time: v.start + template.data.snapshot_frame_time,
      path_data: template.data.path_data.map(([point, time]) => [point, v.start + time]),
      description: description ?? state.words(request).text[v.camera][1], ...(recognized_license_plate ? { recognized_license_plate } : {}),
    },
  }
}

function objects(context) {
  const { query, state } = context
  const only = { cameras: list(query, "cameras") ?? list(query, "camera"), labels: list(query, "labels") ?? list(query, "label"), zones: list(query, "zones") ?? list(query, "zone"), names: list(query, "sub_labels") ?? list(query, "sub_label") }
  const [first, last] = (query.get("time_range") ?? "").split(",")
  const clock = new Intl.DateTimeFormat("en-GB", { hour: "2-digit", minute: "2-digit", timeZone: zone(query) })
  return visits(find(query, "after", oldest()), Math.min(find(query, "before", now()), now())).reverse()
    .filter((v) => !state.deleted.has(v.id)).map((v) => object(context, v))
    .filter((o) => (!only.cameras || only.cameras.includes(o.camera)) && (!only.labels || only.labels.includes(o.label))
      && (!only.zones || o.zones.some((z) => only.zones.includes(z))) && (!only.names || only.names.includes(o.sub_label))
      && (query.get("in_progress") !== "0" || o.end_time) && (query.get("in_progress") !== "1" || !o.end_time)
      && (query.get("favorites") !== "1" || o.retain_indefinitely) && o.data.top_score >= find(query, "min_score", 0) && o.data.top_score <= find(query, "max_score", 1)
      && (!last || (clock.format(o.start_time * 1000) >= first && clock.format(o.start_time * 1000) <= last)))
}

function sorted(items, order) {
  if (order === "date_asc") return items.reverse()
  if (order === "score_desc") return items.sort((a, b) => b.data.top_score - a.data.top_score)
  if (order === "score_asc") return items.sort((a, b) => a.data.top_score - b.data.top_score)
  return items
}

/** Finds objects by the words in their label, name, camera or description, in English and German. */
function search(context) {
  const { query, request, state } = context
  const items = objects(context), limit = find(query, "limit", 50)
  const similar = query.get("event_id") && visit(query.get("event_id"))
  if (similar) {
    const label = templates[similar.camera].label
    return items.filter((o) => o.id !== similar.id && o.label === label).map((o) => ({ ...o, search_source: "thumbnail", search_distance: o.camera === similar.camera ? 0.12 : 0.34 })).sort((a, b) => a.search_distance - b.search_distance).slice(0, limit)
  }
  const words = (query.get("query") ?? "").toLowerCase().match(/[\p{L}\d]{3,}/gu)?.filter((word) => !["the", "with", "and", "der", "die", "das", "mit", "und", "eine", "ein"].includes(word)) ?? []
  if (!words.length) return sorted(items, query.get("sort")).slice(0, limit)
  const names = state.words(request).names, more = { person: "people man woman courier mann frau mensch kurier bote someone", cat: "animal pet katze tier" }
  return items.map((o) => {
    const text = [o.label, more[o.label], o.sub_label, o.camera, names[o.camera], o.data.description].join(" ").toLowerCase()
    const hits = words.filter((word) => text.includes(word.length > 5 ? word.slice(0, -1) : word)).length
    return { ...o, search_source: "thumbnail", search_distance: +(0.9 - (hits / words.length) * 0.75).toFixed(3), hits }
  }).filter((o) => o.hits).sort((a, b) => b.hits - a.hits).slice(0, limit).map(({ hits, ...o }) => o)
}

function review({ state, request }, v) {
  const template = templates[v.camera], id = `${v.id}-review`, [title, scene] = state.words(request).text[v.camera], running = v.end > now()
  return {
    id, camera: v.camera, start_time: v.start, end_time: running ? null : v.end, severity: template.severity, thumb_path: `/media/frigate/clips/review/thumb-${v.camera}-${highlight(v)}.jpg`,
    has_been_reviewed: state.reviewed.get(id) ?? false,
    data: {
      detections: [v.id], objects: [template.label], sub_labels: [state.changes.get(v.id)?.sub_label].filter(Boolean), zones: template.zones, audio: [],
      ...(running ? {} : { metadata: { title, scene, shortSummary: scene, confidence: 0.93, potential_threat_level: 0, other_concerns: [] } }),
    },
  }
}

function reviews(context) {
  const { query, state } = context
  const only = { cameras: list(query, "cameras"), labels: list(query, "labels"), zones: list(query, "zones") }
  return visits(find(query, "after", now() - 86400), Math.min(find(query, "before", now()), now())).reverse()
    .filter((v) => !state.deleted.has(`${v.id}-review`)).map((v) => review(context, v))
    .filter((r) => (!only.cameras || only.cameras.includes(r.camera)) && (!only.labels || r.data.objects.some((o) => only.labels.includes(o)))
      && (!only.zones || r.data.zones.some((z) => only.zones.includes(z))) && (!query.get("severity") || r.severity === query.get("severity"))
      && (query.get("reviewed") !== "0" || !r.has_been_reviewed))
    .slice(0, find(query, "limit", 1000))
}

// MARK: Days

function zone(query) {
  try { return new Intl.DateTimeFormat("en", { timeZone: query.get("timezone") ?? "UTC" }).resolvedOptions().timeZone } catch { return "UTC" }
}
const dayOf = (time, timeZone) => new Intl.DateTimeFormat("en-CA", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" }).format(time * 1000)

function reviewSummary(context) {
  const { query } = context, timeZone = zone(query), result = {}
  const empty = () => ({ reviewed_alert: 0, reviewed_detection: 0, total_alert: 0, total_detection: 0 })
  const count = (entry, item) => {
    entry[`total_${item.severity}`]++
    if (item.has_been_reviewed) entry[`reviewed_${item.severity}`]++
  }
  result.last24Hours = empty()
  for (const v of visits(oldest(), now())) {
    const item = review(context, v), day = dayOf(v.start, timeZone)
    count((result[day] ??= { day, ...empty() }), item)
    if (v.start > now() - 86400) count(result.last24Hours, item)
  }
  return result
}

// MARK: Recordings

const span = (from, to) => [Math.max(Math.floor(+from), oldest()), Math.min(Math.floor(+to), Math.floor(now()) - 1)]

function segments({ query }, name) {
  const [from, to] = span(find(query, "after", now() - 3600), find(query, "before", now())), known = visits(from, to), result = []
  for (let start = Math.floor(from / 10) * 10; start < to; start += 10) {
    const seen = known.some((v) => v.camera === name && v.start < start + 10 && v.end > start)
    result.push({ id: `${start}.0-${name}`, start_time: start, end_time: Math.min(start + 10, to), segment_size: 1.9, duration: Math.min(10, to - start), motion: seen ? 640 : name === "pool" ? 22 : 0, objects: seen ? 1 : 0, dBFS: 0 })
  }
  return result
}

/** One playlist entry per run of consecutive seconds, each a byte range of the camera's file. */
function playlist({ response }, name, start, end) {
  const [from, to] = span(start, end), { init, fragments } = recordings[name], known = visits(from, to), up = "../../../../../../media/hls/"
  const lines = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:10", "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-INDEPENDENT-SEGMENTS", `#EXT-X-MAP:URI="${up}${name}.mp4",BYTERANGE="${init}@0"`]
  let last = null
  for (let t = from; t < to;) {
    const first = second(name, t, known)
    let length = 1
    while (length < 10 && t + length < to && second(name, t + length, known) === first + length) length++
    const [offset] = fragments[first], [begin, size] = fragments[first + length - 1]
    if (last !== null && first !== last + 1) lines.push("#EXT-X-DISCONTINUITY")
    lines.push(`#EXTINF:${length}.0,`, `#EXT-X-BYTERANGE:${begin + size - offset}@${offset}`, `${up}${name}.mp4`)
    last = first + length - 1
    t += length
  }
  response.writeHead(200, { "content-type": "application/vnd.apple.mpegurl", "cache-control": "no-store" })
  response.end([...lines, "#EXT-X-ENDLIST", ""].join("\n"))
}

const leaves = { path: 26, garden: 22, gate: 18, pool: 14, door: 12 }
const noise = (n) => { const x = Math.sin(n * 127.1) * 43758.5453; return x - Math.floor(x) }
const gust = (n) => (0.55 + 0.45 * Math.sin(n / 9) * Math.cos(n / 31)) * (0.45 + 0.55 * noise(Math.floor(n)))

function motion({ query }) {
  const [from, to] = span(find(query, "after", now() - 3600), find(query, "before", now())), step = find(query, "scale", 30), only = list(query, "cameras") ?? cameras
  const known = visits(from, to), result = []
  for (let start = Math.floor(from / step) * step; start < to; start += step) {
    const seen = [...new Set(known.filter((v) => only.includes(v.camera) && v.start < start + step && v.end > start).map((v) => v.camera))]
    if (seen.length) result.push({ start_time: start, motion: 55 + (start % 7) * 6, camera: seen.join(",") })
    else {
      // Between visits, the wind moves the leaves in front of some cameras.
      const moved = Object.keys(leaves).filter((name) => only.includes(name)), wind = gust(start / 30)
      if (moved.length && wind > 0.35) result.push({ start_time: start, motion: Math.round(wind * Math.max(...moved.map((name) => leaves[name])) * 10) / 10, camera: moved.join(",") })
    }
  }
  return result
}

function previews(_, name, start, end) {
  const [from, to] = span(start, end), result = []
  const quiet = (a, b) => { for (let t = a; t < b; t += 3600) result.push({ camera: name, src: `/media/preview/${name}-quiet.mp4`, type: "video/mp4", start: t, end: Math.min(t + 3600, b) }) }
  let reached = from
  for (const v of visits(from, to).filter((v) => v.camera === name)) {
    quiet(reached, v.start)
    result.push({ camera: name, src: `/media/preview/${name}.mp4`, type: "video/mp4", start: v.start, end: v.end })
    reached = v.end
  }
  quiet(reached, to)
  return result
}

function frame(context, name, time) {
  const t = Math.min(+time, now()), position = second(name, t)
  redirect(context, `/media/frames/${name}/${position < recordings[name].event ? position : "quiet"}.jpg`)
}

const clip = (context, name) => redirect(context, recordings[name].event ? `/media/events/${name}.mp4` : `/media/preview/${name}-quiet.mp4`)

// MARK: Exports

function exported({ state, request }) {
  const words = state.words(request), last = visits(now() - 86400, now()).findLast((v) => v.camera === "door" && v.end < now() - 600)
  const samples = [
    { id: "door_sample", camera: "door", name: words.export, date: last.start, video_path: "/media/frigate/exports/door.mp4", thumb_path: "/media/frigate/clips/export/door.webp", in_progress: false, export_case: "sample" },
    { id: "gate_sample", camera: "gate", name: words.text.gate[0], date: last.start + 60, video_path: "/media/frigate/exports/gate.mp4", thumb_path: "/media/frigate/clips/export/gate.webp", in_progress: false, export_case: "sample" },
    { id: "garden_sample", camera: "garden", name: words.text.garden[0], date: last.start - 9000, video_path: "/media/frigate/exports/garden.mp4", thumb_path: "/media/frigate/clips/export/garden.webp", in_progress: false, export_case: null },
  ]
  return [...state.exports, ...samples].filter((e) => !state.removedExports.has(e.id)).map((e) => ({ ...e, ...state.changes.get(e.id) }))
}
const cases = ({ state, request }) => {
  const words = state.words(request), time = Math.floor(now() / 86400) * 86400
  return [...state.cases, { id: "sample", name: words.case, description: words.caseText, created_at: time, updated_at: time }].filter((c) => !state.deleted.has(`case-${c.id}`)).map((c) => ({ ...c, ...state.changes.get(`case-${c.id}`) }))
}
let counter = 0
function addExport({ state, request }, name, title, target) {
  const id = `${name}_${(++counter).toString(36)}${Math.floor(now()).toString(36)}`
  const source = recordings[name].event ? name : "garden"
  state.exports.unshift({ id, camera: name, name: title || state.words(request).names[name], date: now(), video_path: `/media/frigate/exports/${source}.mp4`, thumb_path: `/media/frigate/clips/export/${source}.webp`, in_progress: false, export_case: target ?? null })
  return id
}
function addCase({ state }, body) {
  const entry = { id: `case${(++counter).toString(36)}${Math.floor(now()).toString(36)}`, name: body.name ?? "Case", description: body.description ?? null, created_at: now(), updated_at: now() }
  state.cases.unshift(entry)
  return entry
}
const change = (state, id, values) => state.changes.set(id, { ...state.changes.get(id), ...values })

const quietLogs = ["Starting Frigate (0.18.4)", "Recording process started", "Output process started", "Camera processor started for path", "Camera processor started for door", "Camera processor started for gate", "Camera processor started for garden", "Camera processor started for pool", "Starting MediaMTX"]

const event = "([\\d.]+-\\w+)"
/** Method, path, answer, and whether viewers may do it too. */
export const routes = [
  ["GET", at("/api/version"), ({ response }) => { response.writeHead(200, { "content-type": "text/plain" }); response.end("0.18.4-demo") }],
  ["GET", at("/api/profile"), ({ user }) => ({ username: user.name, role: user.role, allowed_cameras: cameras })],
  ["GET", at("/api/config"), ({ state, request }) => configFor(state, request)],
  ["GET", at("/api/config/schema\\.json"), () => schema],
  ["GET", at("/api/config/raw"), ({ state }) => state.raw ?? raw],
  ["GET", at("/api/config/raw_paths"), () => rawPaths],
  ["PUT", at("/api/config/set"), ({ state, body, query }) => {
    if (body?.config_data) merge(state.config, body.config_data)
    for (const [path, value] of query) if (/^[\w.]+$/.test(path)) merge(state.config, path.split(".").reduceRight((inner, key) => ({ [key]: inner }), value))
    return done("Config successfully updated")
  }],
  ["POST", at("/api/config/save"), ({ state, body }) => { state.raw = String(body); return done("Config successfully saved.") }],
  ["GET", at("/api/stats"), () => stats(now())],
  ["GET", at("/api/stats/history"), () => Array.from({ length: 40 }, (_, n) => stats(Math.floor(now() / 15) * 15 - (39 - n) * 15))],

  ["GET", at("/api/events"), (c) => sorted(objects(c), c.query.get("sort")).slice(0, find(c.query, "limit", 100))],
  ["GET", at("/api/events/explore"), (c) => {
    const seen = {}
    return objects(c).filter((o) => (seen[o.label] = (seen[o.label] ?? 0) + 1) <= find(c.query, "limit", 10)).map((o) => ({ ...o, event_count: seen[o.label] }))
  }],
  ["GET", at("/api/events/search"), search],
  ["GET", at("/api/event_ids"), (c) => (list(c.query, "ids") ?? []).map(visit).filter(Boolean).map((v) => object(c, v))],
  ["GET", at(`/api/events/${event}`), (c, id) => { const v = visit(id); return v && !c.state.deleted.has(id) ? object(c, v) : null }],
  ["GET", at(`/api/events/${event}/(thumbnail|snapshot|snapshot-clean|clip|preview)\\.(\\w+)`), (c, id, kind, type) => {
    const v = visit(id)
    if (!v) return null
    if (kind === "clip") return clip(c, v.camera)
    if (kind === "preview") return redirect(c, `/media/events/${v.camera}.gif`)
    if (kind === "thumbnail") return redirect(c, `/media/thumbnails/${v.camera}-${highlight(v)}.jpg`)
    redirect(c, `/media/objects/${v.camera}-${kind === "snapshot-clean" || c.query.get("bbox") === "0" || !c.query.get("bbox") ? "clean.webp" : "snapshot.jpg"}`)
  }],
  ["DELETE", at(`/api/events/${event}`), ({ state }, id) => { state.deleted.add(id); return done(`Event ${id} deleted`) }],
  ["DELETE", at("/api/events/"), ({ state, body }) => { (body?.event_ids ?? []).forEach((id) => state.deleted.add(id)); return done("Events deleted") }],
  ["POST", at(`/api/events/${event}/retain`), ({ state }, id) => { change(state, id, { retain_indefinitely: true }); return done("Event retained") }],
  ["DELETE", at(`/api/events/${event}/retain`), ({ state }, id) => { change(state, id, { retain_indefinitely: false }); return done("Event un-retained") }],
  ["POST", at(`/api/events/${event}/sub_label`), ({ state, body }, id) => { change(state, id, { sub_label: body.subLabel || null }); return done("Sub label set") }],
  ["POST", at(`/api/events/${event}/recognized_license_plate`), ({ state, body }, id) => { change(state, id, { recognized_license_plate: body.recognizedLicensePlate || null }); return done("Plate set") }],
  ["POST", at(`/api/events/${event}/description`), ({ state, body }, id) => { change(state, id, { description: body.description ?? "" }); return done("Description set") }],
  ["GET", at("/api/timeline"), (c) => {
    const v = visit(c.query.get("source_id") ?? "")
    if (!v) return []
    return templates[v.camera].timeline.map((entry) => ({ timestamp: v.start + entry.offset, camera: v.camera, source: entry.source, source_id: v.id, class_type: entry.class_type, data: { ...entry.data, sub_label: c.state.changes.get(v.id)?.sub_label ?? null } }))
  }],
  ["GET", at("/api/labels"), () => ["cat", "person"]],
  ["GET", at("/api/sub_labels"), ({ state }) => [...new Set([...state.changes.values()].map((v) => v.sub_label).filter(Boolean))]],
  ["GET", at("/api/recognized_license_plates"), ({ state }) => [...new Set([...state.changes.values()].map((v) => v.recognized_license_plate).filter(Boolean))]],
  ["GET", at("/api/audio_labels"), () => audioLabels],

  ["GET", at("/api/review"), reviews],
  ["GET", at("/api/review/summary"), reviewSummary],
  ["GET", at("/api/review/activity/motion"), motion],
  ["GET", at("/api/review/activity/audio"), () => []],
  ["GET", at(`/api/review/event/${event}`), (c, id) => { const v = visit(id); return v ? review(c, v) : null }],
  ["GET", at("/api/review/([\\d.]+-\\w+-review)"), (c, id) => { const v = visit(id); return v ? review(c, v) : null }],
  ["GET", at("/api/review/([\\d.]+-\\w+-review)/preview"), (c, id) => { const v = visit(id); return v ? redirect(c, `/media/events/${v.camera}.gif`) : null }],
  ["POST", at("/api/reviews/viewed"), ({ state, body }) => { (body.ids ?? []).forEach((id) => state.reviewed.set(id, body.reviewed !== false)); return done("Reviewed") }, true],
  ["DELETE", at("/api/review/([\\d.]+-\\w+-review)/viewed"), ({ state }, id) => { state.reviewed.set(id, false); return done("Set unreviewed") }, true],
  ["POST", at("/api/reviews/delete"), ({ state, body }) => { (body.ids ?? []).forEach((id) => state.deleted.add(id)); return done("Deleted") }],

  ["GET", at(`/api/${camera}/latest\\.\\w+`), (c, name) => frame(c, name, now())],
  ["GET", at(`/api/${camera}/recordings`), segments],
  ["GET", at(`/api/${camera}/recordings/${number}/snapshot\\.\\w+`), frame],
  ["GET", at(`/api/${camera}/start/${number}/end/${number}/clip\\.mp4`), clip],
  ["GET", at(`/vod/${camera}/start/${number}/end/${number}/index\\.m3u8`), playlist],
  ["GET", at("/api/recordings/summary"), ({ query }) => Object.fromEntries(Array.from({ length: historyDays + 1 }, (_, n) => [dayOf(Math.max(now() - n * 86400, oldest()), zone(query)), true]))],
  ["GET", at("/api/recordings/unavailable"), ({ query }) => { const from = find(query, "after", now()); return from < oldest() ? [{ start_time: from, end_time: Math.min(oldest(), find(query, "before", now())) }] : [] }],
  ["GET", at("/api/recordings/storage"), ({ state, request }) => Object.fromEntries(cameras.map((name, n) => [state.words(request).names[name], { usage: 11900 + n * 320, bandwidth: 690 + n * 18, usage_percent: 1.25 + n * 0.03 }]))],
  ["GET", at(`/api/preview/${camera}/start/${number}/end/${number}`), previews],
  ["GET", at(`/api/preview/${camera}/start/${number}/end/${number}/frames`), () => []],
  ["POST", at(`/api/${camera}/search/motion`), ({ state, body }, name) => {
    const id = `motion${++counter}`
    state.searches.set(id, { name, from: body.start_time, to: body.end_time, began: now() })
    return { ...done("Started"), job_id: id }
  }],
  ["GET", at(`/api/${camera}/search/motion/(\\w+)`), ({ state }, _, id) => {
    const job = state.searches.get(id)
    if (!job) return null
    const progress = Math.min((now() - job.began) / 4, 1), reached = job.from + (job.to - job.from) * progress
    const results = visits(job.from, Math.min(reached, now())).filter((v) => v.camera === job.name).map((v) => ({ timestamp: v.start + 3, change_percentage: 24.6 }))
    return { success: true, status: progress < 1 ? "running" : "success", progress, scanning_timestamp: reached, results, total_frames_processed: 0 }
  }],
  ["POST", at(`/api/${camera}/search/motion/(\\w+)/cancel`), () => done("Cancelled")],

  ["GET", at("/api/exports"), exported],
  ["GET", at("/api/jobs/export"), () => []],
  ["GET", at("/api/cases"), cases],
  ["POST", at("/api/cases"), (c) => addCase(c, c.body)],
  ["PATCH", at("/api/cases/(\\w+)"), ({ state, body }, id) => { change(state, `case-${id}`, body); return done("Case updated") }],
  ["DELETE", at("/api/cases/(\\w+)"), (c, id) => {
    c.state.deleted.add(`case-${id}`)
    for (const item of exported(c)) if (item.export_case === id) c.query.get("delete_exports") === "true" ? c.state.removedExports.add(item.id) : change(c.state, item.id, { export_case: null })
    return done("Case deleted")
  }],
  ["POST", at(`/api/export/${camera}/start/${number}/end/${number}`), (c, name) => ({ ...done("Starting export of recording."), export_id: addExport(c, name, c.body?.name, c.body?.export_case_id) })],
  ["POST", at("/api/exports/batch"), (c) => {
    const target = c.body.export_case_id ?? (c.body.new_case_name ? addCase(c, { name: c.body.new_case_name }).id : null)
    const ids = (c.body.items ?? []).filter((item) => cameras.includes(item.camera)).map((item) => addExport(c, item.camera, item.friendly_name, target))
    return { ...done("Started"), export_case_id: target, export_ids: ids }
  }],
  ["PATCH", at("/api/export/(\\w+)/rename"), ({ state, body }, id) => { change(state, id, { name: body.name }); return done("Renamed") }],
  ["POST", at("/api/exports/delete"), ({ state, body }) => { (body.ids ?? []).forEach((id) => state.removedExports.add(id)); return done("Deleted") }],
  ["POST", at("/api/exports/reassign"), ({ state, body }) => { (body.ids ?? []).forEach((id) => change(state, id, { export_case: body.export_case_id ?? null })); return done("Moved") }],
  ["GET", at("/(?:exports|clips/export|clips/review)/(?:thumb-)?([a-z]+)(?:-(\\d+))?\\.(\\w+)"), (c, name, moment, type) => cameras.includes(name) ? redirect(c, type === "mp4" ? `/media/events/${name}.mp4` : `/media/frames/${name}/${moment ?? 4}.jpg`) : null],

  ["GET", at("/api/users"), ({ state }) => state.users],
  ["POST", at("/api/users"), ({ state, body }) => { state.users.push({ username: String(body.username), role: body.role ?? "viewer" }); return done("User created") }],
  ["DELETE", at("/api/users/([^/]+)"), ({ state }, name) => { state.users = state.users.filter((u) => u.username !== name); return done("User deleted") }],
  ["PUT", at("/api/users/([^/]+)/role"), ({ state, body }, name) => { state.users.forEach((u) => { if (u.username === name) u.role = body.role }); return done("Role changed") }],
  ["PUT", at("/api/users/([^/]+)/password"), () => done("Password stays the same on the demo server"), true],

  ["GET", at("/api/faces"), () => ({})],
  ["GET", at("/api/profiles"), () => ({ profiles: [], active_profile: null, last_activated: {} })],
  ["GET", at("/api/classification/attributes"), () => []],
  ["GET", at("/api/debug_replay/status"), () => ({ active: false, replay_camera: null, source_camera: null, start_time: null, end_time: null, live_ready: false })],
  ["GET", at("/api/vlm/monitor"), () => ({ active: false })],
  ["GET", at("/api/triggers/status/\\w+"), () => ({ success: true, triggers: {} })],
  ["GET", at("/api/\\w+/ptz/info"), () => ({})],
  ["GET", at("/api/notifications/pubkey"), () => null],
  ["GET", at("/api/logs/\\w+"), ({ query, response }) => {
    const time = Math.floor(now() / 86400) * 86400
    const lines = quietLogs.map((text, n) => { const stamp = new Date((time + n) * 1000).toISOString().slice(0, 19).replace("T", " "); return `${stamp}.000000000  [${stamp}] frigate.app                    INFO    : ${text}` })
    if (query.get("download") === "true") { response.writeHead(200, { "content-type": "text/plain" }); return response.end(lines.join("\n")) }
    return { totalLines: lines.length, lines }
  }],
  ["GET", at("/api/ffprobe"), () => [["record", 25, 1280, 720], ["detect", 5, 640, 360]].map(([, rate, width, height]) => ({ return_code: 0, stderr: [], stdout: { programs: [], streams: [{ codec_long_name: "H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10", width, height, avg_frame_rate: `${rate}/1` }] } }))],
  ["GET", at("/api/keyframe_analysis"), () => ({ keyframe_count: 20, max_gap: 1, mean_gap: 1, min_gap: 1, segment_time: 10, severity: "ok", thresholds: { warning: 4, error: 10 }, duration_observed: 20, stream_index: 0 })],
]
