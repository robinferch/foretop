// Builds the website in docs/ from the texts below and the app's privacy policy: node scripts/site.mjs
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from "node:fs"

const root = new URL("../", import.meta.url), read = (path) => readFileSync(new URL(path, root), "utf8")
const escape = (text) => text.replace(/&/g, "&amp;").replace(/</g, "&lt;")
const inline = (text) => escape(text)
  .replace(/`([^`]+)`/g, "<code>$1</code>")
  .replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>")
  .replace(/\[([^\]]+)\]\(([^)]+)\)/g, '<a href="$2">$1</a>')
  .replace(/(?<![\w/:])([\w.]+@[\w.]+\.\w+)/g, '<a href="mailto:$1">$1</a>')

/** Headings, paragraphs, lists and links: all these texts need. */
function markdown(text) {
  return text.trim().split(/\n{2,}/).map((block) => {
    const heading = /^(#+) (.*)$/.exec(block)
    if (heading) return `<h${heading[1].length}>${inline(heading[2])}</h${heading[1].length}>`
    const lines = block.split("\n")
    for (const [tag, mark] of [["ul", /^- /], ["ol", /^\d+\. /]]) if (mark.test(block)) return `<${tag}>${lines.map((line) => `<li>${inline(line.replace(mark, ""))}</li>`).join("")}</${tag}>`
    return `<p>${lines.map(inline).join("<br>")}</p>`
  }).join("\n")
}

const words = {
  en: { home: "./", other: "Deutsch", support: "Support", privacy: "Privacy", source: "Source code", skip: "Skip to content",
    foot: "Foretop is an independent project. It isn't made by or affiliated with Frigate, Inc. Frigate is a trademark of Frigate, Inc.", footage: "The pictures show stock footage from [Mixkit](https://mixkit.co/license/#videoFree)." },
  de: { home: "./", other: "English", support: "Support", privacy: "Datenschutz", source: "Quellcode", skip: "Zum Inhalt",
    foot: "Foretop ist ein unabhängiges Projekt und gehört nicht zu Frigate, Inc. Frigate ist eine Marke von Frigate, Inc.", footage: "Die Bilder zeigen Archivvideos von [Mixkit](https://mixkit.co/license/#videoFree)." },
}

function page(language, file, title, description, body) {
  const w = words[language], up = language === "de" ? "../" : "", name = file === "index.html" ? "" : file, address = "https://robinferch.github.io/foretop/"
  return `<!doctype html>
<html lang="${language}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}</title>
<meta name="description" content="${description}">
<meta property="og:title" content="${title}">
<meta property="og:description" content="${description}">
<meta property="og:image" content="${address}assets/share.jpg">
<meta name="color-scheme" content="light dark">
<link rel="icon" href="${up}assets/icon.svg" type="image/svg+xml">
<link rel="apple-touch-icon" href="${up}assets/icon.png">
<link rel="alternate" hreflang="en" href="${address}${name}">
<link rel="alternate" hreflang="de" href="${address}de/${name}">
<link rel="stylesheet" href="${up}assets/style.css">
</head>
<body>
<a class="skip" href="#content">${w.skip}</a>
<header>
<a class="name" href="${w.home}"><img src="${up}assets/icon.svg" width="36" height="36" alt="">Foretop</a>
<nav><a href="support.html">${w.support}</a><a href="privacy.html">${w.privacy}</a><a href="https://github.com/robinferch/foretop">${w.source}</a><a href="${language === "de" ? "../" : "de/"}${name}" hreflang="${language === "de" ? "en" : "de"}">${w.other}</a></nav>
</header>
<main id="content">
${body}
</main>
<footer>
<p>${w.foot}</p>
<p>${inline(w.footage)} <a href="mailto:mail@robinferch.me">mail@robinferch.me</a></p>
</footer>
</body>
</html>
`
}

const phone = (language, up, name, alt) => `<img class="phone" src="${up}assets/${language}-${name}.webp" width="660" height="1434" alt="${alt}" loading="lazy">`

const landing = {
  en: ["Foretop: a Frigate client for iPhone and iPad", "A native iPhone and iPad app for Frigate, the network video recorder you host yourself.", (up) => `
<section class="intro">
<h1>Your Frigate cameras on iPhone and iPad</h1>
<p>Foretop is a native app for Frigate, the network video recorder you host yourself. Watch live, go through recordings and change settings without opening the web interface.</p>
<p>It isn't in the App Store yet. Until then you can <a href="https://github.com/robinferch/foretop#building">build it yourself</a>.</p>
</section>
<img class="tablet" src="${up}assets/en-ipad.webp" width="1600" height="1200" alt="Foretop on iPad with six live cameras. A courier walks up the front path.">
<section class="row">
<div><h2>Run through a day with your finger</h2><p>Drag the timeline and the picture follows. Wide bars mean movement, a red dot marks an alert. Let go and the recording plays from there.</p><p>Clips can be saved, shared or exported on the server.</p></div>
${phone("en", up, "recording", "A recording of a delivery at the front door, with the timeline below")}
</section>
<section class="row">
<div><h2>Look up what happened</h2><p>Alerts, detections and motion are sorted by the hour. Tap one to play it, and it's marked as reviewed.</p><p>If semantic search is on in Frigate, you can describe what you're looking for.</p></div>
${phone("en", up, "review", "A list of alerts from the last 24 hours")}
</section>
<section class="row">
<div><h2>Get past your own front door</h2><p>Many servers sit behind an access proxy. Foretop can send your own headers with every request, for example for Cloudflare Access, Authelia or Pangolin, and it can identify itself with a client certificate (mTLS). The Frigate login comes after that.</p><p>At home, it can use a second address on your network.</p></div>
${phone("en", up, "proxy", "The connection settings with custom headers and a client certificate")}
</section>
<section class="row">
<div><h2>Change how Frigate works</h2><p>Settings for all cameras or a single one, zones and masks you draw on the picture, users and roles, logs, faces and classification. There's also an editor for the configuration file.</p></div>
${phone("en", up, "zones", "A zone drawn on the picture of a front path")}
</section>
<section class="text">
<h2>What you need</h2>
<ul><li>Frigate 0.18 or later</li><li>An iPhone or iPad with iOS or iPadOS 26</li><li>For alerts: a small relay, which you can run in Docker</li></ul>
<p>Foretop has no account, no ads and no analytics. The app talks to your server and nobody else, apart from the few cases listed in the <a href="privacy.html">privacy policy</a>.</p>
</section>`],
  de: ["Foretop: Frigate auf iPhone und iPad", "Eine native App für iPhone und iPad für Frigate, den Netzwerk-Videorekorder, den du selbst betreibst.", (up) => `
<section class="intro">
<h1>Deine Frigate-Kameras auf iPhone und iPad</h1>
<p>Foretop ist eine native App für Frigate, den Netzwerk-Videorekorder, den du selbst betreibst. Schau live zu, geh durch Aufnahmen und ändere Einstellungen, ohne die Weboberfläche zu öffnen.</p>
<p>Im App Store gibt es Foretop noch nicht. Bis dahin kannst du die App <a href="https://github.com/robinferch/foretop#building">selbst bauen</a>.</p>
</section>
<img class="tablet" src="${up}assets/de-ipad.webp" width="1600" height="1200" alt="Foretop auf dem iPad mit sechs Live-Kameras. Ein Kurier kommt durch den Vorgarten.">
<section class="row">
<div><h2>Mit dem Finger durch den Tag</h2><p>Zieh an der Zeitleiste, und das Bild läuft mit. Breite Balken bedeuten Bewegung, ein roter Punkt steht für einen Alarm. Lass los, und die Aufnahme spielt ab dort.</p><p>Clips kannst du sichern, teilen oder auf dem Server exportieren.</p></div>
${phone("de", up, "recording", "Aufnahme einer Lieferung an der Haustür, darunter die Zeitleiste")}
</section>
<section class="row">
<div><h2>Nachsehen, was los war</h2><p>Alarme, Erkennungen und Bewegung sind nach Stunden sortiert. Ein Tipp spielt sie ab und markiert sie als geprüft.</p><p>Ist in Frigate die semantische Suche an, kannst du beschreiben, was du suchst.</p></div>
${phone("de", up, "review", "Liste der Alarme der letzten 24 Stunden")}
</section>
<section class="row">
<div><h2>Vorbei an der eigenen Haustür</h2><p>Viele Server stehen hinter einem Zugangsproxy. Foretop schickt auf Wunsch eigene Header mit jeder Anfrage, etwa für Cloudflare Access, Authelia oder Pangolin, und weist sich mit einem Client-Zertifikat aus (mTLS). Erst danach kommt die Anmeldung bei Frigate.</p><p>Zu Hause kann die App eine zweite Adresse in deinem Netz nutzen.</p></div>
${phone("de", up, "proxy", "Verbindungseinstellungen mit eigenen Headern und Client-Zertifikat")}
</section>
<section class="row">
<div><h2>Frigate einstellen</h2><p>Einstellungen für alle Kameras oder nur eine, Zonen und Masken, die du ins Bild zeichnest, Benutzer und Rollen, Protokolle, Gesichter und Klassifizierung. Auch einen Editor für die Konfigurationsdatei gibt es.</p></div>
${phone("de", up, "zones", "Eine Zone im Bild eines Vorgartens")}
</section>
<section class="text">
<h2>Was du brauchst</h2>
<ul><li>Frigate ab Version 0.18</li><li>Ein iPhone oder iPad mit iOS oder iPadOS 26</li><li>Für Mitteilungen: ein kleines Relay, das in Docker läuft</li></ul>
<p>Foretop hat kein Konto, keine Werbung und keine Analyse. Die App spricht nur mit deinem Server, bis auf wenige Fälle, die in der <a href="privacy.html">Datenschutzerklärung</a> stehen.</p>
</section>`],
}

const support = {
  en: ["Support for Foretop", "How to connect Foretop to your Frigate server, turn on alerts and solve problems.", `
# Support

If something here doesn't help, write to mail@robinferch.me or [open an issue on GitHub](https://github.com/robinferch/foretop/issues). Issues are public, so please leave out addresses and passwords.

## Connect to your server

1. Enter the address you use in the browser, for example \`https://frigate.example.com\`. At home it's usually \`https://\` with the server's IP address and port 8971.
2. Enter your Frigate user name and password. Leave both empty if login is turned off or your proxy signs you in.
3. Tap Connect. If the server uses its own certificate, Foretop shows it and asks whether you trust it.

Foretop is made for Frigate 0.18 and later.

## Servers behind a proxy

Open Custom headers and add what your proxy expects. There are templates for Cloudflare Access (a service token), Pangolin and Authorization. The headers go out with every request, including video, before the Frigate login.

If your proxy shows a sign-in page and has no tokens or headers for apps, Foretop can't get past it.

## Client certificates (mTLS)

Export the certificate with its private key as a .p12 or .pfx file, save it in the Files app and import it under Client certificate. Foretop asks for the file's password once and keeps the certificate in the Keychain of this device.

## Home network address

If your server has a second address at home, enter it under Home network address. Foretop tries it first and uses the main address when it can't be reached. iOS asks once whether the app may use the local network.

## Alerts

Apple delivers alerts only from servers that hold a key from the app's publisher. A small relay does that job and passes on what Frigate sends. The alerts are encrypted, so the relay can't read them.

- Notifications have to be turned on in Frigate, with an email address.
- Frigate needs to reach the relay over https on port 443.
- In Foretop, open More, then Notifications, enter the relay's address and turn on alerts.

[How to run the relay](https://github.com/robinferch/foretop/tree/main/relay#readme)

## Common problems

**Live video stays black.** Check the camera in Frigate's web interface first. If it works there, open the camera in Foretop and try another stream or player in the view options.

**A recording is missing.** Frigate keeps recordings only as long as its settings say. Gray areas in the timeline weren't recorded.

**Searching by description finds nothing.** Semantic search has to be on in Frigate, and Frigate needs some time to index older objects.

**The server settings aren't there.** Only accounts with the admin role can change settings.

**I'm locked out by App Lock.** App Lock uses Face ID, Touch ID or your device passcode. If none is set up, turn one on in iOS Settings.
`],
  de: ["Support für Foretop", "So verbindest du Foretop mit deinem Frigate-Server, schaltest Mitteilungen ein und löst Probleme.", `
# Support

Wenn dir hier nichts hilft, schreib an mail@robinferch.me oder [eröffne ein Issue auf GitHub](https://github.com/robinferch/foretop/issues). Issues sind öffentlich, lass Adressen und Passwörter also bitte weg.

## Mit deinem Server verbinden

1. Gib die Adresse ein, die du auch im Browser nutzt, zum Beispiel \`https://frigate.example.com\`. Zu Hause ist das meist \`https://\` mit der IP-Adresse des Servers und Port 8971.
2. Gib deinen Benutzernamen und dein Passwort für Frigate ein. Lass beides leer, wenn die Anmeldung ausgeschaltet ist oder dein Proxy dich anmeldet.
3. Tippe auf „Verbinden“. Nutzt der Server ein eigenes Zertifikat, zeigt Foretop es an und fragt, ob du ihm vertraust.

Foretop ist für Frigate ab Version 0.18 gemacht.

## Server hinter einem Proxy

Öffne „Eigene Header“ und trag ein, was dein Proxy erwartet. Vorlagen gibt es für Cloudflare Access (ein Service-Token), Pangolin und Authorization. Die Header gehen mit jeder Anfrage hinaus, auch bei Video, und zwar vor der Anmeldung bei Frigate.

Zeigt dein Proxy eine Anmeldeseite und bietet weder Tokens noch Header für Apps, kommt Foretop nicht daran vorbei.

## Client-Zertifikate (mTLS)

Exportiere das Zertifikat mit privatem Schlüssel als .p12- oder .pfx-Datei, sichere sie in der App „Dateien“ und importiere sie unter „Client-Zertifikat“. Foretop fragt einmal nach dem Passwort der Datei und legt das Zertifikat im Schlüsselbund dieses Geräts ab.

## Adresse im Heimnetz

Hat dein Server zu Hause eine zweite Adresse, trag sie unter „Adresse im Heimnetz“ ein. Foretop versucht sie zuerst und nutzt die Hauptadresse, wenn sie nicht erreichbar ist. iOS fragt einmal, ob die App das lokale Netzwerk nutzen darf.

## Mitteilungen

Apple stellt Mitteilungen nur von Servern zu, die einen Schlüssel vom Herausgeber der App haben. Das übernimmt ein kleines Relay. Es reicht weiter, was Frigate schickt. Die Mitteilungen sind verschlüsselt, das Relay kann sie nicht lesen.

- In Frigate müssen Benachrichtigungen eingeschaltet sein, mit einer E-Mail-Adresse.
- Frigate muss das Relay über https auf Port 443 erreichen.
- Öffne in Foretop „Mehr“ und dann „Mitteilungen“, trag die Adresse des Relays ein und schalte Mitteilungen ein.

[So betreibst du das Relay](https://github.com/robinferch/foretop/tree/main/relay#readme) (auf Englisch)

## Häufige Probleme

**Live-Video bleibt schwarz.** Prüfe die Kamera zuerst in der Weboberfläche von Frigate. Läuft sie dort, öffne sie in Foretop und wähle in den Ansichtsoptionen einen anderen Stream oder Player.

**Eine Aufnahme fehlt.** Frigate behält Aufnahmen nur so lange, wie es eingestellt ist. Graue Bereiche in der Zeitleiste wurden nicht aufgenommen.

**Die Suche per Beschreibung findet nichts.** In Frigate muss die semantische Suche eingeschaltet sein, und Frigate braucht etwas Zeit, um ältere Objekte zu erfassen.

**Die Servereinstellungen fehlen.** Nur Konten mit der Rolle „admin“ können Einstellungen ändern.

**Die App-Sperre lässt mich nicht hinein.** Sie nutzt Face ID, Touch ID oder den Code deines Geräts. Ist nichts davon eingerichtet, hol das in den iOS-Einstellungen nach.
`],
}

for (const language of ["en", "de"]) {
  const folder = language === "de" ? "docs/de/" : "docs/", up = language === "de" ? "../" : ""
  mkdirSync(new URL(folder, root), { recursive: true })
  const save = (file, title, description, body) => writeFileSync(new URL(folder + file, root), page(language, file, title, description, body))
  save("index.html", landing[language][0], landing[language][1], landing[language][2](up))
  save("support.html", support[language][0], support[language][1], `<article>${markdown(support[language][2])}</article>`)
  const policy = read(`Foretop/Resources/Privacy${language === "de" ? ".de" : ""}.md`)
  save("privacy.html", language === "de" ? "Datenschutzerklärung für Foretop" : "Privacy policy for Foretop", language === "de" ? "Welche Daten Foretop verarbeitet und wohin sie gehen." : "What data Foretop handles and where it goes.", `<article>${markdown(policy)}</article>`)
}
writeFileSync(new URL("docs/.nojekyll", root), "")
copyFileSync(new URL("assets/icon.svg", root), new URL("docs/assets/icon.svg", root))
copyFileSync(new URL("Marketing/AppStore/assets/Archivo.woff2", root), new URL("docs/assets/Archivo.woff2", root))
copyFileSync(new URL("Marketing/AppStore/assets/OFL.txt", root), new URL("docs/assets/Archivo-OFL.txt", root))
