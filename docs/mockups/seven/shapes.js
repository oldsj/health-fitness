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
  const active=i===progress && !placed;
  const ghost=dark?'#394550':'#e0e6eb';
  if(d.kind==='food'||i<progress) return {base,ink,active:false};
  if(active) return {base:mix(ghost,base,dark?.29:.45),ink:dark?'#fff':ink,active};
  return {base:ghost,ink:dark?'#d5dfe7':'#526271',active};
}
// The same pictogram is cut into each face. Day and time travel with it.
function stamp(d,ink,compact=false,done=false) {
  const name=weekdays[d.at]||'Food';
  const tick=done&&d.kind!=='skip'&&d.kind!=='food'?shift(-24,d.minutes?-28:-24,line('M-5 0L-2 3 4-4',2.35)):'';
  const label=(txt,y,size)=>`<text x="0" y="${y}" font-size="${size}" font-weight="660" fill="currentColor" text-anchor="middle">${txt}</text>`;
  const size=compact?48:34;
  const center=compact?0:d.minutes?0:7;
  const image=drawing(d.kind,size,0,center);
  return `<g color="${ink}">${compact?'':tick+label(name,d.minutes?-23:-19,14)}
    <g transform="translate(0 1.6)" color="${ink==='#fff'||ink==='#d5dfe7'?'black':'white'}" opacity=".33">${image}</g>${image}
    ${!compact&&d.minutes?label(d.minutes+' min',33,13):''}</g>`;
}
const svg=(w,h,body,alt='')=>`<svg xmlns="http://www.w3.org/2000/svg" viewBox="${-w/2} ${-h/2} ${w} ${h}" ${alt?'role="img" aria-label="'+alt+'"':'aria-hidden="true"'}>${body}</svg>`;

// Each layer lists the number of actual cubes in each row. Food participates
// in the solid. No empty boxes, hidden placeholders or fewer-day shims.
const faces={2:[3],3:[2,2],4:[2,3],5:[3,3],6:[2,3,2],7:[2,2]};
function blocks(days) {
  const n=days.length,rows=faces[n],list=[...days,food];
  const result=[];
  for(let z=0;z<(n===7?2:1);z++) {
    rows.forEach((count,y)=>{
      for(let j=0;j<count;j++) {
        const x=(z?-1:1)*(j-(count-1)/2),i=result.length;
        result.push({i,d:list[i],x,y:y-(rows.length-1)/2,z:n===7?.5-z:0});
      }
    });
  }
  return result;
}
// An orthographic camera rotates around the actual 2 × 2 × 2 solid. The
// second face is engraved on the rear cells, in reading order from behind.
function cubes(days,progress,angle,mode='week') {
  const miniature=mode==='key',stack=mode==='stack';
  const multi=days.length===7;
  const a=angle*Math.PI/180,c=Math.cos(a),s=Math.sin(a);
  const v=stack?.255:.31,u=Math.sqrt(1-v*v);
  const project=(x,y,z)=>pt(100*(c*x-s*z),100*(u*y+v*(s*x+c*z)));
  const plane=(xx,yx,xy,yy,origin,inside)=>`<g transform="matrix(${xx} ${yx} ${xy} ${yy} ${origin.join(' ')})">${inside}</g>`;
  const rect=(base)=>`<rect x="-50" y="-50" width="100" height="100" rx="4" fill="${dim(base,.17)}"/>
    <rect x="-49" y="-49" width="98" height="98" rx="6" fill="${base}" stroke="${light(base,.35)}" stroke-width="1.6"/>`;
  const list=blocks(days);
  // Screen y increases downward. The camera sees the top of the solid,
  // so a higher row occludes the row under it.
  const depth=b=>u*(s*b.x+c*b.z)-v*b.y;
  list.sort((a,b)=>depth(a)-depth(b));
  const output=list.map(({x,y,z,d,i})=>{
    const {base,ink,active}=paintCell(d,i,progress);
    const side=plane(Math.abs(s),-Math.sign(s)*c*v,0,u,project(x+.5*Math.sign(s),y,z),rect(dim(base,.245)));
    const top=plane(c,s*v,-s,c*v,project(x,y-.5,z),rect(light(base,.14)));
    const visible=!multi||z*c>0;
    const border=active?`<rect x="-44" y="-44" width="88" height="88" rx="6" stroke="${ink}" stroke-dasharray="5 4" stroke-width="2" fill="none"/>`:'';
    const front=plane(Math.abs(c),Math.sign(c)*s*v,0,u,project(x,y,z+.5*Math.sign(c)),
      rect(base)+(visible&&!miniature?border+stamp(d,ink,stack,i<progress&&progress<days.length):''));
    return top+side+front;
  }).join('');
  const height=faces[days.length].length*100*u;
  const h=height+(multi?97:78);
  const w=multi?313:Math.max(...faces[days.length])*95+62;
  return {output,w,h,height};
}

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
function comb(days,progress,mode='week') {
  const key=mode==='key',stack=mode==='stack',n=days.length;
  const tilt=stack?.45:.92;
  const thick=stack?48:17,lip=stack?19:24;
  const centers=layouts[n].map(([x,y])=>[x*dx,y*dy]);
  const outline=perimeter(centers.map(([x,y])=>hex(x,y,R)));
  const rim=path(outline);
  const low=Math.max(...outline.map(p=>p[1]))*tilt;
  const span=Math.max(...outline.map(p=>Math.abs(p[0])));
  const [base,ink]=color.food;
  const tray=(y,col)=>shift(0,y,scale(1,tilt,`<path d="${rim}" fill="${col}" stroke="${col}" stroke-width="17" stroke-linejoin="round"/>`));
  const foot=Array.from({length:lip+1},(_,j)=>tray(thick+lip-j,j===lip?light(base,.17):base)).join('');
  const items=centers.map(([x,y],i)=>({x,y,i})).sort((a,b)=>a.y-b.y).map(({x,y,i})=>{
    const d=days[i],{base,ink,active}=paintCell(d,i,progress);
    const pts=hex(0,0,R);
    const sides=[2,3].map(j=>{
      const [a,b]=[pts[j],pts[j+1]];
      return `<path d="${path([a,b,[b[0],b[1]+thick/tilt],[a[0],a[1]+thick/tilt]])}" fill="${dim(base,j===2?.26:.16)}" stroke="${dim(base,.25)}" stroke-linejoin="round" stroke-width="1.5"/>`;
    }).join('');
    const top=`<path d="${path(pts)}" fill="${base}" stroke="${dim(base,.2)}" stroke-width="1.6" stroke-linejoin="round"/>
      <path d="${path(hex(0,0,R-2))}" stroke="${light(base,.43)}" stroke-width="1.6" fill="none" stroke-linejoin="round"/>`;
    const border=active?`<path d="${path(hex(0,0,R-6))}" stroke="${ink}" stroke-width="2" stroke-dasharray="5 4" fill="none"/>`:'';
    return shift(x,y*tilt,scale(1,tilt,sides+top+(key?'':border+stamp(d,ink,stack,i<progress&&progress<n))));
  }).join('');
  const center=centers.filter(p=>p[1]===Math.max(...centers.map(q=>q[1]))).sort((a,b)=>Math.abs(a[0])-Math.abs(b[0]))[0][0];
  const badge=shift(center,low+thick+lip*.5+3,`<g color="${ink}">${drawing('food',stack?18:21)}</g>`);
  const output=shift(0,-(thick+lip)/2,foot+items+(key?'':badge));
  return {output,w:span*2+32,h:low*2+thick+lip+30,height:thick+lip};
}
