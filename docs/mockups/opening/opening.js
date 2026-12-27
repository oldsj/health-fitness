'use strict';

const phone = document.querySelector('.phone');
const page = document.querySelector('#page');
const overlay = document.querySelector('#overlay');
const variant = phone?.dataset.opening;
const little = new URLSearchParams(location.search).has('little');
const reduce = matchMedia('(prefers-reduced-motion: reduce)');

// Everything lives for just one visit. Monday's lift and Tuesday's run
// stay put when the person changes what to plan for the rest of the week.
const weeks = [
  usual,
  ['easy','lift','rest','hard','lift','rest','long'],
  ['lift','easy','hard','rest','lift','long','rest'],
  ['easy','lift','rest','hard','lift','long','rest']
];
const mixOptions = ['3 runs and 2 lifts','2 runs and 2 lifts','3 runs and 1 lift','2 runs and 1 lift'];
let choice = 0, confirmed = false, caughtUp = false, checked = false, pause = '';
function thisWeek() {
  const plan = ['lift','easy','rest','hard','lift','rest','long'];
  if (choice===1 || choice===3) plan[3] = 'rest';
  if (choice>=2) plan[4] = 'rest';
  return plan;
}

const symbols = {
  right: 'M9 5l7 7-7 7', back: 'M15 5l-7 7 7 7',
  pulse: 'M2 12h5l3-8 4 16 3-8h5',
  retry: 'M4 10a8.4 8.4 0 1 1 1.7 7.5M4 4v6h6',
  check: 'M4 12l5 5L20 6',
  watch: 'M8 5l1-3h6l1 3M8 19l1 3h6l1-3M5 9q0-4 4-4h6q4 0 4 4v6q0 4-4 4H9q-4 0-4-4zM12 9v3l2 1',
  week: 'M12 2l8.7 5v10L12 22l-8.7-5V7zM3.3 7l8.7 5 8.7-5M12 12v10',
  arrow: 'M4 12h16m-6-6 6 6-6 6'
};
function sign(key) {
  return `<svg class="sign ${key}" viewBox="0 0 24 24" aria-hidden="true">${line(symbols[key],2.1)}</svg>`;
}
const heart = `<svg class="sign" viewBox="0 0 24 24" aria-hidden="true">
  ${fill('M12 21C10 19 1 13.3 1 7.8 1 1 9 .4 12 5.5 15 .4 23 1 23 7.8 23 13.3 14 19 12 21Z')}</svg>`;
const statusBar = `<span>9:41</span><svg viewBox="0 0 74 14" width="74" height="14" fill="currentColor">
  <rect y="8" width="3.3" height="5" rx=".8"/><rect x="4.6" y="6" width="3.3" height="7" rx=".8"/>
  <rect x="9.2" y="3.5" width="3.3" height="9.5" rx=".8"/><rect x="13.8" y="1" width="3.3" height="12" rx=".8"/>
  <path d="M22 4.4q8.6-7.4 17.2 0L37.3 6.5q-6.7-5.8-13.4 0ZM25.2 8q5.4-4.8 10.8 0l-1.9 2q-3.5-2.9-7 0ZM28.5 11.4q2.1-2 4.2 0l-2.1 2.2Z"/>
  <rect x="45" y="1.2" width="25" height="11.6" rx="3.4" stroke="currentColor" opacity=".48" fill="none"/>
  <rect x="47" y="3" width="21" height="8" rx="2"/><path d="M71.6 5q3.5 2 0 4z"/></svg>`;

const button = (action,words,style = 'primary',data = '') =>
  `<button type="button" class="${style}" data-action="${action}" ${data}>${words}</button>`;
const wrong = button('wrong',sign('pulse')+'Something feels wrong','wrong');
const stepsButton = button('steps','See steps'+sign('arrow'));
const title = (text,when='Tuesday') => `<header><h1>${text}</h1><span>${when}</span></header>`;
const board = (mode='week',list=thisWeek(),animate=false) =>
  `<div class="board">${honeycomb(list,mode,animate)}</div>`;
const historyStatus = () => caughtUp ? 'Your history is up to date.' : 'Older years are loading in the background.';

function screen(content, opening = false) {
  page.innerHTML = content;
  page.scrollTop = 0;
  if (!opening) page.focus({preventScroll:true});
}

function start() {
  phone.querySelector('.status').innerHTML = statusBar;
  screen(`<section class="opening">
    <div class="cover">${honeycomb(usual,'cover')}</div>
    <div class="welcome">
      <h1>Start with<br>your history</h1>
      <p>Your recent workouts and sleep help pick today’s workout.</p>
    </div>
    ${button('health',heart+'Use Apple Health')}
  </section>`,true);
}

function ask() {
  showSheet(`<div class="permission">
    ${heart}
    <h2>Apple asks here</h2>
    <p>Can Training read your workouts and sleep in Apple Health?</p>
    ${button('continue','Continue')}
  </div>`);
}

function pick(preview,withPiece = false) {
  const content = `<span class="pick"><span>Easy run</span> <span class="miles">4 mi</span></span>
    <span class="reason" ${preview ? '' : 'id="reason"'}>You lifted yesterday, so today is easy.</span>
    ${withPiece ? `<span class="place">${todayPlace()}</span>` : ''}`;
  return preview ? `<div class="answer">${content}</div>` :
    button('steps',content,'answer','aria-label="Easy run, 4 mi" aria-describedby="reason"');
}

function findings() {
  const rows = [
    ['easy','3 runs and 2 lifts a week',choice ? 'You changed your mix for this week.' : 'I’ll plan the same mix for you.'],
    ['long','Your longest run was 6.2 mi','I’ll keep today’s run shorter.'],
    ['sleep','You slept 7 h 10 min','I’ll count that toward recovery.']
  ];
  return `<div class="findings">${rows.map(([kind,fact,use],i) =>
    `<div class="finding" style="--i:${i}">
      <div class="token">${piece(kind, [1,5,0][i])}</div>
      <div><strong>${fact}</strong><span>${use}</span></div>
    </div>`).join('')}</div>`;
}

// These portions double as still previews on the comparison page.
function mainIdea(which,preview = false,arriving = false) {
  if (which==='a') {
    return `<div class="date">Today <span>·</span> Tuesday</div>${pick(preview,true)}`;
  }
  if (which==='b') {
    return `${title('This week')}${board(preview ? 'preview' : 'week',thisWeek(),arriving)}${pick(preview)}`;
  }
  return `${title('What I found','Last 4 weeks')}${findings()}
    <div class="date">Today <span>·</span> Tuesday</div>${pick(preview)}`;
}

function weekRows(loading) {
  const labels = ['Last week','2 weeks ago','3 weeks ago','4 weeks ago'];
  return weeks.map((week,i) => {
    const body = `<span class="mini">${honeycomb(week,'mini',loading)}</span>
      <span><strong>${labels[i]}</strong> <span>3 runs · 2 lifts · 14 mi</span></span>`;
    return loading ? `<div class="past-row" style="--i:${i}">${body}</div>` :
      button('past',body+sign('right'),'past-row',`data-index="${i}"`);
  }).join('');
}

function readHistory() {
  dismiss();
  if (little) {
    screen(`<section class="reading sparse" role="status">${title('Today')}
      <div class="read-body">${icon('sleep',48)}<h2>Looking in Apple Health</h2>
      <p class="next">5 nights of sleep</p><p class="last">8 days of history</p></div>
    </section>`);
    setTimeout(today,reduce.matches ? 350 : 1800);
    return;
  }
  if (variant==='a') {
    // The most recent lift is enough to explain today's pick. Steps work
    // immediately, even while more history fills in beneath the button.
    screen(`<section class="today a arrive">
      ${mainIdea('a')}
      <div class="actions">${stepsButton}
        <div class="incoming" role="status">
          <div class="row">${icon('lift')}Yesterday <span class="value">Lift</span></div>
          <div class="row next">${icon('sleep')}Last night <span class="value">7 h 10 min of sleep</span></div>
          <p class="sync last">Last 4 weeks · 12 runs and 8 lifts</p>
        </div>
      </div>${wrong}
    </section>`);
  } else if (variant==='b') {
    screen(`<section class="reading weeks" role="status">
      ${title('Your weeks','Apple Health')}${weekRows(true)}
      <p class="import-note">Bringing in your newest weeks first</p>
    </section>`);
  } else {
    // C stays on a single screen. The answer is added below the three lines.
    screen(`<section class="today c reading" role="status">
      ${title('What I found','Last 4 weeks')}${findings()}
    </section>`);
  }
  const delay = reduce.matches ? 450 : {a:2050,b:3050,c:3300}[variant];
  setTimeout(() => {
    if (variant==='a') {
      // A person who already opened a sheet or reported pain stays there.
      const incoming = page.querySelector('.incoming');
      if (incoming) incoming.outerHTML = details();
    } else if (variant==='c') {
      const story = page.querySelector('.reading');
      story.classList.remove('reading');
      story.removeAttribute('role');
      story.insertAdjacentHTML('beforeend',`<div class="arrive">
        <div class="date">Today <span>·</span> Tuesday</div>${pick(false)}</div>`+actions());
    } else {
      today(true);
    }
    // No further navigation or busy state while older years finish.
    setTimeout(() => {
      caughtUp = true;
      document.querySelectorAll('.sync').forEach(p => p.textContent=historyStatus());
    },6000);
  },delay);
}

function detailRow(action,mark,label,value = '') {
  return button(action,`${mark}<span>${label}</span> <span class="value">${value}</span>${sign('right')}`,'row');
}

function details() {
  return `${detailRow('week',sign('week'),'Your week',mixOptions[choice].replace(' and ',' · '))}
    ${detailRow('history',icon('sleep'),'Recovery','71 · Ready')}
    <p class="sync" role="status">${historyStatus()}</p>`;
}

function actions() {
  return `<div class="actions">${stepsButton}${details()}</div>${wrong}`;
}

function today(arriving = false) {
  if (pause) return paused();
  if (little) return littleToday();
  screen(`<section class="today ${variant}${arriving ? ' arrive' : ''}">
    ${mainIdea(variant,false,arriving)}${actions()}</section>`);
}

function progress(have,need,words) {
  return `<div class="progress"><p>${words}</p>
    <div class="ticks" aria-hidden="true">${Array.from({length:need},(_,i)=>i<have ? '<b></b>' : '<i></i>').join('')}</div>
  </div>`;
}

function littleToday() {
  const record = (type,label) => button(type,`<span class="token">${piece(type==='run' ? 'easy':'lift')}</span>${label}${sign('right')}`,'record');
  screen(`<section class="little">${title('Today')}
    <h2>Record a workout</h2>
    <p>There isn’t enough history to pick a workout yet. You can still record one.</p>
    <div class="records">${record('run','Record a run')}${record('lift','Record a lift')}</div>
    ${progress(5,14,'<strong>9 more nights</strong> until your recovery score')}
    ${progress(8,28,'<strong>20 more days</strong> until today’s pick')}
    <div class="recheck">
      <p role="status">${checked ? 'Checked just now. ' : ''}Nothing older turned up.</p>
      <p>Apple Health may have less history, or some of it may not be shared.</p>
      ${button('retry',sign('retry')+'Look again','secondary')}
      ${button('nothing','I have nothing older','wrong')}
    </div>${wrong}
  </section>`);
}

// Only the person can say this, because Health doesn't tell an app what it holds back.
function freshStart() {
  const record = (type,label) => button(type,`<span class="token">${piece(type==='run' ? 'easy':'lift')}</span>${label}${sign('right')}`,'record');
  screen(`<section class="little">${title('Today')}
    <h2>Run and walk, 20 min</h2>
    <p>There’s little to go on yet, so you start small: run 1 min, walk 2 min.</p>
    <div class="records">${record('run','Record a run')}${record('lift','Record a lift')}</div>
    ${progress(5,14,'<strong>9 more nights</strong> until your recovery score')}
    ${wrong}
  </section>`);
}

function recheck() {
  const button = page.querySelector('[data-action=retry]');
  button.disabled = true;
  button.innerHTML = 'Looking in Apple Health…';
  page.querySelector('[role=status]').textContent = 'Checking for older workouts and sleep.';
  setTimeout(() => {
    checked = true;
    if (button.isConnected) {
      button.disabled = false;
      button.innerHTML = sign('retry')+'Look again';
      page.querySelector('[role=status]').textContent = 'Checked just now. Nothing older turned up.';
    }
  },1000);
}

// One sheet at a time. Back restores the week the person was looking at.
const trail = [];
let returnTo;
function showSheet(html) {
  if (overlay.hidden) returnTo = document.activeElement;
  page.inert = true;
  overlay.hidden = false;
  overlay.innerHTML = `<section class="sheet" role="dialog" aria-modal="true" aria-labelledby="sheet-title" tabindex="-1">${html}</section>`;
  overlay.querySelector('h2').id = 'sheet-title';
  overlay.firstElementChild.focus({preventScroll:true});
}
function dismiss() {
  trail.length = 0;
  overlay.hidden = true;
  overlay.replaceChildren();
  page.inert = false;
  returnTo?.focus({preventScroll:true});
}
function back() {
  if (!trail.length) return;
  trail.pop();
  if (trail.length) drawSheet();
  else dismiss();
}

function weekDetail() {
  const question = confirmed ?
    `<p class="kept">${sign('check')}You chose ${mixOptions[choice]}.</p>` :
    '<p class="question">You usually run 3 times and lift twice. Keep that?</p>';
  return `<h2>Your week</h2>${board()}${question}
    <div class="pair">${confirmed ? '' : button('keep','Yes')}${button('change','Change','secondary')}</div>
    ${detailRow('history',sign('week'),'Your last 4 weeks')}`;
}

function changeMix() {
  return `<h2>How many this week?</h2>
    <p>Yesterday’s lift and today’s run count.</p>
    <div class="options">${mixOptions.map((text,i) =>
      button('mix',text+(i===choice ? sign('check') : ''),'option',`aria-pressed="${i===choice}" data-index="${i}"`)
    ).join('')}</div>`;
}

function historyDetail() {
  return `<h2>Your last 4 weeks</h2>
    <dl>
      <dt>Recovery</dt><dd>71 · Ready</dd>
      <dt>Last night’s sleep</dt><dd>7 h 10 min</dd>
      <dt>Last lift</dt><dd>Yesterday</dd>
      <dt>Usual week</dt><dd>14 mi</dd>
      <dt>Longest run</dt><dd>6.2 mi</dd>
    </dl>
    ${weekRows(false)}
    <p class="sync">${historyStatus()}</p>`;
}

function dayDetail(i,past) {
  const kind = (past ? weeks[past.index] : thisWeek())[i];
  const time = minutes[kind] ? ' · '+minutes[kind]+' min' : '';
  return `<h2>${days[i]}</h2><p>${names[kind]}${time} · ${past || i===0 ? 'Done' : 'Planned'}</p>
    <div class="single">${piece(kind,i,!past && i>1)}</div>
    <div class="key">${icon('sleep')} Sleep ${icon('food')} Food</div>`;
}

function runSteps() {
  return `<h2>Easy run</h2><p>4 mi · About 44 min</p>
    <div class="effort" aria-hidden="true"><i></i><b></b><i></i></div>
    <ol class="steps">
      <li>Start slowly <b>5 min</b></li>
      <li>Run at an easy pace <b>34 min</b></li>
      <li>Slow down to finish <b>5 min</b></li>
    </ol>
    <p class="note">${sign('watch')}<span>Ready on your watch. Open Training there and tap Start.</span></p>
    ${wrong}`;
}

function recording(run) {
  return `<h2>Record a ${run ? 'run' : 'lift'}</h2>
    <div class="single">${piece(run ? 'easy' : 'lift')}</div>
    <p>On your watch, open Workout and choose ${run ? 'Outdoor Run or Indoor Run' : 'Traditional Strength Training'}.</p>
    <p>After you finish, tap Look again to check for the workout in Apple Health.</p>
    ${button('close','Back to Today')}`;
}

function wrongSheet() {
  const signs = ['Chest pain or pressure','Fainted','Very short of breath',
    'Back pain with numb, weak or tingling legs. Or numb between the legs, or new bladder or bowel trouble.'];
  return `<h2>What’s wrong?</h2>
    <div class="options">${signs.map(label=>button('stop',label,'option')).join('')}
      ${button('sore','A sore spot','option')}${button('ill','Just ill','option')}
    </div>`;
}

function paused() {
  const emergency = pause==='stop' || pause==='passed';
  const messages = {
    stop: ['Stop now','Call 911 or your local emergency number. Tell someone near you.','It has passed'],
    passed: ['No more today','Talk to a doctor before you train again, even if you feel fine now.','A doctor says I can train'],
    ill: ['Rest today','You said you feel ill. Today’s workout is off.','Undo'],
    sore: ['No workout today','You reported a sore spot. Training is on hold.','Undo']
  };
  const [heading,body,action] = messages[pause];
  screen(`<section class="paused">${title('Today')}
    <h2 class="${emergency ? 'stop' : ''}">${heading}</h2>
    <p>${body}</p>${button('resume',action,'secondary')}
    ${pause==='stop' ? '' : wrong}
  </section>`);
}

function drawSheet() {
  const {view,index} = trail.at(-1);
  const past = trail.find(item=>item.view==='past');
  let content;
  switch (view) {
    case 'week': content = weekDetail(); break;
    case 'change': content = changeMix(); break;
    case 'history': content = historyDetail(); break;
    case 'past':
      content = `<h2>${index ? index+1+' weeks ago' : 'Last week'}</h2>
        <p>3 runs · 2 lifts · 14 mi</p>${board('past',weeks[index])}`;
      break;
    case 'day': content = dayDetail(index,past); break;
    case 'run': case 'lift': content = recording(view==='run'); break;
    case 'steps': content = runSteps(); break;
    case 'wrong': content = wrongSheet(); break;
  }
  const nav = trail.length>1 ? button('back',sign('back')+'Back','back') : button('close','Done','done');
  showSheet(`<nav>${nav}</nav>${content}`);
}

function act(action,index) {
  switch (action) {
    case 'health': return ask();
    case 'continue': return readHistory();
    case 'retry': return recheck();
    case 'nothing': return freshStart();
    case 'close': return dismiss();
    case 'back': return back();
    case 'mix': case 'keep':
      if (action==='mix') choice = index;
      confirmed = true;
      dismiss();
      return today();
    case 'stop': case 'sore': case 'ill':
      // A previous emergency stays in force, even if another sign is logged.
      if (pause!=='passed' || action==='stop') pause = action;
      dismiss();
      return today();
    case 'resume':
      pause = pause==='stop' ? 'passed' : '';
      return today();
    case 'day':
      if (index===1 && !trail.some(item=>item.view==='past')) action = 'steps';
      break;
  }
  trail.push({view:action,index});
  drawSheet();
}

if (phone) {
  start();
  phone.addEventListener('click',event => {
    const target = event.target.closest('[data-action]');
    if (target) act(target.dataset.action,Number(target.dataset.index));
    else if (event.target===overlay) back();
  });
  phone.addEventListener('keydown',event => {
    const cell = event.target.closest('[role=button]');
    if (cell && (event.key==='Enter' || event.key===' ')) {
      event.preventDefault();
      act(cell.dataset.action,Number(cell.dataset.index));
    }
    if (event.key==='Escape') back();
    if (event.key==='Tab' && !overlay.hidden) {
      const controls = overlay.querySelectorAll('button,[tabindex="0"]');
      const first = controls[0], last = controls[controls.length-1];
      if (event.shiftKey && (event.target===first || event.target===overlay.firstElementChild)) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && event.target===last) {
        event.preventDefault();
        first.focus();
      }
    }
  });
} else {
  for (const preview of document.querySelectorAll('[data-preview]')) {
    preview.innerHTML = mainIdea(preview.dataset.preview,true);
  }
}
