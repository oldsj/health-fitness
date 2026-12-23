'use strict';

// Hand-drawn pictograms on a shared 32-unit grid. All ink uses currentColor,
// including the negative spaces cut through the soles and handles.
const line=(d,w=2.8)=>`<path d="${d}" stroke="currentColor" stroke-width="${w}" fill="none"/>`;
const fill=d=>`<path d="${d}" fill="currentColor" fill-rule="evenodd"/>`;
const dot=(x,y,r=2.9)=>`<circle cx="${x}" cy="${y}" r="${r}" fill="currentColor"/>`;
const ring=(x,y,r,w=2.65)=>`<circle cx="${x}" cy="${y}" r="${r}" stroke="currentColor" stroke-width="${w}" fill="none"/>`;
const turn=(ink,transform)=>`<g transform="${transform}">${ink}</g>`;
const sole='M2 20V11Q2 8 5 9L9 12Q12 13 14 8L16 7 22 14 28 16Q31 17 30 20L23 21H12L8 20Z';
const tread='M3 24H10L13 25H22L29 23';
const shoe=fill(sole+' M17 11L14 14 16 16 19 13Z M21 15 18 18 20 19 23 16Z')+line(tread,2.7);
const soleLine=line('M3 23V11Q3 8 5 10Q10 15 14 9L16 8 22 15 27 16Q30 17 29 22Q26 25 18 25Z M4 18L16 20H28 M18 11L15 14');
const finish=line('M24 24V4',2.65)+fill('M23 2L32 6.5 23 11Z');
const rush=line('M2 10H8M3 16H6M2 22H5',2.9);
const crescent=fill('M23 3C9 3 9 23 25 22L29 21C26 29 15 33 7 26C-2 18 4 1 17 2Z');
const fork=line('M4 4V12Q4 17 9 17T14 12V4M9 4V28',2.65);
const wheels=ring(7,22,5.1)+ring(25,22,5.1);
const armsUp=line('M7 12L11 17H21L25 12M16 18V23M10 29L12 23H20L22 29',3.1);
const stretch=dot(12,10)+line('M5 6Q15 -1 19 10L18 20M18 14L10 16 6 20M7 29L18 20 25 29',3.1);
const foot=fill('M1 10Q-1 3 5 2Q11 2 10 9L8 16H2Z M2 19H8V21Q8 25 5 25T2 21Z');
const footprints=turn(foot,'translate(3 -1) rotate(-10 5 12)')+turn(foot,'translate(18 6) rotate(10 5 12)');
const solid={
  lift:turn(line('M3 16H29',4)+line('M8 8V24M24 8V24',4.6)+line('M3 12V20M29 12V20',3.5),'rotate(-34 16 16)'),
  easy:shoe,
  hard:rush+turn(shoe,'translate(10 2) rotate(15 12 16) scale(.71 .9)'),
  long:turn(shoe,'translate(.5 4) scale(.695 .9)')+finish,
  ride:wheels+line('M7 22 12 12H20L15 22H7L12 12 10 8M7 8H13M25 22 20 6H25',2.6),
  walk:footprints,
  mobility:dot(16,6,3.4)+line('M7 23Q5 15 12 12L18 16 26 14M7 23H25L28 18',4.1)+line('M3 29H29',2.4),
  rest:crescent+fill('M23 5L25 10 30 12 25 14 23 19 21 14 16 12 21 10Z'),
  food:fork+fill('M26 3Q19 6 19 18L24 19V28Q26 31 28 28V5Q28 2 26 3Z')
};

const jog=dot(20,5)+line('M6 15L11 10 17 12 22 16 27 13M17 12L13 20 20 23 22 29M13 20L10 25 4 22',3.25);
const people={
  lift:line('M3 6H29M6 3V9M26 3V9',3)+dot(16,12,2.7)+armsUp,
  easy:jog,
  hard:dot(24,5)+line('M8 11L15 9 20 12 23 17 29 14M20 12L14 20 22 20 27 27M14 20L9 25H3',3.1)+line('M2 16H9M3 6H8',2.35),
  long:turn(jog,'translate(-1 0) scale(.82 .96)')+finish,
  ride:wheels+dot(21,5)+line('M25 19L23 13 15 11 18 8 11 14 17 18 15 24',2.9),
  walk:dot(17,5)+line('M7 17L12 11H16L21 16 25 17M16 11 15 19 22 28M15 19 12 25 8 29',3.1),
  mobility:stretch,
  rest:dot(8,17,3.1)+line('M3 12V28M3 23H29V28M15 18H26L29 22',3.1)+line('M16 5H23L16 12H23',2.35),
  food:dot(10,7,3.7)+line('M5 27V17Q5 12 10 13L16 17 21 12M11 18V27',3.2)+
    line('M21 12L17 8',2.1)+dot(17,7,2.2)+fill('M16 20H31C30 31 17 31 16 20Z'),
};

const outline={
  lift:turn(line('M2 13V19M30 13V19M6 8H10V24H6ZM22 8H26V24H22ZM10 16H22',2.8),'rotate(-36 16 16)'),
  easy:soleLine,
  hard:rush+turn(soleLine,'translate(9 1.8) rotate(12 12 16) scale(.73 .9)'),
  long:turn(soleLine,'translate(.5 4) scale(.695 .9)')+finish,
  ride:wheels+line('M7 22L12 12H21L15 22H7M15 22L10 8H7M10 8H13M25 22L20 6H26V9',2.6),
  walk:line('M4 14C1 8 3 3 7 3S12 8 11 14ZM5 19H11Q11 25 8 24Q5 24 5 19ZM20 19C18 12 22 7 26 9Q31 11 26 21ZM19 24L25 26C22 32 17 30 19 24Z',2.7),
  mobility:ring(16,6,3.3)+line('M3 18L8 17 12 12H20L24 17 29 18M12 12V20L21 25M20 12V20L11 25M10 22Q2 19 5 27Q16 30 27 27Q30 19 22 22',2.5),
  rest:line('M27 20C23 30 9 31 5 21Q0 7 15 4C10 13 17 23 27 20Z M24 3V11M20 7H28',2.8),
  food:line('M3 15H29Q27 26 16 26T3 15ZM11 28H21M18 15L26 4M7 8V11M12 5V10',2.8)
};
const sets={solid,people,outline};
const titles={solid:'Objects',people:'Figures',outline:'Outlines'};
const names={lift:'Lift',easy:'Easy run',hard:'Hard run',long:'Long run',ride:'Ride',walk:'Walk',mobility:'Mobility',rest:'Rest',food:'Food'};
let family='people';
function drawing(kind,size,x=0,y=0,set=family) {
  return `<g transform="translate(${x} ${y}) scale(${size/32}) translate(-16 -16)" stroke-linecap="round" stroke-linejoin="round">${sets[set][kind]||''}</g>`;
}
function glyph(kind,size,set=family) {
  return `<svg aria-hidden="true" width="${size}" height="${size}" viewBox="-16 -16 32 32">${drawing(kind,32,0,0,set)}</svg>`;
}
