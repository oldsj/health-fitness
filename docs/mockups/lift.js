/* The watch lift logger as a small state machine. One tap logs a set and starts the rest.
   Used for the tap-through and for the still frames next to it. */
const BAR = 45, PLATES = [45, 25, 10, 5, 2.5];
const near5 = w => Math.ceil(w / 5 - .5) * 5;            // nearest loadable, ties down
const plates = w => { let s = (w - BAR) / 2, r = []; for (const p of PLATES) while (s >= p) { r.push(p); s -= p; } return r; };
const side = w => w <= BAR ? 'Empty bar' : plates(w).join(' + ') + ' a side';
const clock = s => { s = Math.max(0, Math.ceil(s)); return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0'); };

function newLift() {
  const names = ['Front squat', 'Bench', 'Cable row', 'Calf raise'];
  const last = ['180 × 5', '145 × 5, 5, 4', '100 × 9, 9, 8', '85 × 12, 12, 12'];
  return {
    view: 'pick', ei: 0, si: 0, taps: 0, logged: 0, elapsed: 0, rest: null, lastLog: null, msg: '', aod: false, crown: false,
    ex: DATA.liftA.map((sets, i) => ({
      name: names[i], last: last[i], bar: i < 2, rest: i < 2 ? 180 : 120, state: 'open',
      sets: sets.map(([role, w, reps]) => ({ role, w, plan: w, reps, act: null })),
    })),
  };
}

class Lift {
  constructor(el, o = {}) { this.el = el; this.o = o; this.s = newLift(); this.undo = []; }
  get e() { return this.s.ex[this.s.ei]; }
  get set() { return this.e.sets[this.s.si]; }
  save() { this.undo.push(JSON.stringify(this.s)); if (this.undo.length > 60) this.undo.shift(); }
  work(e) { return e.sets.filter(x => x.role !== 'wu'); }
  doneWork() { return this.s.ex.flatMap(e => this.work(e)).filter(x => x.act !== null).length; }
  allWork() { return this.s.ex.flatMap(e => this.work(e)).length; }

  /* Back-off weight follows the top set that was really done */
  backoffs(e) {
    const top = e.sets.find(x => x.role === 'top'); if (!top) return;
    const drop = top.act !== null && top.reps - top.act >= 2 ? .15 : .10;
    let w = near5(top.w * (1 - drop)); if (w >= top.w) w = top.w - 5;
    e.sets.filter(x => x.role === 'back' && x.act === null && !x.byHand).forEach(x => { x.w = w; });
  }
  start() { this.save(); this.s.view = 'set'; this.render(); }
  log() {
    this.save();
    const s = this.s, set = this.set, e = this.e;
    set.act = set.reps; s.logged++; this.at = performance.now(); s.lastLog = [s.ei, s.si]; s.crown = false;
    if (set.role === 'top') this.backoffs(e);
    const next = this.next();
    if (set.role === 'wu') { if (next) [s.ei, s.si] = next; s.view = 'set'; }
    else if (!next) s.view = 'summary';
    else if (next[0] !== s.ei) { s.view = 'change'; s.auto = 8; }
    else { s.view = 'rest'; s.rest = { total: e.rest, left: e.rest }; }
    this.render(true);
  }
  next() {
    const s = this.s;
    for (let j = s.si + 1; j < this.e.sets.length; j++) if (this.e.sets[j].act === null && this.e.state === 'open') return [s.ei, j];
    for (let k = 1; k <= s.ex.length; k++) { const i = (s.ei + k) % s.ex.length, e = s.ex[i]; if (e.state === 'open' && i !== s.ei) { const j = e.sets.findIndex(x => x.act === null); if (j >= 0) return [i, j]; } }
    return null;
  }
  fewer(d = -1) {
    const s = this.s, [i, j] = s.lastLog, e = s.ex[i], set = e.sets[j];
    set.act = Math.max(0, Math.min(set.reps + 5, set.act + d)); s.crown = true;
    if (set.role === 'top') this.backoffs(e);
    if (s.rest) { const t = set.act < set.reps && e.bar ? 300 : e.rest; s.rest.left += t - s.rest.total; s.rest.total = t; }
    this.render();
  }
  go() { const n = this.next(); if (n) [this.s.ei, this.s.si] = n; this.s.rest = null; this.s.crown = false; this.s.view = n ? 'set' : 'summary'; this.render(true); }
  back() { if (this.undo.length) { const t = this.s.taps, a = this.s.aod, el = this.s.elapsed; this.s = JSON.parse(this.undo.pop()); this.s.taps = t; this.s.aod = a; this.s.elapsed = el; this.render(true); } }
  weigh(d) { const x = this.set; x.w = Math.max(this.e.bar ? BAR : 5, x.w + d * 5); if (x.role === 'back') x.byHand = true; if (x.role === 'top') this.backoffs(this.e);
    else this.e.sets.forEach((y, k) => { if (k > this.s.si && y.role === x.role && y.act === null) { y.w = x.w; y.byHand = x.byHand; } }); this.render(); }
  skip() {
    this.save(); const s = this.s, e = this.e, any = this.work(e).some(x => x.act !== null);
    e.state = any ? 'fewer' : 'skipped'; s.msg = any ? 'Stopped early' : 'Skipped'; s.view = 'skipped'; s.auto = 6; s.skipName = e.name; this.render(true);
  }
  result(e) {
    const w = this.work(e), top = w.find(x => x.role === 'top'), judged = top ? [top] : w, first = judged[0];
    if (judged.every(x => x.act === null)) return ['Skipped', first.plan + ' lb again'];
    if (judged.some(x => x.act !== null && x.act < x.reps)) return ['Missed', first.w + ' lb again'];
    if (judged.some(x => x.act === null)) return ['Fewer sets', first.w + ' lb again'];
    if (e.name === 'Cable row') return ['Done', '100 lb, more reps'];
    return ['Done', (first.w >= first.plan ? first.w + 5 : first.plan) + ' lb'];
  }
  tick(dt) {
    const s = this.s; if (['pick', 'summary', 'sos', 'ended'].includes(s.view)) return; s.elapsed += dt * (s.view === 'rest' ? 20 : 1);
    if (s.view === 'rest' && s.rest) {
      s.rest.left -= dt * 20;
      const t = this.el.querySelector('.tm'), d = this.el.querySelector('.drain');
      if (t) t.textContent = clock(s.rest.left); if (d) d.style.height = Math.max(0, s.rest.left / s.rest.total * 100) + '%';
      if (s.rest.left <= 0) this.go();
    }
    if ((s.view === 'change' || s.view === 'skipped') && s.auto !== undefined) { s.auto -= dt; if (s.auto <= 0) this.go(); }
  }

  /* ---------- Screens ---------- */
  cols() {
    const e = this.e, max = Math.max(...e.sets.map(x => x.w));
    return `<div class="cols">${e.sets.map((x, j) => `<i class="${x.role === 'wu' ? 'wu ' : ''}${x.act !== null ? 'd' : j === this.s.si && this.s.view === 'set' ? 'c' : ''}" style="height:${Math.max(4, 21 * Math.pow(x.w / max, 1.7)).toFixed(0)}px"></i>`).join('')}</div>`;
  }
  which() {
    const e = this.e, x = this.set, same = e.sets.filter(y => y.role === x.role), n = same.indexOf(x) + 1;
    return x.role === 'top' ? 'Top set' : `${{ wu: 'Warm-up', back: 'Back-off', work: 'Set' }[x.role]} ${n}${x.role === 'work' ? ' of ' : '/'}${same.length}`;
  }
  html() {
    const s = this.s, e = this.e, x = this.set, time = '10:' + String(4 + Math.floor(s.elapsed / 60)).padStart(2, '0');
    const st = `<div class="st"><span></span><span>${time}</span></div>`;
    const undoB = `<button class="txtb" data-a="undo">${ICON.undo}Undo</button>`;
    if (s.aod) return this.aodHtml(st);
    if (s.view === 'pick') return `<div class="st"><span>Today</span><span>10:04</span></div><div class="body"><div class="t">Lift A</div><div class="g" style="color:#fff;margin-top:4px">12 sets, about 42 min</div><div style="margin:9px -12px 0">${liftShape(DATA.liftA, { w: 208, h: 38, pad: 12, gap: 2, between: 7, fill: '#ffcb3a' }).replace('<svg', '<svg style="width:100%;height:38px"')}</div><div style="margin-top:8px;font-size:14.5px">First of your two lifts this week.</div><button class="go" data-a="start">Start</button></div>`;
    if (s.view === 'set') {
      const lastLine = x.role === 'wu' ? 'Warm-up, no rest after' : x.role === 'back' ? 'Last time 160 × 8, 8' : 'Last time ' + e.last;
      return st + `<div class="tb"><button data-a="menu" aria-label="Skip, switch or finish">${ICON.more}</button>${s.lastLog && !this.o.still ? `<button data-a="undo" aria-label="Undo last set">${ICON.undo}</button>` : ''}</div>
      <div class="body"><div style="display:flex;justify-content:space-between;align-items:baseline"><span class="kc" style="font-size:17px">${e.name}</span><span class="g">${this.which()}</span></div>
      <div style="margin-top:4px">${this.cols()}</div>
      <button class="wt" data-a="weight" aria-label="Weight ${x.w} pounds, change"><b>${x.w}<small>lb</small></b><em>${ICON.pm}</em></button>
      <div class="g">${e.bar ? side(x.w) : 'Pin at ' + x.w}</div><div class="g">${lastLine}</div>
      <button class="go big" data-a="log">${ICON.check}${x.reps} reps</button></div>`;
    }
    if (s.view === 'rest') {
      const [i, j] = s.lastLog, l = s.ex[i].sets[j], n = this.next(), nx = s.ex[n[0]].sets[n[1]], miss = l.act < l.reps;
      return `<div class="drain" style="height:${s.rest.left / s.rest.total * 100}%"></div>` + st + `<div class="tb">${undoB}</div>
      <div class="body"><div class="tm" role="timer">${clock(s.rest.left)}</div>
      <div style="margin-top:5px;font-weight:600;font-size:16.5px">Next ${nx.w} lb × ${nx.reps}</div><div class="g" style="color:#e2e7eb">${e.bar ? side(nx.w) : 'Pin at ' + nx.w}</div>
      <div class="g" style="color:#e2e7eb">${miss ? (l.role === 'top' ? `Back-offs drop to ${nx.w}` : 'Longer rest after a miss') : l.role === 'top' || l.role === 'back' ? 'Last time 160 × 8, 8' : 'Last time ' + e.last}</div>
      <div class="half"><button data-a="fewer" class="${s.crown ? 'crowned' : ''}" aria-label="${l.act} reps logged. Tap for one fewer">${l.act} reps<small>${miss ? 'of ' + l.reps : 'Tap for fewer'}</small></button><button data-a="go">Go now</button></div></div>`;
    }
    if (s.view === 'change') {
      const n = this.next(), ne = s.ex[n[0]], w = this.work(ne)[0], [i, j] = s.lastLog, l = s.ex[i].sets[j], r = this.result(s.ex[i]);
      return st + `<div class="tb">${undoB}</div><div class="body"><div class="g">${s.ex[i].name} done. Next time ${r[1]}</div><div class="t" style="margin-top:9px">${ne.name}</div>
      <div style="margin-top:5px;font-weight:600;font-size:16.5px">${w.w} lb × ${w.reps}</div><div class="g">First ${ne.sets[n[1]].w} lb. ${ne.bar ? side(ne.sets[n[1]].w) : ''}</div>
      <div class="half"><button data-a="fewer" class="${s.crown ? 'crowned' : ''}">${l.act} reps<small>${l.act < l.reps ? 'of ' + l.reps : 'Tap for fewer'}</small></button><button data-a="go">Next</button></div></div>`;
    }
    if (s.view === 'weight') {
      const bo = e.sets.find(y => y.role === 'back' && y.act === null), pl = e.bar ? plates(x.w) : [];
      const pic = `<svg viewBox="0 0 184 50" style="width:100%;height:36px"><rect x="0" y="22" width="184" height="6" fill="#59626a"/>${pl.map((p, k) => { const h = { 45: 50, 25: 40, 10: 30, 5: 24, 2.5: 18 }[p]; return `<rect x="${40 + k * 17}" y="${25 - h / 2}" width="13" height="${h}" rx="2" fill="#ffcb3a"/>`; }).join('')}<rect x="30" y="14" width="6" height="22" fill="#8b959d"/></svg>`;
      return st + `<div class="crn"><i style="top:${Math.max(0, Math.min(30, 15 - (x.w - x.plan) * .6))}px"></i></div><div class="tb"><button class="txtb" data-a="cancel">Cancel</button></div><div class="body"><div class="kc" style="font-size:15px">${e.name}, ${this.which().toLowerCase()}</div>
      <div class="step"><button data-a="wminus" aria-label="5 pounds lighter">${ICON.minus}</button><b>${x.w}</b><button data-a="wplus" aria-label="5 pounds heavier">${ICON.plus}</button></div>
      ${e.bar ? `<div style="margin-top:5px">${pic}</div>` : ''}<div class="g" style="margin-top:3px">${e.bar ? side(x.w) : 'Pin at ' + x.w}${x.role === 'top' && bo ? `<br>Back-offs follow: ${bo.w}` : ''}</div><button class="go" style="min-height:46px" data-a="wdone">Done</button></div>`;
    }
    if (s.view === 'menu') {
      const any = this.work(e).some(y => y.act !== null), left = this.work(e).filter(y => y.act === null).length;
      return st + `<div class="tb"><button data-a="close" aria-label="Close">${ICON.close}</button></div><div class="body" style="inset:42px 10px 8px"><div class="menu"><button class="hue" data-a="skip">${any ? 'Stop ' + e.name.toLowerCase() : 'Skip ' + e.name.toLowerCase()}<small>${any ? left + ' sets left out, not a miss' : 'Same weight next time'}</small></button><button data-a="switch">Do another first<small>Any order is fine</small></button><button data-a="wrong">Something feels wrong</button><button data-a="finish">Finish the lift</button></div></div>`;
    }
    if (s.view === 'skipped') {
      const n = this.next(), r = s.msg === 'Skipped' ? 'Same weight next time.' : 'Not counted as a miss.';
      return st + `<div class="tb">${undoB}</div><div class="body"><div class="t" style="font-size:21px">${s.skipName} ${s.msg.toLowerCase()}</div><div class="g" style="margin-top:4px">${r}${n ? ' Next is ' + s.ex[n[0]].name.toLowerCase() + '.' : ''}</div><div class="g" style="margin-top:9px;color:#fff;font-weight:600">Why? You can ignore this.</div><div class="menu" style="grid-template-columns:1fr 1fr;margin-top:auto"><button data-a="why">In use</button><button data-a="why">No time</button><button data-a="why">Sore</button><button data-a="why">Other</button></div></div>`;
    }
    if (s.view === 'wrong') return st + `<div class="tb"><button data-a="menu" aria-label="Back">${ICON.back}</button></div>` + wrongMenu('data-a');
    if (s.view === 'sos') return st + sosBody('data-a', ' Your sets are saved.');
    if (s.view === 'sore') return st + `<div class="tb"><button data-a="wrong" aria-label="Back">${ICON.back}</button></div><div class="body"><div class="t" style="font-size:19px">Stop ${e.name.toLowerCase()}</div><div style="margin-top:6px">Carry on with the rest? This isn’t a miss. You’ll be asked about it this evening.</div><button class="go" data-a="soreOn">Carry on</button><button class="go" style="min-height:42px;font-size:16px;background:#23282d;color:#fff;margin-top:6px" data-a="finish">Finish the lift</button></div>`;
    if (s.view === 'ended') return st + `<div class="body"><div class="t" style="font-size:24px">${s.msg === 'ill' ? 'Rest until it passes' : 'No more today'}</div><div style="margin-top:7px">${s.msg === 'ill' ? 'Your sets are saved. Tell the app when you’re better.' : 'Your sets are saved. Talk to a doctor before you train again, even if you feel fine now.'}</div><button class="go" style="min-height:44px;background:#23282d;color:#fff" data-a="restart">Start over</button></div>`;
    if (s.view === 'finish') {
      const d = this.doneWork(), a = this.allWork(), ok = d * 2 >= a;
      return st + `<div class="body"><div class="t" style="font-size:23px">Finish now?</div><div style="margin-top:6px">${d} of ${a} sets done. ${ok ? 'That counts as a full lift.' : 'Under half, so Lift A stays next.'}</div><div class="g" style="margin-top:4px">Nothing counts as missed.</div><button class="go" style="min-height:46px;border-radius:20px" data-a="end">Finish</button><button class="go" style="min-height:44px;background:#23282d;color:#fff;margin-top:6px" data-a="close">Keep going</button></div>`;
    }
    if (s.view === 'summary') {
      const m = this.o.still ? 41 : Math.max(1, Math.round(s.elapsed / 60) + 14);
      return st + `<div class="body"><div class="t" style="font-size:24px">Lift A done</div><div class="g" style="color:#fff;margin-top:3px">${this.doneWork()} of ${this.allWork()} sets, ${m} min</div><div class="kc" style="margin-top:6px;font-size:14px">Next time</div><ul class="nx" style="margin-top:3px">${s.ex.map(q => `<li><span>${q.name}</span><b>${this.result(q)[1].replace(' lb again', ', same').replace('100 lb, more reps', '100, +1 rep').replace(' lb', '')}</b></li>`).join('')}</ul><button class="go" style="min-height:42px" data-a="restart">${this.o.still ? 'Done' : 'Start over'}</button></div>`;
    }
    return '';
  }
  aodHtml(st) {
    const s = this.s, e = this.e, x = this.set;
    if (s.view === 'rest') { const n = this.next(), nx = s.ex[n[0]].sets[n[1]]; return st + `<div class="body"><div class="kc" style="font-size:16px">Rest</div><div class="tm" style="color:#e9edf0;font-weight:500">${clock(s.rest.left)}</div><div style="margin-top:12px;font-size:17px">Next ${nx.w} lb × ${nx.reps}</div><div>${e.bar ? side(nx.w) : ''}</div></div>`; }
    return st + `<div class="body"><div class="kc" style="font-size:16px">${e.name}</div><div style="font:500 52px/1.050 system-ui;font-stretch:118%;letter-spacing:-.04em;color:#e9edf0;margin-top:4px">${x.w}<span style="font-size:18px;letter-spacing:0"> lb</span></div><div style="font-size:26px;color:#e9edf0">${x.reps} reps</div><div style="margin-top:10px;font-size:16px">${e.bar ? side(x.w) : ''}</div></div>`;
  }
  render(pop) {
    this.el.className = 'ws' + (this.s.aod ? ' aod' : ''); this.el.innerHTML = this.html();
    if (pop) { const b = this.el.querySelector('.go.big, .half'); if (b) b.classList.add('pop'); }
    if (this.o.after) this.o.after(this);
  }
  act(a) {
    const s = this.s; if (a !== 'restart') s.taps++;
    // A quick extra tap after logging takes off a rep. It can't land on "Go now"
    if (a === 'go' && performance.now() - this.at < 1500) a = 'fewer';
    if (s.aod && a !== 'wrist') s.aod = false;
    const v = x => { s.view = x; this.render(true); };
    ({
      start: () => this.start(), log: () => this.log(), fewer: () => this.fewer(), go: () => this.go(), undo: () => this.back(),
      weight: () => { this.save(); v('weight'); }, wminus: () => this.weigh(-1), wplus: () => this.weigh(1), wdone: () => v('set'), cancel: () => this.back(),
      menu: () => v('menu'), close: () => v('set'), skip: () => this.skip(), finish: () => v('finish'), end: () => { this.save(); v('summary'); },
      why: () => this.go(), wrong: () => v('wrong'), sos: () => v('sos'), sore: () => v('sore'), soreOn: () => { this.skip(); this.go(); }, ill: () => { s.msg = 'ill'; v('ended'); }, passed: () => { s.msg = 'passed'; v('ended'); }, call: () => {},
      switch: () => { this.save(); for (let k = 1; k < s.ex.length; k++) { const i = (s.ei + k) % s.ex.length, q = s.ex[i], j = q.sets.findIndex(y => y.act === null); if (q.state === 'open' && j >= 0) { s.ei = i; s.si = j; break; } } v('set'); },
      restart: () => { this.s = newLift(); this.undo = []; this.render(true); },
    }[a] || (() => {}))();
  }
  crownTurn(d) {
    const s = this.s; if (s.aod) return;
    if (s.view === 'weight') this.weigh(d); else if ((s.view === 'rest' || s.view === 'change') && s.crown) this.fewer(d);
  }
}

/* Still frames, made by the same code so they can't drift from the tap-through */
const STILL = {
  set: l => { l.s.si = 4; l.s.view = 'set'; l.s.elapsed = 420; l.s.ex[0].sets.slice(0, 4).forEach(x => x.act = x.reps); },
  rest: l => { STILL.set(l); l.log(); l.s.rest.left = 128; },
  missed: l => { STILL.set(l); l.log(); l.fewer(); l.fewer(); l.s.rest.left = 284; },
  weight: l => { STILL.set(l); l.s.view = 'weight'; l.weigh(1); },
  menu: l => { STILL.set(l); l.s.ei = 2; l.s.si = 0; l.s.view = 'menu'; l.s.elapsed = 1500; },
  skipped: l => { STILL.menu(l); l.skip(); },
  wrong: l => { STILL.menu(l); l.s.view = 'wrong'; },
  sore: l => { STILL.menu(l); l.s.view = 'sore'; },
  finish: l => { const s = l.s; s.ex.slice(0, 3).forEach((e, i) => e.sets.forEach((x, j) => { if (i < 2 || j < 4) x.act = x.reps; })); s.ei = 2; s.si = 4; s.view = 'finish'; s.elapsed = 1740; },
  summary: l => { l.s.ex.forEach(e => e.sets.forEach(x => x.act = x.reps)); l.s.view = 'summary'; l.s.elapsed = 2460; },
  aodSet: l => { STILL.set(l); l.s.aod = true; },
  aodRest: l => { STILL.rest(l); l.s.aod = true; },
};
