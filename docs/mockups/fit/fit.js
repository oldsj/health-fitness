'use strict';

const page = document.body.dataset.page;
const qs = new URLSearchParams(location.search);
const preview = qs.has('preview');
const root = document.documentElement;
const prefersDark = matchMedia('(prefers-color-scheme: dark)');
const reduce = matchMedia('(prefers-reduced-motion: reduce)');
let dark = qs.has('theme') ? qs.get('theme')==='dark' : prefersDark.matches;
const $ = s => document.querySelector(s);
const icons = {
  back:'M15 5l-7 7 7 7', next:'M9 5l7 7-7 7',
  moon:'M20.6 14A9 9 0 0 1 10 3.4 9 9 0 1 0 20.6 14Z',
  sun:'M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0',
  watch:'M8 6l1-4h6l1 4M8 18l1 4h6l1-4M9 5h6q4 0 4 4v6q0 4-4 4H9q-4 0-4-4V9q0-4 4-4Z',
  phone:'M8 2h8q2 0 2 2v16q0 2-2 2H8q-2 0-2-2V4q0-2 2-2ZM11 19h2',
  place:'M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4',
  replay:'M4 10a8 8 0 1 1 1.6 7M4 4v6h6',
  zoom:'M18 10a7 7 0 1 1-14 0 7 7 0 0 1 14 0Zm-2 5 5 6M8 10h6m-3-3v6',
};
function icon(key) {
  return `<svg class="icon" aria-hidden="true" viewBox="0 0 24 24"><path d="${icons[key]}"/></svg>`;
}
const designs = {
  flat: {
    title:'Flat', summary:'The tab slides into the gap. At a glance it’s hard to tell how deep the cut is.',
    native:'Draw the shared edges with SwiftUI paths on both devices. One short slide places the run.'
  },
  pixi: {
    title:'PixiJS', summary:'The run drops in and nudges both sides. You only see the difference in motion.',
    native:'Draw the paths in a SwiftUI Canvas. Animate just the drop and the two neighbors, with a shorter rebound on the watch.'
  },
  three: {
    title:'Three.js', summary:'A raised block presses into a wooden base. The angle hides some small joins on the watch.',
    native:'Use beveled meshes and a fixed camera on the phone. On the watch, draw the same view from shaded paths and move only today’s piece.'
  }
};
const themeKey = () => dark ? 'dark':'light';
function theme() {
  root.dataset.theme = themeKey();
  if ($('#theme')) {
    $('#theme').innerHTML = icon(dark ? 'sun':'moon');
    $('#theme').ariaLabel = dark ? 'Use light mode':'Use dark mode';
  }
  for (const a of document.links) a.search = '?theme='+themeKey();
  for (const frame of document.querySelectorAll('iframe')) {
    frame.src = frame.dataset.page+'.html?preview&theme='+themeKey();
  }
}
function header() {
  $('header').innerHTML = `${page==='index' ? '<h1>A week in pieces</h1>' :
    `<a href="index.html">${icon('back')}All three</a><h1>${designs[page].title}</h1>`}
    <button id="theme"></button>`;
  $('#theme').onclick = () => {
    dark = !dark;
    root.dataset.picked = 'yes';
    theme();
    if (page!=='index') paint();
  };
}
function gallery() {
  $('main').innerHTML = Object.entries(designs).map(([key,d])=>`
    <a class="choice" href="${key}.html">
      <iframe tabindex="-1" aria-hidden="true" title="${d.title} preview" data-page="${key}"></iframe>
      <div><h2>${d.title}${icon('next')}</h2><p>${d.summary}</p></div>
    </a>`).join('');
  $('footer').textContent = 'The same Thursday in all three. All data is invented.';
}

const cases = {
  good: {name:'A good night', value:'81', text:'Recovery is 81 after 7 h 35 min of sleep. There’s room for the hard run. Sore spots and recent training count too.'},
  short: {name:'A short night', value:'39', text:'Recovery of 39 alone usually wouldn’t change the run. With only 5 h 20 min of sleep, the hard run no longer fits. Today is easy.'},
  unknown: {name:'No watch overnight', value:'—', text:'No score this morning. You feel tired, so today is easy. The flat join leaves recovery unknown.'},
  missed: {name:'A missed run', text:'Thursday’s run didn’t happen. Rest takes its place. Nothing to make up.'},
  cut: {name:'During a cut', text:'The base shows how much food the workout calls for. Your answer won’t change its size.'}
};

let zoom = 'week', example = 'usual', wrist = false, landed = false;
let renderer, visible = false, dirty = true, animation = 0, ready = false, fallback = false;
let layout;
const screen = () => $('#board');
const current = () => trainingWeek(now,example)[today];
const timeLabel = () => current().min ? ' · '+current().min+' min' : '';
const closer = () => zoom==='race' ? 'month':'week';

function app() {
  $('main').innerHTML = `
    <section id="viewer">
      <nav aria-label="View">
        <button data-zoom="week">Week</button><button data-zoom="month">Month</button><button data-zoom="race">10K</button>
      </nav>
      <div id="exampleBar" hidden><button id="return">${icon('back')}This week</button><strong></strong></div>
      <div id="stage">
        <div id="device">
          <div id="clock">7:36</div>
          <h2 id="title" aria-live="polite"></h2>
          <button id="board"></button>
          <span id="watchText"></span>
        </div>
      </div>
      <div id="actions">
        <button id="action"></button><button id="watch"></button>
      </div>
      <div id="detail"></div>
      <small id="still" hidden>Still view · WebGL is unavailable</small>
    </section>
    <section id="try">
      <h2>Try another Thursday</h2>
      ${Object.entries(cases).map(([key,c])=>`<button data-example="${key}">${c.name}${c.value ? `<span>Recovery ${c.value}</span>`:''}${icon('next')}</button>`).join('')}
    </section>
    <details>
      <summary>How it fits${icon('next')}</summary>
      <p>Bigger pieces mean longer or harder workouts. Fitted, solid pieces are done. The loose one is today’s. Pale shapes can still change.</p>
      <p>Recovery helps set the depth of today’s opening. A low score alone usually changes nothing. Sleep, sore spots and recent training count too.</p>
      <p>The score runs from 0 to 100. It uses last night’s heart rate variability and sleeping heart rate. Future days have no reading yet.</p>
      <p>Food is the base. It’s thicker under longer and harder days. No need to log meals.</p>
      <p id="food"></p>
      <h3>On iPhone and Apple Watch</h3><p>${designs[page].native}</p>
    </details>`;
  $('footer').innerHTML = `<a href="index.html">${icon('back')}All three</a><span>All data is invented.</span>`;
  screen().onclick = act;
  $('#action').onclick = act;
  $('#watch').onclick = () => {
    wrist = !wrist;
    if (wrist) zoom = 'week';
    landed = false;
    update();
  };
  $('#return').onclick = () => setExample('usual');
  for (const b of document.querySelectorAll('[data-zoom]')) b.onclick = () => {
    wrist = false;
    zoom = b.dataset.zoom;
    update();
  };
  for (const b of document.querySelectorAll('[data-example]')) b.onclick = () => setExample(b.dataset.example);
  update();
}

function setExample(key) {
  example = key;
  landed = false;
  zoom = 'week';
  update();
  window.scrollTo(0,0);
  $('#action').focus({preventScroll:true});
}

function cutPanel() {
  return `<div class="cut"><p>April 12 – May 2</p>
    <fieldset><legend>Did you eat enough for today?</legend>
    <button aria-pressed="false">Yes</button><button aria-pressed="false">Not quite</button></fieldset>
    <figure><figcaption>Weight trend <span>Last 6 weeks</span></figcaption>
      <svg role="img" aria-label="Six-week trend from 168 to 166 pounds" viewBox="0 0 320 66">
        <path d="M4 16 Q46 13 78 23 T156 33 T237 41 T316 51" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round"/>
      </svg>
      <div><span>168 lb</span><span>166 lb</span></div>
    </figure></div>`;
}
function update() {
  const isWeek = zoom==='week';
  const demo = cases[example];
  const d = current();
  $('#food').textContent = d.kind==='quality' ? 'Hard run today. Plan time for lunch afterward.' :
    d.kind==='easy' ? 'Easy run today. Have your usual lunch.' : 'Rest today. Keep your usual meals.';
  $('#viewer').classList.toggle('wrist',wrist);
  $('nav').hidden = !!demo;
  $('#exampleBar').hidden = !demo;
  $('#exampleBar strong').textContent = demo?.name ?? '';
  for (const b of document.querySelectorAll('[data-zoom]')) b.setAttribute('aria-pressed',b.dataset.zoom===zoom);
  $('#title').textContent = isWeek ? names[d.kind]+(wrist ? '' : timeLabel()) :
    zoom==='month' ? 'April' : 'June 27 · Week 7 of 16';
  $('#watchText').textContent = d.min ? d.min+' min' : 'Today';
  $('#watch').hidden = !isWeek;
  $('#watch').innerHTML = wrist ? icon('phone')+'Phone' : icon('watch')+'Watch';
  const description = trainingWeek(now,example).map(day => days[day.day]+' '+names[day.kind]+
      (day.day<today ? ', done' : day.day===today ? ', today' : ', planned')).join('. ');
  screen().setAttribute('aria-description',isWeek ? description : zoom==='month' ?
    'Five weeks touching April, building from the bottom.' : '16 weeks to the June 27 10K, building from the bottom.');
  const detail = $('#detail');
  const detailKey = example+'-'+zoom;
  if (detail.dataset.key!==detailKey) {
    detail.dataset.key=detailKey;
    detail.innerHTML = demo ? `<p>${demo.text}</p>` : '';
    if (example==='cut') {
      detail.innerHTML += cutPanel();
      const buttons = detail.querySelectorAll('button');
      for (const b of buttons) b.onclick = () => {
        const on = b.getAttribute('aria-pressed')!=='true';
        for (const other of buttons) other.setAttribute('aria-pressed',on && other===b);
      };
    }
  }
  labels();
  paint();
}

function labels() {
  const rest = current().kind==='rest';
  const word = zoom!=='week' ? 'See '+closer() : rest ? 'Back to week' : landed ? 'Replay' : 'Place run';
  const symbol = zoom!=='week' ? 'zoom' : rest ? 'back' : landed ? 'replay':'place';
  $('#action').innerHTML = icon(symbol)+word;
  screen().ariaLabel = word;
  if (wrist && landed) $('#title').textContent = 'Run done';
}

function act() {
  if (zoom!=='week') {
    zoom = closer();
    update();
  } else if (current().kind==='rest') {
    setExample('usual');
  } else {
    landed = true;
    labels();
    if (!ready || !visible || fallback || reduce.matches) {
      paint();
      return;
    }
    cancelAnimationFrame(animation);
    // Replays can usually reuse the existing meshes and paths.
    if (!layout.pieces.some(p=>p.moving)) {
      layout = weekView(example,false);
      renderer.set(layout,wrist || dark);
    }
    const duration = {flat:240,pixi:780,three:650}[page];
    const start = performance.now();
    function step(time) {
      const t = Math.max(0,Math.min(1,(time-start)/duration));
      renderer.frame(t);
      animation = t<1 ? requestAnimationFrame(step) : 0;
    }
    animation = requestAnimationFrame(step);
  }
}

function flatRenderer() {
  let model, node;
  return {
    set(view,night) {
      model = view;
      screen().innerHTML = still(view,night);
      node = screen().querySelector('.active');
    },
    frame(t) {
      if (node) node.setAttribute('transform','translate(0 '+(-model.lift*(1-t)**2)+')');
    }
  };
}

function paint() {
  cancelAnimationFrame(animation);
  animation = 0;
  dirty = true;
  if (!ready || !visible) return;
  layout = zoom==='week' ? weekView(example,landed) : stackView(zoom,example,landed);
  renderer.set(layout,dark || wrist);
  renderer.frame(landed ? 1 : 0);
  dirty = false;
}

async function start() {
  if (page==='flat') renderer = flatRenderer();
  else {
    const canvas = document.createElement('canvas');
    const gl = canvas.getContext('webgl2',{alpha:true,antialias:true});
    if (gl) {
      try {
        renderer = await makeRenderer(canvas,gl,Math.min(devicePixelRatio || 1,2));
        screen().replaceChildren(canvas);
        canvas.addEventListener('webglcontextlost',useStill);
      } catch {
        useStill();
      }
    } else useStill();
  }
  ready = true;
  paint();
}

function useStill() {
  fallback = true;
  renderer = flatRenderer();
  if ($('#still')) $('#still').hidden = false;
  paint();
}

function observe() {
  let onScreen = false, started = false;
  function check() {
    visible = onScreen && !document.hidden;
    if (!visible && animation) {
      cancelAnimationFrame(animation);
      animation = 0;
      dirty = true;
    }
    if (visible && !started) {
      started = true;
      start();
    } else if (visible && dirty) paint();
  }
  new IntersectionObserver(entries => {
    onScreen = entries.at(-1).isIntersecting;
    check();
  }).observe(screen());
  document.addEventListener('visibilitychange',check);
  reduce.addEventListener('change',()=>{if (reduce.matches && animation) paint();});
}

if (preview) {
  root.classList.add('preview');
  $('main').innerHTML='<div id="board"></div>';
  if (page==='pixi') landed = true;
} else {
  header();
  if (page==='index') gallery();
  else app();
}
theme();
if (page!=='index') {
  screen().innerHTML = still(weekView(example,landed),dark);
  observe();
}
prefersDark.addEventListener('change',e=>{
  if (root.dataset.picked || qs.has('theme')) return;
  dark = e.matches;
  theme();
  if (page!=='index') paint();
});
