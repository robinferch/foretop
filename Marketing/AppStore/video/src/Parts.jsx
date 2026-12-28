import { Img, OffthreadVideo, staticFile } from "remotion"
import { colors, font } from "./style.js"

const shadow = "0 0.6em 1.6em rgb(0 20 20 / .34)"

/** An iPhone or iPad around a recording of the app. */
export const Device = ({ kind, x, y, width, from, language, children }) => {
  const phone = kind === "phone", frame = width * (phone ? 0.023 : 0.0212), radius = width * (phone ? 0.161 : 0.044), inner = width - 2 * frame
  const height = inner * (phone ? 2868 / 1320 : 2064 / 2752)
  return (
    <div style={{ position: "absolute", left: x, top: y, width, padding: frame, borderRadius: radius, background: "#0a0c0d", boxShadow: "inset 0 0 0 5px #33393a, 0 40px 110px rgb(0 20 20 / .35)" }}>
      <div style={{ position: "relative", width: inner, height, overflow: "hidden", borderRadius: radius - frame, background: "#fff" }}>
        <OffthreadVideo muted src={staticFile(`${kind}-${language}.mp4`)} trimBefore={from} style={{ width: inner, height, display: "block" }} />
        {children}
        {phone && <i style={{ position: "absolute", left: "35.6%", top: width * 0.026, width: "28.8%", height: width * 0.081, borderRadius: 999, background: "#000" }} />}
      </div>
    </div>
  )
}

export const Alert = ({ language, size, style }) => (
  <div style={{ position: "absolute", display: "flex", alignItems: "center", gap: "0.7em", width: "20.6em", padding: "0.78em 0.9em 0.78em 0.78em", borderRadius: "1.35em", background: "#fff", color: colors.ink, boxShadow: shadow, font: `400 ${size}px/1.26 ${font}`, letterSpacing: "-.01em", ...style }}>
    <Img src={staticFile("icon.svg")} style={{ width: "2.45em" }} />
    <div style={{ flex: 1 }}><b>{language === "de" ? "Lieferung an der Haustür" : "Delivery at the door"}</b><br />{language === "de" ? "Haustür" : "Front Door"}</div>
    <span style={{ alignSelf: "start", fontSize: ".8em", color: "#66706d" }}>{language === "de" ? "jetzt" : "now"}</span>
  </div>
)

const wave = (i) => 26 + 74 * Math.abs(Math.sin(i * 0.63) * Math.sin(i * 0.17 + 1)) + 30 * Math.abs(Math.sin(i * 1.9))
const isAlert = (i) => (i > 44 && i < 51) || (i > 78 && i < 83) || (i > 108 && i < 116)

/** The app's timeline, magnified, sliding under its playhead. */
export const Timeline = ({ language, width, scroll, style }) => {
  const scale = width / 1500
  return (
    <div style={{ position: "absolute", width, height: 330 * scale, borderRadius: 72 * scale, overflow: "hidden", background: "#fff", boxShadow: "0 30px 90px rgb(0 20 20 / .34)", ...style }}>
      <svg width="100%" height="100%" viewBox="0 0 1500 330" fontFamily={font}>
        <g transform={`translate(${-scroll})`}>
          {Array.from({ length: 140 }, (_, i) => { const size = isAlert(i) ? 150 + 20 * Math.sin(i * 2) : wave(i); return <rect key={i} x={24 + i * 24} y={132 - size / 2} width="14" height={size} rx="7" fill={isAlert(i) ? colors.red : "#b9bfbc"} /> })}
          {Array.from({ length: 8 }, (_, i) => <text key={i} x={180 + i * 420} y="292" textAnchor="middle" fontSize="38" fontWeight="500" fill="#66706d">{language === "de" ? `${String(5 + i).padStart(2, "0")}:00` : i < 7 ? `${5 + i} AM` : "12 PM"}</text>)}
        </g>
        <path d="M750 20V244" stroke={colors.green} strokeWidth="9" strokeLinecap="round" /><circle cx="750" cy="132" r="21" fill={colors.green} />
      </svg>
    </div>
  )
}
