// Fails if a page in docs/ links to a file or a section that doesn't exist.
import { existsSync, globSync, readFileSync, statSync } from "node:fs"
import { dirname, join, normalize } from "node:path"

const site = "https://robinferch.github.io/foretop/", pages = globSync("docs/**/*.html")
const broken = pages.flatMap((page) => [...readFileSync(page, "utf8").matchAll(/(?:href|src|content)="([^"]*)"/g)].map(([, link]) => link).filter((link) => {
  if (link.startsWith(site)) link = "/" + link.slice(site.length)
  else if (/^[a-z]+:/i.test(link) || !/[./#]/.test(link) || / /.test(link)) return false
  const [path, section] = link.split("#")
  let file = path === "" ? page : normalize(join(path.startsWith("/") ? "docs" : dirname(page), path))
  if (existsSync(file) && statSync(file).isDirectory()) file = join(file, "index.html")
  return !existsSync(file) || (section && !readFileSync(file, "utf8").includes(`id="${section}"`))
}).map((link) => `${page}: ${link}`))
if (broken.length || !pages.length) { console.error(broken.join("\n") || "No pages"); process.exit(1) }
console.log(`${pages.length} pages, all links work`)
