'use strict';

// Each outline lives at the origin. The press, watch, strip and cube all
// take their silhouettes from this one set of cuts.
const kinds = {
  strength: {label:'Strength', fill:'#ffca45', ink:'#674300',
    d:'M-37-47H37Q47-47 47-37V37Q47 47 37 47H-37Q-47 47-47 37V-37Q-47-47-37-47Z',
    mark:'M-9-12H9M-14 0H14M-19 12H19'},
  easy: {label:'Easy cardio', fill:'#5dd1aa', ink:'#09533f',
    d:'M-49 0A49 49 0 1 0 49 0A49 49 0 1 0-49 0Z',
    mark:'M-21 3C-5-17 5 17 21-3'},
  hard: {label:'Hard cardio', fill:'#ff895c', ink:'#802a0c',
    d:'M-7-50Q0-62 7-50L55 32Q62 45 47 45H-47Q-62 45-55 32Z',
    mark:'M-19 20L-10-3M-5 20L4-3M9 20L18-3'},
  long: {label:'Long cardio', fill:'#83b8fc', ink:'#183f81',
    d:'M-63 0A35 35 0 0 1-28-35H28A35 35 0 0 1 28 35H-28A35 35 0 0 1-63 0Z',
    mark:'M-22-6H22M-22 6H22'},
  move: {label:'Walk or mobility', fill:'#b8a0ff', ink:'#452785',
    d:'M-22-47H22Q27-47 30-42L52-5Q55 0 52 5L30 42Q27 47 22 47H-22Q-27 47-30 42L-52 5Q-55 0-52-5L-30-42Q-27-47-22-47Z',
    mark:'M-21 7H-5M5-7H21'},
  rest: {label:'Rest', fill:'#afc1cf', ink:'#364a5c',
    d:'M-7-54Q0-61 7-54L54-7Q61 0 54 7L7 54Q0 61-7 54L-54 7Q-61 0-54-7Z',
    mark:'M-14 0H14'},
  open: {label:'Day off', fill:'#c9d0d6', ink:'#45545f',
    d:'M-47-13H47V13H-47Z'}
};
const day=(kind,name,minutes=0,brief=name)=>({kind,name,minutes,brief});
const lift=n=>day('strength','Lift',n);
const walk=n=>day('move','Walk',n);
const bike=n=>day('easy','Easy ride',n,'Ride');
const mobility=n=>day('move','Mobility',n);
const run=n=>day('easy','Easy run',n,'Easy');
const rest=day('rest','Rest');
const plans=[
  {title:'10K race',goal:{name:'10K',date:'Jun 28'},
    days:[lift(40),run(30),day('hard','Hard run',40,'Hard'),lift(40),day('long','Long run',70,'Long'),rest,rest],
    today:2,short:run(20)},
  {title:'Strength only',
    days:[lift(35),walk(20),lift(35),rest,walk(20),lift(35),rest],
    today:2,short:walk(15)},
  {title:'Getting started',
    days:[walk(20),day('strength','Light strength',12,'Light lift'),walk(20),walk(20)],
    today:2,short:rest},
  {title:'Coming back',
    days:[bike(20),lift(25),bike(20),mobility(15),bike(20)],
    today:2,short:mobility(10),startShort:true}
];
const describe=d=>d.name+(d.minutes?' · '+d.minutes+' min':'');
const sum=list=>list.reduce((a,b)=>a+b,0);
// A planned rest gets a small share even though it has no workout minutes.
// Only the plan enters the allocation. Logging extra minutes has no effect.
const weight=d=>d.minutes || 10;
function shares(weights,total) {
  const exact=weights.map(n=>total*n/sum(weights));
  const counts=exact.map(n=>Math.max(1,Math.floor(n)));
  while (sum(counts)!==total) {
    const step=sum(counts)<total ? 1:-1;
    const score=counts.map((n,i)=>step<0 && n===1 ? -Infinity:step*(exact[i]-n));
    counts[score.indexOf(Math.max(...score))]+=step;
  }
  return counts;
}
function schedule(plan,short=false,skip=false) {
  const {days,today}=plan;
  const row=days.slice();
  if(short) row[today]=plan.short;
  // A day off gets a plain insert. It keeps the existing cut and earns no workout.
  const initial=days.map(weight);
  const units=row.map(weight);
  const original=shares(initial,25);
  const used=sum(initial.slice(0,today))/sum(initial);
  const tail=units.slice(today);
  const fractions=initial.slice(0,today).map(n=>n/sum(initial))
    .concat(tail.map(n=>(1-used)*n/sum(tail)));
  const counts=short?original.slice(0,today).concat(shares(tail,sum(original.slice(today)))):original;
  if(skip) row[today]=day('open','Day off');
  return {row,counts,fractions,today};
}

// Adjacent addresses share a face. Every interval is one connected cluster.
// Each address expands into a beam of five identical cubes.
const route=[
  [4,0],[4,1],[3,1],[3,0],[2,0],[2,1],[1,1],[1,0],[0,0],[0,1],
  [0,2],[1,2],[1,3],[0,3],[0,4],[1,4],[2,4],[2,3],[2,2],[3,2],
  [4,2],[4,3],[3,3],[3,4],[4,4]
];
function clusters(model) {
  let index=0;
  return model.counts.map(n=>{
    const beams=route.slice(index,index+n);
    index+=n;
    const score=([x,y])=>sum(beams.map(([a,b])=>(a-x)**2+(b-y)**2));
    const [x,y]=beams.slice().sort((p,q)=>score(p)-score(q))[0];
    return {beams,cx:(x+.5)*32,cy:(y+.5)*32,size:19};
  });
}

// A completed tier and the remaining tiers are partitioned independently.
// Each tier divides in proportion to the time in that part of the plan.
function chunks({row,today,fractions}) {
  const result=[];
  let y=0;
  function tiers(start,end) {
    const groups=Math.ceil((end-start)/3);
    for(let k=0;k<groups;k++) {
      const count=Math.floor((end-start)/(groups-k));
      const height=160*sum(fractions.slice(start,start+count));
      let edge=0;
      for(let j=0;j<count;j++) {
        const i=start+j,width=fractions[i]*160*160/height;
        const x=start===0 ? 160-edge-width:edge;
        result[i]={x,y,w:width,h:height,cx:x+width/2,cy:y+height/2,
          left:x>.01,right:x+width<159.99,size:Math.min(26,width*.57,height*.56)};
        edge+=width;
      }
      y+=height;
      start+=count;
    }
  }
  tiers(0,today);
  tiers(today,row.length);
  return result;
}
