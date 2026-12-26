const slides = [
  { id: "01-live", ground: "bone", screen: "live", text: { en: "Every camera, live", de: "Alle Kameras live im Blick" } },
  { id: "02-recording", ground: "night", screen: "recording", text: { en: "Drag through the whole day", de: "Mit dem Finger durch den ganzen Tag" } },
  { id: "03-review", ground: "bone", screen: "review", low: true, text: { en: "See what happened while you were out", de: "Sieh nach, was los war, als du weg warst" } },
  { id: "04-search", ground: "green", screen: "search", text: { en: "Describe it to find it", de: "Beschreib, was du suchst" } },
  { id: "05-object", ground: "bone", screen: "object", text: { en: "Meet every visitor, even the cat", de: "Jeder Besuch, auch der von der Katze" } },
  { id: "06-zones", ground: "night", screen: "zones", low: true, text: { en: "Set up Frigate from your phone", de: "Frigate einstellen, direkt am iPhone" } },
  { id: "07-proxy", ground: "bone", screen: "proxy", text: { en: "Works behind your proxy, mTLS included", de: "Auch hinter deinem Proxy und mit mTLS" }, dots: { en: [886, 1108], de: [790, 1012] } },
  { id: "ipad-01-live", ground: "bone", screen: "live", text: { en: "Every camera, live", de: "Alle Kameras live im Blick" } },
  { id: "ipad-02-recording", ground: "night", screen: "recording", text: { en: "Drag through the whole day", de: "Mit dem Finger durch den ganzen Tag" } },
  { id: "ipad-03-review", ground: "bone", screen: "review", text: { en: "See what happened while you were out", de: "Sieh nach, was los war, als du weg warst" } },
  { id: "ipad-04-search", ground: "green", screen: "search", text: { en: "Describe it to find it", de: "Beschreib, was du suchst" } },
  { id: "ipad-05-zones", ground: "bone", screen: "zones", text: { en: "Set up Frigate from your iPad", de: "Frigate einstellen, direkt am iPad" } },
]

const query = new URLSearchParams(location.search), language = query.get("lang") ?? "en", only = query.get("slide")
document.documentElement.lang = language
if (only) document.body.classList.add("single")
for (const slide of slides) {
  if (only && slide.id !== only) continue
  const device = slide.id.startsWith("ipad") ? "ipad" : "iphone", section = document.createElement("section")
  section.className = `slide ${device} ${slide.ground}`
  const dots = (slide.dots?.[language] ?? []).map((y) => `<span class="dots" style="top:${(y / 2868) * 100}%">${"●".repeat(16)}</span>`).join("")
  section.innerHTML = `<h1 class="${slide.low ? "bottom" : "top"}">${slide.text[language]}</h1>
    <div class="device ${slide.low ? "high" : "low"}"><div class="screen"><img src="assets/screens/${language}/${device}-${slide.screen}.jpg" alt="">${dots}</div></div>`
  document.body.append(section)
}
