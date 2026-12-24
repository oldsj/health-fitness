'use strict';

const $ = selector => document.querySelector(selector);
const week = $('#week');
const theme = matchMedia('(prefers-color-scheme: dark)');
const reduce = matchMedia('(prefers-reduced-motion: reduce)');
const days = ['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'];
const today = 4;
const hover = {x:24,y:-43};
let version = 'B', short = false, dark = theme.matches, manual = false;
let seated = false, frame = 0, drag = null, cells;
const look = () => dark ? palettes.dark : palettes.light;
const fit = (value,min,max) => Math.max(min,Math.min(max,value));

function select(group,value) {
  for (const button of $(group).querySelectorAll('button')) {
    button.setAttribute('aria-pressed',button.value===value);
  }
}

// The two marks flanking the front join are on the actual pieces.
// Open any day, even one at the back, to see its complete pair.
function frontMark(c) {
  if (!c.front) return '';
  if (c.col===0) return 'both';
  return c.col===-1 ? 'sleep' : c.col===1 ? 'food' : '';
}

function render(pieces, moving=-1, build=false, mini=false) {
  const palette = look();
  const planned = c => !mini && (c.index>today || (build && c.index>=moving));
  const placed = (c,part,attr='') => group(c.x,c.y,part,attr);
  const parts = pieces.map(c => {
    const open = c.index===moving;
    const future = planned(c) || open;
    const label = days[c.index]+', '+names[c.kind]+(future ? ', planned' : '');
    const action = mini || open || build ? '' :
      `data-day="${c.index}" tabindex="0" role="button" aria-label="${label}. See piece"`;
    return {
      row:c.row,
      bottom:placed(c,base(c,palette,version,future,mini ? '' : frontMark(c)),`data-base="${c.index}"`),
      top:placed(c,face(c,palette,version,future,mini,open && !build),
        `class="surface${open ? ' seat' : ''}" data-top="${c.index}" ${action}`)
    };
  });
  let body = '';
  for (const r of new Set(parts.map(p=>p.row))) {
    const row = parts.filter(p=>p.row===r);
    // Draw both halves of the seam before laying the next row over it.
    body += row.map(p=>p.bottom).join('')+row.map(p=>p.top).join('');
    const c = pieces[moving];
    if (c?.row===r) {
      const action = build ? '' :
        `data-day="${today}" role="button" tabindex="0" aria-label="Place Friday’s lift"`;
      const top = `<g class="surface">${face(c,palette,version,moving>today)}</g>`;
      const part = base(c,palette,version,moving>today,'both')+top;
      body += placed(c,group(hover.x,hover.y,part,`id="moving" class="loose raised" ${action}`));
    }
  }
  if (mini) {
    const steps = rows[pieces.length].length-1;
    return illustration(316,Math.ceil(2*R*tilt+steps*rise+depth+10),body);
  }
  // Leave room for Friday to approach from the right.
  return illustration(350,311,body).replace('aria-hidden="true"','role="group" aria-label="This week"');
}

function board() {
  const focus = week.contains(document.activeElement) ? document.activeElement.dataset.day : null;
  week.innerHTML = render(cells,seated ? -1 : today);
  if (focus) $(`[data-day="${focus}"]`)?.focus({preventScroll:true});
  $('#hint').textContent = seated ? 'Tap a day to see its piece.' : 'Tap or drag Friday into place.';
}
function refresh() {
  cancelAnimationFrame(frame);
  drag = null;
  frame = 0;
  cells = layout(['lift','easy','rest',short ? 'easy' : 'hard','lift','long','rest']);
  document.documentElement.dataset.theme = dark ? 'dark' : 'light';
  $('#theme').setAttribute('aria-pressed',dark);
  $('#reason').hidden = !short;
  select('#edges',version);
  select('#scenario',short ? 'short' : 'usual');
  board();
  $('#three').innerHTML = render(layout(['lift','rest','lift','rest','lift','rest','rest']),-1,false,true);
  $('#five').innerHTML = render(layout(['lift','easy',short ? 'easy' : 'hard','rest','lift','long','rest']),-1,false,true);
}

function inspect(i) {
  const cell = cells[i];
  $('#day').textContent = days[i];
  $('#workout').textContent = names[cell.kind];
  $('#piece').innerHTML = illustration(136,157,single(cell,look(),version,i>today));
  $('#key').innerHTML = ['sleep','food'].map(kind => {
    const [bg,ink] = look()[kind];
    return `<span><svg viewBox="-16 -16 32 32" aria-hidden="true" style="background:${bg}">${drawing(kind,21,ink)}</svg>
      ${kind==='sleep' ? 'Sleep' : 'Food'}</span>`;
  }).join('');
  $('dialog').showModal();
}
$('dialog').addEventListener('click',e=>{
  if (e.target===$('dialog')) $('dialog').close();
});

function move(el,x,y) {
  el.setAttribute('transform',`translate(${round(x)} ${round(y)})`);
}

// Approach gently, accelerate over the last few points, then let only
// the touching neighbors move out and back. A gray copy stays underneath.
function play(build=false,start=hover) {
  cancelAnimationFrame(frame);
  drag = null;
  const fading = reduce.matches;
  const distance = Math.hypot(start.x,start.y);
  const duration = build ? 225 : fading ? 200 : fit(215+distance*5,225,455);
  const count = build ? cells.length : 1;
  const t0 = performance.now();
  let current=-1, piece, neighbors, landed;
  function tick(now) {
    const elapsed = Math.max(0,now-t0)/duration;
    if (elapsed>=count) {
      frame = 0;
      seated = true;
      board();
      return;
    }
    const i = build ? Math.floor(elapsed) : today;
    const t = elapsed%1;
    if (current!==i) {
      current = i;
      landed = false;
      if (build) week.innerHTML = render(cells,i,true);
      piece = $('#moving');
      neighbors = cells[i].neighbors.filter(n=>n>=0).map(n=>({
        c:cells[n], top:$(`[data-top="${n}"]`), bottom:$(`[data-base="${n}"]`)
      }));
    }
    if (fading) {
      move(piece,0,0);
      piece.classList.remove('raised');
      piece.style.opacity = Math.min(1,t*1.3);
    } else {
      const u = Math.min(1,t/.64);
      const pull = Math.min(1,10/(build ? 29 : distance || 1));
      const pause = .72*(1-pull);
      const remaining = u<pause ? pull+(1-pull)*(1-u/pause)**2
        : pull*(1-((u-pause)/(1-pause))**2);
      // The back row approaches sideways so it stays in the frame.
      const c = cells[i];
      const x = build ? c.col*(c.row===0 ? 22 : 5) : start.x;
      const y = build ? (c.row===0 ? -8 : -29) : start.y;
      move(piece,x*remaining,y*remaining);
      if (!landed && t>=.64) {
        // At contact the neighboring pieces cover the sides of the join.
        // Paint in row order again before the short recoil.
        $(`[data-base="${i}"]`).innerHTML = base(c,look(),version,i>today,frontMark(c));
        $(`[data-top="${i}"]`).innerHTML = face(c,look(),version,i>today);
        piece.style.opacity = 0;
        landed = true;
      }
      const give = t<.64 ? 0 : Math.sin((t-.64)/.36*Math.PI)*(build ? 1.3 : 2.3);
      for (const {c,top,bottom} of neighbors) {
        const dx = (c.x-cells[i].x)*give/(2*half);
        const dy = (c.y-cells[i].y)*give/(2*half);
        move(top,c.x+dx,c.y+dy);
        move(bottom,c.x+dx,c.y+dy);
      }
    }
    frame = requestAnimationFrame(tick);
  }
  tick(t0);
}

function point(e) {
  const inverse = week.querySelector('svg').getScreenCTM().inverse();
  return new DOMPoint(e.clientX,e.clientY).matrixTransform(inverse);
}
week.addEventListener('pointerdown',e=>{
  const target = e.target.closest('#moving');
  if (!target || drag || frame || !e.isPrimary || e.button!==0) return;
  target.setPointerCapture(e.pointerId);
  drag = {target,id:e.pointerId,origin:point(e),...hover};
  target.classList.add('dragging');
});
week.addEventListener('pointermove',e=>{
  if (!drag || drag.id!==e.pointerId || reduce.matches) return;
  const p = point(e);
  drag.x = fit(hover.x+p.x-drag.origin.x,-100,27);
  drag.y = fit(hover.y+p.y-drag.origin.y,-80,36);
  move(drag.target,drag.x,drag.y);
});
week.addEventListener('pointerup',e=>{
  if (drag?.id!==e.pointerId) return;
  drag.target.classList.remove('dragging');
  play(false,drag);
});
function resetDrag(e) {
  if (drag?.id!==e.pointerId) return;
  drag.target.classList.remove('dragging');
  move(drag.target,hover.x,hover.y);
  drag = null;
}
week.addEventListener('pointercancel',resetDrag);
week.addEventListener('lostpointercapture',resetDrag);
function activate(e) {
  const target = e.target.closest('[data-day]');
  if (frame || !target) return;
  if (target.id==='moving') play();
  else inspect(+target.dataset.day);
}
week.addEventListener('click',activate);
week.addEventListener('keydown',e=>{
  if (e.key==='Enter' || e.key===' ') {
    e.preventDefault();
    if (!e.repeat) activate(e);
  }
});

$('#again').onclick = () => { seated=false; refresh(); };
$('#build').onclick = () => play(true);
$('#edges').onclick = e => {
  const choice = e.target.closest('button');
  if (!choice || choice.value===version) return;
  version = choice.value;
  refresh();
};
$('#scenario').onclick = e => {
  const choice = e.target.closest('button');
  if (!choice) return;
  short = choice.value==='short';
  refresh();
};
$('#theme').onclick = () => { manual=true; dark=!dark; refresh(); };
theme.addEventListener('change',() => { if (!manual) { dark=theme.matches; refresh(); } });
reduce.addEventListener('change',refresh);
refresh();
