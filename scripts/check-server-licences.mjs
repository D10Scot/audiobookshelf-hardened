// Usage: node check-server-licences.mjs <node_modules> <licence out dir>
// Copies the README of the packages that carry their licence text only there, then fails unless every installed package has
// a licence file in the out directory (STANDARD 9.1).
import { copyFileSync, existsSync, mkdirSync, readFileSync, readdirSync } from 'node:fs'
import { join, relative } from 'node:path'

// Packages with no licence file whose README holds the full text.
const IN_README = new Set(['cookie-signature', 'pause'])
const [modules, out] = process.argv.slice(2)
const missing = []
let count = 0

function walk(nm) {
  for (const ent of readdirSync(nm, { withFileTypes: true })) {
    if (!ent.isDirectory() || ent.name.startsWith('.')) continue
    const top = join(nm, ent.name)
    for (const dir of ent.name.startsWith('@') ? readdirSync(top).map((s) => join(top, s)) : [top]) {
      if (!existsSync(join(dir, 'package.json'))) continue
      count++
      const { name } = JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8'))
      const rel = relative(modules, dir)
      const dest = join(out, rel)
      if (IN_README.has(name)) {
        const readme = readdirSync(dir).find((f) => /^readme(\.md)?$/i.test(f))
        if (readme && readFileSync(join(dir, readme), 'utf8').includes('Permission is hereby granted')) {
          mkdirSync(dest, { recursive: true })
          copyFileSync(join(dir, readme), join(dest, readme))
        }
      }
      if (!existsSync(dest) || !readdirSync(dest).some((f) => /^(licen[cs]e|notice|copying|readme)/i.test(f))) missing.push(rel)
      if (existsSync(join(dir, 'node_modules'))) walk(join(dir, 'node_modules'))
    }
  }
}
walk(modules)
if (!count) missing.push('(no packages read)')
if (missing.length) {
  console.error(`GATE server-licences: no licence text for: ${missing.join(' ')}`)
  process.exit(1)
}
console.log(`server licences ok: ${count} packages`)
