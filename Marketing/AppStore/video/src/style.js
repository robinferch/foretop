import { Easing, interpolate } from "remotion"

export const colors = { bone: "#f2efe6", night: "#0d2022", green: "#0b7a5c", mint: "#3ddba5", amber: "#ffb545", red: "#e5484d", ink: "#051213" }
export const font = "-apple-system, BlinkMacSystemFont, system-ui, sans-serif"

const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" }
/** Moves from a to b between two frames: slow, fast, slow. */
export const ease = (frame, [from, to], [a, b], easing = Easing.bezier(0.65, 0, 0.2, 1)) => interpolate(frame, [from, to], [a, b], { ...clamp, easing })
/** Arrives with a little swing. */
export const arrive = (frame, from, length = 26) => interpolate(frame, [from, from + length], [0, 1], { ...clamp, easing: Easing.out(Easing.back(1.4)) })
export const between = (a, b, t) => a + (b - a) * t
