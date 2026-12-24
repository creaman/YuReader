// YuReader | A toroidal network and a folio share one set of coordinates.
// Topology stays fixed. The surface bends through 3D, then projects onto the canvas.
(()=>{
'use strict'
const canvas=document.querySelector('#field'),ctx=canvas.getContext('2d',{alpha:true})
const stage=document.querySelector('.theatre'), scene=document.querySelector('.scene')
const pause=document.querySelector('.pause-art'), buttons=[...document.querySelectorAll('[data-form]')]
const reduced=matchMedia('(prefers-reduced-motion:reduce)')
const {sin,cos,exp,abs,PI,min,max,floor,sqrt}=Math, tau=PI*2
let seed=472302
const random=()=>((seed=Math.imul(seed,1664525)+1013904223>>>0)/4294967296)
const mix=(a,b,v)=>a+(b-a)*v, sat=v=>min(1,max(0,v)), ease=v=>sat(v)**2*(3-2*sat(v))
let W,H,cx,cy,S,pixel,mobile,frame=0,paused=false,visible=true,manual=false
let time=0,prev=0,form=0,dest=0,roll=0,yaw=0,dyaw=0,tilt=0,dtilt=0,pan=0,grabbed=false,ox=0,oy=0,cursorX=-4,cursorY=-4,spot=0,dark=false
let glow,hot,smoke
function sprite(stops){
 const c=document.createElement('canvas');c.width=c.height=192
 const g=c.getContext('2d'),brush=g.createRadialGradient(96,96,0,96,96,96)
 stops.forEach(([t,color])=>brush.addColorStop(t,color));g.fillStyle=brush;g.fillRect(0,0,192,192)
 return c
}
glow=sprite([[0,'#fffbe6'],[.055,'#fff4ceef'],[.145,'#ffd794b5'],[.29,'#ffb55371'],[.56,'#ff972f26'],[1,'#ff902000']])
hot=sprite([[0,'#fff'],[.18,'#fffdef'],[.35,'#ffdf9bbc'],[.57,'#ffaf3f4e'],[1,'#ff9c3000']])
smoke=sprite([[0,'#005e50b3'],[.3,'#08645652'],[1,'#0d554600']])
function stamp(img,x,y,w,h,a){
 ctx.globalAlpha=min(1,a);ctx.drawImage(img,x-w/2,y-h/2,w,h)
}
function resize(){
 W=scene.clientWidth;H=scene.clientHeight;mobile=W<=760
 pixel=min(2,window.devicePixelRatio||1,2600/W)
 canvas.width=Math.round(W*pixel);canvas.height=Math.round(H*pixel)
 S=mobile?min(W*.374,H*.184):min(W*.224,H*.307)
 cx=W*(mobile?.5:.626);cy=mobile?H*.65:H*.521
 scene.style.setProperty('--diam',2*S+'px')
 scene.style.setProperty('--cx',cx+'px');scene.style.setProperty('--cy',cy+'px')
 updateScroll(); redraw()
}
// Surface grid. An extra line of vertices keeps the seam closed in the ring
// and separates both outer edges cleanly when the ring becomes an open book.
const N=80,M=29,L=(N+1)*(M+1),stride=M+1
const nodes=[],edges=[],faces=[]
const make=(i,j)=>{
 const u=i/N,v=j/M,a=u*tau,b=v*tau
 const z=random(),s=random(),f=random()
 const row=Math.round(j),page=Math.min(2,Math.floor(row/10))
 return {u,v,a,b,page,depth:row%10===0?-.5:row%10===9?.5:(j-page*10)/9-.5,cs:cos(a),sn:sin(a),cb:cos(b),sb:sin(b),z,s,f,X:0,Y:0,Z:0,e:0}
}
for(let i=0;i<=N;i++)for(let j=0;j<=M;j++){
 const l=i*stride+j
 const U=i===N||i===0?i:i+(random()-.5)*.96,V=j===0||j===M?j:j+(random()-.5)*1.21
 nodes.push(make(U,V))
 if(i&&j){
   const A=l-stride-1,B=l-1,C=l-stride
   edges.push([A,B,random()],[A,C,random()],[random()<.5?A:B,0,random()])
   const line=edges[edges.length-1];line[1]=line[0]===A?l:C
   if(random()<.68)faces.push([A,B,C,random()])
   if(i>2&&j>1&&random()<.51)edges.push([l,l-stride*2-(random()>.5?2:-1),random()*.72])
   if(i>4&&j>3&&random()<.11)edges.push([l,l-4*stride-3,.16])
 }
}
const threads=[]
for(let j=0;j<55;j++){
 const points=[],base=random()
 for(let i=0;i<=160;i++){
   const v=base+.021*sin(i*.121+base*12)+.012*sin(i*.25+j*.28)
   const p=make(i/2,v*M);p.s=.5;p.z=.5;p.f=.5;p.page=j%3;p.depth=(Math.floor(j/3)/18)-.5;points.push(p)
 }
 threads.push(points)
}
// Luminous traveling nodes, suspended fragments and specks on the filaments.
const dust=Array.from({length:5350},()=>[floor(random()*L),random(),random(),random(),random()])
const groups=Array.from({length:9},()=>[])
const points=Array.from({length:7},()=>[])
let t,spin,ax,bx,ay,by,az,bz,flareI,flareJ,flareK,h1,h2,h3
function position(p,wire){
 const a=p.a,b=p.b
 let x=0,y=0,z=0
 if(form<1){
   const wave=sin(a*3-t*.78),fold=sin(a*5+t*.86+b*2),skew=cos(a*2+t*.48)
   const tube=.343+.038*wave+.063*fold+.044*sin(b*3+4*a-t*.5)+.034*sin(a*9-t+b*3)
   const twist=b+.57*wave+.34*cos(a*5+t*.71)+t*.15
   const radial=.630+.078*skew+.045*cos(a*4-t*.8)+.032*sin(a*7+t*.47)+tube*cos(twist)
   const noise=(p.s-.5)*(.056+.134*(.5+.5*fold))+(p.z-.5)*.046
   const r=radial+noise
   const dx=r*p.cs,dy=r*p.sn
   const dz=.175*wave+.115*cos(2*a+t*.45)+tube*sin(twist)*.95+(p.f-.5)*.12
   const vx=dx*ay-dz*by,vz=dz*ay+dx*by,vy=dy*ax-vz*bx
   x=vx*az-vy*bz;y=vy*az+vx*bz;z=vz*ax+dy*bx
 }
 if(form>0){
   const q=p.u*2-1,u=abs(q),d=p.depth
   const k=p.page/2
   const pages=sin(u*PI*.9)*(.21+.092*k)+u*(.08+.39*k)
   const curl=sin(u*3.8+d*2.1+t*.72)*.022*u
   const X=q*(1.095-.134*k)*(1+.12*d)+.205*d
   const Y=.256+.845*d-pages-curl-.126*q
   const Z=d*1.04+.13*k
   const tiltBook=.12*sin(t*.47)+yaw*.42
   const bend=sin(form*PI)*.33
   x=mix(x,X*cos(tiltBook)-Z*sin(tiltBook),form)+bend*p.sn*sin(b+t)
   y=mix(y,Y+Z*tilt*.35,form)+bend*p.cb
   z=mix(z,Z,form)+bend*p.sb
 }
 const camera=1/(1-.175*z)
 p.X=x*camera;p.Y=y*camera;p.Z=z
 if(wire)return
 const d1=abs(p.u-h1),d2=abs(p.u-h2),d3=abs(p.u-h3)
 const A=min(d1,1-d1)*25,B=min(d2,1-d2)*33,C=min(d3,1-d3)*43
 let power=exp(-A*A-(p.v-flareI)**2*27)+.94*exp(-B*B-(p.v-flareJ)**2*44)+.83*exp(-C*C-(p.v-flareK)**2*55)
 if(spot>.01)power+=spot*exp(-((p.X-cursorX)**2+(p.Y-cursorY)**2)*34)
 if(form>.01){
   const target=p.u-.5-.37*sin(t*1.17)
   power=mix(power,exp(-target*target*185-(p.v-.55)**2*37)+.4*power,form)
 }
 p.e=min(1,power)
}

function draw(){
 dark=document.documentElement.dataset.theme==='dark'
 t=time;spin=-.36+t*.113+pan+roll*.59
 ax=cos(.27+.31*sin(.29*t)+tilt);bx=sin(.27+.31*sin(.29*t)+tilt)
 ay=cos(-.41+.31*cos(.36*t)+yaw);by=sin(-.41+.31*cos(.36*t)+yaw)
 az=cos(spin);bz=sin(spin)
 h1=(.137+t*.059)%1;h2=(.609+t*.042)%1;h3=(.83+t*.028)%1
 flareI=.41+.21*sin(t*.84);flareJ=.77+.15*sin(t*1.31);flareK=.24+.13*cos(t*.7)
 const unit=1/S
 ctx.setTransform(pixel,0,0,pixel,0,0);ctx.clearRect(0,0,W,H)
 const zoom=1+sin(form*PI)*.065-form*(mobile?.11:.014)
 ctx.translate(cx+(mobile?0:W*.024*form),cy+sin(t*.83)*S*.018)
 ctx.scale(S*zoom,S*zoom)
 for(const p of nodes)position(p,false)
 const ink=dark?'#8cf0d0':'#063f37'
 ctx.globalCompositeOperation='source-over'
 const width=mobile?1.05:1
 const hotSpots=[]
 for(const h of [0,1,2]){
  const id=h===0?h1:h===1?h2:h3
  const v=h===0?flareI:h===1?flareJ:flareK
  const p=nodes[Math.round(id*N)*stride+Math.round(v*M)]
  hotSpots.push(p)
 }
 // Out-of-focus structures on the rear side of the network.
 if(!dark)for(let i=0;i<L;i+=7){
   const p=nodes[i],s=.13+p.f*.19
   stamp(smoke,p.X,p.Y,s,s,(.055+.07*p.s)*(1-.46*form))
 }
 for(const p of hotSpots)stamp(glow,p.X,p.Y,.86,.86,.73*(1-.67*form))
 ctx.lineJoin='round'
 ctx.lineWidth=unit*.52;ctx.strokeStyle=ink
 for(let k=0;k<threads.length;k++){
   const strand=threads[k]
   ctx.beginPath()
   for(let j=0;j<strand.length;j++){
     const p=strand[j];position(p,true)
     if(j===0)ctx.moveTo(p.X,p.Y);else ctx.lineTo(p.X,p.Y)
   }
   ctx.globalAlpha=(k%3===0?.21:.11)*(1+form*.56);ctx.stroke()
 }
 ctx.fillStyle=ink
 for(let i=0;i<faces.length;i++){
   const face=faces[i],a=nodes[face[0]],b=nodes[face[1]],c=nodes[face[2]]
   if(a.e>.68||form>.46&&(a.page!==b.page||b.page!==c.page))continue
   ctx.globalAlpha=face[3]*.112*(1-a.e)*(1-.34*form)
   ctx.beginPath();ctx.moveTo(a.X,a.Y);ctx.lineTo(b.X,b.Y);ctx.lineTo(c.X,c.Y);ctx.fill()
 }
 for(const g of groups)g.length=0
 for(const g of points)g.length=0
 for(let i=0;i<edges.length;i++){
   const e=edges[i],p=nodes[e[0]],q=nodes[e[1]],v=(p.e+q.e)*.5
   const b=v>.83?8:v>.65?7:v>.51?6:v>.31?5:min(4,max(0,floor(e[2]*4.7+p.Z*1.6)))
   if(form>.46&&p.page!==q.page)continue
   groups[b].push(p,q)
 }
 const stroke=[ink,ink,ink,ink,ink,'#d36b16','#ff9d2c','#ffdd8a','#ffffe0']
 const alpha=[.085,.16,.245,.4,.64,.73,.88,1,1],sizes=[.47,.5,.56,.67,.84,.84,1.22,1.45,1.72]
 for(let i=0;i<groups.length;i++){
   ctx.strokeStyle=stroke[i];ctx.globalAlpha=alpha[i]*(dark&&i<5?.8:1);ctx.lineWidth=sizes[i]*width*unit
   const g=groups[i]
   for(let j=0;j<g.length;j+=144){
     ctx.beginPath()
     for(let k=j;k<min(g.length,j+144);k+=2){const a=g[k],b=g[k+1];ctx.moveTo(a.X,a.Y);ctx.lineTo(b.X,b.Y)}
     ctx.stroke()
   }
 }
 // Distant and free dust retains the structure of the parent node.
 ctx.fillStyle=ink
 for(const d of dust){
   const p=nodes[d[0]],spark=p.e>.31
   const drift=(.026+.26*d[2]**5)*(1-.73*form)
   const x=p.X+drift*(sin(t*.38+d[1]*tau)+d[3]-.5),y=p.Y+drift*cos(t*.43+d[4]*tau)
   const r=(.52+1.18*d[3]*d[3])*unit
   ctx.globalAlpha=(.2+d[4]*.68)*(1-.41*d[2])
   if(spark)ctx.fillStyle=d[1]>.32?'#fff6bf':'#e88619'
   ctx.fillRect(x,y,r,r)
   if(spark)ctx.fillStyle=ink
 }
 for(let i=0;i<L;i++){
   const p=nodes[i],k=p.e>.62?6:p.e>.37?5:p.e>.19?4:p.f>.949?3:p.z>.62?2:p.z>.28?1:0
   points[k].push(p)
 }
 for(let i=0;i<points.length;i++){
   const g=points[i]
   ctx.fillStyle=i===6?'#fffbe1':i===5?'#ffbc4e':i===4?'#dc7820':ink
   ctx.globalAlpha=[.42,.64,.83,.96,1,1,1][i]
   ctx.beginPath()
   for(const p of g){
     const size=([.55,.76,1.06,1.57,1.31,1.62,2.15][i]+p.s*.65)*unit*(mobile?.78:1)
     ctx.moveTo(p.X+size,p.Y);ctx.arc(p.X,p.Y,size,0,tau)
   }
   ctx.fill()
 }
 if(form>.36){
   const reveal=ease((form-.36)/.64)
   // Outline each separate folded sheet and let the eye follow the lit edge.
   for(let sheet=0;sheet<3;sheet++){
     for(let side=0;side<2;side++){
       const edge=sheet*10+side*9
       ctx.beginPath()
       for(let i=0;i<=N;i++){
         const p=nodes[i*stride+edge]
         if(!i)ctx.moveTo(p.X,p.Y);else ctx.lineTo(p.X,p.Y)
       }
       ctx.strokeStyle=ink;ctx.lineWidth=unit*(side?1.6:1.04)
       ctx.globalAlpha=.87*reveal;ctx.stroke()
       if(side===1){
         const a=nodes[edge],b=nodes[N*stride+edge]
         const g=ctx.createLinearGradient(a.X,a.Y,b.X,b.Y)
         let glowAt=.5+.29*sin(t*.87+sheet*.78)
         g.addColorStop(0,'#36e4af00');g.addColorStop(glowAt-.2,'#52efc000')
         g.addColorStop(glowAt,'#fff6b7');g.addColorStop(glowAt+.2,'#85f5ce00')
         ctx.strokeStyle=g;ctx.lineWidth=2.2*unit;ctx.stroke()
       }
     }
     for(const i of [0,N/2,N]){
       const start=nodes[i*stride+sheet*10],end=nodes[i*stride+sheet*10+9]
       ctx.beginPath();ctx.moveTo(start.X,start.Y);ctx.lineTo(end.X,end.Y)
       ctx.globalAlpha=.83*reveal;ctx.lineWidth=1.1*unit;ctx.strokeStyle=ink;ctx.stroke()
     }
   }
 }
 ctx.globalCompositeOperation='lighter'
 for(let i=0;i<L;i+=2){
   const p=nodes[i]
   if(p.e>.47)stamp(hot,p.X,p.Y,unit*16,unit*16,p.e*.72)
 }
 for(let i=0;i<3;i++){
   const p=hotSpots[i]
   const pulse=(.64+.27*sin(3.5*t+2.6*i))*(1-.68*form)
   stamp(glow,p.X,p.Y,.6,.6,pulse*.73)
   stamp(hot,p.X,p.Y,.109,.109,.81)
   stamp(hot,p.X,p.Y,.37,.009,.67*pulse)
   stamp(hot,p.X,p.Y,.012,.14,.59*pulse)
 }
 ctx.globalCompositeOperation='source-over'
 if(spot>.015)stamp(glow,cursorX,cursorY,.3,.3,spot*.7)
 ctx.globalAlpha=1
}
function loop(now){
 frame=0
 if(!visible||document.hidden)return
 const dt=min(.055,(now-prev)*.001)
 if(dt<1/66&&prev){frame=requestAnimationFrame(loop);return}
 prev=now
 const k=1-exp(-dt*4)
 if(!paused&&!reduced.matches){
   time+=dt
   yaw=mix(yaw,dyaw,k);tilt=mix(tilt,dtilt,k)
   spot=mix(spot,Math.hypot(cursorX,cursorY)<1.2?1:0,k)
 }
 form=reduced.matches?dest:mix(form,dest,k*1.26)
 if(abs(form-dest)<.001)form=dest
 draw()
 if((!paused&&!reduced.matches)||form!==dest)frame=requestAnimationFrame(loop)
}
function redraw(){if(!frame&&visible)frame=requestAnimationFrame(loop)}
function updateScroll(){
 const total=stage.offsetHeight-scene.clientHeight
 roll=total<=0?0:sat(-stage.getBoundingClientRect().top/total)
 if(!manual)dest=ease((roll-.03)/.81)
 for(const b of buttons)b.setAttribute('aria-pressed',String((dest>=.5)===!!Number(b.dataset.form)))
 const view=manual?dest:roll
 scene.style.setProperty('--open',ease((view-.48)/.35))
 const opener=scene.querySelector('.opener')
 opener.inert=view>.48
 scene.querySelector('.chapter').setAttribute('aria-hidden',String(view<=.48))
 scene.querySelector('.scene-bottom').inert=stage.getBoundingClientRect().bottom<scene.clientHeight*.87
 scene.style.setProperty('--bottom-fade',ease((stage.getBoundingClientRect().bottom/scene.clientHeight-.85)/.15))
 scene.style.setProperty('--fade',1-ease((view-.14)/.34))
 scene.style.setProperty('--up',(-65*view)+'px')
 redraw()
}
addEventListener('scroll',()=>{manual=false;updateScroll()},{passive:true})
for(const b of buttons)b.addEventListener('click',()=>{manual=true;dest=Number(b.dataset.form);updateScroll()})
pause.addEventListener('click',()=>{
 paused=!paused
 pause.querySelector('use').setAttribute('href',paused?'#i-play':'#i-pause')
 pause.setAttribute('aria-label',paused?'播放动画':'暂停动画')
 pause.title=pause.getAttribute('aria-label');redraw()
})
function point(e){
 const r=canvas.getBoundingClientRect()
 cursorX=(e.clientX-cx-r.left)/S;cursorY=(e.clientY-cy-r.top)/S
 if(!grabbed){dyaw=cursorX*.13;dtilt=cursorY*.13}
}
canvas.addEventListener('pointermove',e=>{
 if(grabbed){
  pan+=(e.clientX-ox)*.005;dyaw+=(e.clientX-ox)*.006;dtilt+=(e.clientY-oy)*.006;ox=e.clientX;oy=e.clientY
 }
 point(e)
})
canvas.addEventListener('pointerdown',e=>{
 if(e.button!==0)return
 ox=e.clientX;oy=e.clientY;grabbed=true;canvas.setPointerCapture(e.pointerId);point(e)
})
function reset(){grabbed=false;cursorX=cursorY=-4;dyaw=dtilt=0}
canvas.addEventListener('lostpointercapture',reset)
canvas.addEventListener('pointerleave',reset)
new ResizeObserver(resize).observe(scene)
new MutationObserver(redraw).observe(document.documentElement,{attributes:true,attributeFilter:['data-theme']})
new IntersectionObserver(([entry])=>{visible=entry.isIntersecting;redraw()}).observe(stage)
document.addEventListener('visibilitychange',redraw);reduced.addEventListener('change',redraw)
resize()
})()
