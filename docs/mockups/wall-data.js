/* The weeks behind the wall. Invented, and the same story as data.js: a 10K on June 27.
   "Now" is Thursday, April 22, in week 7 of 16.
   A session is [kind, miles, minutes, extra]. Lifts have no miles. A row always has seven pieces, Monday first. */
const MON = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep'];
const addDays = (s, n) => { const [m, d] = s.split(' '), t = new Date(Date.UTC(2027, MON.indexOf(m), +d + n)); return MON[t.getUTCMonth()] + ' ' + t.getUTCDate(); };
const DAYS = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

const R = () => ['rest', 0, 0], Q = (mi, min) => ['quality', mi, min ?? Math.round(mi * 10.5)], E = (mi, min) => ['easy', mi, min ?? Math.round(mi * 11)];
const L = (mi, min) => ['long', mi, min ?? Math.round(mi * 11.2)], A = (min = 42) => ['lift', 0, min, { n: 'A' }], B = (min = 30) => ['lift', 0, min, { n: 'B' }];

/* Weeks already run. `done` is how many days are over. `plan` is the planned time, where less was done */
const PAST = [
  { d: 'Feb 1', s: [R(), E(2.25, 25), B(32), E(2.25, 25), R(), R(), L(4.5, 51)] },
  { d: 'Feb 8', s: [R(), E(3.25, 36), A(43), E(3.75, 41), B(31), R(), L(5.25, 59)] },
  { d: 'Feb 15', s: [R(), Q(3.75, 40), A(33), E(3.5, 38), R(), R(), L(5.75, 65)] },
  { d: 'Feb 22', s: [R(), E(3, 33), R(), E(3, 33), B(31), R(), L(5.75, 65)] },
  { d: 'Mar 1', s: [R(), Q(4, 42), A(44), E(3.5, 38), B(33), R(), L(6, 68)] },
];
const GOAL = [
  { d: 'Mar 8', p: 'b', s: [R(), Q(4, 42), A(), E(3.75), B(), R(), L(6.25)] },
  { d: 'Mar 15', p: 'b', s: [R(), E(3.75), Q(4.25), A(), R(), B(), L(6.5)] },
  { d: 'Mar 22', p: 'c', s: [R(), Q(3), A(), ['easy', 3.5, 0, { missed: 38 }], B(), R(), L(4.5)] },
  { d: 'Mar 29', p: 'b', s: [R(), ['easy', 4.5, 50, { was: ['quality', 4.5, 47] }], A(), E(4), B(), R(), L(6.75)] },
  { d: 'Apr 5', p: 'b', s: [R(), Q(4.5), A(), E(4.5), B(), R(), L(7)] },
  { d: 'Apr 12', p: 'c', s: [R(), Q(3.25), A(), E(4), B(), R(), L(4.75)] },
  { d: 'Apr 19', p: 'b', s: [R(), Q(4.75), A(), E(5), B(), R(), L(7.25)] },
  { d: 'Apr 26', p: 'b', s: [R(), Q(5), A(), E(5.25), B(), R(), L(7.5)] },
  { d: 'May 3', p: 'c', s: [R(), Q(3.5), A(), E(4.5), B(), R(), L(5.25)] },
  { d: 'May 10', p: 'b', s: [R(), Q(5), A(), E(6), B(), R(), L(7.75)] },
  { d: 'May 17', p: 'b', s: [R(), Q(5.25), A(), E(6.25), B(), R(), L(8)] },
  { d: 'May 24', p: 'c', s: [R(), Q(3.75), A(), E(5.5), B(), R(), L(5.5)] },
  { d: 'May 31', p: 'b', s: [R(), Q(5.5), A(), E(6.75), B(), R(), L(8.25)] },
  { d: 'Jun 7', p: 'b', s: [R(), Q(5.5), A(), E(7.5), B(), R(), L(8.5)] },
  { d: 'Jun 14', p: 'b', s: [R(), Q(5.5), A(), E(7.75), B(), R(), L(8.5)] },
  { d: 'Jun 21', p: 't', s: [R(), Q(3), A(28), E(3.75), B(20), R(), ['race', 6.2, 58]] },
];
const NOW = 6; // week 7 of 16

/* What an open plan looks like as of a given moment: weeks before `now` are done, this week up to `days` */
const weekNo = d => { const [m, n] = d.split(' '); return Math.round((Date.UTC(2027, MON.indexOf(m), +n) - Date.UTC(2027, 1, 1)) / 6048e5); };
const at = (weeks, now, days) => weeks.map((w, i) => ({ ...w, i, n: weekNo(w.d), done: i < now ? 7 : i === now ? days : 0, now: i === now }));
/* On day one nothing has changed or been missed yet, so the outline shows the plan as first made */
const asPlanned = weeks => weeks.map((w, i) => ({ ...w, s: w.s.map(p => p[3]?.missed ? E(p[1]) : p[3]?.was ? p[3].was : p) }));

/* The half marathon on the same day. Steps from recommendation.md: 5% a week while the knee is managed, every
   third week lighter, two taper weeks. 18 build rows reach the least a target time needs (11.2 mi), 14 reach 9.8 */
const HALF = (() => {
  const out = []; let w = 13.5, l = 6;
  for (let i = 1; i <= 18; i++) {
    let a, b, p = 'b';
    if (i % 3 === 0 && i < 18) { a = w * .75; b = l * .7; p = 'c'; } else { w *= 1.05; l = Math.min(l * 1.05, .6 * w); a = w; b = l; }
    out.push([a, b, p]);
  }
  out.push([w * .7, l * .7, 't'], [w * .45, l * .45, 't']);
  return out.map(([a, b, p], i) => { const q = p === 'b' ? Math.min(5.5, a * .28) : 3.25, e = Math.max(2, a - b - q); return { d: addDays('Mar 8', i * 7), p, s: [R(), Q(q), A(p === 't' ? 28 : 42), E(e), B(p === 't' ? 20 : 30), R(), i === 19 ? ['race', 13.1, 130] : L(b)] }; });
})();

/* No goal: running held at 90 to 100% of the usual week, one light quality run, one long run, two lifts */
const STEADY = [...PAST, ...[[3, 3.5, 6], [3, 3.25, 6], [3, 3.5, 5.75], [3, 3.5, 6], [3, 3.25, 6], [3, 3.5, 6], [3, 3.5, 6]].map(([q, e, l], i) => ({ d: addDays('Mar 8', i * 7), s: [R(), Q(q, 33), A(), E(e), B(), R(), L(l)] })), { d: 'Apr 26', s: [R(), Q(3, 33), A(), E(3.25), B(), R(), L(6)] }];

/* Lifts as logged, by the Monday of their week: exercise, weight and reps */
const LOG_A = {
  'Feb 8': ['180 × 4, 160 × 8, 8', '140 × 5, 5, 5', '100 × 8, 8, 8', '80 × 12, 12, 12'], 'Feb 15': ['160 × 5, 8', '130 × 5, 5', '90 × 8, 8', '75 × 12, 12'],
  'Mar 1': ['180 × 5, 160 × 8, 8', '145 × 5, 5, 4', '100 × 9, 9, 8', '85 × 12, 12, 12'], 'Mar 8': ['185 × 5, 165 × 8, 8', '145 × 5, 5, 5', '100 × 10, 10, 9', '90 × 12, 12, 12'],
  'Mar 15': ['190 × 5, 170 × 8, 8', '150 × 5, 5, 5', '100 × 11, 11, 10', '95 × 12, 12, 11'], 'Mar 22': ['195 × 4, 175 × 8, 8', '155 × 5, 5, 4', '100 × 12, 11, 11', '95 × 12, 12, 12'],
  'Mar 29': ['195 × 5, 175 × 8, 8', '155 × 5, 5, 5', '100 × 12, 12, 12', '100 × 12, 12, 11'], 'Apr 5': ['200 × 5, 180 × 8, 8', '160 × 5, 5, 4', '105 × 9, 9, 8', '100 × 12, 12, 12'],
  'Apr 12': ['205 × 4, 185 × 8, 8', '160 × 5, 5, 5', '105 × 10, 10, 10', '105 × 12, 12, 11'], 'Apr 19': ['205 × 5, 185 × 8, 8', '165 × 5, 5, 5', '105 × 11, 11, 11', '105 × 12, 12, 12'],
};
const LOG_B = {
  'Feb 1': ['105 × 10, 10, 10', '95 × 12, 12, 12', '20 × 12, 12, 12'], 'Feb 8': ['105 × 10, 10, 10', '100 × 8, 8, 8', '25 × 8, 8, 8'], 'Feb 22': ['110 × 10, 10, 9', '100 × 9, 8, 8', '25 × 9, 9'],
  'Mar 1': ['110 × 10, 10, 10', '100 × 9, 9, 8', '25 × 10, 9, 9'], 'Mar 8': ['115 × 10, 10, 9', '100 × 10, 10, 10', '25 × 10, 10, 9'], 'Mar 15': ['115 × 10, 10, 10', '100 × 11, 11, 11', '25 × 11, 10, 10'],
  'Mar 22': ['120 × 10, 9, 9', '100 × 12, 12, 11', '25 × 11, 11, 10'], 'Mar 29': ['120 × 10, 10, 10', '105 × 8, 8, 8', '25 × 11, 11, 11'], 'Apr 5': ['125 × 10, 9, 8', '105 × 9, 9, 9', '25 × 12, 11, 11'], 'Apr 12': ['125 × 10, 10, 10', '105 × 10, 10, 10', '25 × 12, 12, 11'],
};
const EX = { A: ['Front squat', 'Bench', 'Cable row', 'Calf raise'], B: ['Bench', 'Cable row', 'Curl'] };
/* Left knee at its worst on each run since March 9, and the next morning */
const KNEE = Object.fromEntries([...DATA.knee, ['Mar 9', 2, 1], ['Mar 11', 1, 1], ['Mar 14', 2, 1], ['Mar 16', 1, 1], ['Mar 17', 2, 1], ['Mar 21', 2, 1], ['Mar 23', 2, 1], ['Mar 28', 3, 2], ['Mar 30', 1, 1], ['Apr 1', 1, 1], ['Apr 4', 2, 1], ['Apr 6', 1, 1], ['Apr 8', 1, 0], ['Apr 11', 2, 1], ['Apr 13', 1, 1], ['Apr 15', 1, 0], ['Apr 18', 1, 1], ['Apr 20', 2, 1]].map(([d, a, b]) => [d, [a, b]]));
