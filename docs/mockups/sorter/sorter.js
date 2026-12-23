'use strict';

const $=s=>document.querySelector(s);
const $$=s=>[...document.querySelectorAll(s)];
const icon=d=>`<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${d}"/></svg>`;
const arrow=icon('M4 12h16m-6-6 6 6-6 6');
const check=icon('M5 12l5 5 10-10');
const replay=icon('M4 10a8 8 0 1 1 1.6 7M4 4v6h6');
const calm=matchMedia('(prefers-reduced-motion: reduce)');
const systemDark=matchMedia('(prefers-color-scheme: dark)');
const studio=createStudio();
const scene=$('#scene');
const select=$('select');
let plan=plans[0],view='today',style='A',short=false,dark=systemDark.matches;
let placed=false,skip=false,finished=false,animation=0;
const wide=matchMedia('(min-width: 760px)');
select.innerHTML=plans.map(({title},i)=>`<option value="${i}">${title}</option>`).join('');
function symbol(k) {
  return `<svg class="symbol" aria-hidden="true" viewBox="-68 -63 136 126"><path d="${k.d}" fill="${k.fill}"/>${stamp(k)}</svg>`;
}
function stamp(k) {
  return k.mark ? `<path d="${k.mark}" fill="none" stroke="${k.ink}" stroke-width="8" stroke-linecap="round"/>`:'';
}
$('footer ul').innerHTML=Object.values(kinds).slice(0,6).map(k=>`<li>${symbol(k)}${k.label}</li>`).join('');

// The opening and the piece have exactly the same profile. The dark lip
// shows the depth of the recess even if all colors are removed.
function sorter(k,watch=false) {
  const shape=`<path d="${k.d}"/>`;
  if(watch) return `<svg class="flat" viewBox="0 0 172 135" aria-hidden="true">
    <g transform="translate(86 101) scale(.5)" fill="#26292d" stroke="#c6cdd4" stroke-width="4" stroke-dasharray="9 8">${shape}</g>
    <g class="token" transform="translate(86 ${placed?101:33}) scale(.5)" fill="${k.fill}">${shape}${stamp(k)}</g>
    </svg>`;
  return `<svg class="press" aria-hidden="true" viewBox="0 0 310 234">
    <defs>
      <linearGradient id="rim" x2="0" y2="1">
        <stop stop-color="var(--lip)"/><stop offset="1" stop-color="var(--wall)"/>
      </linearGradient>
      <linearGradient id="enamel" x2=".25" y2="1">
        <stop stop-color="white" stop-opacity=".37"/><stop offset=".8" stop-color="white" stop-opacity="0"/>
      </linearGradient>
      <linearGradient id="plate" x2=".15" y2="1">
        <stop stop-color="var(--high)"/><stop offset="1" stop-color="var(--low)"/>
      </linearGradient>
      <clipPath id="hole"><path d="${k.d}"/></clipPath>
    </defs>
    <ellipse cx="155" cy="205" rx="100" ry="12" class="shade"/>
    <g transform="translate(155 163) scale(1 .76)">
      <rect x="-116" y="-67" width="232" height="151" rx="40" fill="url(#rim)"/>
      <rect x="-116" y="-69" width="232" height="135" rx="40" fill="url(#plate)" stroke="var(--glint)" stroke-width="1.8"/>
      <g transform="scale(1.035)" fill="var(--deep)">
        <path d="${k.d}" stroke="var(--glint)" stroke-width="4"/>
        <g clip-path="url(#hole)">
          <path d="${k.d}" transform="translate(0 13)" fill="var(--inside)"/>
          <path class="shadow" d="${k.d}" transform="translate(0 13)" fill="#0d121a"/>
        </g>
      </g>
    </g>
    <g class="token" transform="translate(155 53) scale(1 .76)">
      <g fill="${k.ink}">${shape}</g>
      <g fill="${k.fill}">
        ${Array.from({length:16},(_,i)=>`<path d="${k.d}" transform="translate(0 ${15-i})"/>`).join('')}
      </g>
      <g fill="${k.ink}" opacity=".35">${Array.from({length:14},(_,i)=>`<path d="${k.d}" transform="translate(0 ${15-i})"/>`).join('')}</g>
      <path fill="${k.fill}" d="${k.d}" stroke="${k.fill}" stroke-width="1.7"/>
      <path fill="url(#enamel)" d="${k.d}" stroke="white" stroke-opacity=".38" stroke-width="1.7"/>
      ${stamp(k)}
    </g>
    </svg>`;
}

const action=(id,text,extra='',cls='primary')=>`<button data-action="${id}" class="${cls}">${text}${extra}</button>`;
const variants=()=>wide.matches?['A','B']:[style];
function comparison(content) {
  return `<div class="compare">${variants().map(s=>`<section data-cut="${s}">
    <h2>${s==='A'?'A · Smooth':'B · Cells'}</h2>${content}</section>`).join('')}</div>`;
}
function block(model,progress) {
  const alt=model.row.map((d,i)=>describe(d)+(i<progress?' in place':' planned')).join(', ');
  return comparison(`<div class="cube" role="img" aria-label="${alt}. Food forms the base."></div>`);
}
function fillCubes(model,progress) {
  for(const section of $$('[data-cut]')) studio.draw(section.querySelector('.cube'),model,section.dataset.cut,progress,dark);
}

function todayView(model) {
  const {today,row}=model;
  const d=row[today],k=kinds[d.kind];
  const progress=today+Number(placed);
  const sub=[d.minutes && d.minutes+' min',placed?'In place':short?'Instead of '+plan.days[today].name.toLowerCase():''].filter(Boolean).join(' · ');
  scene.innerHTML=`<h1>${d.name}</h1>
    <p class="subtitle">${placed?check:''}${sub}</p>
    ${placed?'':`<button class="drop" data-action="place" aria-label="Place ${d.name.toLowerCase()} piece">
      ${sorter(k)}<span class="primary">Place piece ${icon('M12 4v16m-6-6 6 6 6-6')}</span>
    </button>`}
    <div class="weekHeading">
      <span>This week <span class="count">${progress} of ${row.length} in place</span></span>
      ${action('week','See week',arrow,'link')}
    </div>
    ${block(model,progress)}
    ${placed?`<div class="actions">${action('finish','Finish week',arrow)}${action('reset','Replay',replay,'link')}</div>`:''}`;
  fillCubes(model,progress);
}
function strip(model,progress) {
  return `<ol class="strip" aria-label="This week">${model.row.map((d,i)=>{
    const label=describe(d);
    const k=kinds[d.kind];
    return `<li title="${label}" aria-label="${label}${i<progress?', in place':''}">
      ${symbol(k)}<span>${d.brief}</span><small>${d.minutes?d.minutes+'m':''}</small>
      ${d.kind==='open'?'':i<progress?check:i===model.today?'<strong>Today</strong>':''}</li>`;
  }).join('')}</ol>`;
}
function weekView(model) {
  const {today,row}=model;
  const progress=finished?row.length:today+Number(placed);
  let message=short?`${describe(plan.days[today])} ${arrow} ${describe(row[today])}`:describe(row[today])+' today';
  if(placed) message=skip?'A plain insert keeps your place.':row[today].name+' in place';
  if(finished) message=skip?'A day off fits, too.':'All '+row.length+' pieces in place';
  scene.innerHTML=`<h1>${finished?'Week complete':'This week'}</h1>
    <p class="subtitle">${message}</p>
    ${block(model,progress)}
    ${strip(model,progress)}
    <p class="explain">${finished?'The gray base is food.':placed?'Your earlier pieces stayed put.':
      short?'The first two pieces stayed put.':'Try a short night. The first two pieces stay put.'}</p>
    <div class="actions">${finished?action('stack','See stack',arrow):action('finish','Finish week',arrow)}
    ${placed||finished?action('reset','Reset week',replay,'link'):action('skip','Skip today','','link')}</div>`;
  fillCubes(model,progress);
}
function stackView(model) {
  const goal=plan.goal;
  const stack=[model];
  // Two other invented weeks of this plan, with different session orders.
  for (const offset of [1,2]) {
    const days=[...plan.days.slice(offset),...plan.days.slice(0,offset)];
    stack.push(schedule({...plan,days}));
  }
  const flag=goal?`<div class="goal">${icon('M5 21V3l15 5-15 5')}${goal.name} · ${goal.date}</div>`:'';
  const tower=`<div class="tower" style="--overlap:${(studio.layer-H)*100/W}%">${flag}${stack.map((m,i)=>`<div class="layer" style="--i:${i}">
      <span>Jun ${15-7*i}</span><div class="cube" role="img" aria-label="Week of June ${15-7*i}, ${m.row.length} pieces"></div>
      </div>`).join('')}</div>`;
  scene.innerHTML=`<h1>${goal?'Road to '+goal.name:'June'}</h1><p class="subtitle">Three weeks together</p>
    ${comparison(tower)}${action('back','Back to today',replay,'link')}`;
  for(const section of $$('[data-cut]')) {
    section.querySelectorAll('.cube').forEach((host,i)=>studio.draw(host,stack[i],section.dataset.cut,stack[i].row.length,dark));
  }
}
function watchView(model) {
  const d=model.row[model.today];
  scene.innerHTML=`<h1 class="sr">Today on the watch</h1>
    <div class="dial">
      <div class="clock"><span>Today</span><span>9:41</span></div>
      <p>${d.name}</p>
      <small>${d.minutes?d.minutes+' min':d.kind==='rest'?'Rest day':'Day off'}</small>
      <button data-action="${placed?'reset':'place'}" aria-label="${placed?'Replay':'Place piece'}">
        ${sorter(kinds[d.kind],true)}
        <span>${placed?check+' In place':'Place piece'}</span>
      </button>
    </div>
    ${placed?action('week','See week',arrow,'link'):''}`;
}

// The token first seats in its own hole. A copy of the exact silhouette then
// travels to the projected center of its piece in each visible cube.
function place() {
  if(placed || animation) return;
  function complete() {
    const old=calm.matches?[]:$$('.cube').map(el=>el.getBoundingClientRect());
    placed=true;
    animation=0;
    paint();
    // Keep the face under the falling shape until it lands, then bring
    // that same cube forward into the space previously held by the tray.
    if(old.length) {
      $$('.cube').forEach((el,i)=>{
        const next=el.getBoundingClientRect(),prev=old[i];
        const offset=`translate(${prev.left-next.left}px,${prev.top-next.top}px) scale(${prev.width/next.width})`;
        el.style.transformOrigin='0 0';
        el.animate([{transform:offset,offset:0},{transform:offset,offset:.19},{transform:'none'}],
          {duration:460,easing:'cubic-bezier(.23,.75,.28,1)'});
      });
      $('.actions').animate([{opacity:0},{opacity:1}],{duration:170,delay:330,fill:'backwards'});
    }
    $('[data-action="'+(view==='watch'?'reset':'finish')+'"]')?.focus({preventScroll:true});
  }
  if(calm.matches) return complete();
  const watch=view==='watch',token=$('.token');
  const source=kinds[(short?plan.short:plan.days[plan.today]).kind];
  const flyers=[];
  const start=performance.now();
  function step(time) {
    const fall=Math.min(1,Math.max(0,(time-start)/345));
    if(watch) token.setAttribute('transform',`translate(86 ${33+68*fall*fall}) scale(.5)`);
    else token.setAttribute('transform',`translate(155 ${53+107*fall*fall}) scale(1 .76)`);
    if(fall<1) {animation=requestAnimationFrame(step);return;}
    if(watch) return complete();
    if(!flyers.length) {
      const from=token.getBoundingClientRect();
      for(const dest of $$('.destination')) {
        const to=dest.getBoundingClientRect();
        const span=document.createElement('span');
        span.className='flying';
        span.innerHTML=symbol(source);
        scene.append(span);
        flyers.push({span,from,to});
      }
    }
    const t=Math.max(0,Math.min(1,(time-start-485)/490));
    const u=t*t*(3-2*t);
    token.style.opacity=1-u;
    for(const {span,from,to} of flyers) {
      const center=(r,axis,size)=>r[axis]+r[size]/2;
      const lerp=(axis,size)=>center(from,axis,size)*(1-u)+center(to,axis,size)*u;
      const x=lerp('left','width'),y=lerp('top','height');
      const scale=1-u+u*to.width/from.width;
      span.style.transform=`translate(${x}px,${y}px) translate(-50%,-50%) scale(${scale},${scale*.76})`;
    }
    if(t===1) return complete();
    animation=requestAnimationFrame(step);
  }
  animation=requestAnimationFrame(step);
}

function paint() {
  cancelAnimationFrame(animation);
  animation=0;
  $('html').classList.toggle('dark',dark);
  $('#planName').textContent=plan.title;
  $('#theme').innerHTML=icon('M12 2a10 10 0 1 1 0 20 10 10 0 1 1 0-20M12 2a10 10 0 0 0 0 20Z');
  $('#theme').setAttribute('aria-label',dark?'Use light mode':'Use dark mode');
  for(const [name,current] of Object.entries({view,style,night:short?'short':'good'})) {
    for(const button of $$('[data-'+name+']')) button.setAttribute('aria-pressed',button.dataset[name]===current);
  }
  $('.nights').hidden=view==='stack';
  $('.cuts').classList.toggle('unused',view==='watch');
  const model=schedule(plan,short,skip);
  scene.className=view+(placed?' placed':'')+(finished?' finished':'');
  ({today:todayView,week:weekView,stack:stackView,watch:watchView})[view](model);
  $('[role=status]').textContent=scene.querySelector('h1').textContent+'. '+
    (view==='stack'?'Three weeks.':describe(model.row[model.today])+(placed?', in place':''));
}
function reset() {placed=false;skip=false;finished=false;}
select.onchange=()=>{
  plan=plans[Number(select.value)];
  short=!!plan.startShort;
  reset();
  paint();
};
document.addEventListener('click',event=>{
  const button=event.target.closest('button');
  if(!button) return;
  const d=button.dataset;
  if(button.id==='theme') dark=!dark;
  if(d.style) style=d.style;
  if(d.night) {
    if(short===(d.night==='short')) return;
    short=d.night==='short';
    reset();
  }
  if(d.view) {
    view=d.view;
    if(view==='today' || view==='watch') {
      if(finished || skip) reset();
    }
  }
  switch(d.action) {
    case 'place':return place();
    case 'week':view='week';break;
    case 'finish':finished=true;view='week';break;
    case 'stack':view='stack';break;
    case 'back':view='today';reset();break;
    case 'skip':skip=true;placed=true;break;
    case 'reset':reset();break;
  }
  paint();
  if(d.action) scene.querySelector('[data-action]')?.focus({preventScroll:true});
});
wide.addEventListener('change',paint);
calm.addEventListener('change',paint);
systemDark.addEventListener('change',()=>{dark=systemDark.matches;paint();});
document.addEventListener('visibilitychange',()=>{
  if(document.hidden && animation) {placed=true;paint();}
});
select.value='0';
paint();
