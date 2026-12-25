// Usage: node client-build-check.mjs <assembled client dir> <base path>
// Applies the server's base path to the built client now (the runtime root filesystem is read-only), then checks the result
// and the two vendored files the upstream sync scripts only warn about when they are missing.
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const dir = resolve(process.argv[2])
const basePath = process.argv[3]
const fail = (gate, message) => { console.error(`GATE ${gate}: ${message}`); process.exit(1) }

const { rewriteBuildBasePath, BASE_PATH_PLACEHOLDER } = await import(pathToFileURL(join(dir, 'scripts/rewriteBuildBasePath.mjs')))
const next = join(dir, '.next')
if (!rewriteBuildBasePath(next, basePath)) fail('client-base-path', `${basePath} was not applied to ${next}`)
const state = JSON.parse(readFileSync(join(next, 'abs-base-path.json'), 'utf8'))
if (state.basePath !== basePath) fail('client-base-path', `the build records base path ${state.basePath}, not ${basePath}`)
const left = readdirSync(next, { recursive: true, withFileTypes: true })
  .filter((e) => e.isFile() && /\.(js|cjs|mjs|json|html|rsc|txt|css)$/.test(e.name))
  .map((e) => join(e.parentPath, e.name))
  .filter((f) => !f.includes('/abs-base-path-snapshot/') && !f.includes('/cache/') && !f.includes('/standalone/'))
  .filter((f) => readFileSync(f, 'utf8').includes(BASE_PATH_PLACEHOLDER))
if (left.length) fail('client-base-path', `${left.length} files still hold the placeholder, for example ${left[0]}`)

const pdf = join(dir, 'public/vendor/pdfjs/pdf.mjs')
if (!existsSync(pdf)) fail('client-pdfjs', `${pdf} is missing`)
const m = /pdfjsVersion = (\d+)\.(\d+)\.(\d+)/.exec(readFileSync(pdf, 'utf8'))
if (!m) fail('client-pdfjs', `no version found in ${pdf}`)
const [major, minor, patch] = m.slice(1).map(Number)
// CVE-2024-4367 is fixed in 4.2.67.
if (major < 4 || (major === 4 && (minor < 2 || (minor === 2 && patch < 67)))) fail('client-pdfjs', `vendored pdf.js is ${major}.${minor}.${patch}, older than 4.2.67`)
if (!existsSync(join(dir, 'public/vendor/unrar/unrar.wasm'))) fail('client-unrar', 'public/vendor/unrar/unrar.wasm is missing')
console.log(`client build ok: base path ${basePath}, pdf.js ${major}.${minor}.${patch}`)
