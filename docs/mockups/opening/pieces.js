'use strict';

// The same object drawings and small-tab cuts as snap B. All measurements
// below are in the week board's own coordinates, including the two bands.
const line=(d,w=2.8)=>`<path d="${d}" stroke="currentColor" stroke-width="${w}" fill="none"/>`;
const fill=d=>`<path d="${d}" fill="currentColor" fill-rule="evenodd"/>`;
const turn=(ink,transform)=>`<g transform="${transform}">${ink}</g>`;
const sole='M2 20V11Q2 8 5 9L9 12Q12 13 14 8L16 7 22 14 28 16Q31 17 30 20L23 21H12L8 20Z';
const tread='M3 24H10L13 25H22L29 23';
const shoe=fill(sole+' M17 11L14 14 16 16 19 13Z M21 15 18 18 20 19 23 16Z')+line(tread,2.7);
const rush=line('M2 10H8M3 16H6M2 22H5',2.9);
const crescent=fill('M23 3C9 3 9 23 25 22L29 21C26 29 15 33 7 26C-2 18 4 1 17 2Z');
const fork=line('M4 4V12Q4 17 9 17T14 12V4M9 4V28',2.65);
const objects={
  lift:turn(line('M3 16H29',4)+line('M8 8V24M24 8V24',4.6)+line('M3 12V20M29 12V20',3.5),'rotate(-34 16 16)'),
  easy:shoe,
  hard:rush+turn(shoe,'translate(10 2) rotate(15 12 16) scale(.71 .9)'),
  rest:fill('M2 6Q5 2 8 6L15 16H27Q31 16 30 21H10Z')+line('M14 19L9 27M21 19L25 27M9 12H19',3),
  long:turn(shoe,'translate(1 -4) scale(.93 .87)')+fill('M12 20H15L12 30H3ZM18 20H21L30 30H21Z'),
  sleep:crescent+fill('M23 5L25 10 30 12 25 14 23 19 21 14 16 12 21 10Z'),
  food:fork+fill('M26 3Q19 6 19 18L24 19V28Q26 31 28 28V5Q28 2 26 3Z')
};

function drawing(kind, size, ink, x=0, y=0) {
  return `<g transform="translate(${x} ${y}) scale(${size/32}) translate(-16 -16)"
    color="${ink}" stroke-linecap="round" stroke-linejoin="round">${objects[kind]}</g>`;
}

const colors = {
  lift: ['#ffca46', '#583800'], easy: ['#60d6ad', '#094934'], hard: ['#ff895d', '#722407'],
  long: ['#80b9ff', '#103c79'], rest: ['#bbcce1', '#293f61'],
  sleep: ['var(--sleep)', 'var(--moon)'], food: ['var(--food)', 'var(--fork)'],
  planned: ['var(--planned)', 'var(--plan-ink)'], open: ['var(--open)', 'var(--open-ink)']
};

const R = 56, tilt = .9, half = Math.sqrt(3)*R/2, rise = 1.5*R*tilt;
const cap = 7, band = 16;
const corners = [[0,-R],[half,-R/2],[half,R/2],[0,R],[-half,R/2],[-half,-R/2]];
const centers = [[-1,-1],[1,-1],[-2,0],[0,0],[2,0],[-1,1],[1,1]];
const directions = [[1,-1],[2,0],[1,1],[-1,1],[-2,0],[-1,-1]];
const cells = centers.map(([col,row],i) => ({
  x: col*half, y: row*rise, index: i,
  neighbors: directions.map(([x,y]) => centers.findIndex(([a,b]) => col+x===a && row+y===b))
}));

const round = n => +n.toFixed(3);
const group = (x,y,body,attr='') => `<g transform="translate(${round(x)} ${round(y)})" ${attr}>${body}</g>`;
const path = (d,fill,stroke='none',width=1) =>
  `<path d="${d}" fill="${fill}" stroke="${stroke}" stroke-width="${width}" stroke-linejoin="round"/>`;

// A short, round-shouldered tongue. Reversing the edge and its normal
// traces the identical cut from the other cell. Nothing cuts the perimeter.
function edge(cell,i) {
  const [x,y] = corners[i], [u,v] = corners[(i+1)%6];
  const end = `L${round(u)} ${round(v*tilt)}`;
  if (cell.neighbors[i]<0) return end;
  const dx = (u-x)/R, dy = (v-y)/R, sign = i<3 ? 1 : -1;
  const pt = (a,b) => `${round((x+u)/2+dx*a+sign*dy*b)} ${round(((y+v)/2+dy*a-sign*dx*b)*tilt)}`;
  return `L${pt(-8,0)} Q${pt(-6,0)} ${pt(-6,2)} L${pt(-6,4.5)} Q${pt(-6,7.5)} ${pt(-3,7.5)}
    L${pt(3,7.5)} Q${pt(6,7.5)} ${pt(6,4.5)} L${pt(6,2)} Q${pt(6,0)} ${pt(8,0)} ${end}`;
}
function outline(cell) {
  return 'M0 '+(-R*tilt)+corners.map((_,i) => edge(cell,i)).join('')+'Z';
}

function icon(kind, size = 24) {
  return `<svg width="${size}" height="${size}" viewBox="-16 -16 32 32" aria-hidden="true">
    ${drawing(kind,28,'currentColor')}</svg>`;
}

// One shared highlight, with the deeper edges on the right-hand faces.
document.body.insertAdjacentHTML('afterbegin', `<svg width="0" height="0" aria-hidden="true" style="position:absolute">
  <defs><linearGradient id="gloss" x2="100%" y2="45%">
    <stop stop-color="white" stop-opacity=".19"/><stop offset="1" stop-color="white" stop-opacity="0"/>
  </linearGradient></defs></svg>`);

function bandFaces(kind, height, mark) {
  const [color, ink] = colors[kind];
  const w = round(half), h = R*tilt/2;
  const left = `M0 ${2*h}l-${w} -${h}v${height}l${w} ${h}Z`;
  const right = `M0 ${2*h}l${w} -${h}v${height}l-${w} ${h}Z`;
  let body = path(left,color,'#10213426')+path(right,color,'#10213438')+path(right,'#0b192519');
  if (mark) {
    const x = half/2 * mark, slope = -mark*tilt/Math.sqrt(3);
    body += group(x,2*h+x*slope+height/2,
      turn(drawing(kind,13.8,ink),`skewY(${Math.atan(slope)*180/Math.PI})`));
  }
  return body;
}

function base(cell, tone, loose = false, signs = true) {
  const sleep = loose ? -1 : cell.index===5 ? 1 : 0;
  const food = loose ? 1 : cell.index===6 ? -1 : 0;
  let body = group(0,cap+band,bandFaces('food',band,signs && food))
    +group(0,cap,bandFaces('sleep',band,signs && sleep));
  if (loose) {
    const edge = outline(cell);
    body += group(0,cap,path(edge,colors[tone][0])+path(edge,'#0b192538','#0b19254d'))
      +group(0,cap/2,path(edge,colors[tone][0])+path(edge,'#0b19252b'));
  } else {
    body += bandFaces(tone,cap,0)+path(outline(cell),'#0b192523');
  }
  return body;
}

const days = ['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'];
const names = {lift:'Lift',easy:'Easy run',hard:'Hard run',long:'Long run',rest:'Rest'};
const minutes = {lift:42,easy:44,hard:42,long:66};
function face(cell,kind,tone,detail = 'icon') {
  const [color,ink] = colors[tone], open = tone==='open', cut = outline(cell);
  let body = path(cut,color,'#0b19254d',1.7);
  if (!open) {
    const gloss = path(cut,'url(#gloss)');
    body += tone==='planned' ? `<g opacity=".45">${gloss}</g>` : gloss;
  }
  body += turn(path(cut,'none',open ? colors[kind][0] : 'var(--rim)',open ? 5 : 1.6),'scale(.965)');
  if (detail==='blank') return body;
  const words = detail==='week' || detail==='past';
  const size = !words ? 46 : kind==='rest' ? 38 : open ? 30 : 33;
  const y = detail==='seat' ? 16 : words && kind==='rest' ? 9 : 0;
  const art = drawing(kind,size,'var(--cut)',0,y+1.6)+drawing(kind,size,ink,0,y);
  body += turn(art,'scale(1 .9)');
  if (words) {
    const check = detail==='week' && cell.index===0;
    const label = open ? 'Today' : days[cell.index].slice(0,3);
    body += `<g fill="${ink}" text-anchor="middle" font-weight="680">
      <text x="${check ? 8 : 1}" y="${open || !minutes[kind] ? -16 : -19}" font-size="13.5">${label}</text>
      ${check ? path('M-18 -24l3 3 6 -7','none',ink,2.2) : ''}
      ${minutes[kind] ? `<text x="1" y="27" font-size="12.5">${minutes[kind]} min</text>` : ''}
    </g>`;
  }
  return body;
}

function drawingBox(view,body,interactive = false) {
  return `<svg viewBox="${view}" ${interactive ? 'role="group" aria-label="Days of the week"' : 'aria-hidden="true"'}>
    ${body}</svg>`;
}

function piece(kind, i = 1, planned = false) {
  const tone = planned ? 'planned' : kind;
  return drawingBox('-62 -56 124 154', base(cells[i],tone,true)+face(cells[i],kind,tone));
}

function todayPlace() {
  const cell = cells[1];
  const hole = base(cell,'open',false,false)+face(cell,'easy','open','seat');
  const loose = base(cell,'easy',true)+face(cell,'easy','easy');
  return drawingBox('-95 -164 190 264',hole+group(0,-104,loose,'class="raised"'));
}

const usual = ['lift','easy','rest','hard','lift','long','rest'];
function honeycomb(kinds, mode, animate = false) {
  const full = mode==='week' || mode==='past' || mode==='preview';
  const mini = mode==='mini';
  const cover = mode==='cover';
  const parts = cells.map(cell => {
    const i = cell.index, kind = kinds[i];
    const open = (mode==='week' || mode==='preview' || cover) && i===1;
    const tone = open ? 'open' : (mode==='week' || mode==='preview') && i>1 ? 'planned' : kind;
    const detail = mode==='preview' ? 'week' : full ? mode : open ? 'blank' : 'icon';
    const action = !full || mode==='preview' ? '' : `role="button" tabindex="0" data-action="day" data-index="${i}"
      aria-label="${days[i]}, ${names[kind]}${minutes[kind] ? ', '+minutes[kind]+' minutes' : ''}, ${open ? 'today' : tone==='planned' ? 'planned' : 'done'}"`;
    function atCell(content,attr = '') {
      const moving = `<g class="snap" style="--n:${i};--x:${round(cell.x*.35)}px;--y:${round(cell.y*.4-20)}px">${content}</g>`;
      return group(cell.x,cell.y,animate ? moving : content,attr);
    }
    return {
      body:mini ? '' : atCell(base(cell,tone)),
      top:atCell(face(cell,kind,tone,detail),action)
    };
  });
  // Complete each row before laying the next one over its front edges.
  let body = '';
  for (const row of [parts.slice(0,2),parts.slice(2,5),parts.slice(5)]) {
    body += row.map(p=>p.body).join('')+row.map(p=>p.top).join('');
  }
  if (cover) {
    const lift = base(cells[1],'easy',true)+face(cells[1],'easy','easy');
    body += group(cells[1].x+25,cells[1].y-75,lift,'class="raised"');
  }
  return drawingBox(cover ? '-159 -211 318 388' : mini ? '-152 -132 304 264' : '-155 -132 310 308',body,full && mode!=='preview');
}
