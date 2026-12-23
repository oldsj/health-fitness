/* Icons, workout shapes and charts. Drawn here so nothing is loaded from outside. */
const NS = 'viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"';
const ICON = {
  today: `<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M2 14h4V5h4v9h4V5h4v9h4v6H2z"/></svg>`,
  plan: `<svg ${NS}><rect x="3.5" y="5" width="17" height="15.5" rx="3"/><path d="M3.5 10h17M8 2.8V6M16 2.8V6"/></svg>`,
  lift: `<svg ${NS}><path d="M8 12h8M5.6 6.5v11M2.8 9.2v5.6M18.4 6.5v11M21.2 9.2v5.6"/></svg>`,
  body: `<svg ${NS}><path d="M12 20S3.8 15.4 3.8 9.3A4.4 4.4 0 0 1 12 7.2a4.4 4.4 0 0 1 8.2 2.1C20.2 15.4 12 20 12 20z"/></svg>`,
  history: `<svg ${NS}><path d="M4 12a8 8 0 1 0 2.6-5.9M4 4.5v4h4M12 8v4.3l2.8 1.7"/></svg>`,
  watch: `<svg ${NS}><rect x="6" y="6" width="12" height="12" rx="3.8"/><path d="M8.5 6l.6-3.2h5.8l.6 3.2M8.5 18l.6 3.2h5.8l.6-3.2"/></svg>`,
  check: `<svg ${NS} style="stroke-width:3"><path d="M5 12.8l4.6 4.6L19.4 7"/></svg>`,
  undo: `<svg ${NS} style="stroke-width:2.5"><path d="M8 4L3.5 8.5 8 13M4 8.5h10a6 6 0 0 1 0 12h-3"/></svg>`,
  more: `<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><circle cx="4.5" cy="12" r="2.3"/><circle cx="12" cy="12" r="2.3"/><circle cx="19.5" cy="12" r="2.3"/></svg>`,
  plus: `<svg ${NS} style="stroke-width:3"><path d="M12 5v14M5 12h14"/></svg>`,
  pm: `<svg ${NS} style="stroke-width:2.6"><path d="M12 3.5v9M7.5 8h9M7.5 19h9"/></svg>`,
  minus: `<svg ${NS} style="stroke-width:3"><path d="M5 12h14"/></svg>`,
  back: `<svg ${NS} style="stroke-width:2.6"><path d="M14.5 5L8 12l6.5 7"/></svg>`,
  close: `<svg ${NS} style="stroke-width:2.6"><path d="M6 6l12 12M18 6L6 18"/></svg>`,
  chev: `<svg class="chev" viewBox="0 0 8 14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M1.5 1.5L6.5 7l-5 5.5"/></svg>`,
  sign: `<svg ${NS}><path d="M12 4L2.8 20h18.4z"/><path d="M12 10.5v4M12 17.3v.1"/></svg>`,
  stop: `<svg ${NS}><path d="M8 2.8h8L21.2 8v8L16 21.2H8L2.8 16V8z"/><path d="M12 7.5v5.5M12 16.4v.1"/></svg>`,
  spot: `<svg ${NS}><circle cx="12" cy="12" r="8.5"/><circle cx="12" cy="12" r="3.2" fill="currentColor"/></svg>`,
  lock: `<svg ${NS}><rect x="5" y="10.5" width="14" height="10" rx="2.6"/><path d="M8 10.5V7.6a4 4 0 0 1 8 0v2.9"/></svg>`,
  grip: `<svg ${NS}><path d="M5 9h14M5 15h14"/></svg>`,
  moon: `<svg ${NS}><path d="M20 14.2A8.2 8.2 0 0 1 9.8 4a8.2 8.2 0 1 0 10.2 10.2z"/></svg>`,
  batt: `<svg viewBox="0 0 26 13" aria-hidden="true"><rect x=".7" y=".7" width="21.6" height="11.6" rx="3.6" fill="none" stroke="currentColor" stroke-opacity=".5" stroke-width="1.2"/><rect x="2.4" y="2.4" width="15" height="8.2" rx="2.1" fill="currentColor"/><path d="M24 4.5v4" stroke="currentColor" stroke-opacity=".6" stroke-width="1.8" stroke-linecap="round"/></svg>`,
};

const NAME = { easy: 'Easy run', quality: 'Quality run', long: 'Long run', lift: 'Lift', rest: 'Rest', race: 'Race' };

/* Small glyph: five silhouettes that differ without color */
function glyph(kind, fill) {
  const f = fill || (kind === 'race' ? 'var(--ink)' : `var(--${kind}-mark)`);
  const g = {
    easy: '<rect x="5" y="11" width="18" height="7"/>',
    long: '<rect x="0" y="9" width="28" height="9"/>',
    quality: '<path d="M0 12h4V1h4v11h4V1h4v11h4V1h4v11h4v6H0z"/>',
    lift: '<rect x="2" y="1" width="7" height="17"/><rect x="11" y="6" width="7" height="12"/><rect x="20" y="6" width="7" height="12"/>',
    rest: '<rect x="4" y="14.5" width="20" height="3.5" rx="1.75"/>',
    race: '<path d="M0 18V1h28v17z"/>',
  }[kind];
  return `<svg class="glyph" viewBox="0 0 28 18" fill="${f}" role="img" aria-label="${NAME[kind]}">${g}</svg>`;
}

/* A run: width is minutes, height is effort out of 10 */
function runShape(steps, o = {}) {
  const w = o.w || 390, h = o.h || 176, total = o.total || steps.reduce((a, s) => a + s[0], 0);
  let x = 0, d = `M0 ${h}`;
  for (const [m, e] of steps) { const nx = x + m / total * w, y = (h - e / 8 * h * (o.top || 1)).toFixed(1); d += `V${y}H${nx.toFixed(1)}`; x = nx; }
  return `<svg viewBox="0 0 ${w} ${h}" preserveAspectRatio="${o.fit || 'none'}" fill="${o.fill || 'var(--s)'}" aria-hidden="true"><path d="${d}V${h}z"/></svg>`;
}

/* A lift: one block per set, height is weight against the heaviest set of that exercise */
function liftShape(ex, o = {}) {
  const w = o.w || 390, h = o.h || 176, gap = o.gap || 3, between = o.between || 15, pad = o.pad ?? 22;
  const units = ex.flat().reduce((a, s) => a + (s[0] === 'wu' ? .45 : 1), 0), n = ex.flat().length;
  const u = (w - pad * 2 - gap * (n - ex.length) - between * (ex.length - 1)) / units;
  let x = pad, r = '';
  ex.forEach((sets, i) => {
    const max = Math.max(...sets.map(s => s[1]));
    sets.forEach(s => {
      const bw = u * (s[0] === 'wu' ? .45 : 1), bh = Math.max(4, h * Math.pow(s[1] / max, 1.7) * (o.top || 1));
      r += `<rect x="${x.toFixed(1)}" y="${(h - bh).toFixed(1)}" width="${bw.toFixed(1)}" height="${bh.toFixed(1)}"${s[0] === 'wu' ? ' opacity=".5"' : ''}/>`;
      x += bw + gap;
    });
    x += between - gap;
  });
  return `<svg viewBox="0 0 ${w} ${h}" preserveAspectRatio="${o.fit || 'none'}" fill="${o.fill || 'var(--s)'}" aria-hidden="true">${r}</svg>`;
}

/* Simple scenes, used until a picture is there, and if one is missing */
const SCENE = {
  rest: `<svg viewBox="0 0 390 430" preserveAspectRatio="xMidYMax slice"><circle cx="292" cy="262" r="40" fill="#ffce45"/><path d="M0 330q120-46 240-14t150-10v76H0z" fill="#c3cbd1"/><path d="M62 196h15v186H62zM314 206h15v176h-15z" fill="#4a545c"/><circle cx="69" cy="192" r="49" fill="#8a96a0"/><circle cx="322" cy="204" r="43" fill="#8a96a0"/><path d="M76 286q120 92 240 6-116 128-240-6z" fill="#fff"/><path d="M0 381h390v49H0z" fill="#4a545c"/></svg>`,
  easy: `<svg viewBox="0 0 390 430" preserveAspectRatio="xMidYMax slice"><circle cx="306" cy="252" r="33" fill="#ffce45"/><path d="M0 326q100-30 200-12t190-16v84H0z" fill="#4db594"/><path d="M0 350q130-18 390 4v28H0z" fill="#a9e4cf"/><path d="M57 300h9v82h-9zM131 318h8v64h-8zM341 312h9v70h-9z" fill="#0e5a45"/><circle cx="61" cy="286" r="34" fill="#1d7d61"/><circle cx="135" cy="306" r="25" fill="#1d7d61"/><circle cx="345" cy="300" r="29" fill="#1d7d61"/><path d="M0 381h390v49H0z" fill="#0e5a45"/></svg>`,
  long: `<svg viewBox="0 0 390 430" preserveAspectRatio="xMidYMax slice"><circle cx="86" cy="250" r="28" fill="#ffce45"/><path d="M0 306q90-60 190-26t200-34v136H0z" fill="#bbd6fb"/><path d="M0 344q120-74 250-26t140-22v86H0z" fill="#5c93e3"/><path d="M0 372q150-52 390-30v40H0z" fill="#2f6fd0"/><path d="M150 382q90-26 72-46-12-16 26-34l5 1q-24 18-10 34 22 24-23 45z" fill="#fff"/><path d="M0 381h390v49H0z" fill="#173f86"/></svg>`,
};

/* ---------- Charts ---------- */
const X = (i, n, a, b) => a + (b - a) * i / (n - 1);
const dot = (x, y, r, c) => `<circle cx="${x}" cy="${y}" r="${r}" fill="${c}" stroke="var(--bg)" stroke-width="2"/>`;
const hit = (x, y, t, s, w = 24, h = 24) => `<rect class="hit" x="${x - w / 2}" y="${y - h / 2}" width="${w}" height="${h}" tabindex="0" role="img" aria-label="${s}: ${t}" data-t="${t}" data-s="${s}"/>`;

const CHART = {
  recovery() {
    const d = DATA.recovery, y = v => 158 - v * 1.5, x = i => X(i, d.length, 34, 272);
    let g = `<rect x="24" y="${y(55)}" width="258" height="${y(35) - y(55)}" fill="var(--bg2)"/><path class="grid" d="M24 ${y(100)}H282M24 ${y(55)}H282M24 ${y(35)}H282M24 158H282"/>`;
    g += [[100, 100], [55, 55], [35, 35], [0, 0]].map(([v, t]) => `<text x="18" y="${y(v) + 4}" text-anchor="end">${t}</text>`).join('');
    g += `<text x="290" y="${y(77) + 4}">Ready</text><text x="290" y="${y(45) + 4}">Low</text><text x="290" y="${y(17) + 4}">Very low</text>`;
    d.forEach(([, v], i) => g += dot(x(i), y(v), i === 13 ? 7 : 4.5, i === 13 ? 'var(--ink)' : 'var(--rest-mark)'));
    g += `<text class="strong" x="${x(13)}" y="${y(81) - 13}" text-anchor="middle">81</text><text x="26" y="177">Feb 24</text><text x="282" y="177" text-anchor="end">Today</text>`;
    d.forEach(([t, v], i) => g += hit(x(i), y(v), v, t, 18, 40));
    return `<svg viewBox="0 0 346 182">${g}</svg>`;
  },
  weeks() {
    const d = DATA.weeks, y = v => 130 - v * 7.6, w = 24, x = i => 34 + i * 55;
    let g = [0, 5, 10, 15].map(v => `<path class="grid" d="M20 ${y(v)}H346"/><text x="0" y="${y(v) + 4}">${v}</text>`).join('');
    d.forEach(([t, v], i) => {
      const p = i === 5, h = 130 - y(v), xx = x(i);
      g += `<path d="M${xx} 130V${y(v) + 4}q0-4 4-4h${w - 8}q4 0 4 4V130z" fill="${p ? 'url(#hat)' : 'var(--long-mark)'}" ${p ? 'stroke="var(--long-mark)" stroke-width="1.5"' : ''}/>`;
      g += `<text x="${xx + w / 2}" y="149" text-anchor="middle">${t}</text>`;
      if (i > 3) g += `<text class="strong" x="${xx + w / 2}" y="${y(v) - 7}" text-anchor="middle">${v}</text>`;
      g += hit(xx + w / 2, y(v) + h / 2, v + ' mi' + (p ? ' planned' : ''), 'Week of ' + t, 44, h + 20);
    });
    return `<svg viewBox="0 0 346 154"><defs><pattern id="hat" width="6" height="6" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect width="3" height="6" fill="var(--long-mark)"/></pattern></defs>${g}</svg>`;
  },
  kneeRun() { return kneeStrip(1, 4, 'Limit 4'); },
  kneeMorning() { return kneeStrip(2, 2, 'Limit 2'); },
  squat() {
    const d = DATA.squat, y = v => 160 - (v - 145) * 3.3, x = n => 38 + n * 3.62;
    let g = [150, 160, 170, 180].map(v => `<path class="grid" d="M30 ${y(v)}H346"/><text x="0" y="${y(v) + 4}">${v}</text>`).join('');
    const ok = d.filter(r => r[4] === 'ok');
    g += `<path d="M${ok.map(r => x(r[1]).toFixed(1) + ' ' + y(r[2]).toFixed(1)).join('L')}" fill="none" stroke="var(--lift-mark)" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>`;
    d.forEach(([, n, w, , k]) => {
      const a = x(n), b = y(w);
      if (k === 'ok') g += dot(a, b, 5.5, 'var(--lift-mark)');
      if (k === 'light') g += `<circle cx="${a}" cy="${b}" r="5" fill="var(--bg)" stroke="var(--ink2)" stroke-width="2"/>`;
      if (k === 'miss') g += `<path d="M${a - 4.5} ${b - 4.5}l9 9m0-9l-9 9" stroke="var(--ink2)" stroke-width="2.2" stroke-linecap="round"/>`;
    });
    g += `<text class="strong" x="${x(77)}" y="${y(180) - 14}" text-anchor="middle">180 lb</text>`;
    g += `<text x="${x(0)}" y="184" text-anchor="middle">Dec</text><text x="${x(21)}" y="184" text-anchor="middle">Jan</text><text x="${x(50)}" y="184" text-anchor="middle">Feb</text><text x="${x(77)}" y="184" text-anchor="middle">Mar</text>`;
    d.forEach(([t, n, w, r, k]) => g += hit(x(n), y(w), `${w} × ${r}`, t + { ok: '', miss: ', missed', light: ', light day' }[k], 25, 60));
    return `<svg viewBox="0 0 346 190">${g}</svg>`;
  },
  build() {
    const d = DATA.build, y = v => 138 - v * 5.2, x = i => 26 + i * 20;
    let g = [0, 10, 20].map(v => `<path class="grid" d="M20 ${y(v)}H346"/><text x="0" y="${y(v) + 4}">${v}</text>`).join('');
    d.forEach(([t, v, l, p], i) => {
      const a = x(i), w = 14, light = p !== 'b';
      g += `<path d="M${a} 138V${y(v) + 4}q0-4 4-4h${w - 8}q4 0 4 4V138z" fill="var(--long-mark)" ${light ? 'opacity=".45"' : ''}/>`;
      g += hit(a + 7, y(v) + (138 - y(v)) / 2, `${v} mi, longest ${l}`, (p === 'c' ? 'Lighter week, ' : p === 't' ? 'Race week, ' : 'Week of ') + t, 20, 138 - y(v) + 20);
    });
    g += `<text class="strong" x="${x(0) + 1}" y="${y(14) - 7}">14</text><text class="strong" x="${x(14) + 7}" y="${y(21.75) - 7}" text-anchor="middle">21.75</text>`;
    g += `<text x="${x(0)}" y="157">Mar 8</text><text x="${x(8)}" y="157" text-anchor="middle">May 3</text><text x="346" y="157" text-anchor="end">Race, Jun 27</text>`;
    return `<svg viewBox="0 0 346 162">${g}</svg>`;
  },
};
function kneeStrip(col, lim, label) {
  const d = DATA.knee, y = v => 88 - v * 8, x = i => X(i, d.length, 30, 280);
  let g = [0, 5, 10].map(v => `<path class="grid" d="M20 ${y(v)}H290"/><text x="0" y="${y(v) + 4}">${v}</text>`).join('');
  g += `<path class="ref" d="M20 ${y(lim)}H290"/><text x="296" y="${y(lim) + 4}">${label}</text>`;
  d.forEach((r, i) => g += dot(x(i), y(r[col]), 5, 'var(--ink)'));
  g += `<text x="22" y="106">Feb 2</text><text x="290" y="106" text-anchor="end">Mar 7</text>`;
  d.forEach((r, i) => g += hit(x(i), y(r[col]), r[col] + ' of 10', r[0], 18, 50));
  return `<svg viewBox="0 0 346 110">${g}</svg>`;
}
