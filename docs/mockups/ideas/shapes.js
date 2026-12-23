'use strict';

// All seven cuts use this invented week. The same stamp always means the same day type.
const types = {
  rest:    ['Rest','#a9b9c5','#354854','M-5-1.4h10v2.8H-5Z'],
  lift:    ['Lift','#ffca42','#664600','M-4-5h8v2.5h-8ZM-6-1.25H6v2.5H-6ZM-8 2.5H8V5H-8Z'],
  easy:    ['Easy run','#61cda9','#0c5542','M-8 0Q-4-5 0-2T7-3L8.5 0Q4 5 0 2T-7 3Z'],
  quality: ['Quality run','#ff8a60','#772608','M-9 5l4-10h3L-6 5ZM-3 5 1-5h3L0 5ZM3 5 7-5h3L6 5Z'],
  long:    ['Long run','#8dbafa','#153b7a','M-9-4H9v2.8H-9ZM-9 1.2H9V4H-9Z']
};
const week = ['rest','lift','easy','quality','lift','rest','long'].map((kind,i)=>({
  kind,minutes:[0,40,30,40,40,0,70][i],name:types[kind][0],fill:types[kind][1],ink:types[kind][2],mark:types[kind][3]
}));
const today=3;
const poly = pts=>'M'+pts.map(p=>p.join(' ')).join('L')+'Z';
const radians = a=>a*Math.PI/180;
const base = path=>`<path class="base" d="${path}"/>`;
const tray = (x,y,w,h,r=6)=>`<rect class="base" x="${x}" y="${y}" width="${w}" height="${h}" rx="${r}"/>`;
const stamp = (i,x,y,scale=1)=>`<path class="stamp" transform="translate(${x} ${y}) scale(${scale})" d="${week[i].mark}"/>`;
function piece(i,d,x,y,scale=1) {
  return {i,d,x,y,scale};
}
function drawing({pieces,move,bed='',after=''}) {
  const active=pieces.find(p=>p.i===today);
  const show = ({i,d,x,y,scale,lines='',variant=i})=>`<g class="part day${i}${i===today ? ' loose':''}" style="--fill:${week[variant].fill};--mark:${week[variant].ink}">
    <path class="solid" d="${d}"/>${lines}${stamp(variant,x,y,scale)}</g>`;
  return `<svg aria-hidden="true" viewBox="0 0 350 204">${bed}
    ${pieces.filter(p=>p!==active).map(show).join('')}
    <path class="socket" d="${active.d}"/>
    <g transform="translate(${move.join(' ')})" class="move">${show(active)}</g>${after}</svg>`;
}

// One circular joint. Reversing the same cut makes the matching socket.
function jigsaw() {
  const y=107,b=178,c=(y+b)/2;
  let x=9;
  const pieces=week.map((day,i)=>{
    const l=x, r=x+=day.minutes*1.26 || 27.4;
    const joint=(x,sign)=>`L${x} ${c-5*sign} C${x} ${c-2*sign} ${x+2} ${c-4*sign} ${x+4} ${c-5*sign}
      a6.5 6.5 0 1 ${sign===1?1:0} 0 ${10*sign} C${x+2} ${c+4*sign} ${x} ${c+2*sign} ${x} ${c+5*sign}`;
    const d=`M${l} ${y}H${r}${i===6?'':joint(r,1)}V${b}H${l}${i===0?'':joint(l,-1)}Z`;
    return piece(i,d,(l+r)/2+(i?7.5:0),c,i===5?.62:1);
  });
  return {pieces,move:[0,-90],bed:tray(4,102,342,82,8)};
}

function sorter(shortNight) {
  const holes=[[55,87],[114,87],[58,151],[177,87],[124,151],[179,151],[244,123]];
  const pieces=holes.map(([x,y],i)=>{
    let d;
    const variant=shortNight && i===today ? 2:i;
    switch (week[variant].kind) {
      case 'rest': d=poly([[x,y-21],[x+22,y],[x,y+21],[x-22,y]]);break;
      case 'lift': d=poly([[x-24,y-24],[x+24,y-24],[x+24,y+24],[x-24,y+24]]);break;
      case 'easy': d=`M${x-26} ${y}a26 26 0 1 0 52 0a26 26 0 1 0-52 0Z`;break;
      case 'quality': d=poly([[x,y-29],[x+29,y+23],[x-29,y+23]]);break;
      case 'long': d=`M${x-26} ${y-30}a26 26 0 0 1 52 0v60a26 26 0 0 1-52 0Z`;break;
    }
    return {...piece(i,d,x,y+(variant===today ? 6:0)),variant};
  });
  return {pieces,move:[137,-43],bed:tray(15,46,265,146,19)};
}

// Sunday closes the crown. Each radial cut is shared by both neighbors.
function arch() {
  const cx=161,cy=177;
  const at=(radius,a)=>[cx+radius*Math.cos(radians(a)),cy-radius*Math.sin(radians(a))];
  let a=180;
  const pieces=[0,1,2,6,3,4,5].map((i,k)=>{
    const b=a-[18,27,23,44,23,27,18][k];
    const d=`M${at(135,a)}A135 135 0 0 1 ${at(135,b)}L${at(74,b)}A74 74 0 0 0 ${at(74,a)}Z`;
    const p=piece(i,d,...at(104,(a+b)/2));
    a=b;
    return p;
  });
  return {pieces,move:[71,-44],bed:tray(14,176,85,14)+tray(223,176,85,14)};
}

function cairn() {
  // Horizontal tangencies give the stones real bearing surfaces.
  const stones=[
    [6,138,184,207,32,4],[1,142,153,143,26,-3],[3,137,128,161,30,3],
    [4,140,99,142,26,4],[2,134,74,117,24,-3],[0,137,51,77,19,3],[5,132,33,68,19,-2]
  ];
  const pieces=stones.map(([i,x,b,w,h,lean])=>{
    x-=16;
    const l=x-w/2,r=x+w/2,t=b-h;
    return piece(i,`M${x-13} ${b} C${l-17} ${b} ${l-4} ${t+3} ${x-18+lean} ${t}
      Q${x+lean} ${t-1} ${x+19+lean} ${t}
      C${r+2} ${t+1} ${r+16} ${b-1} ${x+14} ${b}Z`,x,b-h/2,.85);
  });
  return {pieces,move:[148,0],bed:tray(5,183,239,13,6.5),
    after:'<path class="summit" fill="var(--ink)" d="M123 16V1l13 4-11 4v7Z"/>'};
}

// Two packings of the same two big triangles, two small triangles, medium
// triangle, square and parallelogram. Each small triangle has area 1/2.
function tangram(mountain) {
  const boat=[
    [[0,2],[1,2],[1,3]], [[1,2],[2,2],[2,3],[1,3]],
    [[2,2],[3,2],[4,3],[3,3]], [[2.5,0],[2.5,2],[4.5,2]],
    [[3,2],[5,2],[4,3]], [[2,2],[2,3],[3,3]], [[.5,2],[2.5,0],[2.5,2]]
  ];
  const peak=[
    [[0,0],[0,1],[1,1]], [[0,1],[1,1],[1,2],[0,2]],
    [[1,1],[2,0],[2,1],[1,2]], [[4,0],[2,0],[2,2]],
    [[0,0],[2,0],[1,1]], [[1,2],[2,1],[2,2]], [[0,4],[0,2],[2,2]]
  ];
  const points=mountain ? peak:boat;
  const pieces=points.map((face,i)=>{
    const pts=face.map(([u,v])=>mountain ? [144+(u-v)*32,33+(u+v)*32] : [20+u*46,26+v*46]);
    const mean=j=>pts.reduce((n,p)=>n+p[j]/pts.length,0);
    return piece(i,poly(pts),mean(0),mean(1),i===0||i===5?.68:.92);
  });
  return {pieces,move:mountain ? [64,-77]:[99,-16],
    bed:mountain ? tray(10,162,266,12) : tray(40,170,194,9)};
}

// Match equal hex edges. Internal edges become faint lines, the remaining
// oriented edges trace one continuous outer cut for each cluster.
function honeycomb() {
  const layout=[[1,1,0,3],[1,1,2,3,3],[6,6,2,2,3,5],[6,6,6,4,4],[6,6,4,4]];
  const cells=[];
  layout.forEach((row,r)=>row.forEach((i,c)=>{
    const x=119+Math.sqrt(3)*20*(c-(row.length-1)/2),y=42+r*30;
    const corners=Array.from({length:6},(_,j)=>{
      const a=radians(60*j-30);
      return [x+20*Math.cos(a),y+20*Math.sin(a)].map(n=>+n.toFixed(3));
    });
    cells.push({x,y,i,corners});
  }));
  function outline(group) {
    const edges=new Map();
    for (const {corners} of group) corners.forEach((a,j)=>{
      const b=corners[(j+1)%6];
      if (!edges.delete(b+'|'+a)) edges.set(a+'|'+b,[a,b]);
    });
    const next=new Map([...edges.values()].map(([a,b])=>[String(a),b]));
    let p=next.values().next().value;
    return poly(Array.from({length:edges.size},()=>{p=next.get(String(p));return p;}));
  }
  const pieces=week.map((_,i)=>{
    const group=cells.filter(c=>c.i===i);
    const distance=a=>group.reduce((n,b)=>n+(a.x-b.x)**2+(a.y-b.y)**2,0);
    const center=group.sort((a,b)=>distance(a)-distance(b))[0];
    const cuts=group.map(c=>poly(c.corners)).join('');
    return {...piece(i,outline(group),center.x,center.y,.88),
      lines:`<path class="cells" d="${cuts}" fill="none" stroke="var(--paper)" stroke-width="1.2" opacity=".65"/>`};
  });
  return {pieces,move:[118,20],bed:`<path d="${outline(cells)}" fill="var(--base)" stroke="var(--base)" stroke-width="12" stroke-linejoin="round"/>`};
}

// Cut a single running track into seven bends. Neighbors use opposite sides
// of the same normal at the join, so even the tight turns line up.
function loop() {
  const anchors=[[43,107],[53,68],[120,58],[177,41],[242,109],[184,151],[146,159]];
  function strip(i,half) {
    const [a,b,c,d]=[-1,0,1,2].map(j=>anchors[(i+j+7)%7]);
    const left=[],right=[];
    for (let j=0;j<=24;j++) {
      const t=j/24;
      const p=[],v=[];
      for (let n=0;n<2;n++) {
        const k1=(c[n]-a[n])/2, k2=(d[n]-b[n])/2;
        const u=3*(c[n]-b[n])-2*k1-k2, w=2*(b[n]-c[n])+k1+k2;
        p.push(b[n]+t*(k1+t*(u+t*w)));
        v.push(k1+t*(2*u+3*t*w));
      }
      const s=half/Math.hypot(...v);
      for (const sign of [-1,1]) (sign<0 ? left:right).push(
        [p[0]-sign*v[1]*s,p[1]+sign*v[0]*s].map(n=>+n.toFixed(2)));
    }
    return [poly([...left,...right.reverse()]),(left[12][0]+right[12][0])/2,(left[12][1]+right[12][1])/2];
  }
  return {pieces:anchors.map((_,i)=>piece(i,...strip(i,17.5),.88)),
    move:[80,9],bed:anchors.map((_,i)=>base(strip(i,23)[0])).join('')};
}
