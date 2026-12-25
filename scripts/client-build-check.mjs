// Usage: node client-build-check.mjs <assembled client dir> <base path>
// Applies the server's base path to the built client now (the runtime root filesystem is read-only), then checks the result
// and the vendored files the upstream sync scripts only warn about when they are missing.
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

// Every copy of pdf.js in the build, the worker (which parses the file) included: each version string found must pass, and
// both vendored files must carry one. CVE-2024-4367 is fixed in 4.2.67.
const old = ([a, b, c]) => a < 4 || (a === 4 && (b < 2 || (b === 2 && c < 67)))
const found = new Map()
for (const e of readdirSync(dir, { recursive: true, withFileTypes: true })) {
  if (!e.isFile() || !/\.(js|cjs|mjs)$/.test(e.name)) continue
  const file = join(e.parentPath, e.name)
  for (const m of readFileSync(file, 'utf8').matchAll(/\b(?:pdfjsVersion|workerVersion) *= *["']?(\d+)\.(\d+)\.(\d+)/g)) {
    const v = m.slice(1).map(Number)
    if (old(v)) fail('client-pdfjs', `${file} is pdf.js ${v.join('.')}, older than 4.2.67`)
    found.set(file, v.join('.'))
  }
}
for (const name of ['pdf.mjs', 'pdf.worker.mjs']) {
  const file = join(dir, 'public/vendor/pdfjs', name)
  if (!existsSync(file)) fail('client-pdfjs', `${file} is missing`)
  if (!found.has(file)) fail('client-pdfjs', `no version found in ${file}`)
}
if (!existsSync(join(dir, 'public/vendor/unrar/unrar.wasm'))) fail('client-unrar', 'public/vendor/unrar/unrar.wasm is missing')
console.log(`client build ok: base path ${basePath}, pdf.js ${[...found.values()].join(', ')}`)
