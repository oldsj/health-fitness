/* Puts the shared parts into the page. Used by both rounds */
const $$ = (q, r = document) => [...r.querySelectorAll(q)];

/* Phone chrome */
$$('.sbslot').forEach(n => { n.outerHTML = `<div class="sb"><span>${n.closest('.ph').dataset.time || '9:41'}</span>${ICON.batt}</div>`; });
const TABS = [['today', 'Today'], ['plan', 'Plan'], ['lift', 'Lift'], ['body', 'Body'], ['history', 'History']];
$$('.ph[data-tab]').forEach(p => p.insertAdjacentHTML('beforeend', `<div class="gap"></div><div class="tabs" aria-hidden="true">${TABS.filter(([k]) => !p.dataset.show || p.dataset.show.split(' ').includes(k)).map(([k, n]) => `<span class="${k === p.dataset.tab ? 'on' : ''}">${ICON[k]}${n}</span>`).join('')}</div>`));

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

/* Light and dark, and the section menu */
const root = document.documentElement, tb = $$('[data-theme-set]');
const paint = () => tb.forEach(b => b.setAttribute('aria-pressed', b.dataset.themeSet === root.dataset.theme));
tb.forEach(b => b.addEventListener('click', () => { root.dataset.theme = b.dataset.themeSet; root.dataset.picked = 1; paint(); }));
new MutationObserver(paint).observe(root, { attributes: true, attributeFilter: ['data-theme'] }); paint();
const links = $$('nav.jump a'), bar = document.querySelector('nav.jump div');
const io = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) links.forEach(a => { const on = a.hash === '#' + e.target.id; a.classList.toggle('on', on); if (on) bar.scrollTo({ left: a.offsetLeft - 60 }); }); }), { rootMargin: '-20% 0px -75% 0px' });
$$('section.group').forEach(s => io.observe(s));
