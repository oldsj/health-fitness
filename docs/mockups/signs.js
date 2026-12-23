/* The signs a check-in asks about, shared by phone and watch so the two can't drift.
   Each choice maps to one row in the two lists in recommendation.md. */
const SIGNS = [
  { t: 'Limping', o: [['Only when I run', 'worse'], ['When I walk too', 'stop'], ['Can’t put weight on it', 'stop']] },
  { t: 'Swollen, warm or red', o: [['A little swelling', 'worse'], ['A lot, or it came on fast', 'stop'], ['One calf sore, and swollen, warm or red', 'clot']] },
  { t: 'Sore to walk or hop', o: [['Walking hurts, no limp', 'worse'], ['Dull ache when I hop', 'worse']] },
  { t: 'Something sudden', o: [['Gave way or locked', 'stop'], ['A pop, with sudden pain', 'stop'], ['Numb or tingling', 'stop']] },
];
/* Asked instead of "sore to walk or hop" for the shin, foot, hip and groin */
const BONE = ['One sore spot on the bone that a fingertip covers?', 'Does it hurt at rest or at night?', 'Does normal walking hurt, past the first few steps?', 'Does hopping on that leg hurt sharply, or in one spot?'];

/* What the watch says after a check-in */
const ANSWER = {
  ok: ['Saved', 'Within your limit of 4. One more look tomorrow morning.'],
  over: ['Saved', 'Over your limit of 4. If it’s still sore tomorrow morning, there’s no run.'],
  worse: ['No running for now', 'It’s getting worse. Easy running comes back after two settled mornings in a row.'],
  stop: ['Stop running for now', 'Please have a doctor or physio look at it. Lifts that don’t load the knee are fine.'],
  clot: ['Get this checked today', 'Call your doctor now. A sore calf that’s swollen, warm or red shouldn’t wait.'],
};

/* "Something feels wrong", the same on Today, in a run and in a lift */
const wrongMenu = (attr) => `<div class="body" style="inset:40px 10px 6px"><div class="menu tight"><button ${attr}="sos">Chest pain, fainted or very short of breath</button><button ${attr}="sos">Back pain with numb or weak legs<small>Or numb between the legs, or new bladder or bowel trouble</small></button><div class="two"><button ${attr}="sore">A sore spot</button><button ${attr}="ill">Just ill</button></div></div></div>`;
const sosBody = (attr, extra = '') => `<div class="body"><div class="t" style="font-size:25px;color:#ff8a80">Stop now</div><div style="margin-top:7px;font-size:16px;font-weight:600">Call 911 or your local emergency number.</div><div class="g" style="margin-top:4px">Tell someone near you.${extra}</div><button class="go" style="background:#ff8a80;min-height:47px" ${attr}="call">Call 911</button><button class="go" style="min-height:40px;font-size:16px;background:#23282d;color:#fff;margin-top:6px" ${attr}="passed">It has passed</button></div>`;
