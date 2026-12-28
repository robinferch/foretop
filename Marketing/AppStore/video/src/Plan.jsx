import { colors, ease } from "./style.js"

// The house from above, with what each camera sees. Drawn on 3840 × 2560; the header shows the middle.
const cameras = [
  { at: [1742, 1412], turn: 158, reach: 1060, spread: 46, sway: 5, key: "path" },
  { at: [2010, 1512], turn: 96, reach: 620, spread: 58, sway: -7 },
  { at: [3162, 1412], turn: 38, reach: 640, spread: 54, sway: 8 },
  { at: [1758, 790], turn: 222, reach: 760, spread: 52, sway: 7 },
  { at: [2752, 772], turn: 318, reach: 800, spread: 56, sway: -6 },
]
const trees = [[720, 640, 150], [980, 480, 110], [560, 960, 105], [1240, 760, 125], [3560, 1660, 150], [3420, 1950, 110], [620, 2060, 140], [900, 2240, 105], [2060, 420, 120], [2360, 330, 90], [3640, 470, 120], [1500, 2100, 95]]

/** Where the courier is at this frame, along the paved path. */
export const route = (t) => {
  const points = [[-80, 1700], [520, 1720], [760, 1470], [1330, 1500]]
  const u = 1 - t
  return [0, 1].map((i) => u ** 3 * points[0][i] + 3 * u * u * t * points[1][i] + 3 * u * t * t * points[2][i] + t ** 3 * points[3][i])
}
export const eye = cameras[0].at

const sector = ([x, y], reach, turn, spread) => {
  const point = (angle) => [x + reach * Math.cos((angle * Math.PI) / 180), y + reach * Math.sin((angle * Math.PI) / 180)].join(" ")
  return `M${x} ${y}L${point(turn - spread / 2)}A${reach} ${reach} 0 0 1 ${point(turn + spread / 2)}Z`
}

export const Plan = ({ frame, length }) => {
  const walk = ease(frame, [4, 138], [0, 1], (t) => t), seen = ease(frame, [62, 74], [0, 1]), [x, y] = route(walk)
  const trail = Array.from({ length: Math.floor(walk * 34) }, (_, i) => route(((i + 0.5) / 34)))
  const isHere = frame >= 4 && frame < length - 60
  return (
    <svg viewBox="0 0 3840 2560" width="100%" height="100%" preserveAspectRatio="xMidYMid slice" style={{ position: "absolute" }}>
      <defs>
        {cameras.map((c, i) => (
          <radialGradient key={i} id={`light${i}`} gradientUnits="userSpaceOnUse" cx={c.at[0]} cy={c.at[1]} r={c.reach}>
            <stop stopColor={colors.mint} stopOpacity={0.62} /><stop offset="1" stopColor={colors.mint} stopOpacity={0.04} />
          </radialGradient>
        ))}
        <radialGradient id="found" gradientUnits="userSpaceOnUse" cx={eye[0]} cy={eye[1]} r={1060}><stop stopColor={colors.amber} stopOpacity={0.8} /><stop offset="1" stopColor={colors.amber} stopOpacity={0.12} /></radialGradient>
      </defs>
      <rect x="-2000" y="-2000" width="8000" height="7000" fill="#12302d" />
      {/* Street, pavement and the paved path */}
      <rect x="-2000" y="-2000" width="2240" height="7000" fill="#0b1b1d" />
      <path d="M-40 -2000V5000" stroke="#23403e" strokeWidth="14" strokeDasharray="120 100" />
      <rect x="240" y="-2000" width="120" height="7000" fill="#1c3b38" />
      <path d="M360 1740C620 1740 760 1480 1330 1500H1760" fill="none" stroke="#2b524c" strokeWidth="150" />
      <path d="M360 1740C620 1740 760 1480 1330 1500H1760" fill="none" stroke="#12302d" strokeWidth="154" strokeDasharray="8 104" />
      {/* Drive with a car */}
      <rect x="2790" y="1480" width="360" height="3000" fill="#1c3b38" />
      <g transform="translate(2870 1760)"><rect width="200" height="410" rx="66" fill="#c9c5b8" /><path d="M24 118q76-34 152 0l-14 66H38zM34 318h132l10 52q-76 26-152 0z" fill="#0b1b1d" /><rect x="34" y="196" width="132" height="110" rx="16" fill="#dcd8cb" /></g>
      {/* Pool and terrace */}
      <rect x="2900" y="420" width="640" height="360" rx="40" fill="#1c3b38" /><rect x="2945" y="465" width="550" height="270" rx="110" fill="#1f7f86" />
      <path d="M3030 560q60-36 120 0t120 0t120 0M3060 650q60-36 120 0t120 0t120 0" fill="none" stroke="#58b9bd" strokeWidth="10" strokeLinecap="round" />
      {/* Fence */}
      <path d="M430 1610V200H3760V2420H3160M2780 2420H430V1860" fill="none" stroke="#2f5a53" strokeWidth="16" strokeLinejoin="round" />
      {trees.map(([cx, cy, r], i) => (
        <g key={i} transform={`rotate(${Math.sin(((frame / length) * 2 + i * 0.13) * 2 * Math.PI) * 4} ${cx} ${cy})`}>
          <path fill={i % 2 ? "#1d5146" : "#24614f"} d={`${Array.from({ length: 9 }, (_, k) => { const a = (k / 9) * 2 * Math.PI + i; return `M${cx + Math.cos(a) * r * 0.62} ${cy + Math.sin(a) * r * 0.62}m${-r * 0.42} 0a${r * 0.42} ${r * 0.42} 0 1 0 ${r * 0.84} 0a${r * 0.42} ${r * 0.42} 0 1 0 ${-r * 0.84} 0` }).join("")}M${cx - r * 0.7} ${cy}a${r * 0.7} ${r * 0.7} 0 1 0 ${r * 1.4} 0a${r * 0.7} ${r * 0.7} 0 1 0 ${-r * 1.4} 0`} />
          <circle cx={cx - r * 0.2} cy={cy - r * 0.24} r={r * 0.34} fill="#fff" opacity="0.06" />
        </g>
      ))}
      {/* What the cameras see */}
      {cameras.map((c, i) => {
        const turn = c.turn + c.sway * Math.sin(((frame / length) * 2 + i * 0.21) * 2 * Math.PI) * (c.key ? 1 - seen : 1), shape = sector(c.at, c.reach, turn, c.spread)
        return <g key={i}><path d={shape} fill={`url(#light${i})`} opacity={c.key ? 1 - seen : 1} />{c.key && <path d={shape} fill="url(#found)" opacity={isHere ? seen : 0} />}</g>
      })}
      {/* House and garage */}
      <path d="M1760 780H2760V980H3170V1400H2760V1500H1760Z" fill="#051213" opacity="0.35" transform="translate(26 34)" />
      <path d="M2700 980H3170V1400H2700Z" fill="#d5d0c2" /><path d="M2700 1190H3170V1400H2700Z" fill="#bdb8aa" />
      <path d="M1760 780H2760L2400 1140H2120Z" fill="#f2efe6" /><path d="M1760 1500H2760L2400 1140H2120Z" fill="#cfcabb" /><path d="M1760 780V1500L2120 1140Z" fill="#e2ded1" /><path d="M2760 780V1500L2400 1140Z" fill="#ddd8ca" />
      <rect x="2480" y="850" width="86" height="86" fill="#a8a395" /><rect x="2498" y="868" width="50" height="50" fill="#5c5a52" />
      {cameras.map((c, i) => <g key={i}><circle cx={c.at[0]} cy={c.at[1]} r="34" fill={colors.ink} /><circle cx={c.at[0]} cy={c.at[1]} r="15" fill={c.key && isHere && seen > 0.5 ? colors.amber : colors.mint} /></g>)}
      {/* The courier, tracked */}
      {isHere && <>
        {trail.map(([tx, ty], i) => <circle key={i} cx={tx} cy={ty} r="9" fill={colors.amber} opacity={0.75} />)}
        <circle cx={x} cy={y} r="30" fill="#fff" /><circle cx={x} cy={y} r="18" fill={colors.red} />
        <rect x={x - 78} y={y - 78} width="156" height="156" fill="none" stroke={colors.amber} strokeWidth="12" opacity={seen} transform={`rotate(0) translate(${x} ${y}) scale(${2.2 - 1.2 * seen}) translate(${-x} ${-y})`} />
      </>}
    </svg>
  )
}
