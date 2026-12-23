'use strict';

const color={
  lift:['#ffca46','#583800'],easy:['#60d6ad','#094934'],
  hard:['#ff895d','#722407'],long:['#80b9ff','#103c79'],
  ride:['#50ced4','#06454c'],walk:['#bba4ff','#40237a'],
  mobility:['#eb9ad1','#722657'],rest:['#bbcce1','#293f61'],skip:['#cbd3d8','#3c4b55']
};
const weekdays=['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
const day=(at,kind,minutes=0,title=names[kind])=>({at,kind,minutes,title});
const examples=[
  {name:'10K race',goal:'10K · Jun 28',
    days:[day(0,'lift',40),day(1,'easy',30),day(2,'rest'),day(3,'long',70),
      day(4,'lift',40),day(5,'rest'),day(6,'hard',40)],
    short:day(6,'easy',20)},
  {name:'Strength only',days:[day(0,'lift',35),day(2,'lift',35),day(6,'lift',35)],short:day(6,'rest')},
  {name:'Getting started',days:[day(0,'walk',20),day(2,'lift',12,'Light lift'),day(4,'walk',20),day(6,'walk',20)],short:day(6,'rest')},
  {name:'Coming back',days:[day(0,'ride',20,'Easy ride'),day(1,'lift',25),day(3,'ride',20,'Easy ride'),
    day(4,'mobility',15),day(6,'ride',20,'Easy ride')],short:day(6,'mobility',10)}
];
const bySize={
  2:[day(1,'walk',20),day(6,'lift',15)],
  3:examples[1].days,4:examples[2].days,5:examples[3].days,
  6:[...examples[3].days.slice(0,2),day(2,'walk',20),...examples[3].days.slice(2)],
  7:examples[0].days
};
const differentWeeks=[
  [day(0,'walk',20),day(2,'lift',20),day(6,'walk',20)],
  examples[2].days,
  examples[3].days
];
// Sunday is today. Nights are indexed by the morning they ended, even
// for days without a session. Recovery values are invented display examples.
const usual=450;
const normal=[455,468,430,450,475,440,465];
const nights=[
  {week:'Normal week',night:'Good night',recovery:78,minutes:normal},
  {week:'Two short nights',night:'Short night',recovery:39,lighter:true,minutes:[455,328,430,450,475,440,315]},
  {week:'Missing data',night:'Unknown night',recovery:null,minutes:[455,null,430,450,475,440,null]},
  {week:'Five short nights',night:'Five short nights',recovery:32,lighter:true,minutes:[304,345,461,332,356,459,320]},
  {week:'One better night',night:'One better night',recovery:66,minutes:[304,345,461,332,356,459,475]},
  {week:'Seven short nights',night:'Seven short nights',recovery:34,lighter:true,minutes:[318,332,301,346,339,310,319]},
  {week:'Six short nights',night:'Back to usual',recovery:68,minutes:[318,332,301,346,339,310,461]}
];
const answers=['Well','Okay','Not great','Skip'];
const comparisons=[
  {title:'Good week',sleep:0,food:'Well'},
  {title:'Short sleep',sleep:3,food:'Well'},
  {title:'Meals felt off',sleep:0,food:'Not great'},
  {title:'Both',sleep:3,food:'Not great'}
];
const countShort=times=>times.filter(t=>nightType(t)==='short').length;
const nextSession=plan=>({
  hard:[day(1,'hard',40),day(1,'easy',20)],
  lift:[day(0,'lift',35),day(0,'lift',15,'Light lift')],
  walk:[day(2,'lift',12,'Light lift'),day(2,'walk',15)],
  ride:[day(0,'ride',25,'Ride'),day(0,'mobility',10)]
}[plan.days.at(-1).kind]);
const duration=m=>m==null?'No data':Math.floor(m/60)+'h '+String(m%60).padStart(2,'0')+'m';
const nightType=m=>m==null?'missing':m<usual-60?'short':'usual';
const description=d=>[weekdays[d.at],d.title,d.minutes && d.minutes+' min'].filter(Boolean).join(' · ');
function weekFor(plan,night,skip) {
  const row=plan.days.slice();
  if(nights[night].lighter) row[row.length-1]=plan.short;
  if(skip) row[row.length-1]=day(6,'skip',0,'Day off');
  return row;
}
