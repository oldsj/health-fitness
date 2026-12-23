'use strict';

const pt=(x,y)=>[+x.toFixed(3),+y.toFixed(3)];
const path=points=>'M'+points.map(p=>p.join(' ')).join('L')+'Z';
const shift=(x,y,inside)=>`<g transform="translate(${x} ${y})">${inside}</g>`;
const scale=(x,y,inside)=>`<g transform="scale(${x} ${y})">${inside}</g>`;
function mix(hex,other,t) {
  const read=(s,n)=>parseInt(s.slice(n,n+2),16);
  return '#'+[1,3,5].map(n=>Math.round(read(hex,n)*(1-t)+read(other,n)*t).toString(16).padStart(2,'0')).join('');
}
const dim=(ink,t)=>mix(ink,'#0b1925',t);
const light=(ink,t)=>mix(ink,'#ffffff',t);
function paintCell(d,i,progress) {
  const [base,ink]=color[d.kind];
  const active=i===progress;
  const ghost=dark?'#424e60':'#e0e6eb';
  if(i<progress) return {base,ink,active:false};
  if(active) return {base:light(base,.42),ink,active};
  return {base:ghost,ink:dark?'#d5dfe7':'#526271',active};
}
// The same pictogram is cut into each face. Day and time travel with it.
function stamp(d,ink,compact=false) {
  const name=weekdays[d.at];
  const label=(txt,y,size)=>`<text x="0" y="${y}" font-size="${size}" font-weight="660" fill="currentColor" text-anchor="middle">${txt}</text>`;
  const size=compact?48:34;
  const center=compact?0:d.minutes?0:7;
  const image=d.kind==='skip'?label('Day off',12,13):drawing(d.kind,size,0,center);
  return `<g color="${ink}">${compact?'':label(name,d.minutes?-23:-19,14)}
    <g transform="translate(0 1.6)" color="${ink==='#fff'||ink==='#d5dfe7'?'black':'white'}" opacity=".33">${image}</g>${image}
    ${!compact&&d.minutes?label(d.minutes+' min',33,13):''}</g>`;
}
const svg=(w,h,body,alt='')=>`<svg xmlns="http://www.w3.org/2000/svg" viewBox="${-w/2} ${-h/2} ${w} ${h}" ${alt?'role="img" aria-label="'+alt+'"':'aria-hidden="true"'}>${body}</svg>`;

const root3=Math.sqrt(3),R=56,dx=R*root3,dy=R*1.5;
// Sunday closes the flower. Days run clockwise from the upper left and
// keep their addresses for the whole week.
const layouts={
  2:[[-.5,0],[.5,0]],
  3:[[0,-.5],[-.5,.5],[.5,.5]],
  4:[[0,-1],[-.5,0],[.5,0],[0,1]],
  5:[[-.5,-.5],[.5,-.5],[-1,.5],[0,.5],[1,.5]],
  6:[[0,-1],[-.5,0],[.5,0],[-1,1],[0,1],[1,1]],
  7:[[-.5,-1],[.5,-1],[1,0],[.5,1],[-.5,1],[-1,0],[0,0]]
};
function hex(x,y,r) {
  return Array.from({length:6},(_,i)=>{
    const a=(i*60-90)*Math.PI/180;
    return pt(x+r*Math.cos(a),y+r*Math.sin(a));
  });
}
// Cancel every common edge, leaving just the perimeter for the food tray.
function perimeter(faces) {
  const edges=new Map();
  for(const pts of faces) pts.forEach((p,i)=>{
    const q=pts[(i+1)%6];
    if(!edges.delete(q+'|'+p)) edges.set(p+'|'+q,[p,q]);
  });
  const next=new Map([...edges.values()].map(([a,b])=>[String(a),b]));
  let p=next.values().next().value;
  return Array.from({length:edges.size},()=>{p=next.get(String(p));return p;});
}

// The levels are illustration states, never a conversion from food to a score.
const violet='#5364b5',lavender='#d8defb',nightInk='#212f6a';
const sage='#72b29b',mint='#c5e4d9',mealInk='#0d352c',neutral='#cbd6d4';
const type=(label,x,y,size,color,align='middle',weight=660)=>
  `<text x="${x}" y="${y}" font-size="${size}" font-weight="${weight}" fill="${color}" text-anchor="${align}">${label}</text>`;
const mark=(id,x,y,size,color)=>`<g color="${color}">${drawing(id,size,x,y)}</g>`;
const rounded=(x,y,w,h,r,col)=>`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${r}" fill="${col}"/>`;
const affordance=(id,label,body,passive=false)=>passive?body:
  `<g class="tap" data-detail="${id}" role="button" tabindex="0" aria-label="${label}">${body}</g>`;
function arrowTip(x,y,ink) {
  return shift(x,y,`<g color="${ink}" stroke-linecap="round" stroke-linejoin="round">${line('M-3 -5 L2 0 -3 5',2.3)}</g>`);
}
function phase(minutes,x,y,r,ink) {
  if(minutes===undefined) return '';
  const state=nightType(minutes);
  if(state==='missing') return type('?',x,y+r*.85,r*2.45,ink);
  const disc=`<circle r="${r}" stroke="currentColor" stroke-width="1.5" fill="${state==='usual'?'currentColor':'none'}"/>`;
  return shift(x,y,`<g color="${ink}">${disc}${state==='short'?fill(`M0 -${r}A${r} ${r} 0 0 0 0 ${r}Z`):''}</g>`);
}
function rowMarks(times,x,y,gap,r,ink,labels=false) {
  return times.map((m,i)=>{
    const at=x+(i-3)*gap;
    return `<g class="night${i}">${phase(m,at,y,r,ink)+(labels?type(weekdays[i][0],at,y-12,10.8,ink):'')}</g>`;
  }).join('');
}
function floorState(times,answer) {
  const short=countShort(times);
  const sleep=times[0]===undefined?0:[1,.85,.72,.6,.49,.34,.27,.2][short];
  const meal=answer==='Not great' ? .29 : answer==='Okay' ? .61 : 1;
  return {sleep,meal};
}
// One constant shell holds all the days. Lower fill never changes their
// position, outline or height. The join uses one shared jigsaw cut.
function plinth(mode,times,answer,small) {
  const {sleep,meal}=floorState(times,answer);
  const split=mode==='C',feet=mode==='B',upcoming=times[0]===undefined;
  const h=split?79:feet?46:50;
  const option=answer||'';
  const a=sleep===1?'#fff':nightInk,b=mealInk;
  const foodColor=answer?sage:neutral;
  let top='',bottom='';
  if(split) {
    const seam='V23 Q5 26 10 24 A16 16 0 1 1 10 53 Q5 51 5 55 V79';
    const left=`M5 0${seam} H-144Q-163 79-163 60V0Z`;
    const right=`M5 0${seam} H144Q163 79 163 60V0Z`;
    top=`<path d="${left}" fill="${sleep===1?violet:lavender}"/>`;
    bottom=`<path d="${right}" fill="${meal===1?foodColor:mint}"/>`;
    // At the low state the filled portion runs below the two labels.
    if(!upcoming&&sleep<1) top+=`<path d="M-163 ${79-sleep*27}H5V79H-144Q-163 79-163 ${79-sleep*27}Z" fill="${violet}"/>`;
    if(meal<1) bottom+=`<path d="M163 ${79-meal*29}H5V79H144Q163 79 163 ${79-meal*29}Z" fill="${sage}"/>`;
    top+=mark('sleep',-130,upcoming?39:26,24,a)+type('Sleep',-107,upcoming?45:32,17,a,'start')+
      rowMarks(times,-82,51,18,5,a);
    bottom+=mark('food',62,option?28:39,24,b)+type('Food',82,option?34:45,17,b,'start');
    if(option) bottom+=type(option,94,57,14,b);
    if(!small) {
      if(!upcoming) top+=arrowTip(-27,27,a);
      bottom+=arrowTip(146,option?29:39,b);
    }
    bottom+=`<path d="M5 0${seam}" fill="none" stroke="#263e5e" stroke-width="1.9" opacity=".6"/>`;
  } else {
    // Both plates sit flush. The lower edge of each face is a solid
    // band whose depth can vary independently of the supporting plate.
    const plate=(y,height,tint,edge,depth)=>
      rounded(-163,y,326,height,12,edge)+rounded(-163,y,326,height-depth,12,tint);
    const sleepSurface=sleep===1?violet:lavender,mealSurface=meal===1?foodColor:mint;
    const sleepEdge=sleep===1?dim(violet,.28):upcoming?dim(lavender,.1):violet;
    const mealEdge=meal===1?dim(foodColor,.22):sage;
    const sleepDepth=sleep===1||upcoming?5:Math.round(sleep*14);
    const foodDepth=meal===1?5:Math.round(meal*18);
    top=plate(-7,h+7,sleepSurface,sleepEdge,sleepDepth)+mark('sleep',-137,h/2-4,25,a)+
      type(feet?'All nights':'Sleep',-115,h/2+2,16,a,'start')+rowMarks(times,50,h/2+3,23,5,a,!small);
    // The backing is passive, keeping the whole hit area on its own plate.
    bottom=plate(h,51,mealSurface,mealEdge,foodDepth)+mark('food',-137,h+22,24,b)+
      type('Food',-115,h+28,16,b,'start')+type(option,113,h+28,15,b,'end');
    if(!small) {
      if(!upcoming) top+=arrowTip(140,h/2-4,a);
      bottom+=arrowTip(140,h+22,b);
    }
  }
  const backing=split?'':rounded(-163,0,326,h+35,12,meal===1?foodColor:mint);
  return {height:split?h:h+51,body:backing+affordance('food','Food',bottom,small)+
    affordance('sleep','Sleep, last seven nights',top,small||upcoming)};
}

function tile(d,paint,tilt,thick,mini=false) {
  const {base,ink,active}=paint;
  const pts=hex(0,0,R);
  const sides=[2,3].map(j=>{
    const [a,b]=[pts[j],pts[j+1]];
    const panel=[a,b,[b[0],b[1]+thick/tilt],[a[0],a[1]+thick/tilt]];
    return `<path d="${path(panel)}" fill="${dim(base,j===2 ? .26 : .16)}" stroke="${dim(base,.25)}" stroke-width="1.5" stroke-linejoin="round"/>`;
  }).join('');
  const top=`<path d="${path(pts)}" fill="${base}" stroke="${dim(base,.2)}" stroke-width="1.6" stroke-linejoin="round"/>
    <path d="${path(hex(0,0,R-2))}" stroke="${light(base,.43)}" stroke-width="1.6" fill="none" stroke-linejoin="round"/>`;
  const border=active?`<path d="${path(hex(0,0,R-6))}" stroke="${ink}" stroke-width="2" stroke-dasharray="5 4" fill="none"/>`:'';
  return scale(1,tilt,sides+top+border+(mini==='key'?'':stamp(d,ink,mini)));
}
// B extends each cell all the way to both neighbors. A night changes
// the stamp on this solid face, never the contact area or thickness.
function soleFor(m,small,tilt,height) {
  const usualNight=nightType(m)==='usual',ink=usualNight?'#fff':nightInk;
  const tint=usualNight?violet:m==null?'#c7d2e4':lavender;
  const side=sign=>{
    const width=sign*dx/2;
    const face=path([[0,0],[width,-28*tilt],[width,height-28*tilt],[0,height]]);
    return `<path d="${face}" fill="${sign===1?dim(tint,.08):tint}" stroke="${dim(tint,.18)}" stroke-width="1.2" stroke-linejoin="round"/>`;
  };
  const label=m===undefined?'':m===null?'—':duration(m).replace('m','');
  const badge=phase(m,-24,height/2-14*tilt,small?7:5.7,ink);
  const text=shift(24,height/2-14*tilt,turn(type(label,0,4.4,12.3,ink),`rotate(${-Math.atan(28*tilt/(dx/2))*180/Math.PI})`));
  return affordance('sleep','Sleep, '+duration(m),side(-1)+side(1)+badge+(small?'':text),small||m===undefined);
}
function honeycomb(days,times,answer,mode,progress=days.length,small=false) {
  const feet=mode==='B';
  const tilt=feet ? .82 : .88,thick=feet?7:15;
  const extra=feet?30:0;
  const centers=layouts[days.length].map(([x,y],i)=>({x:x*dx,y:y*(dy*tilt+extra),i}));
  const low=Math.max(...centers.map(c=>c.y))+R*tilt;
  const floorY=low+(feet?extra:thick)+10;
  const base=plinth(mode,times,answer,small);
  const h=floorY+base.height+low+17,offset=low+11-h/2;
  // A fitted lip follows the actual silhouette, then flares into the
  // continuous front edge so all seven nights fit even on a two-day plan.
  const edge=feet?'#afbdeb':mode==='C'?'#bbc7dc':'#b9c4f2';
  const rim=centers.map(({x,y})=>shift(x,y+(feet?extra:thick),
    scale(1,tilt,`<path d="${path(hex(0,0,R+9))}" fill="${edge}" stroke="${edge}" stroke-width="5" stroke-linejoin="round"/>`))).join('');
  const join=`<path fill="${edge}" d="M-163 ${floorY}Q-163 ${floorY-18} -146 ${floorY-29}L-79 ${low-50}H79L146 ${floorY-29}Q163 ${floorY-18} 163 ${floorY}v1H-163Z"/>`;
  const items=centers.sort((a,b)=>a.y-b.y).map(({x,y,i})=>{
    const d=days[i];
    const foot=feet?shift(0,R*tilt+thick,soleFor(times[d.at],small,tilt,extra-thick)):'';
    return shift(x,y,foot+tile(d,paintCell(d,i,progress),tilt,thick,small));
  }).join('');
  const board=svg(340,h,shift(0,offset,rim+join+items+shift(0,floorY,base.body)));
  return small?board:board.replace('aria-hidden="true"','role="group" aria-label="Days and foundation"');
}
function compact(days,mode,times=normal,answer=null) {
  const key=mode==='key',tilt=key ? .92 : .47,thick=key?17:46;
  const count=countShort(times);
  const layers=key?12:24-(count>=4?4:0)-(answer==='Not great'?4:0);
  const points=layouts[days.length].map(([x,y],i)=>({x:x*dx,y:y*dy,i}));
  const contour=perimeter(points.map(({x,y})=>hex(x,y,R)));
  const low=Math.max(...contour.map(p=>p[1]))*tilt;
  const span=Math.max(...contour.map(p=>Math.abs(p[0])));
  const tray=(y,col)=>shift(0,y,scale(1,tilt,`<path d="${path(contour)}" fill="${col}" stroke="${col}" stroke-width="15" stroke-linejoin="round"/>`));
  const mealDepth=key?6:answer==='Not great'?8:12;
  const floor=tray(thick+layers,answer?sage:neutral)+tray(thick+layers-mealDepth,violet)+tray(thick,lavender);
  const cells=points.sort((a,b)=>a.y-b.y).map(({x,y,i})=>
    shift(x,y*tilt,tile(days[i],paintCell(days[i],i,days.length),tilt,thick,key?'key':true))).join('');
  return {output:shift(0,-(thick+layers)/2,floor+cells),w:span*2+32,h:low*2+thick+layers+30,height:thick+layers};
}
