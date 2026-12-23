'use strict';

// One invented week shared by the three sets. Dimensions are in drawing units.
const W = 380, H = 218, depth = 29;
const today = 3;
const names = ['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'];
const types = {
  rest:    {name:'Rest',        color:'#a8b6c2', ink:'#394550'},
  lift:    {name:'Lift',        color:'#ffca3e', ink:'#674600'},
  easy:    {name:'Easy run',    color:'#63ceaa', ink:'#0c5744'},
  quality: {name:'Quality run', color:'#ff8c62', ink:'#79290f'},
  long:    {name:'Long run',    color:'#8dbdfa', ink:'#183f81'}
};

const plan = [
  {kind:'rest', minutes:0, effort:0}, {kind:'lift', minutes:38, effort:6},
  {kind:'easy', minutes:35, effort:3}, {kind:'quality', minutes:44, effort:8},
  {kind:'lift', minutes:34, effort:6}, {kind:'rest', minutes:0, effort:0},
  {kind:'long', minutes:76, effort:4}
];
const sets = [
  {name:'Blocks',  radius:4.6, bevel:2.2, floor:20, rise:7.2},
  {name:'Pebbles', radius:10.5, bevel:7.6, floor:22, rise:6.8},
  {name:'Tiles',   radius:6.5, bevel:4.5, floor:17, rise:4.7, chamfer:true}
];

// The footing depends on the original training, even when today changes.
const food = plan.reduce((sum,d) => sum + (d.minutes>=90 ? 3 :
  d.kind==='quality' || d.minutes>=60 ? 2 : 1),0);
const baseH = 14 + food;

function week(set, night) {
  const short = night==='short';
  const row = plan.map((d,i) => short && i===today ? {kind:'easy', minutes:30, effort:3} : d);
  const weights = row.map(d=>36+d.minutes*.46);
  const gap = 2.6;
  const scale = (W-34-gap*(row.length-1))/weights.reduce((a,b)=>a+b);
  let left = 17;
  return row.map((d,i)=>{
    const w = weights[i]*scale;
    const h = set.floor + set.rise*d.effort;
    const peg = {w:w*.78, h:i===today ? (short ? 3 : 8) : 3};
    const piece = {...d, i, x:left+w/2, w, h, r:set.radius, peg};
    left += w+gap;
    return piece;
  });
}

// Paths are in local, top-down coordinates. Phone and watch use the same cuts.
function box(x,y,w,h,r) {
  return [['M',x+r,y], ['L',x+w-r,y], ['Q',x+w,y,x+w,y+r],
    ['L',x+w,y+h-r], ['Q',x+w,y+h,x+w-r,y+h],
    ['L',x+r,y+h], ['Q',x,y+h,x,y+h-r], ['L',x,y+r], ['Q',x,y,x+r,y]];
}
function footing(row) {
  const l=11, r=W-11, b=baseH;
  const path = [['M',l+4,0]];
  for (const p of row) {
    const a=p.x-p.peg.w/2-.6, z=p.x+p.peg.w/2+.6, h=p.peg.h+.5;
    path.push(['L',a,0],['L',a,h-1],['Q',a,h,a+1,h],
      ['L',z-1,h],['Q',z,h,z,h-1],['L',z,0]);
  }
  return path.concat([['L',r-4,0],['Q',r,0,r,4],['L',r,b-4],['Q',r,b,r-4,b],
    ['L',l+4,b],['Q',l,b,l,b-4],['L',l,4],['Q',l,0,l+4,0]]);
}

// Each mark is one little stamp. No type changes the outside of a block.
const marks = {
  rest: [box(-6,-1.5,12,3,1.5)],
  easy: [[['M',-8,0],['Q',-4,-5,-.5,-1.9],['Q',3,1.2,7,-3],
    ['L',8.5,-.6],['Q',4,5,.3,2],['Q',-3,-1.1,-6.6,2.5]]],
  long: [box(-9,-3.8,18,2.7,1.35), box(-9,1.1,18,2.7,1.35)],
  quality: [-5.6,0,5.6].map(x=>[['M',x-3.5,4.6],['L',x+.3,-4.6],['L',x+3.5,-4.6],['L',x-.3,4.6]]),
  lift: [box(-4.5,-5.5,9,2.8,1.4),box(-6.5,-1.4,13,2.8,1.4),box(-8.5,2.7,17,2.8,1.4)]
};

function pathString(path) {
  return path.map(([op,...args])=>op+args.map(x=>+x.toFixed(2)).join(' ')).join('')+'Z';
}
function svgPaths(paths, fill) {
  return paths.map(path=>`<path d="${pathString(path)}" fill="${fill}"/>`).join('');
}
function profile(p, color, stamp) {
  const {w,h,peg,r} = p;
  const solid = `<g fill="${color}">
    <rect x="${-peg.w/2}" y="${-h/2}" width="${peg.w}" height="${h/2+peg.h}" rx="1.3"/>
    <rect x="${-w/2}" y="${-h}" width="${w}" height="${h}" rx="${r}"/>
  </g>`;
  return solid+(stamp ? `<g transform="translate(0 ${-h/2}) scale(1.18)">${svgPaths(marks[p.kind],stamp)}</g>`:'');
}

// Silhouettes stand apart so adjacent pieces cannot hide a bad outline.
function silhouettes(set) {
  const originals = week(set,'good');
  const short = week(set,'short')[today];
  const pieces = [originals[0], originals[1], originals[2], originals[today], short, originals[4], originals[5], originals[6]];
  const tiles = pieces.map(p=>{
    const score = p.i===today ? (p===short ? ' 39':' 81') : '';
    return `<figure><svg role="img" aria-label="${types[p.kind].name}"
      viewBox="-49 -86 98 104">${profile(p,'black')}</svg>
      <figcaption>${names[p.i].slice(0,3)}${score}</figcaption></figure>`;
  });
  return `<section><h3>${set.name}</h3><div class="samples">${tiles.join('')}</div></section>`;
}

function flat(row, finished, dark) {
  const activeY = H-15-baseH;
  const pieces = row.map(p => {
    const muted = p.i>today && !finished;
    const ink = types[p.kind];
    const color = muted ? (dark ? '#39444e':'#e0e5e8') : ink.color;
    const stamp = muted ? (dark ? '#b8c1c8':'#65737e') : ink.ink;
    return `<g transform="translate(${p.x} ${activeY})"><g ${p.i===today ? 'class="loose"':''}>${profile(p,color,stamp)}</g></g>`;
  });
  return `<svg viewBox="0 0 ${W} ${H}" aria-hidden="true">
    <g transform="translate(0 ${activeY+1})">${svgPaths([footing(row)], dark ? '#65717c':'#bbc6cf')}</g>
    ${pieces.join('')}</svg>`;
}
