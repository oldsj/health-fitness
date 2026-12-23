'use strict';

const color={
  lift:['#ffca46','#583800'],easy:['#60d6ad','#094934'],
  hard:['#ff895d','#722407'],long:['#80b9ff','#103c79'],
  ride:['#50ced4','#06454c'],walk:['#bba4ff','#40237a'],
  mobility:['#eb9ad1','#722657'],rest:['#bbcce1','#293f61'],
  food:['#a5b6b1','#253f39'],skip:['#cbd3d8','#3c4b55']
};
const weekdays=['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
const day=(at,kind,minutes=0,title=names[kind])=>({at,kind,minutes,title});
const food=day(-1,'food');
const examples=[
  {name:'10K race',goal:'10K · Jun 28',now:2,
    days:[day(0,'lift',40),day(1,'easy',30),day(2,'hard',40),day(3,'lift',40),
      day(4,'long',70),day(5,'rest'),day(6,'rest')],
    short:day(2,'easy',20)},
  {name:'Strength only',now:1,
    days:[day(0,'lift',35),day(2,'lift',35),day(4,'lift',35)],
    short:day(2,'rest')},
  {name:'Getting started',now:2,
    days:[day(0,'walk',20),day(2,'lift',12,'Light lift'),day(4,'walk',20),day(6,'walk',20)],
    short:day(4,'rest')},
  {name:'Coming back',now:2,changed:true,
    days:[day(0,'ride',20,'Easy ride'),day(1,'lift',25),day(3,'ride',20,'Easy ride'),
      day(4,'mobility',15),day(6,'ride',20,'Easy ride')],
    short:day(3,'mobility',10)}
];
// Two extra arrangements for the size key. The dated plan's two rest days
// are intentional. Days outside a smaller plan have no addresses at all.
const bySize={
  2:[day(1,'walk',20),day(5,'lift',15)],
  3:examples[1].days,4:examples[2].days,5:examples[3].days,
  6:[...examples[3].days.slice(0,2),day(2,'walk',20),...examples[3].days.slice(2)],
  7:examples[0].days
};
const differentWeeks=[
  [day(0,'walk',20),day(2,'lift',20),day(5,'walk',20)],
  examples[2].days,
  examples[3].days
];
function weekFor(plan,short,skip) {
  const row=plan.days.slice();
  if(short) row[plan.now]=plan.short;
  if(skip) row[plan.now]=day(plan.days[plan.now].at,'skip',0,'Day off');
  return row;
}
const description=d=>[weekdays[d.at],d.title,d.minutes && d.minutes+' min'].filter(Boolean).join(' · ');
