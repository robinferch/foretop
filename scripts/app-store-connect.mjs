// Asks App Store Connect about the app. Needs KEY_ID, ISSUER_ID and KEY_FILE.
// app-store-connect.mjs app <bundle id>            fails if the app doesn't exist there
// app-store-connect.mjs build <bundle id> <number> waits until Apple has processed the build
import { sign } from "node:crypto"
import { readFileSync } from "node:fs"

const { KEY_ID, ISSUER_ID, KEY_FILE } = process.env, [command, bundleID, number] = process.argv.slice(2)
const stop = (text) => { console.error(`::error::${text}`); process.exit(1) }

async function get(path, query) {
  const now = Math.floor(Date.now() / 1000), part = (value) => Buffer.from(JSON.stringify(value)).toString("base64url")
  const text = `${part({ alg: "ES256", kid: KEY_ID, typ: "JWT" })}.${part({ iss: ISSUER_ID, iat: now, exp: now + 600, aud: "appstoreconnect-v1" })}`
  const token = `${text}.${sign("sha256", Buffer.from(text), { key: readFileSync(KEY_FILE), dsaEncoding: "ieee-p1363" }).toString("base64url")}`
  const answer = await fetch(`https://api.appstoreconnect.apple.com/v1/${path}?${new URLSearchParams(query)}`, { headers: { authorization: `Bearer ${token}` } })
  if (answer.status === 401 || answer.status === 403) stop(`App Store Connect refused the key (${answer.status}): ${(await answer.json()).errors?.[0]?.detail ?? ""}`)
  if (!answer.ok) throw new Error(`App Store Connect answered ${answer.status}`)
  return (await answer.json()).data
}

const app = (await get("apps", { "filter[bundleId]": bundleID })).find((app) => app.attributes.bundleId === bundleID)
if (!app) stop(`There is no app with the bundle ID ${bundleID} in App Store Connect yet. Create it under Apps, + , New App.`)
console.log(`Found ${app.attributes.name}`)

if (command === "build") {
  for (let left = 90; ; left--) {
    let build, upload
    try {
      build = (await get("builds", { "filter[app]": app.id, "filter[version]": number }))[0]
      // A build Apple rejects at the door only shows up here.
      upload = (await get(`apps/${app.id}/buildUploads`, { "filter[cfBundleVersion]": number }))[0]
    } catch (error) { console.log(error.message) }
    const state = build?.attributes.processingState ?? `upload ${upload?.attributes.state?.state ?? "not listed yet"}`
    console.log(`Build ${number}: ${state}`)
    if (state === "VALID") break
    if (upload?.attributes.state?.state === "FAILED") stop(`Apple rejected build ${number}: ${upload.attributes.state.errors.map((error) => `${error.code} ${error.description}`).join(" ")}`)
    if (state === "FAILED" || state === "INVALID") stop(`Apple rejected build ${number} while processing it. The reason is in the email from App Store Connect.`)
    if (!left) stop(`Apple is still processing build ${number}. Look in App Store Connect.`)
    await new Promise((resolve) => setTimeout(resolve, 20000))
  }
}
