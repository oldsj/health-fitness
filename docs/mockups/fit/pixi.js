'use strict';

// No Application ticker. The page asks for frames only during a landing.
async function makeRenderer(canvas, context, resolution) {
  const renderer = new PIXI.WebGLRenderer();
  await renderer.init({canvas, context, width, height, resolution, antialias:true,
    backgroundAlpha:0, preference:'webgl', eventMode:'none'});
  const stage = new PIXI.Container();
  let parts, lift;

  function set(layout, dark) {
    for (const g of stage.removeChildren()) g.destroy();
    lift = layout.lift;
    const inks = colors[dark ? 'dark':'light'];
    const gap = layout.zoom==='week' ? 3 : layout.zoom==='month' ? 2 : 1.3;
    parts = layout.pieces.map(p => {
      const g = new PIXI.Graphics();
      for (const [op,...coords] of p.path) {
        if (op==='M') g.moveTo(...coords);
        else if (op==='L') g.lineTo(...coords);
        else g.quadraticCurveTo(...coords);
      }
      g.closePath();
      if (p.waiting && !p.moving) g.stroke({color:inks[p.kind],width:gap*2,join:'round'});
      else if (p.future) g.stroke({color:inks.future,width:gap*.72,join:'round'});
      else g.fill(inks[p.kind]).stroke({color:dark ? '#0e1114':'#ffffff',width:gap,join:'round'});
      stage.addChild(g);
      return {p,g};
    });
  }

  function frame(t) {
    // Fall under constant acceleration. Each rebound has a shorter flight.
    const impact = .54;
    const time = t-impact;
    const hop = (start,duration,peak) => {
      const u = (time-start)/duration;
      return u>0 && u<1 ? 4*peak*u*(1-u) : 0;
    };
    const rise = time<0 ? lift*(1-(t/impact)**2) : hop(0,.29,9) + hop(.29,.17,2);
    const push = hop(0,.19,3.6) - hop(.19,.2,.6);
    for (const {p,g} of parts) {
      const distance = p.day-today;
      g.y = p.moving ? -rise : time>0 ? hop(0,.11,1.4) : 0;
      g.x = Math.abs(distance)===1 ? distance*push : 0;
    }
    renderer.render(stage);
  }
  return {set,frame};
}
