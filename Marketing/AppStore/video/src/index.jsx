import { Composition, registerRoot } from "remotion"
import { Film } from "./Film.jsx"

const sizes = { header: [3840, 1646], search: [3240, 2160], universal: [5244, 2950] }

registerRoot(() => Object.entries(sizes).map(([id, [width, height]]) => (
  <Composition key={id} id={id} component={Film} width={width} height={height} fps={30} durationInFrames={450} defaultProps={{ language: "en", offsets: { phone: 0, pad: 0 } }} />
)))
