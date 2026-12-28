import { AbsoluteFill, Easing, Img, OffthreadVideo, Sequence, staticFile, useCurrentFrame, useVideoConfig } from "remotion"
import courier from "./courier.json"
import { Alert, Device, Timeline } from "./Parts.jsx"
import { eye, Plan, route } from "./Plan.jsx"
import { arrive, between, colors, ease, font } from "./style.js"

// 0 plan of the house · 132 the lens opens onto the real picture · 236 it shrinks into the app · 408 the lens closes
const OPEN = 132, SHRINK = 236, CLOSE = 408
/** The camera's picture on the iPhone's screen, which is 1320 × 2868. */
const picture = { top: 348, height: 742.5 }

const box = (seconds) => {
  const at = Math.min(Math.max(seconds * courier.rate, 0), courier.boxes.length - 1.001), i = Math.floor(at)
  return courier.boxes[i].map((value, k) => between(value, courier.boxes[i + 1][k], at - i))
}

const layouts = {
  wide: (w, h) => ({ phone: { x: w * 0.145, y: h * 0.19, width: w * 0.178 }, pad: { x: w * 0.29, y: h * 0.17, width: w * 0.565 }, alert: { left: w * 0.655, top: h * 0.085, size: w * 0.0148 }, timeline: { left: w * 0.5, top: h * 0.735, width: w * 0.4 }, cat: { left: w * 0.41, width: w * 0.075 } }),
  tall: (w, h) => ({ phone: { x: w * 0.075, y: h * 0.27, width: w * 0.235 }, pad: { x: w * 0.235, y: h * 0.2, width: w * 0.71 }, alert: { left: w * 0.56, top: h * 0.11, size: w * 0.0175 }, timeline: { left: w * 0.43, top: h * 0.77, width: w * 0.5 }, cat: { left: w * 0.42, width: w * 0.1 } }),
}

export const Film = ({ language, offsets }) => {
  const frame = useCurrentFrame(), { width, height, durationInFrames: length, fps } = useVideoConfig()
  const layout = (width / height > 2 ? layouts.wide : layouts.tall)(width, height)

  // The plan fills the frame like an SVG with "slice", so points on it can be found on screen.
  const cover = Math.max(width / 3840, height / 2560), onScreen = ([x, y]) => [width / 2 + (x - 1920) * cover, height / 2 + (y - 1280) * cover]
  const push = ease(frame, [92, OPEN + 30], [1, 3.4]), target = onScreen(route(1)), isPlan = frame < OPEN + 34 || frame >= CLOSE
  const planFrame = frame >= CLOSE ? frame - length : frame

  // The real picture: first the whole frame, then the one on the iPhone.
  const open = ease(frame, [OPEN, OPEN + 30], [0, 1], Easing.in(Easing.cubic)), corner = ([x, y]) => Math.hypot(Math.max(x, width - x), Math.max(y, height - y)), reach = corner(target)
  const shrink = ease(frame, [SHRINK, SHRINK + 40], [0, 1]), rim = layout.phone.width * 0.023, unit = (layout.phone.width - 2 * rim) / 1320
  const fullWidth = Math.max(width, (height * 16) / 9) * between(1.0, 1.05, ease(frame, [OPEN, SHRINK], [0, 1], (t) => t))
  const video = {
    left: between((width - fullWidth) / 2, layout.phone.x + rim, shrink), top: between(-(fullWidth * 9 / 16 - height) * 0.42, layout.phone.y + rim + picture.top * unit, shrink), width: between(fullWidth, 1320 * unit, shrink),
  }
  const seconds = 1 + (frame - OPEN) / fps, [bx, by, bw, bh] = box(seconds), videoHeight = (video.width * 9) / 16, line = Math.max(video.width * 0.0032, 4)
  const tracked = ease(frame, [OPEN + 26, OPEN + 40], [0, 1]) * ease(frame, [SHRINK + 26, SHRINK + 38], [1, 0])

  // The devices
  const rise = ease(frame, [SHRINK + 4, SHRINK + 44], [1, 0], Easing.bezier(0.2, 0.7, 0.2, 1)), frameIn = ease(frame, [SHRINK + 24, SHRINK + 40], [0, 1])
  const alert = arrive(frame, SHRINK + 66), timeline = arrive(frame, SHRINK + 82), cat = arrive(frame, SHRINK + 90, 28) * ease(frame, [CLOSE - 8, CLOSE + 8], [1, 0])
  const close = ease(frame, [CLOSE, length - 4], [1, 0], Easing.inOut(Easing.quad)), closing = onScreen(eye)
  const appFrom = (key) => Math.round((offsets[key] + (SHRINK - OPEN) / fps + 1) * fps)

  return (
    <AbsoluteFill style={{ background: colors.night, overflow: "hidden" }}>
      {isPlan && <AbsoluteFill style={{ transform: `scale(${frame >= CLOSE ? 1 : push})`, transformOrigin: `${target[0]}px ${target[1]}px` }}><Plan frame={planFrame < 0 ? planFrame + length : planFrame} length={length} /></AbsoluteFill>}

      {frame >= SHRINK && <AbsoluteFill style={{ clipPath: frame >= CLOSE ? `circle(${close * corner(closing)}px at ${closing[0]}px ${closing[1]}px)` : undefined }}>
        <AbsoluteFill style={{ background: colors.green }} />
        <Sequence from={SHRINK} layout="none">
          <AbsoluteFill style={{ transform: `translateY(${rise * height * 1.05}px)` }}>
            <Img src={staticFile("cat.png")} style={{ position: "absolute", left: layout.cat.left, top: layout.pad.y - cat * layout.cat.width * 0.92, width: layout.cat.width }} />
            <Device kind="pad" {...layout.pad} from={appFrom("pad")} language={language} />
          </AbsoluteFill>
          <AbsoluteFill style={{ opacity: frameIn }}><Device kind="phone" {...layout.phone} from={appFrom("phone")} language={language} /></AbsoluteFill>
        </Sequence>
        <Timeline language={language} width={layout.timeline.width} scroll={between(300, 1190, ease(frame, [SHRINK + 84, CLOSE + 10], [0, 1], Easing.inOut(Easing.quad)))} style={{ left: layout.timeline.left, top: layout.timeline.top + (1 - timeline) * height * 0.4 }} />
        <Alert language={language} size={layout.alert.size} style={{ left: layout.alert.left, top: layout.alert.top - (1 - alert) * height * 0.35 }} />
      </AbsoluteFill>}

      {frame >= OPEN && frame < SHRINK + 46 && <AbsoluteFill style={{ clipPath: open < 1 ? `circle(${open * reach}px at ${target[0]}px ${target[1]}px)` : undefined, opacity: ease(frame, [SHRINK + 38, SHRINK + 45], [1, 0]) }}>
        <div style={{ position: "absolute", ...video, height: videoHeight, overflow: "hidden" }}>
          <Sequence from={OPEN} layout="none"><OffthreadVideo muted src={staticFile("courier.mp4")} trimBefore={fps} style={{ width: "100%", height: "100%", display: "block" }} /></Sequence>
          <div style={{ position: "absolute", opacity: tracked, left: `${bx * 100 - 1.2}%`, top: `${by * 100 - 2}%`, width: `${bw * 100 + 2.4}%`, height: `${bh * 100 + 6}%`, border: `${line}px solid ${colors.amber}` }}>
            <div style={{ position: "absolute", left: -line, bottom: "100%", padding: ".2em .5em .24em", background: colors.amber, color: colors.ink, font: `700 ${video.width * 0.0125}px/1.2 ${font}`, whiteSpace: "nowrap" }}>Person</div>
          </div>
        </div>
      </AbsoluteFill>}
      {open > 0 && open < 1 && <div style={{ position: "absolute", left: target[0] - open * reach, top: target[1] - open * reach, width: 2 * open * reach, height: 2 * open * reach, borderRadius: "50%", border: `${10 + open * 26}px solid ${colors.amber}` }} />}
    </AbsoluteFill>
  )
}
