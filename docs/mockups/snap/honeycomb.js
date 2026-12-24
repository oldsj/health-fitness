'use strict';

// The phone's point-up honeycomb, read from left to right in each row.
const rows = {
  2: [2], 3: [1, 2], 4: [1, 2, 1], 5: [2, 3], 6: [1, 2, 3], 7: [2, 3, 2]
};
const names = {lift:'Lift', easy:'Easy run', hard:'Hard run', long:'Long run', rest:'Rest'};
const colors = {
  lift:['#ffca46','#583800'], easy:['#60d6ad','#094934'], hard:['#ff895d','#722407'],
  long:['#80b9ff','#103c79'], rest:['#bbcce1','#293f61']
};
const palettes = {
  light: {
    planned:['#e0e6eb','#526271'], sleep:['#bac5e5','#2b3d69'], food:['#a8cec6','#184a43']
  },
  dark: {
    planned:['#394550','#d5dfe7'], sleep:['#485680','#e3e9ff'], food:['#305e59','#d3fff5']
  }
};
const R = 56, tilt = .9, half = Math.sqrt(3)*R/2, rise = 1.5*R*tilt;
const cap = 7, band = 16, depth = cap+2*band;
const corners = [[0,-R],[half,-R/2],[half,R/2],[0,R],[-half,R/2],[-half,-R/2]];

function layout(kinds) {
  const lines = rows[kinds.length];
  const cells = lines.flatMap((n,r) => Array.from({length:n}, (_,i) => ({
    col:2*i+1-n, row:r, x:(2*i+1-n)*half, y:(r-(lines.length-1)/2)*rise
  })));
  const directions = [[1,-1],[2,0],[1,1],[-1,1],[-2,0],[-1,-1]];
  cells.forEach((p,i) => {
    p.index = i;
    p.kind = kinds[i];
    p.neighbors = directions.map(([x,y]) => cells.findIndex(q => q.col===p.col+x && q.row===p.row+y));
    p.front = p.row===lines.length-1;
  });
  return cells;
}

function mix(a,b,t) {
  const at = (hex,n) => parseInt(hex.slice(n,n+2),16);
  return '#'+[1,3,5].map(n => Math.round((1-t)*at(a,n)+t*at(b,n)).toString(16).padStart(2,'0')).join('');
}
const shade = (a,t) => mix(a,'#0b1925',t);
const light = (a,t) => mix(a,'#ffffff',t);
const round = n => +n.toFixed(3);
const group = (x,y,body,attr='') => `<g transform="translate(${round(x)} ${round(y)})" ${attr}>${body}</g>`;
const path = (d,fill,stroke='none',width=1) =>
  `<path d="${d}" fill="${fill}" stroke="${stroke}" stroke-width="${width}" stroke-linejoin="round"/>`;

// A short, round-shouldered tongue. Reversing the edge and its normal
// traces the identical cut from the other cell. Nothing cuts the perimeter.
function edge(cell,i,tabs) {
  const [x,y] = corners[i], [u,v] = corners[(i+1)%6];
  const end = `L${round(u)} ${round(v*tilt)}`;
  if (!tabs || cell.neighbors[i]<0) return end;
  const dx = (u-x)/R, dy = (v-y)/R, sign = i<3 ? 1 : -1;
  const pt = (a,b) => `${round((x+u)/2+dx*a+sign*dy*b)} ${round(((y+v)/2+dy*a-sign*dx*b)*tilt)}`;
  return `L${pt(-8,0)} Q${pt(-6,0)} ${pt(-6,2)} L${pt(-6,4.5)} Q${pt(-6,7.5)} ${pt(-3,7.5)}
    L${pt(3,7.5)} Q${pt(6,7.5)} ${pt(6,4.5)} L${pt(6,2)} Q${pt(6,0)} ${pt(8,0)} ${end}`;
}
function outline(cell,tabs) {
  return `M0 ${-R*tilt}`+corners.map((_,i) => edge(cell,i,tabs)).join('')+'Z';
}

// Project the two front faces. At a side-to-side join in C, both bands
// share a small horizontal tongue, visible even when the tops are flush.
function joint(h,cut) {
  if (!cut) return `v${h}`;
  const s = Math.sign(h);
  return `v${4*s} q0 ${s} 1 ${s} h3 q2 0 2 ${2*s} v${2*s} q0 ${2*s} -2 ${2*s} h-3 q-1 0 -1 ${s} v${4*s}`;
}
function sides(cell,tint,h,locks=false) {
  const w=round(half), h1=R*tilt/2, h2=2*h1;
  const a=shade(tint,.09), b=shade(tint,.21);
  const right = `M0 ${h2} L${w} ${h1} ${joint(h,locks && cell.neighbors[1]>=0)} L0 ${h2+h}Z`;
  const left = `M0 ${h2} V${h2+h} L-${w} ${h1+h} ${joint(-h,locks && cell.neighbors[4]>=0)}Z`;
  const seam = shade(tint,.38);
  const joins = locks && cell.neighbors[4]>=0
    ? path(`M-${w} ${h1+h} ${joint(-h,true)}`,'none',seam,1.25) : '';
  return path(left,tint,a,.9)+path(right,a,b,.9)+joins;
}

// C's diagonal joins face the next row. The two slots and tongues only
// come into view on a loose piece. Their mates are on the hidden back.
function diagonal(cell,tint) {
  const right = cell.neighbors[2]>=0;
  const left = cell.neighbors[3]>=0;
  const slot = path('M-5 -3h10q1 0 1 1v4q0 1-1 1h-10q-1 0-1-1v-4q0-1 1-1Z',
    shade(tint,.33),shade(tint,.17));
  const tab = path('M-6 -3h12l3 5v6h-12l-3-5Z',shade(tint,.13),shade(tint,.35))
    +path('M-6 -3h12l3 5h-12Z',light(tint,.26));
  const x = half*.5, y = R*.75*tilt+band/2, slope = Math.atan(tilt/Math.sqrt(3))*180/Math.PI;
  return (right ? group(x,y,`<g transform="skewY(-${slope})">${tab}</g>`) : '')
    +(left ? group(-x,y,`<g transform="skewY(${slope})">${slot}</g>`) : '');
}

function lower(cell,look,variant,marks) {
  const locks = variant==='C';
  return ['sleep','food'].map((kind,i) => {
    const [tint,ink] = look[kind];
    const panels = sides(cell,tint,band,locks);
    const locksInFront = locks && marks==='both';
    const cuts = locksInFront ? diagonal(cell,tint) : '';
    const show = marks==='both' || marks===kind;
    const sign = marks==='both' ? (i ? 1 : -1) : (i ? -1 : 1);
    const shift = locksInFront && cell.neighbors[sign===1 ? 2 : 3]>=0;
    const x = sign*(shift ? 10 : half/2);
    const slope = -Math.sign(x)*tilt/Math.sqrt(3);
    const icon = show ? `<g transform="translate(${x} ${R*tilt+x*slope+band/2}) skewY(${Math.atan(slope)*180/Math.PI})">${drawing(kind,13.8,ink)}</g>` : '';
    return group(0,cap+band*i,panels+cuts+icon);
  }).reverse().join('');
}

// The stroke inside each cut and the fine edge below the icon catch the light.
function face(cell,look,variant,planned,small=false,seat=false) {
  const [tint,ink] = planned ? look.planned : colors[cell.kind];
  const dark = look===palettes.dark;
  const top = outline(cell,variant==='B');
  const rim = dark && planned ? .18 : .43;
  const tone = seat ? (dark ? shade(colors[cell.kind][0],.72) : light(colors[cell.kind][0],.77)) : tint;
  const stroke = seat ? colors[cell.kind][0] : shade(tint,.24);
  const size = small ? 46 : 37;
  const stamp = group(0,0,`<g transform="scale(1 ${tilt})">
    ${drawing(cell.kind,size,dark && planned ? '#16212d' : light(tint,.57),0,1.7)}
    ${drawing(cell.kind,size,ink)}</g>`);
  return path(top,tone,stroke,1.65)
    +path(top,'url(#gloss)')
    +`<g transform="scale(.965)">${path(top,'none',seat ? stroke : light(tint,rim),seat ? 3.8 : 1.45)}</g>`
    +(seat ? '' : stamp);
}

function base(cell,look,variant,planned,marks) {
  const tint = planned ? look.planned[0] : colors[cell.kind][0];
  // On a free tab the viewer can see the thickness of the workout too.
  const slab = variant==='B' && marks==='both'
    ? group(0,cap,path(outline(cell,false),light(look.sleep[0],.18)))
      + group(0,cap,path(outline(cell,true),shade(tint,.19),shade(tint,.29)))
      + group(0,cap/2,path(outline(cell,true),shade(tint,.18)))
    : sides(cell,shade(tint,.16),cap);
  return lower(cell,look,variant,marks) + slab;
}

function single(cell,look,variant,planned) {
  return base(cell,look,variant,planned,'both')+face(cell,look,variant,planned);
}

function illustration(w,h,content,y=depth/2) {
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${-w/2} ${y-h/2} ${w} ${h}" aria-hidden="true">
    ${content}</svg>`;
}
