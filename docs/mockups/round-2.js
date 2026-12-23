/* Fills round 2's page: the walls, the puzzle, opened bricks, the watch moment and the release 1 forms */
const all = (q, r = document) => [...r.querySelectorAll(q)], one = (q, r = document) => r.querySelector(q);
const phoneBar = t => `<div class="sb"><span>${t}</span>${ICON.batt}</div>`;
const hm = m => m < 60 ? m + ' min' : `${Math.floor(m / 60)} h${m % 60 ? ' ' + m % 60 + ' min' : ''}`;
const size = p => [p[1] ? p[1] + ' mi' : '', p[2] ? hm(p[2]) : ''].filter(Boolean).join(', ');

/* ---------- Reading a brick ---------- */
const sample = (p, over, w = 92) => `<svg class="wall" viewBox="0 0 ${w} 54" style="width:${w}px" aria-hidden="true">${over ? `<rect class="bed" width="${w}" height="54"/>` : ''}<g transform="translate(3 3)">${brick(p, w - 6, 48, over, { cut: 14, mortar: p[0] === 'rest' })}</g></svg>`;
one('#states').innerHTML = [
  ['Done', 'Solid', sample(Q(4.75), true)],
  ['Planned', 'An outline', sample(Q(4.75), false)],
  ['Changed', 'A cut corner. The app or you swapped the workout', sample(['easy', 4.5, 50, { was: 1 }], true)],
  ['Rest', 'The mortar between bricks. A rest day fills it', sample(R(), true, 30)],
  ['Not done', 'A dotted joint. No hole, and nothing to make up', sample(['easy', 3.5, 0, { missed: 1 }], true, 30)],
  ['Lift', 'Set blocks, at the corners of a row. Two a week are protected', sample(A(), true)],
].map(([t, s, g]) => `<li><span class="pic">${g}</span><span><b>${t}</b>${s}</span></li>`).join('');

/* ---------- Walls ---------- */
const HIST = at([...PAST, ...GOAL.slice(0, 7)], 11, 3), NOWWALL = at(GOAL, NOW, 3), STEADYNOW = at(STEADY, 11, 3);
const WALLS = {
  goal: { weeks: NOWWALL, o: { left: 38, per: .1, rows: true, pick: 6, cap: raceCap('10K, Sunday, June 27', 32, true), label: 'The wall to the 10K. 16 rows, six laid' } },
  steady: { weeks: STEADYNOW, o: { left: 38, per: .15, rows: true, pick: 11, label: 'The wall with no goal. One outline above this week' } },
  month: { weeks: NOWWALL.slice(3, 8), o: { left: 52, per: .3, rows: true, pick: 6, joint: 3, rest: 12, cut: 16, dates: true, label: 'April, five rows' } },
  history: { weeks: HIST, o: { left: 52, per: .19, min: 30, rest: 11, joint: 3, cut: 12, bricks: true, dates: true, label: 'Twelve weeks, newest first' } },
  half: { weeks: at(HALF, 0, 0), o: { left: 0, per: .078, joint: 2, cap: raceCap('Half marathon', 28, true), line: 16, lineText: 'Race day, June 27', label: 'A safe build-up to the half marathon has 20 rows. The day comes after 16, so four rows don’t fit' } },
  corner: { weeks: NOWWALL, o: { w: 172, rest: 5, per: .078, joint: 1.5, cut: 6, cap: raceCap('10K', 24, true), label: 'Lifts at the corners' } },
  calendar: { weeks: NOWWALL, o: { w: 172, rest: 5, per: .078, joint: 1.5, cut: 6, order: 'day', cap: raceCap('10K', 24, true), label: 'Monday to Sunday' } },
};
const drawWall = (n, k) => { n.innerHTML = wall(WALLS[k].weeks, WALLS[k].o); };
const rowInfo = (k, i) => {
  const w = WALLS[k].weeks.find(q => q.i === i), n = k === 'steady' ? '' : `Row ${i + 1}, `, long = Math.max(...w.s.filter(p => p[0] !== 'race').map(p => p[0] === 'long' || p[3]?.missed ? p[1] * !p[3]?.missed : p[1]));
  const notes = [w.p === 'c' ? 'A lighter week, on purpose.' : '', w.p === 't' ? 'Race week. Short runs and light lifts, then the race.' : '', ...w.s.map((p, day) => p[3]?.was && w.done ? `${DAYS[day]}’s quality run became an easy one.` : p[3]?.missed && w.done ? `${DAYS[day]}’s easy run wasn’t done. The row closed up.` : '')].filter(Boolean).join(' ');
  return `<div class="rowinfo"><b>${n}${w.now ? (n ? 'this week' : 'This week') : `${MONL(w.d)} to ${MONL(addDays(w.d, 6)).replace(LONGM[w.d.split(' ')[0]] + ' ', '')}`}</b><span>${w.p === 't' ? '' : `${mi(miles(w))} mi, longest ${mi(long)}, ${lifts(w) === 1 ? 'one lift' : 'two lifts'}. `}${notes}</span></div>`;
};
all('[data-wall]').forEach(n => {
  const k = n.dataset.wall; drawWall(n, k);
  const info = one('[data-rowinfo]', n.parentElement); if (!info) return;
  info.innerHTML = rowInfo(k, WALLS[k].o.pick);
  const pick = e => { const r = e.target.closest('.wrow'); if (!r) return; const i = +r.dataset.w; WALLS[k].o.pick = i; all('.wrow', n).forEach(x => x.classList.toggle('sel', +x.dataset.w === i)); info.innerHTML = rowInfo(k, i); };
  n.addEventListener('click', pick);
  n.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); pick(e); } });
});
all('[data-zoom]').forEach(n => { n.style.paddingTop = '12px'; n.innerHTML = `<div class="pick3">${['Week', 'Month', 'Wall'].map(t => `<button data-go="#${{ Week: 'week', Month: 'month', Wall: 'goal' }[t]}"${t === n.dataset.zoom ? ' class="on" aria-current="true"' : ''}>${t}</button>`).join('')}</div>`; });
document.addEventListener('click', e => { const b = e.target.closest('[data-go]'); if (b) one(b.dataset.go).scrollIntoView(); });

/* Day one, today, after the race */
const TIMES = [
  [at(asPlanned(GOAL), 0, 0), true, 'Sixteen rows, one a week. Most are a little taller than the last. Every third is low.', 0],
  [NOWWALL, true, 'Six rows laid, and this week’s has started.', 6],
  [at(GOAL, 16, 0), false, 'Sixteen rows laid, and the race on top. The quiet weeks are part of it.', 15],
];
const goalSay = one('[data-goalsay]'), goalWall = one('[data-wall="goal"]');
const setTime = t => { const [w, open, say, pick] = TIMES[t]; Object.assign(WALLS.goal, { weeks: w }); Object.assign(WALLS.goal.o, { pick, cap: raceCap('10K, Sunday, June 27', 32, open) }); drawWall(goalWall, 'goal'); goalSay.textContent = say; one('#goalPhone [data-rowinfo]').innerHTML = rowInfo('goal', pick); all('#goalCtl button').forEach(b => b.setAttribute('aria-pressed', +b.dataset.t === t)); };
one('#goalCtl').addEventListener('click', e => { if (e.target.dataset.t) setTime(+e.target.dataset.t); }); setTime(1);

/* ---------- This week, and the sore day ---------- */
const week7 = NOWWALL[6], sore = at(GOAL, 3, 1)[3], before = { ...sore, s: asPlanned([sore])[0].s };
const COURSES = {
  week: [week7, { above: NOWWALL[7], below: NOWWALL[5], label: 'This week. Monday rest, done. Tuesday quality run, done. Wednesday Lift A, done. Thursday easy run, today. Friday Lift B. Saturday rest. Sunday long run' }],
  before: [before, { h: 96, label: 'Before: Tuesday was a quality run' }], after: [sore, { h: 96, label: 'Now: Tuesday is an easy run of the same length. The other days are the same' }],
};
all('[data-course]').forEach(n => { n.innerHTML = course(...COURSES[n.dataset.course]); });
one('[data-days]').innerHTML = week7.s.map((p, day) => {
  const over = day < week7.done, now = day === week7.done, n = dateOf(week7, day).split(' ')[1], sub = p[0] === 'rest' ? (day ? '' : 'You keep Mondays free') : size(p) + (p[0] === 'lift' ? p[3].n === 'A' ? ', legs' : ', no legs' : '');
  return `<li class="${now ? 'now' : over ? 'over' : ''}"><span class="d">${DAYS[day].slice(0, 3)}<b>${n}</b></span><span class="k">${day || p[0] !== 'rest' ? kindName(p) : 'Day off'}${sub ? `<small>${sub}</small>` : ''}</span><span class="st">${over ? ICON.check + 'Done' : now ? 'Today' : ''}</span></li>`;
}).join('');

/* ---------- The puzzle ---------- */
const bench = one('#bench'), say = one('#say'), where = one('#where'), HARD = ['quality', 'long', 'race'];
const lc = p => p[0] === 'lift' ? kindName(p) : kindName(p).toLowerCase(), the = p => p[0] === 'rest' ? 'rest' : p[0] === 'lift' ? kindName(p) : 'the ' + lc(p), The = p => { const t = the(p); return t[0].toUpperCase() + t.slice(1); };
/* The week rules from recommendation.md that a swap can break. Returns why not, or null */
function rule(week) {
  const legs = p => p[0] === 'lift' && p[3].n === 'A', hard = p => HARD.includes(p[0]), lift = p => p[0] === 'lift';
  for (let d = 0; d < 6; d++) {
    const a = week[d], b = week[d + 1], on = `${The(b)} would be on ${DAYS[d + 1]}, the day after ${the(a)}.`;
    if (legs(a) && hard(b)) return `${on} That lift works your legs, and ${the(b)} needs them fresh.`;
    if (lift(a) && lift(b)) return `${on} Lifts need a day between them.`;
    if (hard(a) && hard(b)) return `${on} Hard runs need a day between them.`;
  }
  let run = 0; for (const p of week) { run = p[0] === 'rest' ? 0 : run + 1; if (run > 6) return 'That would be seven days without rest.'; }
  return null;
}
const swap = (o, a, b) => { const n = [...o]; [n[a], n[b]] = [n[b], n[a]]; return n; };
const START = week7.s.map((p, i) => ({ p, id: i })), LOCKED = week7.done;
let order = [...START], picked = null, drag = null, fitted = false;
const verdict = (from, to) => {
  const a = order[from].p, b = order[to].p;
  if (to < LOCKED) return { ok: false, why: to === 0 ? 'Monday is over.' : `${The(b)} is done. A laid brick stays where it is.` };
  const next = swap(order, from, to), why = rule(next.map(x => x.p));
  if (why) return { ok: false, why };
  const long = next.findIndex(x => x.p[0] === 'long'), beforeLong = next[long - 1]?.p;
  const note = long < 5 ? ' You said weekends suit you better for the long run.' : beforeLong?.[0] === 'lift' ? ' Lift B has no leg work, so it can go the day before the long run.' : '';
  return { ok: true, why: `That fits. ${The(b)} moves to ${DAYS[from]}.${note}`, short: `${The(b)} moves to ${DAYS[from]}`, next };
};
const speak = (t, icon = '') => { say.innerHTML = `${icon ? `<i class="ic2">${ICON[icon]}</i>` : ''}<span>${t}</span>`; };
const HINT = 'Drag a brick to another day, or tap it to see where it fits.';

bench.innerHTML = '<div class="rail" id="rail"></div><div class="lane" id="lane"></div>';
const rail = one('#rail'), lane = one('#lane'), H = 156, REST = 36, GAP = 4, LEAST = 40;
rail.innerHTML = DAYS.map((d, i) => `<span class="${i < LOCKED ? 'over' : i === LOCKED ? 'now' : ''}">${d.slice(0, 3)}</span>`).join('');
let boxes = [];
const place = arr => { const ps = spread(arr.map(x => ({ p: x.p, x0: x })), lane.clientWidth, REST, GAP, LEAST); boxes = ps.map(q => [q.x, q.w]); return ps; };
function draw(arr = order) {
  const ps = place(arr);
  arr.forEach((x, i) => {
    const q = ps[i]; let el = one(`[data-id="${x.id}"]`, lane);
    if (!el) { el = document.createElement('button'); el.className = 'pc'; el.dataset.id = x.id; lane.append(el); }
    if (el._w !== q.w) { el._w = q.w; el.innerHTML = `<svg viewBox="0 0 ${rnd(q.w)} ${H}" aria-hidden="true">${brick(x.p, rnd(q.w), H, i < LOCKED, { cut: 18 })}</svg>`; }
    el.style.width = q.w + 'px'; el.style.setProperty('--x', q.x + 'px');
    el.classList.toggle('fixed', i < LOCKED); el.classList.toggle('sel', picked === x.id);
    el.setAttribute('aria-label', `${kindName(x.p)}, ${DAYS[i]}${i < LOCKED ? ', done' : ''}`); el.setAttribute('aria-pressed', picked === x.id);
    const s = rail.children[i]; s.style.left = q.x + q.w / 2 + 'px';
  });
  const moved = order.some((x, i) => x.id !== i);
  one('[data-p="back"]').disabled = !moved;
}
function list() {
  if (picked === null) { where.innerHTML = `<h4>The rules</h4><ul class="plain"><li>A day between lifts.</li><li>No leg lifting the day before a quality or long run.</li><li>A day between hard runs.</li><li>No lift on the long run day.</li></ul>`; return; }
  const i = order.findIndex(x => x.id === picked), p = order[i].p;
  where.innerHTML = `<h4>${kindName(p)}, ${DAYS[i]}</h4><p class="sub">${p[0] === 'rest' ? 'Move your rest day to' : `${size(p)}. Move it to`}</p><ul class="spots">${order.map((_, d) => d).filter(d => d >= LOCKED && d !== i).map(d => { const v = verdict(i, d); return `<li>${v.ok ? `<button data-to="${d}"><i class="ic2">${ICON.check}</i><span class="k"><b>${DAYS[d]}</b><small>${v.short}</small></span>${ICON.chev}</button>` : `<div><i class="ic2">${ICON.lock}</i><span class="k dim"><b>${DAYS[d]}</b><small>${v.why}</small></span></div>`}</li>`; }).join('')}</ul>`;
}
function move(from, to) { const v = verdict(from, to); speak(v.why, v.ok ? 'check' : 'lock'); if (v.ok) { order = v.next; fitted = true; } draw(); list(); return v.ok; }
const idx = el => order.findIndex(x => x.id === +el.dataset.id);
lane.addEventListener('pointerdown', e => {
  const el = e.target.closest('.pc'); if (!el || e.button) return;
  const i = idx(el); if (i < LOCKED) return;
  drag = { el, from: i, to: i, x: e.clientX, y: e.clientY, live: false }; el.setPointerCapture(e.pointerId);
});
lane.addEventListener('pointermove', e => {
  if (!drag) return; const dx = e.clientX - drag.x, dy = e.clientY - drag.y;
  if (!drag.live) { if (Math.hypot(dx, dy) < 6) return; drag.live = true; picked = order[drag.from].id; draw(); list(); drag.base = boxes; drag.el.classList.add('up'); lane.classList.add('open'); }
  drag.el.style.transform = `translate(${drag.base[drag.from][0] + dx}px, ${Math.max(-70, Math.min(40, dy)) - 26}px) scale(1.05)`;
  const px = e.clientX - lane.getBoundingClientRect().left; let to = drag.base.findIndex(([x, w]) => px < x + w + GAP / 2); if (to < 0) to = 6;
  if (to === drag.to) return; drag.to = to;
  all('.pc', lane).forEach(n => n.classList.remove('shut'));
  if (to === drag.from) { draw(); speak(HINT); return; }
  const v = verdict(drag.from, to);
  if (v.ok) draw(v.next); else { draw(); one(`[data-id="${order[to].id}"]`, lane).classList.add('shut'); }
  speak(v.why, v.ok ? 'check' : 'lock');
});
const drop = e => {
  if (!drag) return; const { el, from, to, live } = drag; drag = null; el.classList.remove('up'); lane.classList.remove('open'); el.style.transform = '';
  all('.pc', lane).forEach(n => n.classList.remove('shut'));
  if (live) { el._dragged = true; setTimeout(() => { el._dragged = false; }, 0); if (to !== from && e.type !== 'pointercancel') { move(from, to); picked = null; draw(); list(); } else { picked = null; draw(); list(); speak(HINT); } }
};
lane.addEventListener('pointerup', drop); lane.addEventListener('pointercancel', drop);
lane.addEventListener('click', e => {
  const el = e.target.closest('.pc'); if (!el || el._dragged) return; const i = idx(el);
  if (i < LOCKED) { speak(verdict(LOCKED, i).why, 'lock'); return; }
  picked = picked === order[i].id ? null : order[i].id; speak(picked === null ? HINT : `${kindName(order[i].p)}: pick a day below, or drag it.`); draw(); list();
});
where.addEventListener('click', e => { const b = e.target.closest('[data-to]'); if (!b) return; const from = order.findIndex(x => x.id === picked), id = picked; if (move(from, +b.dataset.to)) { one(`[data-id="${id}"]`, lane).focus({ preventScroll: true }); picked = null; draw(); list(); } });
one('#puzzle').addEventListener('click', e => { const a = e.target.closest('[data-p]')?.dataset.p; if (a === 'back') { order = [...START]; picked = null; draw(); list(); speak('Back to the app’s own plan.', 'undo'); } if (a === 'save') { picked = null; draw(); list(); speak(order.some((x, i) => x.id !== i) ? 'Saved. Today’s screen and your watch follow this order.' : 'Nothing changed.', 'check'); } });
new ResizeObserver(() => { if (drag) return; bench.classList.add('still'); draw(); requestAnimationFrame(() => requestAnimationFrame(() => bench.classList.remove('still'))); }).observe(lane);
speak(HINT); draw(); list();

/* ---------- Opened bricks ---------- */
const span = (seed, a, b) => a + (seed * 37 % (b - a + 1));
function opened(w, day, close) {
  const p = w.s[day], d = dateOf(w, day), k = p[0], kn = KNEE[d], when = `${DAYS[day]}, ${MONL(d)}`, x = close ? `<button class="ic" data-x aria-label="Close">${ICON.close}</button>` : `<span class="ic">${ICON.close}</span>`, seed = w.n * 7 + day;
  if (p[3]?.missed) return `${close ? '' : phoneBar('8:03')}<div class="bar">${x}<span></span><span></span></div><div class="pad"><p class="dim" style="margin-top:4px;font-weight:600">${when}</p><h3 style="margin-top:8px">Easy run, not done</h3><p class="lead" style="margin-top:12px">Nothing moved, and nothing is owed. The row closed up around it.</p><ul class="rows" style="margin-top:14px"><li><span class="k">Planned</span><span class="v">${p[1]} mi, ${p[3].missed} min</span></li><li><span class="k">The week after<small>It starts from the larger of your last two weeks, so one quiet week doesn’t set you back</small></span><span class="v">As planned</span></li></ul><button class="wrong" style="margin-top:8px">I did it, but it isn’t here${ICON.chev}</button></div><div style="height:26px"></div>`;
  const lift = k === 'lift', secs = String(span(seed, 4, 55)).padStart(2, '0'), min = p[2] > 60 ? `${Math.floor(p[2] / 60)}:${String(p[2] % 60).padStart(2, '0')}:${secs}` : `${p[2]}:${secs}`;
  const log = lift ? (p[3].n === 'A' ? LOG_A : LOG_B)[w.d] : null;
  const rows = lift ? EX[p[3].n].slice(0, log.length).map((n, i) => `<li><span class="k">${n}</span><span class="v num">${log[i]}</span></li>`).join('')
    : `<li><span class="k">Time</span><span class="v num">${min}</span></li><li><span class="k">Average heart rate</span><span class="v">${k === 'quality' ? span(seed, 154, 161) : span(seed, 138, 147)} bpm</span></li>${kn ? `<li><span class="k">Left knee<small>${kn[1]} of 10 the next morning</small></span><span class="v">${kn[0]} of 10</span></li>` : ''}`;
  const hard = k === 'quality' ? (p[2] < 36 ? '4 × 2 min hard' : '6 × 2 min hard') : '';
  const what = lift ? `${log.reduce((a, s) => a + s.split(',').length, 0)} sets, ${p[2]} min` : `${p[1]} mi${hard ? '<br>' + hard : ''}`;
  const plan = p[3]?.was ? `<h4>What changed</h4><p>It was going to be a quality run. The knee was at 3 on Sunday’s run, so the hard parts waited.</p>` : '';
  const shape = lift ? `<svg viewBox="0 0 390 150" preserveAspectRatio="none" fill="var(--s)" aria-hidden="true"><path d="${inlay(p, 390, 176, true)}" transform="translate(0 -26)"/></svg>` : `<svg viewBox="0 0 390 150" preserveAspectRatio="none" fill="var(--s)" aria-hidden="true"><path d="${inlay(p, 390, 150, true)}"/></svg>`;
  return `<div class="field open" data-kind="${k}">${close ? '' : phoneBar('8:02')}<div class="bar">${x}<span></span><span></span></div><div class="txt"><div class="date">${when}</div><h3>${kindName(p)}</h3><div class="what">${what}</div></div><div class="shape">${shape}</div></div><div class="pad"><ul class="rows" style="margin-top:10px">${rows}</ul>${lift ? '<p class="sub" style="margin-top:6px">Weights in pounds. Warm-ups left out.</p>' : ''}${plan}<button class="btn quiet" style="margin-top:18px">${lift ? 'Edit this lift' : 'Add a note'}</button></div><div style="height:26px"></div>`;
}
const weekSheet = w => `<div class="grab"></div><div class="bar" style="padding:0"><h3 style="font-size:25px">${w.now ? 'This week' : MONL(w.d) + ' to ' + MONL(addDays(w.d, 6)).replace(LONGM[w.d.split(' ')[0]] + ' ', '')}</h3><button class="ic" data-x aria-label="Close">${ICON.close}</button></div><p class="sub" style="margin-top:4px">${mi(miles({ ...w, s: w.s.slice(0, w.done) }))} mi, ${lifts({ s: w.s.slice(0, w.done) }) === 1 ? 'one lift' : 'two lifts'}</p><ul class="days">${w.s.map((p, day) => { const over = day < w.done, gone = p[3]?.missed; return `<li class="${over ? 'over' : ''}"><span class="d">${DAYS[day].slice(0, 3)}<b>${dateOf(w, day).split(' ')[1]}</b></span>${over && (p[2] || gone) ? `<button class="k" data-w="${w.i}" data-day="${day}">${kindName(p)}<small>${gone ? p[1] + ' mi planned' : size(p)}</small></button>` : `<span class="k">${kindName(p)}${p[2] ? `<small>${size(p)}</small>` : ''}</span>`}<span class="st">${gone ? 'Not done' : p[3]?.was ? 'Changed' : over ? ICON.check + 'Done' : 'Planned'}</span></li>`; }).join('')}</ul>`;
all('[data-open]').forEach(n => { const [d, day] = n.dataset.open.split(','); n.innerHTML = opened(HIST.find(w => w.d === d), +day); });

/* A brick grows from its place in the wall into the opened workout */
const hp = one('#historyPhone'), calmNow = () => document.documentElement.dataset.calm === '1' || matchMedia('(prefers-reduced-motion: reduce)').matches;
let layer = null, cameFrom = null;
function shut() { if (!layer) return; const l = layer; layer = null; hp.classList.remove('covered'); l.remove(); cameFrom?.focus({ preventScroll: true }); }
function show(html, cls, from) {
  const back = cameFrom; if (layer) { layer.remove(); layer = null; } cameFrom = from ?? back;
  layer = document.createElement('div'); layer.className = 'layer ' + cls; layer.innerHTML = html; layer.setAttribute('role', 'dialog'); layer.setAttribute('aria-label', 'Workout'); hp.append(layer); hp.classList.add('covered');
  if (from && cls === 'full' && !calmNow()) { const a = from.getBoundingClientRect(), b = hp.getBoundingClientRect(); layer.animate([{ clipPath: `inset(${a.top - b.top}px ${b.right - a.right}px ${b.bottom - a.bottom}px ${a.left - b.left}px)` }, { clipPath: 'inset(0px 0px 0px 0px)' }], { duration: 320, easing: 'cubic-bezier(.2,.9,.2,1)' }); }
  hp.scrollIntoView({ block: 'nearest' }); one('[data-x]', layer)?.focus({ preventScroll: true });
}
const tapWall = e => {
  if (e.target.closest('[data-x]') || e.target.classList.contains('layer')) return shut();
  const b = e.target.closest('.tap, .days button'); if (b) return show(opened(HIST[+b.dataset.w], +b.dataset.day, true), 'full', b.classList.contains('tap') ? b : undefined);
  const d = e.target.closest('[data-week]'); if (d) show(`<div class="sheet">${weekSheet(HIST[+d.dataset.week])}</div>`, 'low', d);
};
hp.addEventListener('click', tapWall);
hp.addEventListener('keydown', e => { if (e.key === 'Escape') shut(); if ((e.key === 'Enter' || e.key === ' ') && e.target.closest('g')) { e.preventDefault(); tapWall(e); } });

/* ---------- The watch ---------- */
const wrist = (done, landing, h = 46) => { const W = 208, ps = spread(week7.s.map((p, day) => ({ p, day })), W, 9, 2); return `<svg class="wall wk" viewBox="0 0 ${W} ${h}" aria-hidden="true">${ps.map(q => { const over = q.day < done, land = q.day === landing; return `<g transform="translate(${rnd(q.x)} 0)">${over && !land ? `<rect class="bed" x="-2" y="0" width="${rnd(q.w + 4)}" height="${h}"/>` : ''}${brick(q.p, rnd(q.w), h, over && !land, { mortar: true })}${land ? `<g class="landing">${brick(q.p, rnd(q.w), h, true)}</g>` : ''}</g>`; }).join('')}</svg>`; };
const LAID = {
  run: ['quality', () => wst('', '7:26') + `<div class="body"><div class="t" style="font-size:21px;white-space:nowrap">Quality run done</div><div style="margin-top:5px;font-size:15px">4.75 mi in 49:50.<br>All six hard parts finished.</div><div class="crs" style="margin-top:12px">${wrist(2, 1, 50)}</div><button class="go" tabindex="-1">Check the knee</button></div>`],
  lift: ['lift', () => wst('', '10:46') + `<div class="body" style="inset:32px 12px 8px"><div class="t" style="font-size:22px">Lift A done</div><div style="font-size:14px;margin-top:1px">12 of 12 sets, 42 min</div><div class="crs" style="margin-top:7px">${wrist(3, 2, 38)}</div><div class="kc" style="margin-top:4px;font-size:13.5px">Next time</div><ul class="nx" style="margin-top:0;gap:0">${[['Front squat', 210], ['Bench', 170], ['Cable row', '105, +1 rep'], ['Calf raise', 110]].map(([a, b]) => `<li style="font-size:13.5px;line-height:1.16"><span>${a}</span><b>${b}</b></li>`).join('')}</ul><button class="go" tabindex="-1" style="min-height:36px;font-size:17px">Done</button></div>`],
  rest: ['rest', () => wst('Today', '7:15') + `<div class="body"><div class="t" style="font-size:34px;margin-top:4px">Rest</div><div class="crs" style="margin-top:9px">${wrist(6)}</div><div style="margin-top:9px;font-size:15.5px">Four days in a row, and your long run is tomorrow.</div><div class="g" style="margin-top:auto;padding:0 8px 16px;display:flex;gap:9px;align-items:center">${glyph('long', '#7fb1f5')}<span>Sun: 7.25 mi easy</span></div></div>`],
};
const laidFrame = k => { const [kind, f] = LAID[k]; return `<div class="watch"><div class="ws" data-kind="${kind}">${f()}</div><i class="crown"></i><i class="side"></i></div>${k === 'rest' ? '' : '<div class="ctl"><button data-again>Lay it again</button></div>'}`; };
all('[data-laid]').forEach(n => {
  const play = () => { n.classList.remove('play'); void n.offsetWidth; n.classList.add('play'); };
  n.innerHTML = laidFrame(n.dataset.laid); n.addEventListener('click', e => { if (e.target.closest('[data-again], .watch')) play(); });
  new IntersectionObserver((es, o) => es.forEach(e => { if (e.isIntersecting) { play(); o.disconnect(); } }), { threshold: .7 }).observe(n);
});
one('#calm').addEventListener('click', e => { const on = document.documentElement.dataset.calm !== '1'; document.documentElement.dataset.calm = on ? '1' : '0'; e.target.setAttribute('aria-pressed', on); all('[data-again]').forEach(b => b.click()); });

/* ---------- Tried and dropped ---------- */
const eight = at(GOAL.slice(0, 8), 8, 0), T = { w: 240, per: .1, rest: 7 };
const grow = (step, n = 14) => { let w = 13.5, l = 6; return at(Array.from({ length: n }, (_, i) => { let a, b; if ((i + 1) % 3) { w *= step; l *= step; a = w; b = l; } else { a = w * .75; b = l * .7; } const q = (a - b) * .5; return { d: addDays('Mar 8', i * 7), s: [R(), Q(q), A(), E(a - b - q), B(), R(), L(b)] }; }), 0, 0); };
one('#tries').innerHTML = [
  ['The shapes on their own', 'Uneven tops leave gaps, so nothing rests on anything. It reads as a skyline. A brick needs its whole rectangle, with the shape inside.', wall(eight, { ...T, raw: true, per: .11 })],
  ['Every minute the same width', 'Rows end in different places. A light week looks broken off, though nothing went wrong.', wall(eight, { ...T, ragged: true })],
  ['A hole where a run was missed', 'Honest, but it looks like damage, and it would stay for good. Now the row closes and is lower. The day keeps a dotted joint.', wall(eight, { ...T, hole: true })],
  ['Steeper rows for a tight date', `To fit the half into 16 weeks, rows would have to grow 6.5% a week instead of 5%. Side by side you can’t see it. Four rows that don’t fit, you can.`, `<div class="two">${[1.05, 1.065].map(s => `<div>${wall(grow(s), { w: 112, per: .055, rest: 4, joint: 1.5, min: 6 })}<span class="cap2">${s === 1.05 ? '5%, safe' : '6.5%, too fast'}</span></div>`).join('')}</div>`],
].map(([t, s, g]) => `<figure><div class="try">${g}</div><figcaption>${t} <span>${s}</span></figcaption></figure>`).join('');

/* ---------- Release 1 ---------- */
all('[data-blocks]').forEach(n => { n.innerHTML = `<svg viewBox="0 0 390 150" preserveAspectRatio="none" fill="var(--s)" aria-hidden="true"><path d="${inlay(['lift', 0, 40, { n: 'A' }], 390, 176)}" transform="translate(0 -26)"/></svg>`; });
all('[data-seg]').forEach(n => n.addEventListener('click', e => { const b = e.target.closest('button'); if (b) all('button', n).forEach(x => { x.classList.toggle('on', x === b); x.setAttribute('aria-pressed', x === b); }); }));
all('.checks [role=checkbox]').forEach(b => b.addEventListener('click', () => b.setAttribute('aria-checked', b.getAttribute('aria-checked') !== 'true')));
all('.sw').forEach(b => b.addEventListener('click', () => { const on = b.getAttribute('aria-checked') !== 'true'; b.setAttribute('aria-checked', on); if (b.dataset.say) { const [id, a, c] = b.dataset.say.split('|'); one('#' + id).textContent = on ? a : c; } }));

const line = (k, t, s, a, v = '') => `<li><button data-c="${a}">${k === 'more' ? ICON.more.replace('<svg', '<svg class="glyph"') : glyph(k)}<span class="k">${t}<small>${s}</small></span>${v}</button></li>`;
const CHANGE = {
  main: () => `<div class="grab"></div><h3>Change today</h3><ul class="rows act" style="margin-top:8px">${line('easy', 'Easier: a shorter run', '2.5 mi, about 27 min', 'short')}${line('lift', 'Light lift instead', '40 min, a third fewer sets', 'lift')}${line('rest', 'Walk instead', 'As long as you like', 'walk')}${line('more', 'Something else', 'Any other workout', 'other', ICON.chev)}${line('rest', 'Not today', 'Rest', 'rest')}</ul>`,
  other: () => `<div class="grab"></div><div class="bar" style="padding:0"><button class="ic" data-c="main" aria-label="Back">${ICON.back}</button><span></span><span style="width:44px"></span></div><h3 style="margin-top:6px">Something else</h3><h4 style="margin-top:16px">Harder than today’s pick</h4><ul class="rows act">${line('quality', 'Quality run', '6 × 2 min hard, 42 min', 'hard')}${line('long', 'Long run', 'Up to 6.25 mi', 'hardL')}${line('lift', 'Lift, as usual', '40 min', 'hardA')}</ul>`,
  done: (k, t, s) => `<div class="grab"></div><div class="big2" data-kind="${k}">${glyph(k)}</div><h3 style="margin-top:14px">${t}</h3><p class="lead" style="margin-top:10px;font-weight:500">${s}</p><div class="two" style="margin-top:20px"><button class="btn quiet" data-c="main">Undo</button><button class="btn" data-c="main">Done</button></div>`,
  ask: (t, b, a) => `<div class="grab"></div><h3>${t}</h3><p class="lead" style="margin-top:10px;font-weight:500">Recovery is low and you slept under 6 hours. That’s why today is easy.</p><button class="btn" style="margin-top:20px" data-c="main">Keep the easy run</button><button class="btn quiet" style="margin-top:10px" data-c="${a}">${b}</button><p class="sub" style="text-align:center;margin-top:12px">You won’t be asked again today.</p>`,
};
const PICKED = {
  short: ['easy', 'Easy run, 2.5 mi', 'The rest of the week stays as it was. Quality is tomorrow.'], lift: ['lift', 'Light lift', 'About 10% lighter, a third fewer sets, nothing harder than 6 of 10. The easy run moves to tomorrow and quality to Thursday.'],
  walk: ['rest', 'Walk', 'Quality is still tomorrow.'], rest: ['rest', 'Rest', 'Quality is still tomorrow.'], yesQ: ['quality', 'Quality run', 'The week goes back to how it was planned. Tomorrow is a lift.'], yesL: ['long', 'Long run, 6.25 mi', 'Tomorrow is easy and quality moves to Thursday. No long run on Sunday.'], yesA: ['lift', 'Lift, as usual', 'The easy run moves to tomorrow and quality to Thursday.'],
};
const cs = one('#changeSheet'), step = a => { cs.innerHTML = a === 'main' || a === 'other' ? CHANGE[a]() : a === 'hard' ? CHANGE.ask('A hard run today?', 'Do the quality run', 'yesQ') : a === 'hardL' ? CHANGE.ask('A long run today?', 'Do the long run', 'yesL') : a === 'hardA' ? CHANGE.ask('A full lift today?', 'Do the lift', 'yesA') : CHANGE.done(...PICKED[a]); };
cs.addEventListener('click', e => { const b = e.target.closest('[data-c]'); if (b) step(b.dataset.c); }); step('main');

const LIM = {
  ok: () => '<p class="sub" style="margin-top:12px">Running comes back in steps all the same. It starts easy, as a sore spot being watched.</p>',
  limits: () => `<h4>Their limits</h4><p class="sub">Fill in what they told you. Theirs win over the app’s.</p><ul class="rows">${[['Longest run', '3 mi'], ['Runs a week', 'Not said'], ['Most pain on a run<small>5 is the highest the app takes</small>', '3 of 10'], ['Until', 'April 15']].map(([a, b]) => `<li><span class="k">${a}</span><span class="v${b === 'Not said' ? ' dim' : ''}">${b}</span>${ICON.chev}</li>`).join('')}${[['No hard runs', true], ['No hills', true]].map(([a, on]) => `<li><span class="k">${a}</span><button class="sw" role="switch" aria-checked="${on}" aria-label="${a}"></button></li>`).join('')}<li><span class="k">Exercises to skip</span><span class="v dim">None</span>${ICON.chev}</li></ul>`,
  no: () => `<ul class="rows" style="margin-top:8px"><li><span class="k">Until<small>Without a date, until you record another visit</small></span><span class="v dim">No date</span>${ICON.chev}</li></ul>`,
};
const lim = one('#limits'), setRes = v => { lim.innerHTML = LIM[v](); all('#result button').forEach(b => { b.classList.toggle('on', b.dataset.v === v); b.setAttribute('aria-pressed', b.dataset.v === v); }); all('.sw', lim).forEach(b => b.addEventListener('click', () => b.setAttribute('aria-checked', b.getAttribute('aria-checked') !== 'true'))); };
one('#result').addEventListener('click', e => { const b = e.target.closest('[data-v]'); if (b) setRes(b.dataset.v); }); setRes('limits');
