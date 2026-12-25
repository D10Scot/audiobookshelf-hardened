// Usage: node check-sri.mjs <gate name> <file> <sha512 integrity string from a lockfile>
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'

const [gate, file, want] = process.argv.slice(2)
const got = `sha512-${createHash('sha512').update(readFileSync(file)).digest('base64')}`
if (got !== want) {
  console.error(`GATE ${gate}: ${file} is ${got}, the lockfile says ${want}`)
  process.exit(1)
}
