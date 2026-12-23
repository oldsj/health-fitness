/* Round 1's two watch tap-throughs: a lift and a run */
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
