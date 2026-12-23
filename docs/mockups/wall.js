/* The wall. One row is a week, one brick is a workout.
   A brick is always a full rectangle, so rows close up. The workout's own shape is drawn inside it, the same way
   Today draws it on its color field. Width is the workout's share of the week's minutes, height is the week's
   minutes, so the area of a brick is its time. */
const rnd = n => Math.round(n * 10) / 10;
const kindName = p => p[0] === 'lift' ? 'Lift ' + p[3].n : NAME[p[0]];
const pieceState = (p, over) => p[3]?.missed ? 'missed' : p[3]?.was ? 'changed' : over ? 'done' : 'plan';

/* The shape inside a brick. `real` draws true steps and sets, otherwise a small fixed drawing */
function inlay(p, w, h, real, fill = .82) {
  const [k, , min] = p, H = h * fill, top = e => rnd(h - H * e / 8);
  if (k === 'rest') return `M0 ${h}V${rnd(h - Math.max(2, h * .09))}H${w}V${h}z`;
  if (k === 'easy') return `M0 ${h}V${top(3)}H${w}V${h}z`;
  if (k === 'long') return `M0 ${h}V${top(4)}H${w}V${h}z`;
  if (k === 'race') return `M0 ${h}V${top(8)}H${w}V${h}z`;
  if (k === 'quality') {
    const n = min < 36 ? 4 : min > 54 ? 5 : 6, on = n === 5 ? 4 : 2;
    const u = real ? w / min : w * .6 / (n * 2 - 1), a = real ? u * on : u, b = real ? u * 2 : u, side = (w - n * a - (n - 1) * b) / 2;
    let x = side, d = `M0 ${h}V${top(3)}H${rnd(x)}`;
    for (let i = 0; i < n; i++) { d += `V${top(8)}H${rnd(x + a)}V${top(3)}`; x += a + b; if (i < n - 1) d += `H${rnd(x)}`; }
    return d + `H${w}V${h}z`;
  }
  /* Lift: one block per work set close up. In a brick, A has one heavy block and two lighter, B three equal ones */
  const sets = real ? DATA['lift' + p[3].n].map(ex => ex.filter(s => s[0] !== 'wu')) : [p[3].n === 'A' ? [[0, 1], [0, .78], [0, .78]] : [[0, 1], [0, 1], [0, 1]]];
  const pad = real || w > 200 ? w * .056 : Math.min(7, w * .1), gap = real ? 3 : Math.max(2, w * .05), between = real ? 13 : 0, n = sets.flat().length;
  const bw = (w - pad * 2 - gap * (n - sets.length) - between * (sets.length - 1)) / n;
  let x = pad, d = '';
  for (const ex of sets) { const max = Math.max(...ex.map(s => s[1])); for (const s of ex) { d += `M${rnd(x)} ${h}V${rnd(h - H * (p[3].n === 'A' || real ? .92 : .74) * Math.pow(s[1] / max, 1.7))}H${rnd(x + bw)}V${h}z`; x += bw + gap; } x += between - gap; }
  return d;
}

/* One brick, w by h, at 0,0. Laid bricks are solid. Planned ones are an outline. A changed one has a cut corner */
function brick(p, w, h, over, o = {}) {
  const st = pieceState(p, over), k = p[0], c = st === 'changed' ? Math.min(o.cut ?? 9, h * .45) : 0;
  if (st === 'missed') return `<path class="gone" d="M${rnd(w / 2)} ${rnd(h * .12)}V${rnd(h * .88)}"/>`;
  const box = i => `M${i} ${i}H${rnd(w - c - (c ? i * .4 : i))}${c ? `L${rnd(w - i)} ${rnd(c + i * .4)}` : ''}V${rnd(h - i)}H${i}z`;
  if (k === 'rest' && o.mortar) return over ? '' : `<path class="soft" d="M${rnd(w / 2)} ${rnd(h * .3)}V${rnd(h * .7)}"/>`;
  if (!over) return `<g data-kind="${k}"><path class="shape" d="${inlay(p, w, h, false, o.fill)}"/><path class="line" d="${box(.6)}"/></g>`;
  return `<g data-kind="${k}" class="laid"><path class="face" d="${box(0)}"/><path class="shape" d="${inlay(p, w, h, false, o.fill)}"/></g>`;
}

const minutes = w => w.s.reduce((a, p) => a + p[2], 0);
const miles = w => w.s.reduce((a, p) => a + (p[3]?.missed ? 0 : p[1]), 0);
const lifts = w => w.s.filter(p => p[0] === 'lift').length;

/* In the wall the two lifts take the corners and rows are laid back and forth, so upright joints don't line up.
   `day` keeps Monday to Sunday instead */
function rowOrder(week, i, order) {
  const all = week.s.map((p, day) => ({ p, day })).filter(x => x.p[0] !== 'race');
  if (order === 'day') return all;
  const l = all.filter(x => x.p[0] === 'lift'), r = all.filter(x => x.p[0] !== 'lift'), out = [...l.slice(0, 1), ...r, ...l.slice(1)];
  return i % 2 ? out.reverse() : out;
}
/* Widths for one row. Rest and missed days take a fixed joint, workouts share what is left */
function spread(pieces, w, rest, joint, least = 0) {
  const soft = pieces.filter(x => !x.p[2]).length, all = pieces.reduce((a, x) => a + x.p[2], 0), space = w - soft * rest - (pieces.length - 1) * joint;
  /* `least` widens the narrowest bricks enough to be picked up. The others make room */
  const thin = pieces.filter(q => q.p[2] && q.p[2] / all * space < least), tot = all - thin.reduce((a, q) => a + q.p[2], 0), room = space - thin.length * least;
  let x = 0;
  return pieces.map(q => { const bw = !q.p[2] ? rest : thin.includes(q) ? least : q.p[2] / tot * room, r = { ...q, x, w: bw }; x += bw + joint; return r; });
}

/* A stack of weeks, newest at the top.
   left: room for labels. per: height of a minute. rows, bricks: what can be tapped. line: rows from here on don't fit.
   raw, ragged and hole draw the versions we dropped */
function wall(weeks, o = {}) {
  const W = o.w ?? 346, left = o.left ?? 0, ww = W - left, J = o.joint ?? 2, rest = o.rest ?? 8, per = o.per ?? .11, min = o.min ?? 11, order = o.order ?? 'corner';
  let y = o.cap ? o.cap.h + J + 1 : 1, g = '', seen = '';
  const marks = [];
  for (const w of [...weeks].reverse()) {
    const i = w.i, h = o.ragged ? 24 : rnd(Math.max(min, minutes(w) * per)), late = o.line !== undefined && i >= o.line;
    const ps = o.ragged ? spread(rowOrder(w, w.n, order), minutes(w) / 268 * ww, rest, J)
      : o.hole ? spread(rowOrder(w, w.n, order).map(q => q.p[3]?.missed ? { ...q, p: [q.p[0], q.p[1], q.p[3].missed, { hole: 1 }] } : q), ww, rest, J) : spread(rowOrder(w, w.n, order), ww, rest, J);
    let laid = '', b = '';
    for (const q of ps) {
      const over = q.day < w.done, tap = o.bricks && over && (q.p[2] || q.p[3]?.missed);
      if (q.p[3]?.hole) continue;
      if (over && !o.raw) laid += `<rect class="bed" x="${rnd(q.x - (q.x > 0 ? J : 0))}" y="${-J / 2}" width="${rnd(q.w + (q.x > 0 ? J : 0) + (q.x + q.w < ww - 1 ? J : 0))}" height="${rnd(h + J)}"/>`;
      const inner = o.raw ? (q.p[2] ? `<path data-kind="${q.p[0]}" class="mark" d="${inlay(q.p, q.w, h)}"/>` : '') : brick(q.p, rnd(q.w), h, over, { cut: o.cut ?? 9, mortar: true });
      b += tap ? `<g transform="translate(${rnd(q.x)} 0)" class="tap" data-w="${i}" data-day="${q.day}" tabindex="0" role="button" aria-label="${brickLabel(w, q.day)}">${inner}<rect class="hit" x="${q.p[2] ? 0 : -8}" width="${rnd(q.w) + (q.p[2] ? 0 : 16)}" height="${h}"/></g>` : `<g transform="translate(${rnd(q.x)} 0)">${inner}</g>`;
    }
    const say = o.dates ? w.now ? 'Now' : w.d : '';
    g += `<g class="wrow${late ? ' late' : ''}${o.pick === i ? ' sel' : ''}" transform="translate(${left} ${rnd(y)})" data-w="${i}"${o.rows ? ` tabindex="0" role="button" aria-label="${rowLabel(w)}"` : ''}>${laid}${b}${o.rows ? `<rect class="pickline" x="-2" y="-2" width="${ww + 4}" height="${h + 4}" rx="3"/><rect class="hit" x="${-left}" y="-1" width="${W}" height="${h + 2}"/>` : ''}${say ? `<g class="date" data-week="${i}"${o.bricks ? ` tabindex="0" role="button" aria-label="${rowLabel(w)} Show its days."` : ''}><text x="${-left}" y="${rnd(h / 2 + 4.5)}"${w.now ? ' class="now"' : ''}>${say}</text><rect class="hit" x="${-left}" width="${left - 2}" height="${h}"/></g>` : ''}</g>`;
    marks.push({ i, w, y, h }); y += h + J;
  }
  /* Month names sit beside the lowest row of each month */
  if (left && !o.dates) for (const m of [...marks].reverse()) {
    const t = m.w.d.split(' ')[0], first = t !== seen; seen = t;
    if (m.w.now || first) g += `<text x="0" y="${rnd(m.y + m.h / 2 + 4.5)}"${m.w.now ? ' class="now"' : ''}>${m.w.now ? 'Now' : t}</text>`;
  }
  if (o.cap) g += o.cap.draw(left, ww, o.cap.h);
  if (o.line !== undefined) { const m = marks.find(q => q.i === o.line - 1); const ly = rnd(m.y - J / 2); g += `<path class="stopline" d="M0 ${ly}H${W}"/><g class="flag"><rect x="0" y="${ly - 23}" width="${o.lineText.length * 7.4 + 18}" height="24"/><text x="9" y="${ly - 6.5}">${o.lineText}</text></g>`; }
  return `<svg class="wall" viewBox="0 0 ${W} ${rnd(y)}" ${o.rows || o.bricks ? 'role="group"' : 'role="img"'} aria-label="${o.label ?? 'The wall, one row a week'}">${g}</svg>`;
}

/* The week screen's row: day order, day letters in the bricks, with last week's row under it and next week's above */
function course(week, o = {}) {
  const W = 390, h = o.h ?? 132, J = 3, rest = 24, ps = spread(week.s.map((p, day) => ({ p, day })), W, rest, J), top = o.above ? 25 : 0, foot = o.below ? 28 : 0;
  let g = '';
  const strip = (w, y, hh) => { const r = spread(rowOrder(w, w.n, 'corner'), W, 12, J); return `<g transform="translate(0 ${y})">${w.done ? `<rect class="bed" width="${W}" height="${hh}"/>` : ''}${r.map(q => `<g transform="translate(${rnd(q.x)} 0)">${brick(q.p, rnd(q.w), hh, w.done > q.day, { mortar: true, cut: 14 })}</g>`).join('')}</g>`; };
  if (o.above) g += strip(o.above, top - J - 90, 90);
  if (o.below) g += `<g>${strip(o.below, top + h + J, 84)}</g>`;
  for (const q of ps) {
    const over = q.day < week.done, now = q.day === week.done, ink = over ? 'in' : 'out', cx = rnd(q.w / 2);
    g += `<g transform="translate(${rnd(q.x)} ${top})">${over ? `<rect class="bed" x="${-J}" y="${-J}" width="${rnd(q.w + J * 2)}" height="${h + J * 2}"/>` : ''}${brick(q.p, rnd(q.w), h, over, { cut: 18, fill: h > 120 ? .7 : .62 })}${now && o.today !== false ? `<circle class="today" cx="${cx}" cy="20" r="12"/>` : ''}<text class="${now && o.today !== false ? 'ton' : ink}" x="${cx}" y="25" text-anchor="middle">${'MTWTFSS'[q.day]}</text></g>`;
  }
  return `<svg class="wall week" viewBox="0 0 ${W} ${top + h + foot}" role="img" aria-label="${o.label}">${g}</svg>`;
}

/* The race: a cap across the top, the one brick that isn't drawn to scale */
const raceCap = (text, h = 34, open = false) => ({ h, draw: (x, w, hh) => `<g class="cap${open ? ' open' : ''}" transform="translate(${x} 1)"><rect x="${open ? .7 : 0}" y="${open ? .7 : 0}" width="${open ? w - 1.4 : w}" height="${hh - (open ? 2.4 : 1)}" rx="3"/><text x="${w / 2}" y="${hh / 2 + 5}" text-anchor="middle">${text}</text></g>` });

/* Words for a row and a brick, on screen and for VoiceOver */
const mi = n => (Math.round(n * 4) / 4).toString();
const dateOf = (w, day) => addDays(w.d, day);
const PHASE = { c: 'Lighter week', t: 'Race week' };
function rowLabel(w) {
  const kind = PHASE[w.p] ? ', ' + PHASE[w.p].toLowerCase() : '', gone = w.s.filter(p => p[3]?.missed).length, ch = w.s.filter(p => p[3]?.was).length;
  const state = w.done === 7 ? (gone ? `${gone} run not done, and the row closed up.` : 'All done.') : w.now ? 'This week.' : 'Planned.';
  return `Week of ${MONL(w.d)}${kind}. ${mi(miles(w))} miles, ${lifts(w)} lift${lifts(w) === 1 ? '' : 's'}. ${state}${ch ? ' One run was changed.' : ''}`;
}
const LONGM = { Jan: 'January', Feb: 'February', Mar: 'March', Apr: 'April', May: 'May', Jun: 'June', Jul: 'July', Aug: 'August', Sep: 'September' };
const MONL = d => LONGM[d.split(' ')[0]] + ' ' + d.split(' ')[1];
function brickLabel(w, day) {
  const p = w.s[day], when = `${DAYS[day]}, ${MONL(dateOf(w, day))}`, over = day < w.done, size = p[1] ? `${p[1]} miles, ${p[2]} minutes` : p[2] ? `${p[2]} minutes` : '';
  if (p[3]?.missed) return `${kindName(p)}, ${when}. Not done.`;
  if (p[0] === 'rest') return `Rest, ${when}.${over ? ' Done.' : ''}`;
  return `${kindName(p)}, ${when}. ${size}. ${over ? 'Done' : 'Planned'}.${p[3]?.was ? ` It was going to be a ${NAME[p[3].was[0]].toLowerCase()}.` : ''}`;
}
