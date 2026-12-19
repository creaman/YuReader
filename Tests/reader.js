const assert = require('node:assert/strict')
const vm = require('node:vm')
const html = require('fs').readFileSync('/reader/Resources/reader.html','utf8')
const messages = []
let passageJumps = 0
const article = {scrollIntoView(){passageJumps++},dataset:{page:'2',part:'1'},classList:{add(){},remove(){}},getBoundingClientRect:()=>({top:15})}
let clicked, scrolled, jumped = false
const main = {
  addEventListener(_,callback){clicked=callback},
  querySelectorAll(){return [article]}
}
const window = {
  scrollTo(){}, addEventListener(_,callback){scrolled=callback},
  webkit:{messageHandlers:{position:{postMessage:data=>messages.push(Array.from(data))}}}
}
const document = {
  querySelector:()=>main,
  getElementById:id=>id==='p2'?{scrollIntoView(){jumped=true},querySelector:()=>article}:null
}
const context = {window, document, innerHeight:500, setTimeout:fn=>fn(), clearTimeout(){}}
vm.runInNewContext(html.split('<script>')[1].split('</script>')[0],context)
context.render('one','A',0)
context.render('two','A',0)
assert.equal(main.innerHTML,'two')
assert.equal(scrolled,undefined)
clicked({target:{closest:()=>article}})
assert.deepEqual(messages,[[2,1,1]])
context.render('three','B',2)
assert.equal(main.innerHTML,'three')
assert(jumped)
context.jump(2,1)
assert.equal(passageJumps,1)
assert.equal(scrolled,undefined)
assert.equal(messages.length,1,'jump must not echo back to PDF')
context.jump(7,0)
assert.equal(passageJumps,1,'missing page must leave position unchanged')
console.log('PASS replace, scroll, source click, document change, page jump')

assert.equal(context.standalone('A'),'','must not save another document')
main.querySelector=()=>article
let removed=false
document.documentElement={cloneNode:()=>({
  querySelectorAll:selector=>selector==='script:not([data-reader])'?[{remove(){removed=true}}]:[],
  querySelector:()=>({style:{}}),
  outerHTML:'<html><article>解读</article></html>'
})}
assert.equal(context.standalone('B'),'<!doctype html><html><article>解读</article></html>')
assert(removed)
console.log('PASS standalone export and document identity')
