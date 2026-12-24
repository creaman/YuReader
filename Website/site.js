const $ = selector => document.querySelector(selector)
const $$ = selector => [...document.querySelectorAll(selector)]
const motion = matchMedia('(prefers-reduced-motion: reduce)')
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
  bar.classList.toggle('cinema',box.top<bar.offsetHeight*.66&&box.bottom>bar.offsetHeight*.66)
  const current=sections.findLast(([,section])=>section.getBoundingClientRect().top<=innerHeight*.25+45)
  for(const pair of sections){
    if(pair===current)pair[0].setAttribute('aria-current','location')
    else pair[0].removeAttribute('aria-current')
  }
}
addEventListener('scroll',syncNavigation,{passive:true})
addEventListener('resize',syncNavigation)
syncNavigation()

// The guided demo uses only the example paper below and no user data.
const tabs=$$('.tabs button'),demo=$('#demo'), side=$('#demo-side'), play=$('.play-demo')
const answer=[
  ['找得快，也会记得更牢吗？','无法判断。研究只记录了查找证据所需的时间，没有测试读者过一段时间还能记住多少。'],
  ['这 15 秒是怎么算出来的？','两组平均用时分别为 60 秒和 45 秒，相差 15 秒。这里比较的是两组读者的平均值。']
]
let traceTimer
let active=0,choice=0,deep=false,playing=false,start=0,elapsed=0,frame=0
const delay=6300
const stage=$('.demo-stage')
const reader=$('#experience'),screen=$('.cinema-screen')
const captions=[
 ['bilingual','原文与译文，<br>同步阅读。','对照原文，确认实验测量的指标和比较基准。'],
 ['digest','速读看结论，<br>精读看方法。','在同一知识点切换速读和精读，核对实验设计、样本量和结果。'],
 ['citation','选中原句，<br>追问实验边界。','选中有疑问的句子，让 SideChat 结合上下文回答。'],
 ['bilingual','回到原文，<br>核对证据。','点击回答中的引用，定位到对应页，分清哪些是实验结论。']
]
function positionScene(i){
 const distance=reader.offsetHeight-screen.offsetHeight
 const top=reader.getBoundingClientRect().top+scrollY+Math.max(0,distance)*i/3
 window.scrollTo({top,behavior:'instant'})
}
function showCaption(){
 const [image,title,copy]=captions[active],intro=$('.intro')
 if(intro.dataset.page===String(active))return
 demo.classList.remove('expand')
 const methods=$('.show-methods')
 methods.textContent='看方法'
 methods.setAttribute('aria-expanded','false')
 intro.dataset.page=String(active)
 intro.querySelector('img').src='assets/'+image+'.png'
 intro.querySelector('h2').innerHTML=title
 intro.querySelector('p').textContent=copy
 screen.dataset.page=String(active)
 if(!motion.matches){
   intro.querySelector('img').animate([{opacity:0,transform:'translateY(19px) rotateY(-38deg) scale(.75)'},{opacity:1,transform:'translateY(0) rotateY(0) scale(1)'}],{duration:800,easing:'cubic-bezier(.16,.81,.24,1)'})
   intro.querySelectorAll('h2,p').forEach((node,i)=>node.animate([{opacity:0,transform:'translateY(17px)',filter:'blur(6px)'},{opacity:1,transform:'none',filter:'none'}],{duration:630,delay:i*68,fill:'both',easing:'cubic-bezier(.18,.79,.22,1)'}))
 }
}
function panel(){
  const [question,response]=answer[choice]
  return [
  `<div class="zh"><div class="paper-top">阅读研究 <span>02</span></div>
    <h3>双语阅读</h3><h4>研究方法</h4><p>24 位参与者阅读同一篇论文。一半人将译文放在原文旁边，另一半人在两个窗口之间切换。</p>
    <h4>研究结果</h4><p><mark>使用并排布局的读者，找到证据的时间平均缩短了 15 秒。</mark>平均查找时间从 60 秒降至 45 秒。</p><p>我们测量了查找时间，没有测试延迟回忆。</p></div>`,
  `<div class="paper-top">AI 解读 <span>${deep?'精读':'速读'}</span></div>
    <h3>${deep?'如何理解 15 秒的差距？':'译文放在哪里，查找证据更快？'}</h3>
    <p>${deep?'每组 12 人，阅读材料相同，只有译文的位置不同。并排阅读组的平均用时减少了四分之一。实验只比较查找速度，无法据此推断记忆效果。':'研究比较了两种阅读方式。将译文放在原文旁边，读者找到证据的时间平均缩短了 15 秒。'}</p>
    <div class="barline">分开窗口<b>60 秒</b></div><div class="chart"></div>
    <div class="barline">左右对照<b>45 秒</b></div><div class="chart short"></div>
    <button class="small-action" data-act="depth">${deep?'切换到速读':'查看精读'}</button>`,
  `<div class="paper-top">SideChat <span>选句提问</span></div>
    <p class="bubble">${question}</p><p>${response}</p>
    <button class="small-action" data-act="source">查看引用 · 第 2 页</button>
    <div><button class="query" data-act="ask">${answer[1-choice][0]}</button></div>`,
  `<div class="paper-top">引用溯源 <span>第 2 页</span></div><h3>回到原文，核对证据</h3>
    <p>${choice?'原文写的是平均查找时间从 60 秒降至 45 秒，差值为 15 秒。':'这项实验衡量的是查找速度。原文明确指出，研究没有测试延迟回忆。'}</p>
    <p class="bubble" lang="en">${choice?'Mean search time fell from 60 to 45 seconds.':'We measured retrieval time. We did not test delayed recall.'}</p>
    <button class="small-action" data-act="back">返回问答</button>`
  ][active]
}
function renderDemo(){
  showCaption()
  demo.dataset.scene=String(active)
  demo.classList.remove('trace','read','ask','digest')
  void demo.offsetWidth
  demo.classList.add(['read','digest','ask','trace'][active])
  demo.dataset.question=String(choice)
  tabs.forEach((tab,i)=>{
    tab.setAttribute('aria-selected',String(i===active))
    tab.tabIndex=i===active?0:-1
  })
  demo.setAttribute('aria-labelledby',tabs[active].id)
  side.innerHTML='<div class="reveal">'+panel()+'</div>'
  drawSourcePath()
  $('.timer i').style.transform='scaleX('+((active+elapsed/delay)/tabs.length)+')'
}
function animationTick(now){
  if(!playing)return
  elapsed=Math.max(0,now-start)
  if(elapsed>=delay){
    if(active===3){elapsed=delay;setPlaying(false);return}
    elapsed=0;start=now;active++;renderDemo()
    if(!motion.matches&&reader.offsetHeight>screen.offsetHeight+1)positionScene(active)
  }
  $('.timer i').style.transform='scaleX('+((active+elapsed/delay)/4)+')'
  frame=requestAnimationFrame(animationTick)
}
function setPlaying(state){
  playing=state
  cancelAnimationFrame(frame)
  if(playing){
    if(elapsed>=delay){active=elapsed=choice=0;renderDemo();if(reader.offsetHeight>screen.offsetHeight+1)positionScene(0)}
    start=performance.now()-elapsed
    frame=requestAnimationFrame(animationTick)
  }
  play.querySelector('use').setAttribute('href',playing?'#i-pause':'#i-play')
  play.querySelector('span').textContent=playing?'暂停演示':elapsed>=delay?'重播演示':elapsed?'继续演示':'播放演示'
  $('.timer i').style.transform='scaleX('+((active+elapsed/delay)/4)+')'
}
function selectScene(index,jump=true){
  active=index;elapsed=0;setPlaying(false);renderDemo()
  if(jump&&!motion.matches&&reader.offsetHeight>screen.offsetHeight+2)positionScene(index)
}
tabs.forEach((tab,i)=>{
  tab.onclick=()=>selectScene(i)
  tab.onkeydown=event=>{
    let next={ArrowRight:(i+1)%4,ArrowLeft:(i+3)%4,Home:0,End:3}[event.key]
    if(next!==undefined){event.preventDefault();selectScene(next);tabs[next].focus({preventScroll:true})}
  }
})
$('#watch').onclick=event=>{
  event.preventDefault()
  deep=false;choice=0;selectScene(0,false)
  window.scrollTo({top:reader.getBoundingClientRect().top+scrollY,behavior:motion.matches?'instant':'smooth'})
  setPlaying(true)
}
play.onclick=()=>setPlaying(!playing)
side.onclick=event=>{
  const act=event.target.closest('button')?.dataset.act
  if(!act)return
  if(act==='depth')deep=!deep
  if(act==='ask')choice=1-choice
  selectScene(act==='source'?3:act==='back'?2:active)
  if(act==='source'&&innerWidth<=760&&reader.offsetHeight<=screen.offsetHeight+1){
    const quote=$(choice?'.mean':'.recall')
    window.scrollBy({top:quote.getBoundingClientRect().top-bar.offsetHeight-50,behavior:motion.matches?'instant':'smooth'})
  }
  if(!event.detail)side.querySelector(act==='ask'?'.query':'button').focus({preventScroll:true})
}
renderDemo()
const modal=$('dialog')
const photo=$('.imagebox img')
photo.onclick=()=>{
  const large=photo.classList.toggle('large')
  photo.setAttribute('aria-pressed',String(large))
}
photo.onkeydown=e=>{
  if(e.key==='Enter'||e.key===' '){e.preventDefault();photo.click()}
}
modal.onclose=()=>{photo.classList.remove('large');photo.setAttribute('aria-pressed','false')}
let onStage=false
new IntersectionObserver(([entry])=>{
  if(!entry.isIntersecting&&onStage&&playing)setPlaying(false)
  onStage=entry.isIntersecting
}).observe(demo)
$('.zoom').onclick=()=>{setPlaying(false);modal.showModal()}
modal.onclick=event=>{if(event.target===modal)modal.close()}
document.addEventListener('visibilitychange',()=>{if(document.hidden)setPlaying(false)})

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

// Native scrolling controls the four reading states. Explicit playback
// temporarily controls the reader until the visitor scrolls again.
const appear=new IntersectionObserver(rows=>{
 for(const entry of rows)entry.target.classList.toggle('in-view',entry.isIntersecting)
},{threshold:.14})
$$('.privacy,.faq,.download').forEach(node=>appear.observe(node))
let scheduled=false,previous=-1
function sequence(){
 scheduled=false
 const r=reader.getBoundingClientRect(),len=reader.offsetHeight-screen.offsetHeight
 const clamp=x=>Math.min(1,Math.max(0,x))
 const local=clamp(-r.top/Math.max(1,len))
 const entrance=clamp(1-r.top/Math.max(1,innerHeight))
 const out=clamp((innerHeight-r.bottom)/innerHeight)
 reader.style.setProperty('--journey',local)
 if(!motion.matches&&len>2){
   const tilt=1-entrance
   const scale=1-tilt*.18-out*.13
   stage.style.transform='perspective(1450px) rotateX('+(tilt*19-out*11)+'deg) scale('+scale+')'
   stage.style.opacity=String(clamp(entrance*1.7)*(1-out*.9))
   const step=Math.min(3,Math.floor(local*3+.5))
   if(r.top<innerHeight&&r.bottom>0&&step!==previous){
     previous=step
     if(!playing&&step!==active){if(step<2){choice=0;deep=false}selectScene(step,false)}
   }
 }else{
   stage.removeAttribute('style')
 }
 const pg=$('.privacy').getBoundingClientRect()
 const progress=clamp((innerHeight-pg.top)/(innerHeight*.85))
 $('.privacy').style.setProperty('--unfold',progress)
}
function enqueue(){
 if(!scheduled){scheduled=true;requestAnimationFrame(sequence)}
}
addEventListener('scroll',enqueue,{passive:true})
addEventListener('resize',enqueue)
for(const event of ['wheel','touchmove'])reader.addEventListener(event,()=>{if(playing){setPlaying(false);previous=-1}},{passive:true})
motion.addEventListener('change',enqueue)
sequence()
$('.show-methods').onclick=event=>{
 const expanded=demo.classList.toggle('expand')
 event.currentTarget.setAttribute('aria-expanded',String(expanded))
 event.currentTarget.textContent=expanded?'收起':'看方法'
}

// The citation briefly traces the route back to the highlighted sentence.
function drawSourcePath(){
  clearTimeout(traceTimer)
  demo.querySelector('.source-path')?.remove()
  if(motion.matches || active!==3 || innerWidth<=760)return
  traceTimer=setTimeout(()=>{
    const anchor=side.querySelector('p.bubble')
    if(!anchor||active!==3)return
    const quote=$(choice?'.mean':'.recall')
    const rect=demo.getBoundingClientRect(),r=quote.getClientRects()[0]
    if(!r||rect.top>innerHeight||rect.bottom<0)return
    const from=anchor.getBoundingClientRect()
    const x1=from.left-rect.left+2,y1=from.top-rect.top+from.height/2
    const x2=r.right-rect.left+3,y2=r.top-rect.top+r.height*.5
    const middle=rect.width/2
    const route='M '+x1+' '+y1+' C '+(middle-9)+' '+y1+', '+(middle+9)+' '+y2+', '+x2+' '+y2
    const group=document.createElementNS('http://www.w3.org/2000/svg','svg')
    group.classList.add('source-path')
    group.setAttribute('aria-hidden','true')
    group.setAttribute('viewBox','0 0 '+rect.width+' '+rect.height)
    const path=document.createElementNS(group.namespaceURI,'path')
    path.setAttribute('d',route);path.setAttribute('pathLength','1')
    group.appendChild(path)
    const dot=document.createElementNS(group.namespaceURI,'circle')
    dot.setAttribute('cx',x2);dot.setAttribute('cy',y2);dot.setAttribute('r',3.8)
    group.appendChild(dot);demo.appendChild(group)
    group.addEventListener('animationend',event=>{
      if(event.target===group)group.remove()
    })
  },830)
}

// Retain deep links from earlier releases and the original website.
function oldSection(){
 const fragment=location.hash
 const anchors={'#reading':'#experience','#journey':'#experience','#local':'#privacy','#release':'#download'}
 if(!Object.hasOwn(anchors,fragment))return
 $(anchors[fragment]).scrollIntoView({behavior:'instant',block:'start'})
}
addEventListener('hashchange',oldSection)
oldSection()
