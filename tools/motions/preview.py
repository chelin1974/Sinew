"""An HTML page that plays every motion, drawn the way the app draws them (see ExerciseAnimationView).
Open with #frames to see each motion's keyframes side by side instead of playing."""

import json

from motions import compact

PAGE = r"""<title>Sinew exercise animations</title>
<meta name="claude:search" content="A gallery of animated stick-figure demonstrations for every exercise in the Sinew workout library, with equipment drawn in and the target muscles highlighted. Pick an exercise to see it play with its phases, muscles and coaching cues. Like an exercise demo library or form guide.">
<meta name="claude:viewport-fit-sides" content="cover">
<style>
:root{color-scheme:light dark;--bg:light-dark(#f4f6f2,#111412);--card:light-dark(#fff,#1b1f1c);--ink:light-dark(#141714,#eef1ec);--mute:light-dark(#5c665d,#9aa59b);--line:light-dark(#dde3da,#2c332d);--figure:light-dark(#2a2f2b,#e6eae4);--far:light-dark(#a9b1aa,#5b645d);--prop:light-dark(#7d8a80,#8c998f);--primary:light-dark(#e0402a,#ff6a4d);--secondary:light-dark(#f2a08f,#9a4a3c)}
:root[data-theme=light]{color-scheme:light}:root[data-theme=dark]{color-scheme:dark}
*{box-sizing:border-box;min-width:0}
body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.5 -apple-system,system-ui,sans-serif;padding:24px max(5vw,16px)}
h1{font-size:clamp(28px,4vw,40px);line-height:1.1;letter-spacing:-.02em;margin:0 0 6px}
.sub{color:var(--mute);margin:0 0 20px;max-width:62ch}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:14px}
.card{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:10px 12px 12px}
.card h2{font-size:15px;margin:2px 0 0}
.card svg{width:100%;height:190px;display:block}
.phase{font-size:13px;color:var(--mute);min-height:20px}
.mus{font-size:13px;margin-top:4px}
.mus b{color:var(--primary);font-weight:600}
.strip{display:flex;gap:6px}.strip svg{flex:1;height:150px}
</style>
<h1>Exercise animations</h1>
<p class="sub">Every exercise in the library, drawn the way the iPhone app will draw them. Highlighted: <b style="color:var(--primary)">main muscles</b> and <span style="color:var(--secondary)">helpers</span>.</p>
<div class="grid" id="grid"></div>
<script>
{
const DATA = __DATA__;
const L = DATA.lengths;
const DEF = {torso:180,head:0,nearUpperArm:0,nearForearm:0,farUpperArm:0,farForearm:0,nearThigh:0,nearShin:0,nearFoot:90,farThigh:0,farShin:0,farFoot:90,nearWristBend:0,farWristBend:0,nearUpperArmScale:1,nearForearmScale:1,farUpperArmScale:1,farForearmScale:1,nearThighScale:1,nearShinScale:1,farThighScale:1,farShinScale:1};
const dir = a => {const r=a*Math.PI/180;return [Math.sin(r),-Math.cos(r)]};
const add = (p,v,l=1) => [p[0]+v[0]*l,p[1]+v[1]*l];
function points(pose, view){
  const up=dir(pose.torso), P=[0,0], S=add(P,up,L.torso);
  let nS=S,fS=S,nH=P,fH=P,far=a=>a;
  if(view==='front'){const side=[up[1],-up[0]];nS=add(S,side,L.shoulderHalfWidth);fS=add(S,side,-L.shoulderHalfWidth);nH=add(P,side,L.hipHalfWidth);fH=add(P,side,-L.hipHalfWidth);const t=2*(pose.torso-180);far=a=>t-a}
  const neck=add(S,up,L.neck), head=add(neck,dir(pose.torso+pose.head),L.headRadius);
  const o={pelvis:P,nearHip:nH,farHip:fH,nearShoulder:nS,farShoulder:fS,neck,head,angles:{}};
  for(const [s,sh,hp,cv] of [['near',nS,nH,a=>a],['far',fS,fH,far]]){
    const ua=cv(pose[s+'UpperArm']),fa=cv(pose[s+'Forearm']),th=cv(pose[s+'Thigh']),sn=cv(pose[s+'Shin']);
    const el=add(sh,dir(ua),L.upperArm*pose[s+'UpperArmScale']),wr=add(el,dir(fa),L.forearm*pose[s+'ForearmScale']),hd=add(wr,dir(cv(pose[s+'Forearm']+pose[s+'WristBend'])),L.hand*pose[s+'ForearmScale']);
    const kn=add(hp,dir(th),L.thigh*pose[s+'ThighScale']),an=add(kn,dir(sn),L.shin*pose[s+'ShinScale']);
    let toe,heel;
    if(view==='front'){toe=add(an,dir(cv(90)),0.06);heel=an}else{const f=dir(pose[s+'Foot']);toe=add(an,f,L.foot);heel=add(an,f,-L.heel)}
    Object.assign(o,{[s+'Elbow']:el,[s+'Wrist']:wr,[s+'Hand']:hd,[s+'Knee']:kn,[s+'Ankle']:an,[s+'Heel']:heel,[s+'Toe']:toe});
    o.angles[s]={ua,fa,th,sn};
  }
  o.angles.torso=pose.torso;
  return o;
}
function placed(pose,m){const p=points(pose,m.view),a=p[m.anchor.point],dx=m.anchor.at[0]-a[0],dy=m.anchor.at[1]-a[1];for(const k in p){if(Array.isArray(p[k]))p[k]=[p[k][0]+dx,p[k][1]+dy]}return p}
const full = k => Object.assign({},DEF,k.pose);
const ease = t => t*t*(3-2*t);
const cycle = m => m.keyframes.reduce((s,k)=>s+k.duration+k.hold,0);
function poseAt(m,time){
  const f=m.keyframes;let t=time%cycle(m);
  for(let i=0;i<f.length;i++){const prev=full(f[(i-1+f.length)%f.length]),cur=full(f[i]);
    if(t<f[i].duration){const e=ease(t/f[i].duration),o={};for(const k in DEF)o[k]=prev[k]+(cur[k]-prev[k])*e;return [o,f[i].label||'']}
    t-=f[i].duration;if(t<f[i].hold)return [cur,f[i].label||''];t-=f[i].hold}
  return [full(f[f.length-1]),''];
}
// Muscles: segment, side (1 front, -1 back, 0 middle), start and end along it.
const MUSCLES={chest:['torso',1,.62,.92],abs:['torso',1,.12,.58],obliques:['torso',0,.2,.6],lowerBack:['torso',-1,.05,.4],lats:['torso',-1,.4,.8],upperBack:['torso',-1,.7,.97],traps:['neck',-1,0,1],rotatorCuff:['torso',-1,.82,.97],
  frontDelts:['upperArm',1,0,.3],sideDelts:['upperArm',0,0,.3],rearDelts:['upperArm',-1,0,.3],biceps:['upperArm',1,.3,.9],triceps:['upperArm',-1,.25,.9],forearms:['forearm',0,.05,.7],
  glutes:['thigh',-1,-.08,.3],hipFlexors:['thigh',1,0,.25],quads:['thigh',1,.2,.9],hamstrings:['thigh',-1,.3,.9],adductors:['thigh',0,.1,.6],abductors:['thigh',0,-.05,.25],calves:['shin',-1,.1,.5],tibialis:['shin',1,.1,.6],neck:['neck',0,0,1]};
function segments(p,side,front){const sh=front?[(p.nearShoulder[0]+p.farShoulder[0])/2,(p.nearShoulder[1]+p.farShoulder[1])/2]:p[side+'Shoulder'];return {torso:[p.pelvis,sh,p.angles.torso,-90],neck:[sh,p.neck,p.angles.torso,-90],
  upperArm:[p[side+'Shoulder'],p[side+'Elbow'],p.angles[side].ua,90],forearm:[p[side+'Elbow'],p[side+'Wrist'],p.angles[side].fa,90],
  thigh:[p[side+'Hip'],p[side+'Knee'],p.angles[side].th,90],shin:[p[side+'Knee'],p[side+'Ankle'],p.angles[side].sn,90]}}
function draw(svg,m,pose,ex,box){
  const p=placed(pose,m);
  const [x0,y0,w,h]=box, X=x=>x, Y=y=>-y;
  const ln=(a,b,cls,wd)=>`<line x1="${X(a[0])}" y1="${Y(a[1])}" x2="${X(b[0])}" y2="${Y(b[1])}" class="${cls}" stroke-width="${wd}" stroke-linecap="round"/>`;
  const circ=(c,r,cls)=>`<circle cx="${X(c[0])}" cy="${Y(c[1])}" r="${r}" class="${cls}"/>`;
  let back='',front='';
  for(const pr of (m.props||[])){
    const at=pr.at?add(p[pr.at],pr.offset||[0,0]):null;
    if(pr.kind==='pad'){if(pr.points){const q=pr.points;back+=ln([q[0],q[1]],[q[2],q[3]],'pp',0.07)}else{const d=dir(pr.angle);back+=ln(add(at,d,-pr.length/2),add(at,d,pr.length/2),'pp',0.07)}}
    else if(pr.kind==='line'){const q=pr.points;back+=ln([q[0],q[1]],[q[2],q[3]],'pp',0.025)}
    else if(pr.kind==='box'){const r=pr.rect;back+=`<rect x="${r[0]}" y="${-(r[1]+r[3])}" width="${r[2]}" height="${r[3]}" rx="0.02" class="pb"/>`}
    else if(pr.kind==='bar'){back+=circ(pr.point,0.035,'pf')}
    else if(pr.kind==='cable'){back+=ln(pr.from,p[pr.to],'pc',0.012)+circ(pr.from,0.04,'pf')}
    else if(pr.kind==='lever'){back+=ln(pr.from,p[pr.to],'pp',0.04)+circ(pr.from,0.035,'pf')}
    else if(pr.kind==='band'){front+=ln(p[pr.fromPoint],p[pr.to],'pd',0.02)}
    else if(pr.kind==='barbell'){front+=circ(at,0.225,'pl')+circ(at,0.03,'pf')}
    else if(pr.kind==='dumbbell'){const hs=pr.both?[add(p.farHand,pr.offset||[0,0]),at]:[at];for(const c of hs)front+=circ(c,0.075,'pl')}
    else if(pr.kind==='kettlebell'){front+=circ(add(at,[0,-0.1]),0.1,'pl')+circ(add(at,[0,-0.02]),0.04,'pr')}
    else if(pr.kind==='abWheel'){front+=circ(at,0.1,'pl')+circ(at,0.02,'pf')}
    else if(pr.kind==='handle'){front+=circ(at,0.03,'pf')}
  }
  const limb=(s,cls)=>ln(p[s+'Shoulder'],p[s+'Elbow'],cls,.075)+ln(p[s+'Elbow'],p[s+'Wrist'],cls,.065)+ln(p[s+'Wrist'],p[s+'Hand'],cls,.06)+ln(p[s+'Hip'],p[s+'Knee'],cls,.1)+ln(p[s+'Knee'],p[s+'Ankle'],cls,.085)+ln(p[s+'Heel'],p[s+'Toe'],cls,.06);
  const farCls=m.view==='front'?'fg':'fa';
  let body=limb('far',farCls)+ln(p.pelvis,m.view==='front'?[(p.nearShoulder[0]+p.farShoulder[0])/2,(p.nearShoulder[1]+p.farShoulder[1])/2]:p.nearShoulder,'fg',.16)+ln(p.nearShoulder,p.farShoulder,'fg',.1)+ln(p.nearHip,p.farHip,'fg',.12)+ln(m.view==='front'?[(p.nearShoulder[0]+p.farShoulder[0])/2,(p.nearShoulder[1]+p.farShoulder[1])/2]:p.nearShoulder,p.neck,'fg',.07)+circ(p.head,L.headRadius,'fh');
  body+=limb('near','fg');
  // Muscles on top, as in the app: the near side from the side, both sides from the front.
  let mus='';
  const sides=m.view==='front'?['near','far']:['near'];
  for(const [list,cls] of [[ex.secondaryMuscles,'ms'],[ex.primaryMuscles,'mp']]){
    for(const name of list){const d=MUSCLES[name];if(!d)continue;
      for(const s of sides){const [a,b,ang,turn]=segments(p,s,m.view==='front')[d[0]];const n=dir(ang+turn),off=m.view==='front'?0:d[1]*0.03;
        const pa=add(add(a,[b[0]-a[0],b[1]-a[1]],d[2]),n,off),pb=add(add(a,[b[0]-a[0],b[1]-a[1]],d[3]),n,off);
        mus+=ln(pa,pb,cls,d[0]==='torso'?.09:d[0]==='thigh'?.075:.055)}}}
  const nearMus=mus;
  svg.innerHTML=`<line x1="${x0}" y1="0" x2="${x0+w}" y2="0" class="floor" stroke-width="0.012"/>`+back+body+nearMus+front;
}
function bounds(m){let a=[1e9,1e9,-1e9,-1e9];const c=cycle(m);for(let i=0;i<24;i++){const p=placed(poseAt(m,c*i/24)[0],m);for(const k in p){if(!Array.isArray(p[k]))continue;a=[Math.min(a[0],p[k][0]),Math.min(a[1],p[k][1]),Math.max(a[2],p[k][0]),Math.max(a[3],p[k][1])]}}
  for(const pr of (m.props||[])){for(const q of [pr.points,pr.from,pr.point,pr.rect&&[pr.rect[0],pr.rect[1],pr.rect[0]+pr.rect[2],pr.rect[1]+pr.rect[3]]]){if(!q)continue;for(let i=0;i<q.length;i+=2){a=[Math.min(a[0],q[i]),Math.min(a[1],q[i+1]),Math.max(a[2],q[i]),Math.max(a[3],q[i+1])]}}}
  a[1]=Math.min(a[1],0);const pad=0.28;return [a[0]-pad,a[1]-0.05,a[2]-a[0]+2*pad,a[3]-a[1]+pad+0.05]}
const style=`<style>.fg{stroke:var(--figure)}.fa{stroke:var(--far)}.fh{fill:var(--figure)}.mp{stroke:var(--primary)}.ms{stroke:var(--secondary)}.pp{stroke:var(--prop)}.pf{fill:var(--prop)}.pc{stroke:var(--prop)}.pd{stroke:var(--primary);opacity:.6}.pl{fill:none;stroke:var(--prop);stroke-width:.03}.pr{fill:none;stroke:var(--prop);stroke-width:.02}.pb{fill:var(--line);stroke:var(--prop);stroke-width:.015}.floor{stroke:var(--line)}</style>`;
const grid=document.getElementById('grid'),framesMode=location.hash.startsWith('#frames'),only=location.hash.includes('=')?location.hash.split('=')[1].split(','):null;
const cards=[];
for(const ex of DATA.exercises){const m=DATA.motions[ex.id];if(!m||(only&&!only.includes(ex.id)))continue;const b=bounds(m);
  const el=document.createElement('div');el.className='card';
  const vb=`${b[0]} ${-(b[1]+b[3])} ${b[2]} ${b[3]}`;
  if(framesMode){el.innerHTML=`<h2></h2><div class="strip">${m.keyframes.map(()=>`<svg viewBox="${vb}">${style}<g></g></svg>`).join('')}</div>`;
    el.querySelector('h2').textContent=ex.name+' ('+ex.id+')';
    [...el.querySelectorAll('svg g')].forEach((g,i)=>draw(g,m,full(m.keyframes[i]),ex,b));}
  else{el.innerHTML=`<svg viewBox="${vb}">${style}<g></g></svg><h2></h2><div class="phase"></div><div class="mus"></div>`;
    el.querySelector('h2').textContent=ex.name;
    el.querySelector('.mus').innerHTML='<b></b> <span></span>';
    el.querySelector('.mus b').textContent=ex.primaryMuscles.map(x=>DATA.names[x]).join(', ');
    el.querySelector('.mus span').textContent=ex.secondaryMuscles.length?'+ '+ex.secondaryMuscles.map(x=>DATA.names[x]).join(', '):'';
    cards.push([el.querySelector('g'),el.querySelector('.phase'),m,ex,b]);}
  grid.appendChild(el);}
const still=matchMedia('(prefers-reduced-motion: reduce)').matches;
const t0=performance.now()-(parseFloat(new URLSearchParams(location.search).get('t'))||0)*1000;
function tick(now){const t=still?0.0001:(now-t0)/1000;for(const [g,ph,m,ex,b] of cards){const [pose,label]=poseAt(m,t);draw(g,m,pose,ex,b);if(ph.textContent!==label)ph.textContent=label}if(!still)requestAnimationFrame(tick)}
requestAnimationFrame(tick);
}
</script>
"""

NAMES = {
    "chest": "Chest", "frontDelts": "Front shoulders", "sideDelts": "Side shoulders", "rearDelts": "Rear shoulders",
    "rotatorCuff": "Rotator cuff", "lats": "Lats", "upperBack": "Upper back", "traps": "Traps", "biceps": "Biceps",
    "triceps": "Triceps", "forearms": "Forearms", "abs": "Abs", "obliques": "Obliques", "lowerBack": "Lower back",
    "glutes": "Glutes", "hipFlexors": "Hip flexors", "quads": "Quads", "hamstrings": "Hamstrings",
    "adductors": "Inner thighs", "abductors": "Outer hips", "calves": "Calves", "tibialis": "Shins", "neck": "Neck",
}


def write_preview(path, library, motions):
    from figure import LENGTHS
    exercises = [{"id": e["id"], "name": e["name"], "primaryMuscles": e["primaryMuscles"],
                  "secondaryMuscles": e["secondaryMuscles"]} for e in sorted(library, key=lambda e: e["name"])]
    data = {"lengths": LENGTHS, "names": NAMES, "exercises": exercises,
            "motions": {k: compact(v) for k, v in motions.items()}}
    with open(path, "w") as f:
        f.write(PAGE.replace("__DATA__", json.dumps(data).replace("</", "<\\/")))
