/* Puts the shared parts into the page and wires up the two tap-throughs */
const $$ = (q, r = document) => [...r.querySelectorAll(q)];

/* Phone chrome */
$$('.sbslot').forEach(n => { n.outerHTML = `<div class="sb"><span>${n.closest('.ph').dataset.time || '9:41'}</span>${ICON.batt}</div>`; });
const TABS = [['today', 'Today'], ['plan', 'Plan'], ['lift', 'Lift'], ['body', 'Body'], ['history', 'History']];
$$('.ph[data-tab]').forEach(p => p.insertAdjacentHTML('beforeend', `<div class="gap"></div><div class="tabs" aria-hidden="true">${TABS.map(([k, n]) => `<span class="${k === p.dataset.tab ? 'on' : ''}">${ICON[k]}${n}</span>`).join('')}</div>`));

/* The feel question, always with the quiet way to say something is wrong */
$$('[data-feel]').forEach(n => { n.outerHTML = `<h4>How do you feel?</h4><div class="pick3">${['Fine', 'Tired', 'Ill'].map(t => `<span${t === n.dataset.feel ? ' class="on"' : ''}>${t}</span>`).join('')}</div><button class="wrong">Something feels wrong${ICON.chev}</button>`; });

/* Icons, glyphs, shapes, charts */
$$('[data-i]').forEach(n => { const s = document.createElement('span'); s.innerHTML = ICON[n.dataset.i]; const v = s.firstChild; if (n.className) v.classList.add(...n.className.split(' ')); if (!v.classList.contains('chev') && n.closest('.rows')) { v.style.width = '24px'; v.style.height = '24px'; v.style.flex = 'none'; } n.replaceWith(v); });
$$('.key [data-g]').forEach(n => n.insertAdjacentHTML('afterbegin', glyph(n.dataset.g)));
$$('i[data-g]').forEach(n => { n.outerHTML = glyph(n.dataset.g); });
$$('[data-shape]').forEach(n => { const k = n.dataset.shape, lift = k.startsWith('lift'), h = +n.dataset.h || (n.classList.contains('low') ? 54 : 176);
  n.insertAdjacentHTML('afterbegin', lift ? liftShape(DATA[k], { h, pad: +(n.dataset.pad ?? 22) }) : runShape(n.classList.contains('low') ? [[1, 8]] : DATA[k], { h })); });
$$('[data-wk]').forEach(n => { const k = n.dataset.wk, px = 2; let s;
  if (k === 'rest') s = `<svg viewBox="0 0 60 4" style="width:60px;height:4px;margin-bottom:6px" fill="var(--rest-mark)" aria-hidden="true"><rect width="60" height="4" rx="2"/></svg>`;
  else if (k.startsWith('lift')) { const w = (k === 'liftA' ? 42 : 30) * px; s = liftShape(DATA[k], { w, h: 38, pad: 0, gap: 1, between: 3, fill: 'var(--m)' }).replace('<svg', `<svg style="width:${w}px;height:38px"`); }
  else { const w = DATA[k].reduce((a, x) => a + x[0], 0) * px; s = runShape(DATA[k], { w, h: 38, fill: 'var(--m)' }).replace('<svg', `<svg style="width:${w}px;height:38px"`); }
  n.innerHTML = s; });
$$('[data-strip]').forEach(n => { n.innerHTML = n.dataset.strip.split(',').map((k, i) => `<li class="${i === +n.dataset.now ? 'now' : ''}">${'MTWTFSS'[i]}${glyph(k)}</li>`).join(''); });
$$('[data-scale]').forEach(n => { const v = +n.dataset.scale; n.setAttribute('role', 'img'); n.setAttribute('aria-label', `${v} of 10`); n.innerHTML = Array.from({ length: 11 }, (_, i) => `<span class="${i === v ? 'on' : i < v ? 'fill' : ''}">${i}</span>`).join(''); });

$$('[data-signs]').forEach(n => { const on = n.dataset.signs; n.innerHTML = SIGNS.map(g => `<h5>${g.t}</h5><div class="chips">${g.o.map(([t]) => `<span class="chip${t === on ? ' on' : ''}">${t === on ? ICON.check : ''}${t}</span>`).join('')}</div>`).join(''); });
$$('[data-bone]').forEach(n => { n.innerHTML = BONE.map(q => `<li><span class="k">${q}</span><span class="yn"><span>Yes</span><span class="on">No</span></span></li>`).join(''); });

/* Pictures are optional: show them only once they load */
$$('[data-scene]').forEach(n => { const k = n.dataset.scene; n.innerHTML = SCENE[k]; const im = new Image(); im.alt = ''; im.onload = () => { n.append(im); n.classList.add('has-img'); }; im.src = `img/hero-${k}.png`; });
$$('img[data-opt]').forEach(im => { const show = () => { if (im.naturalWidth) im.hidden = false; }; im.complete ? show() : im.addEventListener('load', show); });

/* Calendar */
const CAL = {
  feb: [1, 28, { 2: 'easy', 3: 'lift', 4: 'easy', 7: 'long', 9: 'easy', 10: 'lift', 11: 'easy', 12: 'lift', 14: 'long', 16: 'quality', 17: 'lift', 18: 'easy', 21: 'long', 23: 'easy', 25: 'easy', 26: 'lift', 28: 'long' }],
  mar: [1, 31, { 2: 'quality', 3: 'lift', 4: 'easy', 5: 'lift', 7: 'long', 9: 'quality', 10: 'lift', 11: 'easy', 12: 'lift', 14: 'long' }],
};
$$('[data-cal]').forEach(n => { const [, len, ev] = CAL[n.dataset.cal], mar = n.dataset.cal === 'mar';
  n.innerHTML = [...'MTWTFSS'].map(d => `<span>${d}</span>`).join('') + Array.from({ length: len }, (_, i) => { const d = i + 1, k = ev[d]; return `<div class="${mar && d === 9 ? 'now plan' : mar && d > 9 ? 'plan' : ''}">${d}${k ? glyph(k) : ''}</div>`; }).join(''); });

/* Charts with a value on tap, hover or keyboard focus */
$$('[data-chart]').forEach(n => {
  n.innerHTML = CHART[n.dataset.chart]() + '<div class="tip"><b></b><span></span></div>';
  const tip = n.querySelector('.tip');
  const show = e => { const h = e.target.closest('.hit'); if (!h) return; const a = h.getBoundingClientRect(), b = n.getBoundingClientRect(); tip.children[0].textContent = h.dataset.t; tip.children[1].textContent = h.dataset.s; const half = tip.offsetWidth / 2, x = a.left - b.left + a.width / 2; tip.style.left = Math.min(b.width - half, Math.max(half, x)) + 'px'; tip.style.top = a.top - b.top + 2 + 'px'; tip.classList.add('on'); };
  ['pointerover', 'pointerdown', 'focusin'].forEach(t => n.addEventListener(t, show));
  ['pointerleave', 'focusout'].forEach(t => n.addEventListener(t, () => tip.classList.remove('on')));
});

/* Still watch frames */
const frame = (kind, inner, cls = '') => `<div class="watch"><div class="ws ${cls}" data-kind="${kind}">${inner}</div><i class="crown"></i><i class="side"></i></div>`;
$$('[data-watch]').forEach(n => { const [k, f] = WATCH[n.dataset.watch]; n.innerHTML = frame(k, f()); });
$$('[data-lift]').forEach(n => { n.innerHTML = frame('lift', ''); const l = new Lift(n.querySelector('.ws'), { still: true }); STILL[n.dataset.lift](l); l.render(); });
$$('[data-watch] button, [data-lift] button').forEach(b => { b.tabIndex = -1; });

/* Lift tap-through */
const lel = document.getElementById('liftDemo'), lc = document.getElementById('liftCount'), lctl = document.getElementById('liftCtl');
lctl.innerHTML = '<button data-c="up">Crown up</button><button data-c="down">Crown down</button><button data-c="dbl">Double Tap</button><button data-c="wrist" aria-pressed="false">Lower wrist</button>';
const lift = new Lift(lel, { after(l) {
  const s = l.s, crown = s.view === 'weight' || ((s.view === 'rest' || s.view === 'change') && s.crown);
  lctl.querySelector('[data-c=up]').disabled = lctl.querySelector('[data-c=down]').disabled = !crown || s.aod;
  const w = lctl.querySelector('[data-c=wrist]'); w.setAttribute('aria-pressed', s.aod); w.textContent = s.aod ? 'Raise wrist' : 'Lower wrist';
  lc.innerHTML = `<b>${s.logged}</b> set${s.logged === 1 ? '' : 's'} logged, <b>${s.taps}</b> tap${s.taps === 1 ? '' : 's'} so far.` + (s.view === 'weight' ? ' Turn the Crown, then Done.' : s.view === 'rest' ? ' The next set comes back by itself.' : s.view === 'set' && s.logged === 0 ? ' Warm-ups are one tap each too.' : '');
} });
lift.render();
lel.addEventListener('click', e => { const b = e.target.closest('[data-a]'); if (b) lift.act(b.dataset.a); else if (lift.s.aod) { lift.s.aod = false; lift.render(); } });
const primary = () => { const p = { pick: 'start', set: 'log', rest: 'go', change: 'go', weight: 'wdone', finish: 'end' }[lift.s.view]; if (p && !(p === 'go' && performance.now() - lift.at < 1500)) lift.act(p); };
lctl.addEventListener('click', e => { const c = e.target.dataset.c; if (c === 'up') lift.crownTurn(1); if (c === 'down') lift.crownTurn(-1); if (c === 'dbl') primary(); if (c === 'wrist') { const v = lift.s.view; if (v === 'set' || v === 'rest') { lift.s.aod = !lift.s.aod; lift.render(); } } });
let prev = performance.now();
setInterval(() => { const n = performance.now(), dt = Math.min(.5, (n - prev) / 1000); prev = n; lift.tick(dt); }, 100);

/* Run tap-through */
const rel = document.getElementById('runDemo'), rc = document.getElementById('runCount'), rctl = document.getElementById('runCtl');
rctl.innerHTML = '<button data-c="up">Crown up</button><button data-c="down">Crown down</button><button data-c="mid">Open our app mid-run</button>';
const RSAY = { pick: 'Our app. One tap starts the hand-off.', appleStart: 'Apple’s screen. It may ask for a second tap. A test on a real watch will tell.', appleRun: 'Apple’s app runs the workout and gives the step alerts. Our app can be opened at any time.', during: 'Our app while a run is out.', wrong: 'Emergency signs come first. A sore spot goes to its own questions.', sos: 'No run or lift is offered until you say it has passed.', done: 'Back in our app, matched to the plan.', knee: 'Asked only while a sore spot is open. 7 or more means stop.', signs: 'None is one tap. Yes opens the choices.', groups: 'Limping when you walk and limping only when you run are different answers.', sub: 'Each choice has one clear result.', also: 'More than one sign can be true, so it asks again.', end: 'The answer comes right away. Try other answers to see it change.' };
function drawRun() { const p = RUN.p; rel.className = 'ws' + (p.startsWith('apple') ? ' apple' : ''); rel.dataset.kind = 'quality'; rel.innerHTML = RUN.html(); rc.textContent = RSAY[p] || 'Back in our app.'; $$('button', rctl).forEach(b => { b.disabled = p !== (b.dataset.c === 'mid' ? 'appleRun' : 'knee'); }); }
const runAct = (a, n) => { RUN.go(a, n); drawRun(); };
rel.addEventListener('click', e => { const b = e.target.closest('[data-r]'); if (b) runAct(b.dataset.r, +b.dataset.n); });
rctl.addEventListener('click', e => { const c = e.target.dataset.c; if (c) runAct({ up: 'more', down: 'less', mid: 'mid' }[c]); });
drawRun();

/* Light and dark, and the section menu */
const root = document.documentElement, tb = $$('[data-theme-set]');
const paint = () => tb.forEach(b => b.setAttribute('aria-pressed', b.dataset.themeSet === root.dataset.theme));
tb.forEach(b => b.addEventListener('click', () => { root.dataset.theme = b.dataset.themeSet; root.dataset.picked = 1; paint(); }));
new MutationObserver(paint).observe(root, { attributes: true, attributeFilter: ['data-theme'] }); paint();
const links = $$('nav.jump a'), bar = document.querySelector('nav.jump div');
const io = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) links.forEach(a => { const on = a.hash === '#' + e.target.id; a.classList.toggle('on', on); if (on) bar.scrollTo({ left: a.offsetLeft - 60 }); }); }), { rootMargin: '-20% 0px -75% 0px' });
$$('section.group').forEach(s => io.observe(s));
