// At the download, two fans of fine curved lines open like pages.
;(()=>{
 const c=document.querySelector('#leaves'),g=c.getContext('2d')
 const reduced=matchMedia('(prefers-reduced-motion: reduce)')
 let w,h,visible=false,frame=0,t=0,last=0,open=0
 function resize(){
  w=c.clientWidth;h=c.clientHeight
  const r=Math.min(devicePixelRatio||1,2,2600/w)
  c.width=w*r;c.height=h*r;g.setTransform(r,0,0,r,0,0)
  start()
 }
 function draw(now){
  frame=0
  if(!visible||document.hidden)return
  const dt=Math.min(.067,(now-last)*.001)
  if(dt<.029&&!reduced.matches){start();return}
  last=now
  const target=Math.min(1,Math.max(0,(innerHeight-c.getBoundingClientRect().top)/(h*.88)))
  open=reduced.matches?1:open+(target-open)*(1-Math.exp(-dt*5))
  if(!reduced.matches)t+=dt
  const dark=document.documentElement.dataset.theme==='dark'
  g.clearRect(0,0,w,h)
  for(const side of [-1,1]){
   g.save();g.translate(w*.5,0);g.scale(w*.51*side,h)
   const tone=dark?'99,241,199':'14,142,115'
   const gold=dark?'255,198,117':'236,134,14'
   const m=w<660?.6:.18
   const phase=t*.56+side*.79
   for(let n=0;n<44;n++){
    const k=n/43
    const y=.98-open*(.67+.22*Math.sin(k*3.8+phase*.84)+.24*k)
    const x=.74+.23*Math.sin(k*3.14+phase)
    const f=g.createLinearGradient(m,0,1,0)
    const color=n===41?gold:tone
    const bright=.22+.56*(1+Math.sin(phase-k*4))*.5
    const a=(n===41?.71:n%9===0?.52:.24)*bright
    f.addColorStop(0,'rgba('+color+',0)')
    f.addColorStop(.53,'rgba('+color+','+a+')')
    f.addColorStop(1,'rgba('+color+','+a*.87+')')
    g.beginPath();g.moveTo(.05,.99)
    g.bezierCurveTo(.46,1.08,x,y+.48*Math.cos(phase+k*3.3)*open,1.1,y)
    g.lineWidth=(n===41?1.9:1)/Math.max(w*.51,h)
    g.strokeStyle=f;g.stroke()
   }
   g.restore()
  }
  if(!reduced.matches)start()
 }
 function start(){if(!frame&&visible&&!document.hidden)frame=requestAnimationFrame(draw)}
 new IntersectionObserver(([e])=>{visible=e.isIntersecting;start()}).observe(c)
 new ResizeObserver(resize).observe(c)
 new MutationObserver(start).observe(document.documentElement,{attributes:true,attributeFilter:['data-theme']})
 reduced.addEventListener('change',start)
 document.addEventListener('visibilitychange',start)
 resize()
})()
