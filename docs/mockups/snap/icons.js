'use strict';

// Hand-drawn pictograms on a shared 32-unit grid. All ink uses currentColor,
// including the negative spaces cut through the soles and handles.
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
