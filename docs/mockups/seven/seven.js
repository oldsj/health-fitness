'use strict';

const $=s=>document.querySelector(s);
const $$=s=>[...document.querySelectorAll(s)];
const calm=matchMedia('(prefers-reduced-motion: reduce)');
const systemDark=matchMedia('(prefers-color-scheme: dark)');
const scene=$('#scene'),select=$('select');
let plan=examples[0],cut='B',view='today',short=false,dark=systemDark.matches;
let placed=false,skip=false,finished=false,back=false,mixed=false,preview=0,frame=0;
const styles=$('#styleChoice');
styles.innerHTML=Object.entries(titles).map(([k,name])=>`<option value="${k}">${name}</option>`).join('');
styles.onchange=()=>{family=styles.value;render();};
const symbol=d=>`<svg aria-hidden="true" class="ui" viewBox="0 0 24 24">${line(d,2.1)}</svg>`;
const arrow=symbol('M4 12h16m-6-6 6 6-6 6');
const rotate=symbol('M3 10a9 9 0 1 1 1.5 7M3 4v6h6');
const check=symbol('M5 12l5 5L20 6');
const turnIcon=symbol('M5 8C12 4 22 7 22 12S12 20 4 16L2 14M7 13l-5 1 1 5');
const moon=symbol('M20 15A9 9 0 0 1 9 4 9 9 0 1 0 20 15Z');
const button=(id,label,cls='link')=>`<button class="${cls}" data-act="${id}">${label}</button>`;
const night=()=>`<button class="night" data-act="night" aria-label="${short?'Short night. Try a good night':'Good night. Try a short night'}">${moon} ${short?'Short':'Good'} night ${symbol('M5 10l7 6 7-6')}</button>`;
select.innerHTML=examples.map(({name},i)=>`<option value="${i}">${name}</option>`).join('');

function press(d,flat=false) {
  const [base,ink]=color[d.kind],square=cut==='A';
  const tokenShape=square?'M-42-55H42Q55-55 55-42V42Q55 55 42 55H-42Q-55 55-55 42V-42Q-55-55-42-55Z':path(hex(0,0,64));
  const shape=(tone,width=1)=>`<path d="${tokenShape}" fill="${tone}" stroke="${tone}" stroke-width="${width}" stroke-linejoin="round"/>`;
  const face=`<g color="${ink}">${drawing(d.kind,66)}</g>`;
  if(flat) return `<svg aria-hidden="true" class="flat" viewBox="-84 -72 168 144">
    <g transform="translate(0 35) scale(.46)" color="#c0cbd5"><path d="${tokenShape}" fill="#202427" stroke="currentColor" stroke-width="4" stroke-dasharray="9 6"/>${drawing(d.kind,66)}</g>
    <g id="piece" transform="translate(0 ${placed?35:-35}) scale(.46)">${shape(base)}${face}</g></svg>`;
  const bottom=dim(base,.29);
  return `<svg class="press" aria-hidden="true" viewBox="-160 0 320 303">
    <defs>
      <linearGradient id="deck" x2=".35" y2="1"><stop stop-color="var(--high)"/><stop offset="1" stop-color="var(--low)"/></linearGradient>
      <linearGradient id="gloss" x2=".25" y2="1"><stop stop-color="white" stop-opacity=".28"/><stop offset=".87" stop-color="white" stop-opacity="0"/></linearGradient>
      <clipPath id="socket"><path d="${tokenShape}"/></clipPath>
    </defs>
    <ellipse cx="0" cy="276" rx="112" ry="10" class="shadow"/>
    <rect x="-118" y="119" width="236" height="162" rx="38" fill="var(--wall)"/>
    <rect x="-118" y="118" width="236" height="124" rx="38" fill="url(#deck)" stroke="var(--glint)" stroke-width="1.7"/>
    <g transform="translate(0 180) scale(1.05 .833)">
      <path d="${tokenShape}" fill="var(--deep)" stroke="var(--glint)" stroke-width="4.5" stroke-linejoin="round"/>
      <g clip-path="url(#socket)">
        ${shift(0,12,shape('var(--inside)'))}
        <g color="var(--recessed)">${drawing(d.kind,55,0,6)}</g>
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
function board(row,progress,angle=back?206:26) {
  const model=cut==='A'?cubes(row,progress,angle):comb(row,progress);
  const label=row.map((day,i)=>description(day)+(i<progress&&day.kind!=='skip'?', in place':'')).join(', ')+(cut==='A'?', Food cell':', Food tray');
  return svg(model.w,model.h,model.output,label);
}
function flipControl(row) {
  if(cut!=='A'||row.length!==7) return '';
  return button('turn',turnIcon+(back?'Show Mon–Thu':'Show Fri–Sun & food'),'turn');
}
function showWeek(row) {
  const sample=preview!==0;
  const complete=finished||sample;
  const today=view==='today';
  const count=complete?row.length:plan.now+Number(placed);
  const d=row[plan.now];
  const title=sample?preview+' days':finished?'Week complete':today?d.title:'This week';
  const sub=sample?'Example shape':finished?plan.name:today?check+[weekdays[d.at],d.minutes&&d.minutes+' min','In place'].filter(Boolean).join(' · '):
    placed?description(d):description(d)+' '+night();
  const buttons=sample?button('return','Back to plan', 'primary'):
    complete?button('stack','See stack '+arrow,'primary')+button('reset','Replay '+rotate):
    button('finish','Finish week '+arrow,'primary')+(placed?button('reset','Replay '+rotate):button('skip','Skip today'));
  return `<h1>${title}</h1><div class="sub">${sub}</div>
    <div class="board" data-count="${row.length}">${board(row,count)}</div>
    ${flipControl(row)}
    <div class="actions">${buttons}</div>
    ${view==='week'?sizes(row.length):''}`;
}
function sizes(current) {
  const mini=Object.entries(bySize).map(([n,row])=>{
    const m=cut==='A'?cubes(row,row.length,26,'key'):comb(row,row.length,'key');
    return `<button data-size="${n}" aria-label="Preview ${n} days" aria-pressed="${n==current}">
      ${svg(m.w,m.h,m.output)}<span>${n}</span></button>`;
  }).join('');
  return `<section class="sizes" aria-label="Shapes by number of days"><h2>Days in the plan</h2><div>${mini}</div></section>`;
}
function todayView(row) {
  if(placed) return showWeek(row);
  const d=row[plan.now];
  const when=[weekdays[d.at],d.minutes&&d.minutes+' min',short&&'Instead of '+plan.days[plan.now].title.toLowerCase()].filter(Boolean).join(' · ');
  return `<h1>${d.title}</h1><div class="sub">${when}</div>
    <div class="machine">
      <button data-act="place" class="pressButton" aria-label="Place ${d.title.toLowerCase()}">${press(d)}</button>${night()}
    </div>
    ${button('place','Place piece '+symbol('M12 4v16m-6-6 6 6 6-6'),'primary')}
    ${button('skip','Skip today','skip link')}`;
}
function watchView(row) {
  const d=row[plan.now];
  return `<div class="dial">
    <div class="clock"><span>${weekdays[d.at]}</span>9:41</div>
    <h1>${d.title}</h1><div class="duration">${d.minutes?d.minutes+' min':''}</div>
    <button class="wrist" data-act="${placed?'reset':'place'}">
      ${press(d,true)}<span>${placed?check+' In place':'Place piece'}</span></button>
    </div>${placed?button('reset','Replay '+rotate):night()}`;
}

function tower(rows,angle=back?206:26) {
  const layers=rows.map(r=>cut==='A'?cubes(r,r.length,angle,'stack'):comb(r,r.length,'stack'));
  const height=layers.reduce((h,m)=>h+m.height,0);
  const over=Math.max(...layers.map(m=>m.h-m.height));
  let y=height/2;
  const body=layers.map((m,i)=>{
    y-=m.height;
    const size=rows[i].length;
    const textY=y+m.height*.5+(cut==='A'?9:16);
    return shift(0,y+m.height/2,m.output)+
      `<text x="-164" y="${textY}" text-anchor="end" fill="var(--muted)" font-size="${cut==='A'?24:17}" font-weight="620">Jun ${1+i*7}</text>`+
      (mixed?`<text x="164" y="${textY}" fill="var(--text)" font-weight="680" font-size="${cut==='A'?23:17}">${size} days</text>`:'');
  }).join('');
  return svg(cut==='A'?514:448,height+over,body,rows.map(r=>r.length+' days').join(', '));
}
function stackRows(row) {
  if(mixed) return differentWeeks;
  // Earlier weeks use the same calendar with different workout orders.
  const previous=step=>plan.days.map((d,i)=>({...plan.days[(i+step)%plan.days.length],at:d.at}));
  return [previous(2),previous(1),row];
}
function stackView(row) {
  const goal=!mixed&&plan.goal;
  const rows=stackRows(row);
  return `<h1>${goal?'Road to 10K':'June'}</h1>
    ${goal?`<div class="goal">${symbol('M5 21V3l15 5-15 5')}${goal}</div>`:''}
    <div class="tower">${tower(rows)}</div>
    ${flipControl(rows[2])}
    ${button('mix',mixed?'Back to '+plan.name:'Try 3, 4, then 5 days '+arrow,'link mix')}`;
}
function iconPage() {
  const samples=Object.keys(sets).map(set=>{
    const list=Object.keys(names).map(kind=>`<figure>
      <div>${[64,28,20].map(n=>glyph(kind,n,set)).join('')}</div>
      <figcaption>${names[kind]}</figcaption></figure>`).join('');
    return `<section><h2>${titles[set]}</h2><div class="gallery">${list}</div></section>`;
  }).join('');
  return `<h1>Workout icons</h1>
    <div class="family switches" role="group" aria-label="Style to use on every screen">
      ${Object.keys(sets).map(k=>`<button data-set="${k}" aria-pressed="${family===k}">${titles[k]}</button>`).join('')}
    </div>
    <p class="sizesNote">64, 28 and 20 px · ${titles[family]} in use</p>${samples}`;
}
function render() {
  cancelAnimationFrame(frame);frame=0;
  $('html').classList.toggle('dark',dark);
  $('#planName').textContent=plan.name;
  $('#theme').setAttribute('aria-label',dark?'Use light mode':'Use dark mode');
  $('#styleName').textContent=titles[family];
  styles.value=family;
  for(const [key,current] of Object.entries({cut,view})) {
    for(const b of $$('[data-'+key+']')) b.setAttribute('aria-pressed',b.dataset[key]===current);
  }
  const row=preview?bySize[preview]:weekFor(plan,short,skip);
  scene.className=view+(placed?' placed':'')+' '+cut;
  scene.innerHTML=({today:todayView,week:showWeek,watch:watchView,stack:stackView,icons:iconPage})[view](row);
  $('[role=status]').textContent=$('h1').textContent+' '+($('.sub')?.textContent||'');
}
function reset() {placed=skip=finished=back=mixed=false;preview=0;}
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
    token.setAttribute('transform',watch?`translate(0 ${-35+70*u}) scale(.46)`:`translate(0 ${54+123*u}) scale(1 .79)`);
  },()=>{
    placed=true;
    render();
    if(!watch&&!calm.matches) $('.board').animate([{opacity:.15,transform:'translateY(9px) scale(.94)'},{opacity:1,transform:'none'}],
      {duration:290,easing:'ease-out'});
  });
}
function flip() {
  if(frame) return;
  const host=$('.board')||$('.tower');
  const row=preview?bySize[preview]:weekFor(plan,short,skip);
  const count=preview||finished?row.length:plan.now+Number(placed);
  animate(630,t=>{
    const a=(back?206:26)+180*t*t*(3-2*t);
    host.innerHTML=view==='stack'?tower(stackRows(row),a):board(row,count,a);
  },()=>{back=!back;render();$('.turn')?.focus({preventScroll:true});});
}
select.onchange=()=>{
  plan=examples[+select.value];
  short=!!plan.changed;
  reset();render();
};
document.addEventListener('click',e=>{
  const b=e.target.closest('button');
  if(!b) return;
  const d=b.dataset;
  if(b.id==='theme') dark=!dark;
  if(d.set) family=d.set;
  if(d.cut) {cut=d.cut;back=false;}
  if(d.size) {preview=+d.size;back=false;}
  if(d.view) {
    view=d.view;preview=0;back=mixed=false;
    if((finished||skip)&&(view==='today'||view==='watch')) reset();
  }
  switch(d.act) {
    case 'night':short=!short;reset();break;
    case 'place':return place();
    case 'turn':return flip();
    case 'skip':view='week';placed=skip=true;break;
    case 'finish':view='week';finished=true;back=false;break;
    case 'reset':reset();break;
    case 'return':preview=0;back=false;break;
    case 'stack':view='stack';break;
    case 'mix':mixed=!mixed;back=false;break;
  }
  render();
  if(d.set) $('[data-set="'+family+'"]').focus({preventScroll:true});
});
systemDark.addEventListener('change',()=>{dark=systemDark.matches;render();});
calm.addEventListener('change',render);
select.value='0';
render();
