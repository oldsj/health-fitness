/* Watch screens that aren't the lift logger, and the run hand-off */
const wst = (l, t) => `<div class="st"><span>${l}</span><span>${t}</span></div>`;
const wshape = (kind, h) => `<div style="margin:8px -12px 0">${runShape(DATA[kind], { w: 208, h, fill: 'var(--k)' }).replace('<svg', `<svg style="width:100%;height:${h}px"`)}</div>`;

const WATCH = {
  steps: ['quality', () => wst('', '6:43') + `<div class="tb"><button aria-label="Back">${ICON.back}</button></div><div class="body"><div class="kc" style="font-size:16px">Quality run</div><ul class="menu" style="margin-top:6px"><li style="background:#23282d;border-radius:14px;padding:8px 12px"><b>10 min easy</b><div class="g">Under 150 bpm</div></li><li style="background:var(--kd);border-radius:14px;padding:6px 12px"><b>6 times</b><div style="font-size:14.5px">2 min hard, 8 of 10<br>2 min easy</div></li><li style="background:#23282d;border-radius:14px 14px 30px 30px;padding:8px 12px"><b>10 min easy</b><div class="g">Then you’re done</div></li></ul></div>`],
  pickEasy: ['easy', () => wst('Today', '6:38') + `<div class="body"><div class="t">Easy run</div><div style="font-size:14.5px;margin-top:3px">3.75 mi, about 41 min</div>${wshape('easy', 20)}<div style="margin-top:9px;font-size:15px">Low recovery and a short night. Quality is tomorrow.</div><button class="go" tabindex="-1">Start</button></div>`],
  pickRest: ['rest', () => wst('Today', '7:15') + `<div class="body"><div class="t" style="font-size:34px;margin-top:6px">Rest</div><div style="margin:10px -12px 0;height:4px;background:var(--k)"></div><div style="margin-top:12px;font-size:16px">Four days in a row, and your long run is tomorrow.</div><div class="g" style="margin-top:auto;padding:0 8px 16px;display:flex;gap:9px;align-items:center">${glyph('long', '#7fb1f5')}<span>Sun: 6.25 mi easy</span></div></div>`],
  knee: ['rest', () => wst('', '6:40') + `<div class="crn"><i style="top:26px"></i></div><div class="body"><div style="font-weight:600;font-size:16px;line-height:1.2">Left knee this morning?</div><div class="step" style="margin-top:14px"><button aria-label="Less" tabindex="-1">${ICON.minus}</button><b style="font-size:62px">1</b><button aria-label="More" tabindex="-1">${ICON.plus}</button></div><div class="g" style="text-align:center;margin-top:2px">of 10. Hardly there</div><button class="go" style="background:#fff" tabindex="-1">Next</button></div>`],
  face: ['quality', () => `<div class="body" style="inset:20px 14px 14px"><div style="display:flex;justify-content:space-between;align-items:flex-start"><div style="width:50px;height:50px;border-radius:50%;background:#1c2126;display:grid;place-items:center">${glyph('quality', '#ff8558')}</div><div style="text-align:right;color:#8d989f;font-size:14px;font-weight:600;padding-top:3px">Tue 9</div></div><div style="font-size:74px;font-weight:300;letter-spacing:-.03em;line-height:1;text-align:center;margin:6px 0 0;color:#dfe5e9">6:42</div><div style="margin-top:auto;border-radius:18px;background:#1c2126;padding:10px 14px 12px"><div style="font-weight:700;font-size:17px">Quality run</div><div style="font-size:14.5px;color:#d4dbe0">6 × 2 min, 42 min</div><div style="margin-top:6px">${runShape(DATA.quality, { w: 152, h: 20, fill: '#ff8558' }).replace('<svg', '<svg style="width:100%;height:20px"')}</div></div></div>`],
  stack: ['quality', () => `<div class="body" style="inset:26px 10px 10px"><div style="display:flex;justify-content:space-between;padding:0 14px;font-weight:600;color:#aeb8bf"><span>Tue 9</span><span>6:42</span></div><div style="background:var(--kd);border-radius:24px;padding:13px 14px 0;margin-top:9px;overflow:hidden;flex:none"><div style="font-weight:800;font-size:22px;font-stretch:125%;letter-spacing:-.03em">Quality run</div><div style="font-size:14.5px;margin:3px 0 9px">6 × 2 min hard, 42 min</div><div style="margin:0 -14px">${runShape(DATA.quality, { w: 188, h: 36, fill: 'var(--k)' }).replace('<svg', '<svg style="width:100%;height:36px"')}</div></div><div style="background:#1c2126;border-radius:24px 24px 0 0;margin:8px 5px -10px;padding:12px 14px;flex:1;color:#8d989f;font-size:14px">Another app</div></div>`],
  signs: ['rest', () => wst('', '6:41') + WATCH_SIGNS],
  groups: ['rest', () => wst('', '6:41') + `<div class="tb"><button aria-label="Back">${ICON.back}</button></div><div class="body"><div class="menu">${SIGNS.map(g => `<button>${g.t}</button>`).join('')}</div></div>`],
  limp: ['rest', () => wst('', '6:41') + `<div class="tb"><button aria-label="Back">${ICON.back}</button></div><div class="body"><div style="font-weight:600;font-size:16px">Limping</div><div class="menu" style="margin-top:7px">${SIGNS[0].o.map(o => `<button>${o[0]}</button>`).join('')}</div></div>`],
  feel: ['rest', () => wst('', '6:42') + `<div class="body"><div style="font-weight:600;font-size:16px">How do you feel?</div><div class="menu" style="margin-top:7px"><div style="display:grid;grid-template-columns:1fr 1fr;gap:6px"><button>Fine</button><button>Tired</button></div><button>Ill</button><button>Something feels wrong</button></div></div>`],
  wrong: ['rest', () => wst('', '6:42') + `<div class="tb"><button aria-label="Back">${ICON.back}</button></div>` + wrongMenu('data-x')],
  sos: ['rest', () => wst('', '6:42') + sosBody('data-x')],
  pickLift1: ['lift', () => wst('Today', '10:04') + `<div class="body"><div class="t" style="font-size:34px;margin-top:2px">Lift</div><div style="font-size:14.5px;margin-top:4px">40 min, as usual</div><div style="margin-top:12px;font-size:16px">First of your two lifts this week. Legs are fine today.</div><div class="g" style="margin-top:auto;padding:0 0 18px">Log it in StrongLifts. It shows up here by itself.</div></div>`],
};
const WATCH_SIGNS = `<div class="body"><div style="font-weight:600;font-size:16px">Any of these?</div><div class="g" style="font-size:13.5px;margin-top:3px;line-height:1.2">Limping, swelling, a warm or red calf, giving way, locking, numbness, a pop, or sore to walk or hop on</div><button class="go" style="background:#fff" data-r="none">None</button><button class="go" style="min-height:42px;font-size:17px;background:#23282d;color:#fff;margin-top:6px" data-r="yes">Yes, something</button></div>`;

/* Run demo: ours, Apple's, Apple's, ours. Pages are named, so a sign can branch off and come back */
const RUN = {
  p: 'pick', knee: 2, signs: [], group: 0, end: 'ok',
  go(a, n) {
    const next = { pick: 'appleStart', appleStart: 'appleRun', appleRun: 'done', done: 'knee', during: 'appleRun' };
    if (a === 'next') { if (this.p === 'knee') { if (this.knee >= 7) this.finish('stop'); else this.p = 'signs'; } else this.p = next[this.p]; }
    if (a === 'again') Object.assign(this, { p: 'pick', knee: 2, signs: [], end: 'ok' });
    if (a === 'more') this.knee = Math.min(10, this.knee + 1);
    if (a === 'less') this.knee = Math.max(0, this.knee - 1);
    if (a === 'none') this.finish(this.signs.length ? 'worse' : this.knee > 4 ? 'over' : 'ok');
    if (a === 'yes') this.p = 'groups';
    if (a === 'group') { this.group = n; this.p = 'sub'; }
    if (a === 'sign') { const [t, k] = SIGNS[this.group].o[n]; if (k === 'worse') { this.signs.push(t); this.p = 'also'; } else this.finish(k); }
    if (a === 'back') this.p = { sub: 'groups', groups: this.signs.length ? 'also' : 'signs', wrong: 'during', where: 'wrong' }[this.p];
    if (a === 'mid') this.p = 'during';
    if (a === 'wrong') this.p = 'wrong';
    if (a === 'sos') this.p = 'sos';
    if (a === 'sore') this.p = 'where';
    if (a === 'ill') this.p = 'illEnd';
    if (a === 'passed') this.p = 'passed';
    if (a === 'newspot') this.p = 'newspot';
    if (a === 'kneeNow') this.p = 'knee';
  },
  finish(k) { this.end = k; this.p = 'end'; },
  html() {
    const p = this.p, over = `<button class="go" data-r="again" style="background:#23282d;color:#fff;min-height:44px">Start over</button>`;
    const say = (t, s, x = '') => `<div class="body"><div class="t" style="font-size:24px">${t}</div><div style="margin-top:7px;font-size:15.5px">${s}</div>${x}${over}</div>`;
    const bk = `<div class="tb"><button data-r="back" aria-label="Back">${ICON.back}</button></div>`;
    if (p === 'pick') return wst('Today', '6:42') + `<div class="body"><div class="t">Quality run</div><div style="font-size:14.5px;margin-top:3px">6 × 2 min hard, 42 min</div>${wshape('quality', 38)}<div style="margin-top:8px;font-size:15px">You’re recovered, and this is your quality day.</div><button class="go" data-r="next">Start</button></div>`;
    if (p === 'appleStart') return wst('', '6:43') + `<div class="body"><div class="who">Apple’s Workout app</div><div class="ph1"><b>Quality run</b><br>Warm-up, 6 repeats, cool-down</div><button class="ph1" data-r="next">Apple’s start button</button></div>`;
    if (p === 'appleRun') return wst('', '7:02') + `<div class="body"><div class="who">Apple’s Workout app</div><div class="ph1">Step 6 of 13<br><b>2 min hard</b></div><div class="ph1">Time, pace, heart rate</div><button class="ph1" data-r="next">End the run</button></div>`;
    if (p === 'during') return wst('Today', '7:02') + `<div class="body"><div class="t" style="font-size:23px">Out on your run</div><div style="margin-top:6px;font-size:15px">The Workout app has it.</div><button class="go" style="min-height:52px;background:#fff;font-size:17px" data-r="wrong">Something feels wrong</button><button class="go" style="min-height:42px;font-size:16px;background:#23282d;color:#fff;margin-top:6px" data-r="next">Back to the run</button></div>`;
    if (p === 'wrong') return wst('', '7:02') + bk + wrongMenu('data-r');
    if (p === 'sos') return wst('', '7:02') + sosBody('data-r');
    if (p === 'passed') return wst('', '7:20') + say('No more today', 'Talk to a doctor before you train again, even if you feel fine now.');
    if (p === 'illEnd') return wst('', '7:20') + say('Rest until it passes', 'Tell the app when you’re better. The first run back is an easy one.');
    if (p === 'where') return wst('', '7:02') + bk + `<div class="body"><div style="font-weight:600;font-size:16px">Where?</div><div class="menu" style="margin-top:7px"><button data-r="kneeNow">Left knee<small>Already being watched</small></button><button data-r="newspot">Somewhere new</button></div></div>`;
    if (p === 'newspot') return wst('', '7:03') + say('No more running today', 'Describe it on your phone when you can. The plan updates from your answers.');
    if (p === 'done') return wst('', '7:26') + `<div class="body"><div class="t" style="font-size:24px">Quality run done</div><div style="margin-top:5px;font-size:15px">4.1 mi in 42:10</div>${wshape('quality', 26)}<div style="margin-top:8px;font-size:15px">All six hard parts finished.</div><button class="go" data-r="next">Check the knee</button></div>`;
    if (p === 'knee') return wst('', '7:26') + `<div class="crn"><i style="top:${26 - this.knee * 2.4}px"></i></div><div class="body"><div style="font-weight:600;font-size:16px;line-height:1.2">Left knee, at its worst on the run?</div><div class="step" style="margin-top:12px"><button data-r="less" aria-label="Less">${ICON.minus}</button><b style="font-size:62px">${this.knee}</b><button data-r="more" aria-label="More">${ICON.plus}</button></div><div class="g" style="text-align:center;margin-top:2px">of 10. Last time 2</div><button class="go" style="background:#fff" data-r="next">Next</button></div>`;
    if (p === 'signs') return wst('', '7:26') + WATCH_SIGNS;
    if (p === 'groups') return wst('', '7:26') + bk + `<div class="body"><div class="menu">${SIGNS.map((g, i) => `<button data-r="group" data-n="${i}">${g.t}</button>`).join('')}</div></div>`;
    if (p === 'sub') return wst('', '7:26') + bk + `<div class="body"><div style="font-weight:600;font-size:16px">${SIGNS[this.group].t}</div><div class="menu" style="margin-top:7px">${SIGNS[this.group].o.map((o, i) => `<button data-r="sign" data-n="${i}">${o[0]}</button>`).join('')}</div></div>`;
    if (p === 'also') return wst('', '7:26') + `<div class="body"><div class="g">${this.signs.join('. ')}</div><div class="t" style="font-size:22px;margin-top:6px">Anything else?</div><button class="go" style="background:#fff" data-r="none">No, that’s all</button><button class="go" style="min-height:44px;font-size:17px;background:#23282d;color:#fff;margin-top:6px" data-r="yes">Yes</button></div>`;
    const [t, s] = ANSWER[this.end], calm = this.end === 'ok' || this.end === 'over';
    return wst('', '7:27') + say(t, s, calm ? `<div class="g" style="margin-top:10px">Tomorrow</div><div style="display:flex;gap:9px;align-items:center;font-weight:600;font-size:17px;margin-top:2px">${glyph('lift', '#ffcb3a')}Lift A, 42 min</div>` : '');
  },
};
