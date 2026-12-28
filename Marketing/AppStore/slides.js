// The pictures are windows onto one long canvas per device, so graphics can run from one into the next.
// ?lang=de  ?slide=03-screen shows one picture, ?strip=iphone or ?strip=ipad the whole canvas.
const query = new URLSearchParams(location.search), language = query.get("lang") ?? "en"
const t = (en, de) => (language === "de" ? de : en)
document.documentElement.lang = language

const colors = { bone: "#f2efe6", night: "#0d2022", green: "#0b7a5c" }
const mint = "#3ddba5", amber = "#ffb545", red = "#e5484d"

const canvases = {
  iphone: {
    width: 1320, height: 2868,
    slides: [
      { id: "01-live", ground: "bone", text: t("Every camera, live", "Alle Kameras live") },
      { id: "02-recording", ground: "green", text: t("Drag through the whole day", "Mit dem Finger durch den Tag") },
      { id: "03-turn", ground: "night", text: t("Turn it for the full picture", "Quer halten, alles sehen") },
      { id: "04-talk", ground: "night", low: true, text: t("Talk, record or save a snapshot", "Sprechen, aufnehmen, Foto sichern") },
      { id: "05-review", ground: "bone", text: t("See what happened while you were out", "Sieh nach, was los war, als du weg warst") },
      { id: "06-search", ground: "green", text: t("Describe it to find it", "Beschreib, was du suchst") },
      { id: "07-object", ground: "bone", text: t("Meet every visitor, even the cat", "Jeder Besuch, auch der von der Katze") },
      { id: "08-zones", ground: "night", low: true, text: t("Set up Frigate from your phone", "Frigate einstellen, direkt am iPhone") },
      { id: "09-proxy", ground: "bone", text: t("Works behind your proxy, mTLS included", "Auch hinter deinem Proxy und mit mTLS") },
    ],
    layers: () => [
      phone("live", 84, 640, 960),
      phone("recording", 1320 + 276, 640, 960),
      courier(970, 2),
      cone([3560, 700], [2870, 1010], [2870, 2060], [5060, 2060]),
      camera(3560, 700, 1.5),
      widePhone("full", 2900, 1010, 2120),
      timeline(2060, 2290, 1290),
      phone("review", 5280 + 236, 700, 1000),
      alertCard(4390, 2070, 1.12),
      phone("search", 6600 + 160, 560, 1000),
      searchField(6436, 2380, 1200),
      phone("object", 7920 + 260, 1180, 980),
      paws([[7700, 2800], [7850, 2650], [7990, 2480], [8070, 2270], [7990, 2060], [8075, 1850], [8000, 1640], [8080, 1430], [8060, 1220], [8220, 1090], [8430, 1105]]),
      cat(8500, 1180, 0.86),
      phone("zones", 9240 + 190, -330, 940),
      zone([[8990, 2350], [9400, 1980], [10210, 2060], [10300, 2790], [9080, 2790]]),
      phone("proxy", 10560 + 180, 700, 980, t([886, 1108], [790, 1012])),
      key(10310, 2370, 1.12),
    ],
  },
  ipad: {
    width: 2752, height: 2064,
    slides: [
      { id: "ipad-01-live", ground: "bone", text: t("Every camera, live", "Alle Kameras live") },
      { id: "ipad-02-recording", ground: "green", text: t("Drag through the whole day", "Mit dem Finger durch den ganzen Tag") },
      { id: "ipad-03-review", ground: "night", text: t("See what happened while you were out", "Sieh nach, was los war, als du weg warst") },
      { id: "ipad-04-search", ground: "bone", text: t("Describe it to find it", "Beschreib, was du suchst") },
      { id: "ipad-05-zones", ground: "green", text: t("Set up Frigate from your iPad", "Frigate einstellen, direkt am iPad") },
    ],
    layers: () => [
      pad("live", 150, 490, 2130),
      pad("recording", 2752 + 470, 490, 2130),
      courier(2380, 1.75),
      pad("review", 5504 + 480, 490, 2050),
      timeline(4870, 1590, 1290),
      pad("search", 8256 + 420, 700, 2100),
      alertCard(7280, 1560, 1.25),
      cat(10240, 700, 0.72),
      pad("zones", 11008 + 420, 490, 2130),
      zone([[10640, 1600], [11180, 1240], [11980, 1380], [11900, 2010], [10800, 1960]]),
    ],
  },
}

// Devices

function device(screen, x, y, width, frame, radius, inner, kind) {
  return `<div class="device ${kind}" style="left:${x}px;top:${y}px;width:${width}px;padding:${frame}px;border-radius:${radius}px">
    <div class="screen" style="border-radius:${radius - frame}px">${inner}</div></div>`
}
const picture = (name) => `<img src="assets/screens/${language}/${name}.jpg" alt="">`

function phone(screen, x, y, width, dots = []) {
  const secrets = dots.map((at) => `<span class="dots" style="top:${(at / 2868) * 100}%;font-size:${width * 0.0238}px">${"●".repeat(16)}</span>`).join("")
  const island = `<i class="island" style="left:35.6%;top:${width * 0.026}px;width:28.8%;height:${width * 0.081}px"></i>`
  return device(screen, x, y, width, width * 0.023, width * 0.161, picture(`iphone-${screen}`) + secrets + island, "phone")
}
function widePhone(screen, x, y, width) {
  const size = width * 0.46
  return device(screen, x, y, width, size * 0.023, size * 0.161, picture(`iphone-${screen}`) + `<i class="island" style="top:35.6%;left:${size * 0.026}px;height:28.8%;width:${size * 0.081}px"></i>`, "phone")
}
const pad = (screen, x, y, width) => device(screen, x, y, width, width * 0.0212, width * 0.044, picture(`ipad-${screen}`), "pad")

// Graphics. They repeat what the app draws: detection boxes, the timeline, an alert, a zone.

const svg = (x, y, width, height, inner, style = "") => `<svg style="left:${x}px;top:${y}px;${style}" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}">${inner}</svg>`

/** The courier in a detection box, standing on the lower edge. */
function courier(x, scale) {
  const width = 350 * scale, y = canvases[current].height - (width * 1992) / 1028, margin = 26 * scale, line = 7 * scale
  return `<div class="box" style="left:${x - margin}px;top:${y - margin}px;width:${width + 2 * margin}px;bottom:${-60}px;border-width:${line}px"></div>
    <img class="art" src="assets/art/courier.png" style="left:${x}px;top:${y}px;width:${width}px" alt="">
    <div class="tag" style="left:${x - margin}px;top:${y - margin - 34 * scale}px;font-size:${23 * scale}px">Person</div>`
}

const cat = (x, edge, scale) => `<img class="art" src="assets/art/cat.png" style="left:${x}px;top:${edge - 890 * scale}px;width:${723 * scale}px" alt="">`

/** A piece of the app's timeline, magnified and lying on its side. */
function timeline(x, y, width) {
  const height = 330, bars = Math.floor((width - 80) / 24), wave = (i) => 26 + 74 * Math.abs(Math.sin(i * 0.63) * Math.sin(i * 0.17 + 1)) + 30 * Math.abs(Math.sin(i * 1.9))
  let inner = ""
  for (let i = 0; i < bars; i++) {
    const alert = i > bars * 0.62 && i < bars * 0.74, size = alert ? 150 + 20 * Math.sin(i * 2) : wave(i)
    inner += `<rect x="${44 + i * 24}" y="${132 - size / 2}" width="14" height="${size}" rx="7" fill="${alert ? red : "#b9bfbc"}"/>`
  }
  for (let i = 0; i < 4; i++) {
    const at = width * (0.1 + i * 0.27), label = language === "de" ? `0${7 + i}:00` : `${7 + i} AM`
    inner += `<text x="${at}" y="292" text-anchor="middle" font-size="36" font-weight="500" fill="#66706d">${label.replace("010", "10")}</text>`
  }
  const head = width * 0.42
  return `<div class="panel" style="left:${x}px;top:${y}px;width:${width}px;height:${height}px">` +
    svg(0, 0, width, height, inner + `<path d="M${head} 20V244" stroke="${colors.green}" stroke-width="9" stroke-linecap="round"/><circle cx="${head}" cy="132" r="21" fill="${colors.green}"/>`) + "</div>"
}

/** What a camera sees, as light falling on the phone. */
const cone = (eye, ...edge) => `<svg style="left:0;top:0" width="12000" height="2868"><defs><linearGradient id="light" x1="0" y1="${eye[1]}" x2="0" y2="${edge[2][1]}" gradientUnits="userSpaceOnUse"><stop stop-color="${mint}" stop-opacity=".62"/><stop offset="1" stop-color="${mint}" stop-opacity=".1"/></linearGradient></defs><polygon points="${[eye, ...edge].map(String).join(" ")}" fill="url(#light)"/></svg>`

/** A small camera, seen from the side. The lens sits at x, y. */
const camera = (x, y, scale) => `<svg style="left:${x - 60 * scale}px;top:${y - 210 * scale}px;overflow:visible" width="${420 * scale}" height="${300 * scale}" viewBox="0 0 420 300">
  <path d="M300 -400V96" stroke="#dcd8cc" stroke-width="34"/><rect x="236" y="70" width="128" height="46" rx="20" fill="#dcd8cc"/>
  <g transform="rotate(-32 210 160)"><rect x="50" y="104" width="300" height="124" rx="62" fill="${colors.bone}"/><path d="M50 166a62 62 0 0 1 62-62h22v124h-22a62 62 0 0 1-62-62z" fill="#051213"/><circle cx="96" cy="166" r="30" fill="${mint}"/><circle cx="96" cy="166" r="12" fill="#051213"/></g></svg>`

const alertCard = (x, y, scale) => `<div class="alert" style="left:${x}px;top:${y}px;transform:scale(${scale})"><img src="../../assets/icon.svg" alt=""><div><b>${t("Delivery at the door", "Lieferung an der Haustür")}</b><span>${t("Front Door", "Haustür")}</span></div><em>${t("now", "jetzt")}</em></div>`

const searchField = (x, y, width) => `<div class="field" style="left:${x}px;top:${y}px;width:${width}px"><svg width="84" height="84" viewBox="0 0 84 84"><circle cx="35" cy="35" r="24" fill="none" stroke="#051213" stroke-width="9"/><path d="M53 53L74 74" stroke="#051213" stroke-width="9" stroke-linecap="round"/></svg>${t("courier with a parcel", "Kurier mit Paket")}<i></i></div>`

/** Paw prints, each turned towards the next one. */
const paws = (points) => points.map(([x, y], i) => {
  const [a, b] = i < points.length - 1 ? [points[i], points[i + 1]] : [points[i - 1], points[i]]
  const turn = (Math.atan2(b[1] - a[1], b[0] - a[0]) * 180) / Math.PI + 90
  return `<svg style="left:${x - 60}px;top:${y - 60}px;transform:rotate(${turn}deg)" width="120" height="120" viewBox="0 0 120 120" fill="${amber}"><path d="M60 58c20 0 34 20 34 36 0 14-14 16-34 16s-34-2-34-16c0-16 14-36 34-36z"/><ellipse cx="20" cy="52" rx="12" ry="17" transform="rotate(-24 20 52)"/><ellipse cx="45" cy="28" rx="12" ry="18"/><ellipse cx="75" cy="28" rx="12" ry="18"/><ellipse cx="100" cy="52" rx="12" ry="17" transform="rotate(24 100 52)"/></svg>`
}).join("")

/** A zone as it's drawn in the app, with its handles. */
const zone = (points) => `<svg style="left:0;top:0" width="14000" height="2868"><polygon points="${points.map(String).join(" ")}" fill="${mint}" fill-opacity=".28" stroke="${mint}" stroke-width="12" stroke-linejoin="round"/>${points.map(([x, y]) => `<circle cx="${x}" cy="${y}" r="27" fill="#fff" stroke="${mint}" stroke-width="12"/>`).join("")}</svg>`

const key = (x, y, scale) => `<svg style="left:${x}px;top:${y}px;transform:scale(${scale}) rotate(-9deg);transform-origin:0 0" width="860" height="320" viewBox="0 0 860 320"><path fill="${amber}" fill-rule="evenodd" d="M160 0a160 160 0 1 1 0 320a160 160 0 0 1 0-320zM118 104a56 56 0 1 0 0 112a56 56 0 0 0 0-112z"/><path fill="${amber}" d="M290 118H790l58 46-58 46h-36l-34-34-34 34h-46l-34-34-34 34H290z"/></svg>`

let current = "iphone"
function canvas(name) {
  current = name
  const { width, slides, layers } = canvases[name]
  return slides.map((s, i) => `<div class="ground" style="left:${i * width}px;width:${width + 1}px;background:${colors[s.ground]}"></div>`).join("") + layers().join("") +
    slides.map((s, i) => `<h1 class="${name} ${s.ground} ${s.low ? "low" : ""}" style="left:${i * width}px;width:${width}px">${s.text}</h1>`).join("")
}

const only = query.get("slide"), strip = query.get("strip")
const name = strip ?? (only?.startsWith("ipad") ? "ipad" : "iphone"), { width, height, slides } = canvases[name]
const index = only ? slides.findIndex((s) => s.id === only) : 0
document.body.innerHTML = `<main style="width:${only ? width : width * slides.length}px;height:${height}px"><div style="position:absolute;left:${-index * width}px;top:0;height:${height}px">${canvas(name)}</div></main>`
