// Moving ribbons are drawn behind the type. Light follows both scroll and pointer.
(()=>{
 const box=document.querySelector('.cinema-screen'),canvas=document.getElementById('ribbons')
 const ctx=canvas.getContext('2d'),reduced=matchMedia('(prefers-reduced-motion:reduce)')
 const {PI,sin,cos,exp}=Math
 let w,h,raf,visible=false,last=0,time=0,progress=0,mx=.71,my=.46,x=mx,y=my
 function resize(){
  const r=Math.min(window.devicePixelRatio,1.5,2000/box.clientWidth)
  w=box.clientWidth;h=box.clientHeight
  canvas.width=w*r;canvas.height=h*r;ctx.setTransform(r,0,0,r,0,0);start()
 }
 function aura(cx,cy,r,col,a){
   const g=ctx.createRadialGradient(cx,cy,0,cx,cy,r)
   g.addColorStop(0,'rgba('+col+','+a+')');g.addColorStop(.38,'rgba('+col+','+a*.5+')');g.addColorStop(1,'rgba('+col+',0)')
   ctx.fillStyle=g;ctx.fillRect(cx-r,cy-r,2*r,2*r)
 }
 function path(u,b,k){
   let phase=progress*4.2+time*.42+k*.24
   const h0=.49+.16*sin(u*6.1+phase)+.112*cos(u*10.3-phase*.5+k*.43)
   const twist=.165*sin(phase*.8+8.35*u+k*1.31)+.044*cos(u*14+time*.48)
   return h*(h0+twist*b+.12*k+.086*(x-.5))
 }
 function draw(now){
  raf=0
  const dt=Math.min(.05,Math.max(0,(now-last)/1000))
  if(dt<.024&&last&&!reduced.matches){raf=requestAnimationFrame(draw);return}
  last=now
  if(!reduced.matches){time+=dt;x+=(mx-x)*dt*3;y+=(my-y)*dt*3}
  const target=Number(box.parentElement.style.getPropertyValue('--journey'))||0
  progress+=(target-progress)*(1-exp(-dt*5))
  ctx.clearRect(0,0,w,h)
  ctx.globalCompositeOperation='lighter'
  aura(w*x,h*y,w*.264,'24,218,142',.13)
  aura(w*(.38+.21*cos(time*.31)),h*(.36+.17*sin(time*.21)),w*.26,'11,134,108',.17)
  aura(w*(.5+.37*sin(progress*5.4+time*.24)),.78*h,w*.15,'244,163,72',.083)
  for(let k=0;k<2;k++){
   const g=ctx.createLinearGradient(0,0,w,0)
   for(const [a,v] of [[0,.18],[.17,.97],[.32,.45],[.61,.85],[.88,1],[1,.28]])g.addColorStop(a,'rgba(37,239,162,'+v+')')
   ctx.strokeStyle=g
   for(let i=0;i<96;i++){
     const b=i/95
     ctx.lineWidth=i?1.3:1;ctx.globalAlpha=(.009+.068*b**5+.021*(1-b)**4)*(k?.69:1)
     if(i===95)ctx.globalAlpha=.31
     ctx.beginPath()
     for(let j=0;j<=124;j++){
       const u=j/124
       ctx.lineTo(u*w,path(u,b,k))
     }
     ctx.stroke()
   }
   ctx.globalAlpha=1
   const f=(time*.053+progress*.54+.15+k*.53)%1
   const cy=path(f,1,k)
   aura(f*w,cy,71,'32,240,150',.21)
   aura(f*w,cy,11,'109,255,208',.89)
   ctx.fillStyle='#ddfff4';ctx.beginPath();ctx.arc(f*w,cy,1.8,0,2*PI);ctx.fill()
  }
  ctx.globalCompositeOperation='source-over'
  if(visible&&!document.hidden&&!reduced.matches)raf=requestAnimationFrame(draw)
 }
 function start(){
   if(raf)cancelAnimationFrame(raf)
   if(visible&&!document.hidden)raf=requestAnimationFrame(draw)
 }
 new ResizeObserver(resize).observe(box)
 new IntersectionObserver(([entry])=>{visible=entry.isIntersecting;start()}).observe(box)
 box.addEventListener('pointermove',e=>{const r=box.getBoundingClientRect();mx=(e.clientX-r.left)/w;my=(e.clientY-r.top)/h})
 document.addEventListener('visibilitychange',start);reduced.addEventListener('change',start);resize()
})()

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
