const fs = require('node:fs')
const assert = require('node:assert/strict')
const [folder, library] = process.argv.slice(2)
const read = f => JSON.parse(fs.readFileSync(f, 'utf8'))
const all = read(folder + '/manifest.json')
const normalize = t => (t || '').normalize('NFKC').toLowerCase().replace(/[^\p{Letter}\p{Number}]/gu, '')
const native = all.filter(t => !t.scan)
assert.equal(new Set(all.map(t => t.hash)).size, all.length)
assert.equal(all.length, 30)
assert.equal(native.length, 28)
for (const row of all) {
    assert(/^[a-f0-9]{64}$/.test(row.hash))
    row.data = read(library + '/' + row.hash + '.json')
}
const titles = native.filter(t => normalize(t.data.title?.text) === normalize(t.title)).length
console.log('Normalized title matches', titles, '/', native.length)
assert(titles >= native.length * 0.90)
for (const key of ['doi','arxiv']) {
    const marked = all.filter(t => t[key])
    const hits = marked.filter(t => t.data[key]?.text.toLowerCase() === t[key].toLowerCase())
    const extra = all.filter(t => !t[key] && t.data[key])
    console.log(key, hits.length, '/', marked.length, 'extra', extra.length)
    assert(marked.length && hits.length >= marked.length * 0.95)
}
console.log('PASS title and identifier thresholds')
