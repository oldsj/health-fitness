// All dates, workouts and readings are invented. The first Monday is March 8.
'use strict';
const days = ['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'];
const names = { easy:'Easy run', quality:'Quality run', lift:'Lift', long:'Long run', rest:'Rest', race:'10K' };
const now = 6, today = 3;
const width = 380, height = 340;
const weeks = [60, 64, 68, 49, 70, 72, 76, 55, 78, 80, 82, 59, 84, 86, 62, 56].map((long, i) => {
  const easy = Math.round(long * .46);
  const quality = Math.round(long * .58);
  const lift = 38;
  const plan = [
    ['rest', 0], ['lift', lift], ['easy', easy], ['quality', quality],
    ['lift', lift - 4], ['rest', 0], ['long', long]
  ];
  // Switch the rest and easy days on alternate weeks. Race week ends with the 10K.
  if (i % 2) [plan[0], plan[2]] = [plan[2], plan[0]];
  if (i === 15) {
    plan.splice(0, 7, ['lift',22], ['easy',20], ['quality',23], ['lift',18],
      ['rest',0], ['rest',0], ['race',long]);
  }
  return plan.map(([kind, min], day) => ({kind, min, day, week:i}));
});

function trainingWeek(week, example) {
  return weeks[week].map(d => {
    if (week !== now || d.day !== today) return d;
    if (example === 'missed') return {...d, kind:'rest', min:0};
    if (example === 'short' || example === 'unknown') return {...d, kind:'easy', min:30};
    return d;
  });
}

const colors = {
  light: {easy:'#60c7a6', lift:'#ffca3e', quality:'#ff895f', long:'#86b6f6', rest:'#98a8b4',
    ground:'#dce2e6', future:'#98a8b4', wood:'#e4e8eb'},
  dark: {easy:'#52c6a2', lift:'#ffcb45', quality:'#ff8a5e', long:'#82b3fb', rest:'#95a6b4',
    ground:'#46535e', future:'#95a6b4', wood:'#34414c'}
};

// The same path commands go to SVG, Pixi Graphics and Three Shape. Limit the
// radius at short edges so that a different duration can't fold a corner over.
function rounded(points, radius) {
  const cmds = [];
  function toward(p, other, r) {
    const dx = other[0]-p[0], dy = other[1]-p[1];
    const t = Math.min(.5, r / (Math.hypot(dx, dy) || 1));
    return [p[0]+dx*t, p[1]+dy*t];
  }
  points.forEach((p,i) => {
    const r = p[2] ?? radius;
    const before = toward(p, points[(i+points.length-1)%points.length], r);
    const after = toward(p, points[(i+1)%points.length], r);
    cmds.push([i ? 'L':'M', ...before], ['Q', p[0], p[1], ...after]);
  });
  return cmds;
}

function weight(d) {
  return 27 + d.min*.72 + (d.kind === 'quality' || d.kind === 'race' ? 16 : 0);
}
function bounds(row, left, right) {
  const total = row.reduce((n,d) => n+weight(d), 0);
  const xs = [left];
  for (const d of row) xs.push(xs.at(-1)+(right-left)*weight(d)/total);
  return xs;
}

function piece(d, path, landed) {
  const current = d.week === now && d.day === today;
  const past = d.week < now || (d.week === now && d.day < today);
  const waiting = current && !landed && d.kind!=='rest';
  return {day:d.day, kind:d.kind, path, future:!current && !past, waiting, moving:waiting};
}

// A single shared cut for every pair of sides, and another for the ground.
// The two sides next to Thursday open upward, so the block can actually slide in.
function weekView(example, landed) {
  const row = trainingWeek(now, example);
  const xs = bounds(row, 16, width-16);
  const tops = row.map(d => 230 - Math.min(58, d.min*.78) - (d.kind==='quality' ? 30 : 0));
  const floors = row.map(d => 293 - Math.min(38, d.min*.46 + (d.kind==='quality' ? 17 : 0)));
  const joints = xs.map((x,i) => {
    if (!i || i===row.length) return [];
    const sign = i===today ? -1 : i===today+1 ? 1 : (i%2 ? 1 : -1);
    const extent = Math.min(11, (xs[i+1]-x)*.26, (x-xs[i-1])*.26);
    const y = (Math.max(tops[i-1],tops[i]) + Math.min(floors[i-1],floors[i]))/2;
    return [[x+sign*extent,y],[x,y]];
  });
  const bed = [];
  const pieces = row.map((d,i) => {
    const x = xs[i], right = xs[i+1], w = right-x, y = tops[i], base = floors[i];
    const a = joints[i][0]?.[0] ?? x, b = joints[i+1][0]?.[0] ?? right;
    const span = b-a;
    let top;
    switch (d.kind) {
      case 'quality':
        top = [[a,y],[a+span*.34,y],[a+span*.34,y+22],[a+span*.66,y+22],[a+span*.66,y],[b,y]];
        break;
      case 'lift':
        top = [[a,y],[a+span*.55,y],[a+span*.55,y+16],[b,y+16]];
        break;
      case 'easy':
        top = [[a,y,span*.5],[b,y,span*.5]];
        break;
      case 'long':
        top = [[a,y,9],[b,y,span*.46]];
        break;
      default:
        top = [[a,y+6,8],[b,y+6,8]];
    }
    // Food is one continuous footing, thicker under longer, harder workouts.
    // A full-depth tenon fits the quality day. Without a reading the join is flat.
    const depth = i!==today || example==='unknown' ? 0 :
      ({quality:29, easy:8, rest:0})[d.kind];
    const bottom = [[x,base]];
    if (depth) bottom.push([x+w*.25,base],[x+w*.25,base+depth],[right-w*.25,base+depth],[right-w*.25,base]);
    bottom.push([right,base]);
    bed.push(...bottom);
    const outline = [...top, ...joints[i+1], ...bottom.toReversed(), ...joints[i].toReversed()];
    return piece(d, rounded(outline,6), landed);
  });
  const ground = {kind:'ground',path:rounded([...bed,[xs.at(-1),315,10],[xs[0],315,10]],6)};
  return {pieces:[ground,...pieces], lift:123, zoom:'week'};
}

// One month or the full build. Each new course inherits the exact upper edge of
// the course below. At this scale the ground is a single base under the stack.
function stackView(zoom, example, landed) {
  const month = zoom === 'month';
  const first = month ? 3 : 0, last = month ? 7 : 15;
  const rows = weeks.slice(first,last+1).map((_,i) => trainingWeek(i+first,example));
  const load = rows.map(row => row.reduce((n,d) => n+weight(d),0));
  const unit = (month ? 226 : 254) / load.reduce((a,b)=>a+b);
  let left = 16, right = width-left;
  let base = month ? 279 : 310;
  let lower = [[left,base],[right,base]];
  const pieces = [{kind:'ground', path:rounded([...lower,[right,base+13],[left,base+13]],4)}];
  rows.forEach((row,index) => {
    const h = unit*load[index], y = base-h;
    // A staggered bond keeps the long runs from making one vertical stripe.
    const race = row.find(d=>d.kind==='race');
    const order = row.filter(d=>d!==race);
    if ((index+first)%2) order.reverse();
    // Each tier steps in a little, leaving the race as the single top block.
    if (!month) {
      left = 16 + index*5;
      right = width-left;
    }
    const xs = bounds(order,left,right);
    const upper = [];
    function at(x) {
      const j = lower.findIndex(p=>p[0]>=x);
      if (j<=0) return lower[j===0 ? 0 : lower.length-1][1];
      const a = lower[j-1], b = lower[j];
      return a[1]+(x-a[0])*(b[1]-a[1])/(b[0]-a[0] || 1);
    }
    function bottomEdge(l,r) {
      return [[l,at(l)], ...lower.filter(p=>p[0]>l && p[0]<r), [r,at(r)]].reverse();
    }
    order.forEach((d,i) => {
      const l = xs[i], r = xs[i+1], w = r-l, step = h*.24;
      const top = [[l,y]];
      if (d.kind==='quality') {
        for (const f of [.1,.58]) top.push([l+w*f,y],[l+w*f,y-step],[l+w*(f+.32),y-step],[l+w*(f+.32),y]);
      } else if (d.kind==='lift') {
        top.push([l+w*.08,y],[l+w*.08,y-step],[l+w*.55,y-step],[l+w*.55,y]);
      } else if (d.kind!=='rest') {
        const rise = step*.8;
        const bevel = d.kind==='easy' ? .22 : .08;
        top.push([l+w*.08,y],[l+w*(.08+bevel),y-rise],[r-w*(.08+bevel),y-rise],[r-w*.08,y]);
      }
      top.push([r,y]);
      upper.push(...top);
      const p = piece(d,rounded([...top,...bottomEdge(l,r)],month ? 1.9 : .8),landed);
      p.moving = false;
      pieces.push(p);
    });
    base = y;
    lower = upper;
    if (race) {
      const half = weight(race)*.55;
      const l = width/2-half, r = width/2+half;
      const top = [[l,y-19],[l+8,y-30],[r-8,y-30],[r,y-19]];
      pieces.push(piece(race,rounded([...top,...bottomEdge(l,r)],1.4),landed));
    }
  });
  return {pieces,lift:0,zoom};
}

function pathText(path) {
  return path.map(([op,...args])=>op+args.map(n=>+n.toFixed(2)).join(' ')).join('')+'Z';
}

function still(layout, dark) {
  const inks = colors[dark ? 'dark':'light'];
  const line = layout.zoom==='week' ? 2.8 : layout.zoom==='month' ? 1.9 : 1.2;
  const shapes = layout.pieces.map(p => {
    const y = p.moving ? -layout.lift : 0;
    const open = p.waiting && !p.moving;
    const fill = p.future || open ? 'none' : inks[p.kind];
    const stroke = open ? inks[p.kind] : p.future ? inks.future : 'var(--paper)';
    return `<path ${p.moving ? 'class="active"' : ''} transform="translate(0 ${y})" d="${pathText(p.path)}" fill="${fill}" stroke="${stroke}" stroke-width="${open ? line*2 : p.future ? line*.72 : line}" stroke-linejoin="round"/>`;
  });
  return `<svg aria-hidden="true" viewBox="0 0 ${width} ${height}">${shapes.join('')}</svg>`;
}
