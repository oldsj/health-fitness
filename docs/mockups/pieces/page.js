'use strict';

const $ = s=>document.querySelector(s);
const colorMode = matchMedia('(prefers-color-scheme: dark)');
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
let dark = colorMode.matches, chosen = false;
let view = 'today', night = 'good', engine;

const symbols = {
  moon:'M20.6 14A9 9 0 0 1 10 3.4 9 9 0 1 0 20.6 14Z',
  sun:'M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0',
  place:'M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4',
  replay:'M4 10a8 8 0 1 1 1.6 7M4 4v6h6'
};
function icon(name) {
  return `<svg class="icon" aria-hidden="true" viewBox="0 0 24 24"><path d="${symbols[name]}"/></svg>`;
}
function initialize(set) {
  const element = document.createElement('section');
  element.className='sample';
  element.innerHTML=`<div class="caption"><h2>${set.name}</h2>
      <button class="action"></button></div>
    <div class="stage">
      <div class="device">
        <div class="clock">7:36</div>
        <strong class="workout"></strong>
        <button class="board">
          <canvas aria-hidden="true"></canvas>
          <span class="vector"></span>
        </button>
        <div class="minutes"></div>
      </div>
    </div>`;
  $('main').append(element);
  const find = s=>element.querySelector(s);
  const sample = {set,board:find('.board'),action:find('.action'),canvas:find('canvas'),
    svg:find('.vector'),title:find('.workout'),minutes:find('.minutes'),
    landed:false,visible:false,frame:0};
  sample.board.onclick=sample.action.onclick=()=>place(sample);
  return sample;
}

function label(sample) {
  const p = sample.row[today];
  const replay = sample.landed;
  sample.action.innerHTML = replay ? icon('replay')+'Replay' : icon('place')+'Place';
  sample.action.setAttribute('aria-label',(replay ? 'Replay':'Place')+' · '+sample.set.name);
  sample.title.textContent = replay ? 'Run done' : types[p.kind].name;
  sample.board.setAttribute('aria-label',sample.finished ? 'Finished week' :
    (replay ? 'Replay':'Place')+' Thursday’s '+types[p.kind].name.toLowerCase());
}

function draw(sample,t) {
  const rise=sample.distance*(1-t);
  if (sample.isFlat) {
    sample.svg.querySelector('.loose').setAttribute('transform',`translate(0 ${-rise})`);
  } else {
    engine.draw(sample,rise);
  }
}

function stopLanding(sample) {
  cancelAnimationFrame(sample.frame);
  sample.frame=0;
}

function place(sample) {
  if (sample.finished) return;
  stopLanding(sample);
  sample.landed=true;
  label(sample);
  if (reduced.matches || !sample.visible) {
    draw(sample,1);
    return;
  }
  // Accelerate to the mouth of the slot, then press the peg home.
  const start=performance.now();
  const slide=1-sample.row[today].peg.h/sample.distance;
  function tick(time) {
    const t=Math.max(0,Math.min((time-start)/560,1));
    const u=Math.min(1,t/.74);
    const v=Math.max(0,(t-.74)/.26);
    draw(sample,slide*(u*u*(3-2*u)) + (1-slide)*v*v*(3-2*v));
    sample.frame=t<1 ? requestAnimationFrame(tick) : 0;
  }
  sample.frame=requestAnimationFrame(tick);
}

function refresh(keep=false) {
  const watch=view==='watch';
  document.documentElement.dataset.theme=dark ? 'dark':'light';
  document.body.dataset.view=view;
  $('#theme').innerHTML=icon(dark ? 'sun':'moon');
  $('#theme').setAttribute('aria-label',dark ? 'Use light mode':'Use dark mode');
  for (const b of document.querySelectorAll('[data-night]')) b.setAttribute('aria-pressed',b.dataset.night===night);
  for (const b of document.querySelectorAll('nav button')) b.setAttribute('aria-pressed',b.dataset.view===view);
  engine?.dispose();
  for (const s of samples) {
    stopLanding(s);
    s.row=week(s.set,night);
    s.dark=dark;
    s.finished=view==='finished';
    s.landed=s.finished || (keep && s.landed);
    s.action.hidden=s.finished;
    s.board.disabled=s.finished;
    s.board.setAttribute('aria-description',s.row.map(p=>
      names[p.i]+', '+types[p.kind].name+(p.minutes ? ', '+p.minutes+' minutes':'')).join('. '));
    s.minutes.textContent=s.row[today].minutes+' min';
    s.distance=Math.max(s.row[today-1].h,s.row[today+1].h)+s.row[today].peg.h+17;
    s.isFlat=watch || !engine;
    s.canvas.hidden=s.isFlat;
    s.svg.hidden=!s.isFlat;
    if (s.isFlat) s.svg.innerHTML=flat(s.row,s.finished,watch || dark);
    label(s);
    draw(s,s.landed ? 1 : 0);
  }
  const day=samples[0].row[today];
  const score = night==='short' ? 39 : 81;
  $('#pick').innerHTML=types[day.kind].name+' · '+day.minutes+' min <span>Recovery '+score+'</span>';
}

const samples=sets.map(initialize);
$('#key').innerHTML=Object.keys(types).map(kind=>
  `<li><svg aria-hidden="true" viewBox="-12 -9 24 18">${svgPaths(marks[kind],'currentColor')}</svg>${types[kind].name}</li>`).join('');
$('#outlines').innerHTML=sets.map(silhouettes).join('');

for (const b of document.querySelectorAll('[data-night]')) b.onclick=()=>{
  if (night===b.dataset.night) return;
  night=b.dataset.night;
  refresh();
};
for (const b of document.querySelectorAll('nav button')) b.onclick=()=>{
  if (view===b.dataset.view) return;
  view=b.dataset.view;
  refresh();
};
$('#theme').onclick=()=>{chosen=true; dark=!dark; refresh(true);};
colorMode.addEventListener('change',e=>{if (!chosen) {dark=e.matches; refresh(true);}});
reduced.addEventListener('change',()=>{if (reduced.matches) refresh(true);});
const observer = new IntersectionObserver(entries=>{
  for (const entry of entries) {
    const s=samples.find(item=>item.board===entry.target);
    s.visible=entry.isIntersecting;
    if (!s.visible && s.frame) {
      stopLanding(s);
      draw(s,1);
    }
  }
});
document.addEventListener('visibilitychange',()=>{
  for (const s of samples) {
    if (document.hidden) stopLanding(s);
    else draw(s,s.landed ? 1 : 0);
  }
});
engine=studio();
engine?.canvas.addEventListener('webglcontextlost',()=>{engine=null;refresh(true);});
refresh();
for (const s of samples) observer.observe(s.board);
