const $ = selector => document.querySelector(selector)
const $$ = selector => [...document.querySelectorAll(selector)]
const root = document.documentElement
const isDark = () => root.dataset.theme === 'dark'
const theme = $('.theme-toggle')
function labelTheme(){
  theme.title = isDark() ? '切换至浅色模式' : '切换至深色模式'
  theme.setAttribute('aria-label',theme.title)
}
labelTheme()
theme.onclick=()=>{
  root.dataset.theme = isDark() ? 'light' : 'dark'
  try{localStorage.setItem('yu-theme', root.dataset.theme)}catch{}
  labelTheme()
}

const bar = $('#bar'), menu = $('.hamburger')
function toggleMenu(open){
  bar.classList.toggle('open',open)
  menu.setAttribute('aria-expanded',String(open))
  menu.setAttribute('aria-label',open ? '关闭导航':'展开导航')
}
menu.onclick=()=>toggleMenu(!bar.classList.contains('open'))
document.addEventListener('click',event=>{
  if(!menu.contains(event.target)) toggleMenu(false)
})
document.addEventListener('keydown',event=>{
  if(event.key==='Escape' && bar.classList.contains('open')){toggleMenu(false);menu.focus()}
})
const sections = $$('nav a').map(link=>[link,$(link.hash)])
function syncNavigation(){
  const box=$('#experience').getBoundingClientRect()
  bar.classList.toggle('stuck',box.top<=innerHeight*.9)
  const current=sections.findLast(([,section])=>section.getBoundingClientRect().top<=innerHeight*.25+45)
  for(const pair of sections){
    if(pair===current)pair[0].setAttribute('aria-current','location')
    else pair[0].removeAttribute('aria-current')
  }
}
addEventListener('scroll',syncNavigation,{passive:true})
addEventListener('resize',syncNavigation)
syncNavigation()

// Direct release links stay available when GitHub's API is offline.
const api='https://api.github.com/repos/creaman/YuReader/releases'
async function getRelease(path){
 const result=await fetch(api+path,{referrerPolicy:'no-referrer',credentials:'omit',signal:AbortSignal.timeout(7000)})
 if(!result.ok)throw new Error('Release information is unavailable')
 return result.json()
}
async function latest(){
 const release=await getRelease('/latest')
 const dmg=release.assets.find(asset=>asset.name==='YuReader.dmg'&&asset.state==='uploaded')
 if(!dmg||!Number.isFinite(dmg.size)||dmg.size<=0||release.draft||release.prerelease||!/^v?\d+\.\d+\.\d+(-build\.\d+)?$/.test(release.tag_name))return
 $$('.version').forEach(node=>node.textContent='v'+release.tag_name.replace(/^v/,'').replace('-build.',' · Build ' ))
 $('#size').textContent=' · '+(dmg.size/1000000).toFixed(1)+' MB'
}
async function downloads(){
 let total=0
 for(let i=1;;i++){
   const items=await getRelease('?per_page=100&page='+i)
   for(const release of items){
     if(release.draft)continue
     for(const asset of release.assets)if(asset.state==='uploaded'&&/\.dmg$/i.test(asset.name)&&Number.isSafeInteger(asset.download_count))total+=asset.download_count
   }
   if(items.length<100)break
 }
 if(total>0)$('#count').textContent=' · 累计下载 '+total.toLocaleString('zh-CN')+' 次'
}
latest().catch(()=>{})
downloads().catch(()=>{})

// The inline images also work without script and on narrow screens.
const steps = $$('.steps article')
const frames = $('.frames'), markers = $('.markers')
const viewer = $('#zoom'), enlarged = viewer.querySelector('img')
function preview(event){
  if(event.metaKey || event.ctrlKey || event.shiftKey || event.altKey)return
  event.preventDefault()
  enlarged.src=event.currentTarget.href
  enlarged.alt=event.currentTarget.querySelector('img').alt
  viewer.showModal()
}
viewer.onclick=event=>{
  if(event.target===enlarged)enlarged.classList.toggle('large')
  else viewer.close()
}
viewer.onclose=()=>enlarged.classList.remove('large')
const slides=steps.map(step=>{
  const views=step.querySelector('.views')
  const frame=views.cloneNode(true)
  for(const container of [views,frame]){
    container.querySelectorAll('a').forEach(a=>a.onclick=preview)
  }
  const marker=document.createElement('a')
  marker.href='#'+step.id
  marker.title=step.querySelector('h2').textContent
  marker.setAttribute('aria-label',marker.title)
  frames.append(frame)
  markers.append(marker)
  return {step,frame,marker,views}
})
const wide=matchMedia('(min-width:960px) and (min-height:620px)')
const reduced=matchMedia('(prefers-reduced-motion:reduce)')
function updateTour(){
  const center=(innerHeight+bar.offsetHeight)/2
  const boxes=slides.map(({step})=>step.getBoundingClientRect())
  const index=Math.max(0,boxes.findLastIndex(box=>box.top<=center))
  slides.forEach(({frame,marker,views},i)=>{
    const active=i===index
    const box=boxes[i]
    const threshold=wide.matches ? (i===slides.length-1 ? .44 : .52) : .74
    const second=box.top+box.height*threshold<=center
    const shown=wide.matches ? frame : views
    const last=shown.children.length-1
    const phase=reduced.matches && i!==slides.length-1 ? last : second ? last : 0
    const current=shown.children[phase]

    frame.inert=!active
    frame.classList.toggle('active',active)
    if(active && !marker.hasAttribute("aria-current"))marker.setAttribute('aria-current','step')
    else if(!active)marker.removeAttribute('aria-current')
    for(const shot of shown.children){
      shot.classList.toggle('shown',shot===current)
      shot.inert=shot!==current
    }
  })
}
$('.tour').classList.add('enhanced')
let scheduled=false
function queueTour(){
  if(scheduled)return
  scheduled=true
  requestAnimationFrame(()=>{scheduled=false;updateTour()})
}
addEventListener('scroll',queueTour,{passive:true})
addEventListener('resize',queueTour)
reduced.addEventListener('change',queueTour)
updateTour()

function oldSection(){
  const anchors={'#discover':'#experience','#journey':'#experience','#local':'#privacy','#release':'#download'}
  if(Object.hasOwn(anchors,location.hash))$(anchors[location.hash]).scrollIntoView({behavior:'instant'})
}
addEventListener('hashchange',oldSection)
oldSection()
