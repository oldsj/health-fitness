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
const rush=line('M2 10H8M3 16H6M2 22H5',2.9);
const crescent=fill('M23 3C9 3 9 23 25 22L29 21C26 29 15 33 7 26C-2 18 4 1 17 2Z');
const fork=line('M4 4V12Q4 17 9 17T14 12V4M9 4V28',2.65);
const wheels=ring(7,22,5.1)+ring(25,22,5.1);
const foot=fill('M1 10Q-1 3 5 2Q11 2 10 9L8 16H2Z M2 19H8V21Q8 25 5 25T2 21Z');
const footprints=turn(foot,'translate(3 -1) rotate(-10 5 12)')+turn(foot,'translate(18 6) rotate(10 5 12)');
const objects={
  lift:turn(line('M3 16H29',4)+line('M8 8V24M24 8V24',4.6)+line('M3 12V20M29 12V20',3.5),'rotate(-34 16 16)'),
  easy:shoe,
  hard:rush+turn(shoe,'translate(10 2) rotate(15 12 16) scale(.71 .9)'),
  ride:wheels+line('M7 22 12 12H20L15 22H7L12 12 10 8M7 8H13M25 22 20 6H25',2.6),
  walk:footprints,
  chair:fill('M2 6Q5 2 8 6L15 16H27Q31 16 30 21H10Z')+line('M14 19L9 27M21 19L25 27M9 12H19',3),
  hammock:line('M8 28L2 5M24 28L30 5',2.9)+fill('M3 8Q16 21 29 8Q16 37 3 8Z'),
  mug:fill('M3 8Q3 6 5 6H22V21Q22 27 16 27H9Q3 27 3 21Z')+line('M21 10H25C32 10 30 21 22 21',3.2),
  bench:fill('M4 6H28V16H4Z')+line('M3 20H29M8 20V26M24 20V26',3.5),
  route:turn(shoe,'translate(5 -1) scale(.86 .82)')+dot(4,14,1.8)+dot(3,21,1.8)+dot(8,26,1.8)+dot(15,27,1.8)+dot(22,27,1.8)+dot(29,27,1.8),
  road:turn(shoe,'translate(1 -4) scale(.93 .87)')+fill('M12 20H15L12 30H3ZM18 20H21L30 30H21Z'),
  mobility:fill('M5 14L17 4Q24 0 26 9L14 19Q12 13 5 14Z M16 21L27 11 31 18 20 28H12Q16 26 16 21Z')+
    ring(8,22,5.8,3.1)+dot(8,22,1.7),
  sleep:crescent+fill('M23 5L25 10 30 12 25 14 23 19 21 14 16 12 21 10Z'),
  food:fork+fill('M26 3Q19 6 19 18L24 19V28Q26 31 28 28V5Q28 2 26 3Z')
};
const options={rest:['chair','hammock','mug','bench'],long:['route','road']};
const chosen={rest:'chair',long:'road'};
const names={lift:'Lift',easy:'Easy run',hard:'Hard run',long:'Long run',ride:'Ride',walk:'Walk',mobility:'Mobility',
  rest:'Rest',sleep:'Sleep',food:'Food',chair:'Deck chair',hammock:'Hammock',mug:'Mug',bench:'Bench',road:'Road',route:'Distance'};
function drawing(kind,size,x=0,y=0) {
  return `<g transform="translate(${x} ${y}) scale(${size/32}) translate(-16 -16)" stroke-linecap="round" stroke-linejoin="round">${objects[chosen[kind]||kind]||''}</g>`;
}
function glyph(kind,size=22) {
  return `<svg aria-hidden="true" width="${size}" height="${size}" viewBox="-16 -16 32 32">${drawing(kind,32)}</svg>`;
}
