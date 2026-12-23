'use strict';

const $=s=>document.querySelector(s);
const $$=s=>[...document.querySelectorAll(s)];
const calm=matchMedia('(prefers-reduced-motion: reduce)');
const systemDark=matchMedia('(prefers-color-scheme: dark)');
const scene=$('#scene'),select=$('#plan'),sample=$('#scenario'),dialog=$('#detail');
let plan=examples[0],mode='A',view='week',night=0,dark=systemDark.matches;
let placed=false,skip=false,mixed=false,preview=0,frame=0,fresh=false;
let placedNight=null,compare=3,better=false,historyExample=false;
const replies=new Map();
const wide=matchMedia('(min-width: 1100px)');
const modes={A:'Layers',B:'Ground',C:'Joint'};
const symbol=d=>`<svg aria-hidden="true" class="ui" viewBox="0 0 24 24">${line(d,2.1)}</svg>`;
const arrow=symbol('M4 12h16m-6-6 6 6-6 6');
const rotate=symbol('M3 10a9 9 0 1 1 1.5 7M3 4v6h6');
const check=symbol('M5 12l5 5L20 6');
const pulse=symbol('M2 12h5l3-8 4 16 3-8h5');
const chevron=symbol('M9 6l6 6-6 6');
const button=(id,label,cls='link')=>`<button class="${cls}" data-act="${id}">${label}</button>`;
select.innerHTML=examples.map(({name},i)=>`<option value="${i}">${name}</option>`).join('');
const recovery=()=>`<span class="recovery" aria-label="Recovery ${nights[night].recovery??'unavailable'}">${pulse}Recovery ${nights[night].recovery??'—'}</span>`;
const pad=(name,body)=>`<button class="pad ${name}" data-detail="${name}">${glyph(name)}${body}${chevron}</button>`;
const controls=()=>`<div class="switches cuts" role="group" aria-label="Foundation design">${Object.entries(modes).map(([id,label])=>
  `<button data-mode="${id}" aria-pressed="${mode===id}">${id} · ${label}</button>`).join('')}</div>`;
function sleepFood() {
  return `<div class="supports">${pad('sleep',duration(nights[night].minutes.at(-1))+recovery())}
    ${pad('food','Food')}</div>`;
}
function press(d,flat=false) {
  const [base,ink]=color[d.kind];
  const tokenShape=path(hex(0,0,64));
  const shape=(tone,width=1)=>`<path d="${tokenShape}" fill="${tone}" stroke="${tone}" stroke-width="${width}" stroke-linejoin="round"/>`;
  const face=`<g color="${ink}">${drawing(d.kind,66)}</g>`;
  if(flat) return `<svg aria-hidden="true" class="flat" viewBox="-84 -72 168 144">
    <g transform="translate(0 35) scale(.46)" color="#c0cbd5"><path d="${tokenShape}" fill="#202427" stroke="currentColor" stroke-width="4" stroke-dasharray="9 6"/>${drawing(d.kind,66)}</g>
    <g id="piece" transform="translate(0 ${placed?35:-35}) scale(.46)">${shape(base)}${face}</g></svg>`;
  const bottom=dim(base,.29);
  return `<svg class="press" aria-hidden="true" viewBox="-160 0 320 254">
    <defs>
      <linearGradient id="deck" x2=".35" y2="1"><stop stop-color="var(--high)"/><stop offset="1" stop-color="var(--low)"/></linearGradient>
      <linearGradient id="gloss" x2=".25" y2="1"><stop stop-color="white" stop-opacity=".28"/><stop offset=".87" stop-color="white" stop-opacity="0"/></linearGradient>
      <clipPath id="socket"><path d="${tokenShape}"/></clipPath>
    </defs>
    <rect x="-146" y="127" width="292" height="127" rx="20" fill="var(--sleep)"/>
    <rect x="-146" y="122" width="292" height="128" rx="25" fill="url(#deck)" stroke="var(--glint)" stroke-width="1.7"/>
    <g transform="translate(0 185) scale(1.05 .833)">
      <path d="${tokenShape}" fill="var(--night-deep)" stroke="var(--glint)" stroke-width="4.5" stroke-linejoin="round"/>
      <g clip-path="url(#socket)">
        ${shift(0,12,shape('var(--night-well)'))}
        <g color="var(--night-ink)">${drawing(d.kind,55,0,6)}</g>
      </g>
    </g>
    <g id="piece" transform="translate(0 54) scale(1 .79)">
      ${Array.from({length:16},(_,j)=>shift(0,16-j,shape(bottom,2))).join('')}
      ${shape(base,2)}
      <path d="${tokenShape}" stroke="white" stroke-opacity=".38" fill="url(#gloss)" stroke-width="1.8" stroke-linejoin="round"/>
      <g color="white" opacity=".38">${drawing(d.kind,66,0,2)}</g>${face}
    </g>
  </svg>`;
}

function todayView(row) {
  const d=row.at(-1);
  if(placed) return `<h1>${d.title}</h1><div class="sub">${check}Sun · In place</div>
    ${deck(row,nights[night].minutes,replies.get(plan),mode)}
    <div class="actions">${button('week','See week '+arrow,'primary')}${button('reset','Replay '+rotate)}</div>`;
  const when=['Sunday',d.minutes&&d.minutes+' min',d!==plan.days.at(-1)&&'Instead of '+plan.days.at(-1).title.toLowerCase()].filter(Boolean).join(' · ');
  return `<h1>${d.title}</h1><div class="sub">${when}</div>
    <div class="machine">
      <button data-act="place" class="pressButton" aria-label="Place ${d.title.toLowerCase()}">${press(d)}</button>
      ${sleepFood()}
    </div>
    ${button('place','Place piece '+symbol('M12 4v16m-6-6 6 6 6-6'),'primary')}
    ${button('skip','Skip today','skip link')}`;
}
function watchView(row) {
  const d=row.at(-1);
  return `<div class="dial">
    <div class="clock"><span>Sun</span>9:41</div>
    <h1>${d.title}</h1><div class="duration">${d.minutes?d.minutes+' min':''}</div>
    <button class="wrist" aria-label="${placed?'Replay':'Place '+d.title}" data-act="${placed?'reset':'place'}">
      ${press(d,true)}
    </button>
    <button class="wristSleep" data-detail="sleep">${glyph('sleep',19)} ${nights[night].recovery==null?'Sleep unknown':recovery()}</button>
    ${button(placed?'reset':'place',placed?check+' In place':'Place piece','wristAction')}
    </div>`;
}
function deck(row,times,answer,which,progress=row.length) {
  return `<div class="deck" role="group" aria-label="${row.map(description).join(', ')}">${honeycomb(row,times,answer,which,progress)}</div>`;
}
function sizes(current) {
  const mini=Object.entries(bySize).map(([n,row])=>{
    const m=compact(row,'key');
    return `<button data-size="${n}" aria-label="Preview ${n} days" aria-pressed="${n==current}">
      ${svg(m.w,m.h,m.output)}<span>${n}</span></button>`;
  }).join('');
  return `<section class="sizes"><h2>Days in the plan</h2><div>${mini}</div></section>`;
}
function ask() {
  return `<fieldset class="answer"><legend>How did you eat this week?</legend>
    ${answers.map(text=>`<button data-answer="${text}" aria-pressed="${replies.get(plan)===text}">${text}</button>`).join('')}
    </fieldset>`;
}
function nextPick(times,showNormal=false) {
  const count=countShort(times),tired=count>=4;
  const [hard,easy]=nextSession(plan);
  if(!tired&&!showNormal) return '';
  const short=['','','','','Four','Five','Six','Seven'][count]+' short nights';
  const when=['Monday','Tuesday','Wednesday'][hard.at];
  let why;
  // Food never changes the workout.
  if(tired) why=short+', so '+when+' is easier.';
  else why=when+' stays as planned.';
  const change=tired;
  return `<section class="nextPick"><div><strong>Next ${weekdays[hard.at]}</strong>
    <span>${glyph(hard.kind,21)}${hard.title}</span>
    ${change?arrow+`<span>${glyph(easy.kind,21)}${easy.title}</span>`:''}</div>
    <p>${why}</p></section>`;
}
function weekView(row) {
  const example=preview!==0;
  const times=fresh?Array(7).fill(undefined):nights[night].minutes;
  const answer=example||fresh?null:replies.get(plan);
  const caption=fresh?'A fresh start on Monday':example?'Seven nights, whatever the plan':[
    'Seven nights close to usual','Short nights on Tue and Sun','No data for Tue or Sun',
    'Two nights close to usual','Last night was back to usual',row.length+' planned days · 7 nights','Last night was back to usual'
  ][night];
  const views=wide.matches?Object.keys(modes):[mode];
  return `<h1>${fresh?'Next week':example?preview+' days':'This week'}</h1>
    <div class="sub">${caption}</div>${wide.matches?'':controls()}
    <div class="versions">${views.map(id=>`<section>${wide.matches?`<h2>${id} · ${modes[id]}</h2>`:''}
      ${deck(row,times,answer,id,fresh?0:row.length)}</section>`).join('')}</div>
    ${example||fresh?button('return',example?'Back to plan':'Back to this week', 'link'):
      ask()+nextPick(times)+`<div class="links">${night===3||night===5?button('better','One good night '+arrow):''}
      ${button('fresh','Next week '+arrow)}</div>`}
    ${!fresh?sizes(row.length):''}`;
}
function compareView() {
  const active=comparisons[compare],changed=better&&active.sleep===3;
  const tiles=comparisons.map(({title,sleep,food},i)=>{
    const times=nights[i===compare&&changed?4:sleep].minutes;
    return `<button data-case="${i}" class="case" aria-pressed="${compare===i}">
      ${honeycomb(plan.days,times,food,mode,plan.days.length,true)}
      <strong>${title}</strong><span>Food · “${food}”</span>
    </button>`;
  }).join('');
  return `<h1>Same workouts</h1>${controls()}<div class="cases">${tiles}</div>
    ${nextPick(nights[changed?4:active.sleep].minutes,true)}
    ${changed?'<p class="notice" role="status">Last night was back to your usual.</p>':''}
    <div class="links">${active.sleep===3?button('toggle',changed?'Undo good night':'One good night '+arrow):''}
    ${button('history','See stack '+arrow)}</div>
    <p class="note">Example weeks with self-reported food.</p>`;
}

function stackView(row) {
  const chosen=historyExample?comparisons[compare]:null;
  const recorded=chosen?nights[better&&chosen.sleep===3?4:chosen.sleep].minutes:nights[night].minutes;
  const answer=chosen?chosen.food:replies.get(plan);
  const previous=step=>plan.days.map((d,i)=>({...plan.days[(i+step)%plan.days.length],at:d.at}));
  const rows=mixed?differentWeeks:[previous(2),chosen?plan.days:row,previous(1)];
  const layers=rows.map((days,i)=>compact(days,'stack',i===1?recorded:normal,i===1?answer:null));
  const height=layers.reduce((sum,m)=>sum+m.height,0);
  const over=Math.max(...layers.map(m=>m.h-m.height));
  let y=height/2;
  const body=layers.map((m,i)=>{
    y-=m.height;
    const mid=y+m.height*.5+16;
    return shift(0,y+m.height/2,m.output)+type('Jun '+(1+i*7),-164,mid,17,'var(--muted)','end')+
      (mixed?type(rows[i].length+' days',164,mid,17,'var(--text)','start'):'');
  }).join('');
  const goal=!mixed&&plan.goal;
  return `<h1>${goal?'Road to 10K':'June'}</h1>
    ${goal?`<div class="goal">${symbol('M5 21V3l15 5-15 5')}${goal}</div>`:''}
    <div class="tower">${svg(448,height+over,body,'Three finished weeks')}</div>
    ${button('mix',mixed?'Back to '+plan.name:'Try 3, 4, then 5 days '+arrow,'link mix')}`;
}
function iconPage() {
  const picture=id=>`<span class="samples">${[53,28,20].map(n=>glyph(id,n)).join('')}</span>`;
  const choices=(kind,title)=>`<section><h2>${title}</h2><div class="gallery">
    ${options[kind].map(id=>`<button data-option="${id}" data-kind="${kind}" aria-pressed="${chosen[kind]===id}">
    ${picture(id)}<span>${names[id]}${chosen[kind]===id?check:''}</span></button>`).join('')}</div></section>`;
  return `<h1>Objects</h1><p class="sub">Choose a rest and long run icon to try.</p>
    ${choices('rest','Rest')}${choices('long','Long run')}
    <section><h2>In use</h2><div class="gallery">${['lift','easy','hard','long','ride','walk','mobility','rest','sleep','food'].map(id=>
      `<figure>${picture(id)}<figcaption>${names[id]}</figcaption></figure>`).join('')}</div></section>`;
}
function chart(times) {
  const unit=.25;
  const values=times.map((m,i)=>{
    const day=weekdays[i];
    const bar=m===null?'<span class="absent">?</span>':`<span class="bar" style="height:${m*unit}px"></span>`;
    return `<li aria-label="${day}, ${duration(m)}">${bar}<b>${day}</b><small>${m===null?'—':Math.floor(m/60)+'h '+String(m%60).padStart(2,'0')}</small></li>`;
  }).join('');
  return `<div class="chart"><ol>${values}</ol>
    <div class="baseline" style="bottom:${usual*unit+46}px"><span>Usual · ${duration(usual)}</span></div></div>`;
}
function sleepScreen() {
  const {minutes,recovery:score}=nights[night];
  const last=minutes.at(-1),delta=last==null?null:last-usual;
  const diff=delta===null?'No sleep or heart data':delta===0?'Right at your usual':
    (Math.abs(delta)>=60?duration(Math.abs(delta)):Math.abs(delta)+' min')+(delta<0?' below':' above')+' your usual';
  const base=plan.days.at(-1).title.toLowerCase();
  const easier={easy:'an easy run',rest:'rest',mobility:'mobility'}[plan.short.kind];
  const change=score==null?`You felt fine, so your ${base} stayed on the plan.`:
    nights[night].lighter?`After a short night, today’s pick was ${easier} instead of your ${base}.`:
    `Your ${base} stayed on the plan.`;
  return `<h2 id="detailTitle">Last night</h2><div class="lastNight">${glyph('sleep',38)}${duration(last)}</div>
    <p>${diff}</p><h3>Last seven nights</h3>${chart(minutes)}
    <p class="reason">${change}</p>`;
}
function detail(id) {
  const content=id==='sleep'?sleepScreen():
    `<h2 id="detailTitle">Food</h2><div class="mealIcon">${glyph('food',60)}</div>
    <p class="hint">Keep an easy meal ready for when you get home.</p>`;
  dialog.innerHTML=`<button class="close" aria-label="Close" data-act="close">${symbol('M6 6l12 12M18 6 6 18')}</button>${content}`;
  dialog.showModal();
}
dialog.addEventListener('click',e=>{
  if(e.target===dialog) {
    const r=dialog.getBoundingClientRect();
    if(e.clientX<r.left||e.clientX>r.right||e.clientY<r.top||e.clientY>r.bottom) dialog.close();
  }
});
function render() {
  cancelAnimationFrame(frame);frame=0;
  $('html').classList.toggle('dark',dark);
  $('#planName').textContent=plan.name;
  $('#theme').setAttribute('aria-label',dark?'Use light mode':'Use dark mode');
  const key=view==='today'||view==='watch'?'night':'week';
  sample.innerHTML=nights.map((s,i)=>`<option value="${i}">${s[key]}</option>`).join('');
  sample.value=String(night);
  $('.scenario').hidden=['compare','icons'].includes(view)||fresh||historyExample;
  $('#sampleName').textContent=nights[night][key];
  for(const b of $$('[data-view]')) b.setAttribute('aria-pressed',b.dataset.view===view);
  // Completed example weeks always show the same workouts. A piece
  // placed from Today carries the actual choice through to its week.
  const live=view==='today'||view==='watch';
  let row=preview?bySize[preview]:weekFor(plan,placedNight??(live?night:0),skip);
  if(fresh) {
    const pair=nextSession(plan);
    const d=countShort(nights[night].minutes)>=4||replies.get(plan)==='Not great'?pair[1]:pair[0];
    row=plan.days.map(original=>original.at===d.at?d:original);
  }
  scene.className=view+(placed?' placed':'');
  scene.innerHTML=({today:todayView,week:weekView,compare:compareView,watch:watchView,stack:stackView,icons:iconPage})[view](row);
  $('[role=status]').textContent=$('h1').textContent+' '+($('.sub')?.textContent||'');
}
function reset() {placed=skip=mixed=fresh=historyExample=false;placedNight=null;preview=0;}
function animate(ms,step,finish) {
  if(calm.matches) return finish();
  const start=performance.now();
  function run(t) {
    const u=Math.min(1,Math.max(0,(t-start)/ms));
    if(u===1) {frame=0;finish();return;}
    step(u);
    frame=requestAnimationFrame(run);
  }
  frame=requestAnimationFrame(run);
}
function place() {
  if(frame) return;
  const token=$('#piece'),watch=view==='watch';
  animate(535,t=>{
    const u=Math.min(1,t/.73)**2;
    token.setAttribute('transform',watch?`translate(0 ${-35+70*u}) scale(.46)`:`translate(0 ${54+128*u}) scale(1 .79)`);
  },()=>{placed=true;placedNight=night;render();});
}
function highlightNight() {
  if(calm.matches) return;
  const targets=view==='compare'?$$('.case[aria-pressed=true] .night6'):$$('.night6');
  for(const dot of targets) dot.animate([{opacity:.36},{opacity:1}],{duration:440});
}
select.onchange=()=>{plan=examples[+select.value];reset();render();};
sample.onchange=()=>{
  const old=night;
  night=+sample.value;
  reset();render();
  if(nights[old].lighter&&nightType(nights[night].minutes.at(-1))==='usual') highlightNight();
};
document.addEventListener('keydown',event=>{
  if(['Enter',' '].includes(event.key)&&event.target.matches('g.tap')) {
    event.preventDefault();detail(event.target.dataset.detail);
  }
});
document.addEventListener('click',event=>{
  const b=event.target.closest('button,[data-detail]');
  if(!b) return;
  const d=b.dataset;
  if(d.detail) return detail(d.detail);
  let highlight=false;
  if(b.id==='theme') dark=!dark;
  if(d.mode) mode=d.mode;
  if(d.option) chosen[d.kind]=d.option;
  if(d.size) {preview=+d.size;fresh=false;window.scrollTo(0,0);}
  if(d.case) {compare=+d.case;better=false;}
  if(d.answer) {
    if(d.answer==='Skip') replies.delete(plan);
    else replies.set(plan,d.answer);
  }
  if(d.view) {
    view=d.view;preview=0;fresh=mixed=historyExample=false;window.scrollTo(0,0);
    if((view==='today'||view==='watch')&&skip) reset();
  }
  switch(d.act) {
    case 'close':return dialog.close();
    case 'place':return place();
    case 'reset':reset();break;
    case 'week':view='week';break;
    case 'return':preview=0;fresh=false;break;
    case 'skip':view='week';placed=skip=true;break;
    case 'mix':mixed=!mixed;break;
    case 'history':view='stack';historyExample=true;window.scrollTo(0,0);break;
    case 'toggle':better=!better;highlight=better;break;
    case 'better':night++;highlight=true;break;
    case 'fresh':fresh=true;window.scrollTo(0,0);break;
  }
  render();
  if(highlight) highlightNight();
  if(event.detail===0&&!b.isConnected) {
    const key=Object.keys(d)[0];
    if(key) $(`[data-${key}="${d[key]}"]`)?.focus({preventScroll:true});
  }
});
wide.addEventListener('change',render);
systemDark.addEventListener('change',()=>{dark=systemDark.matches;render();});
calm.addEventListener('change',render);
select.value='0';
render();
