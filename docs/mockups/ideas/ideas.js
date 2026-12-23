'use strict';

const ideas=[
  ['Cube',cube,'Stack one cube a week toward race day.','A new opening means recutting the cube.'],
  ['Jigsaw',jigsaw,'Longer sessions get wider pieces.','The knob can’t show recovery.'],
  ['Shape sorter',sorter,'Last night’s rest picks the shape that fits.','A circle hides how long you ran.'],
  ['Arch',arch,'The long run locks both sides together.','A new gap shifts every stone.'],
  ['Cairn',cairn,'Stack the stones up to race day.','Size hides the order of the days.'],
  ['Tangram',tangram,'Same pieces, new picture each week.','Fixed shapes can’t show recovery.'],
  ['Honeycomb',honeycomb,'Each cell is 10 minutes. Rest gets one.','A shorter run can shift whole clusters.'],
  ['Loop',loop,'Recovery sets the bend that closes the loop.','A long run can look like a hard one.']
];
const dark=matchMedia('(prefers-color-scheme: dark)');
const calm=matchMedia('(prefers-reduced-motion: reduce)');
const summary=days=>days.map((d,i)=>['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'][i]+
  ' '+d.name+(d.minutes ? ', '+d.minutes+' minutes':'')).join('. ');
const icon=d=>`<svg aria-hidden="true" viewBox="0 0 24 24"><path d="${d}"/></svg>`;
const arrow=icon('M5 12h14m-6-6 6 6-6 6');
const place='Fit '+arrow;
const reset='Reset '+icon('M4 10a8 8 0 1 1 1.6 7M4 4v6h6');
document.querySelector('ul').innerHTML=Object.values(types).map(([name,fill,ink,mark])=>
  `<li><svg aria-hidden="true" viewBox="-13 -10 26 20"><rect x="-13" y="-10" width="26" height="20" rx="4" fill="${fill}"/><path fill="${ink}" d="${mark}"/></svg>${name}</li>`).join('');

function sketch([title,make,fit,weak],index) {
  const article=document.createElement('article');
  const name=`${index+1}. ${title}`;
  article.innerHTML=`<button>
    <span class="label"><span class="name" role="heading" aria-level="2">${name}</span><span class="action"></span></span>
    <span class="art" aria-hidden="true"></span>
    </button><p>${fit}</p><p>${weak}</p>`;
  document.querySelector('main').append(article);
  const button=article.querySelector('button'), host=article.querySelector('.art');
  const action=article.querySelector('.action');
  let done=false,alternate=false,frame=0,render;
  function build(){
    const days=week.slice();
    if (make===sorter && alternate) days[today]=week[2];
    button.setAttribute('aria-description',summary(days));
    if (make===cube) {
      render=cube(host);
    } else {
      const model=make(alternate);
      host.innerHTML=drawing(model);
      const moving=host.querySelector('.move');
      render=t=>moving.setAttribute('transform','translate('+model.move.map(n=>n*(1-t)).join(' ')+')');
    }
  }
  function show(t) {
    const complete=t===1;
    for (const i of [4,5,6]) host.querySelector('.day'+i).classList.toggle('future',!complete);
    const socket=host.querySelector('.socket');
    if(socket) socket.style.visibility=complete ? 'hidden':'visible';
    render(t,dark.matches,complete);
  }
  function settle(){
    cancelAnimationFrame(frame);
    frame=0;
    show(done?1:0);
  }
  function label(){
    let next=reset;
    if (make===tangram) next='Next week '+arrow;
    if (make===sorter) next=(alternate?'Good night ':'Short night ')+arrow;
    action.innerHTML=done ? next:place;
    button.setAttribute('aria-label',name+', '+action.textContent.trim());
  }
  button.onclick=()=>{
    cancelAnimationFrame(frame);
    done=!done;
    if (!done && (make===tangram || make===sorter)) {
      alternate=!alternate;
      build();
    }
    label();
    if (!done || calm.matches) return settle();
    const start=performance.now();
    const step=time=>{
      const t=Math.min(1,Math.max(0,(time-start)/480));
      show(t*t*(3-2*t));
      frame=t===1 ? 0:requestAnimationFrame(step);
    };
    frame=requestAnimationFrame(step);
  };
  build();
  label();
  settle();
  dark.addEventListener('change',settle);
  calm.addEventListener('change',settle);
  document.addEventListener('visibilitychange',()=>{if(frame) settle();});
}
ideas.forEach(sketch);
