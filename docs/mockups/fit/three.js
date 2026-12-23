'use strict';

// Orthographic throughout. XY holds the joinery, positive Z faces the viewer.
function makeRenderer(canvas, context, resolution) {
  const renderer = new THREE.WebGLRenderer({canvas,context,alpha:true,antialias:true});
  renderer.setPixelRatio(resolution);
  renderer.setSize(width,height,false);
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.PCFSoftShadowMap;
  const scene = new THREE.Scene();
  const camera = new THREE.OrthographicCamera(-width/2,width/2,height/2,-height/2,1,1500);
  camera.position.set(-118,265,720);
  camera.lookAt(0,0,0);
  const group = new THREE.Group();
  scene.add(group);
  const key = new THREE.DirectionalLight(0xfff7ed,2.15);
  key.position.set(-240,365,580);
  key.castShadow = true;
  Object.assign(key.shadow.camera,{left:-260,right:260,top:260,bottom:-260,near:10,far:1150});
  key.shadow.camera.updateProjectionMatrix();
  key.shadow.mapSize.set(1024,1024);
  key.shadow.normalBias = .4;
  key.shadow.bias = -.00015;
  const sky = new THREE.HemisphereLight(0xfffbf5,0xbbc5d5,1.78);
  const rim = new THREE.DirectionalLight(0xd9e8ff,.7);
  rim.position.set(180,-40,90);
  scene.add(key,sky,rim);
  const plane = new THREE.Mesh(new THREE.PlaneGeometry(900,900),
    new THREE.ShadowMaterial({opacity:.16,transparent:true}));
  plane.position.z = -1;
  plane.receiveShadow = true;
  scene.add(plane);

  let active, lift;
  function set(layout, dark) {
    for (const obj of group.children) {
      obj.geometry.dispose();
      obj.material.dispose();
    }
    group.clear();
    active = null;
    lift = layout.lift;
    plane.material.opacity = dark ? .38 : .16;
    const inks = colors[dark ? 'dark':'light'];
    const close = layout.zoom==='week', mid = layout.zoom==='month';
    const depth = close ? 31 : mid ? 15 : 8;
    const bevel = close ? 2.5 : mid ? .85 : .36;
    const gap = close ? 1.35 : mid ? .82 : .52;
    group.position.set(-depth*.09,depth*.19,-.2);
    for (const p of layout.pieces) {
      const shape = new THREE.Shape();
      for (const [op,x,y,a,b] of p.path) {
        if (op==='M') shape.moveTo(x-width/2,height/2-y);
        else if (op==='L') shape.lineTo(x-width/2,height/2-y);
        else shape.quadraticCurveTo(x-width/2,height/2-y,a-width/2,height/2-b);
      }
      shape.closePath();
      // The bevel grows outward. Start it inside the common seam.
      const geometry = new THREE.ExtrudeGeometry(shape,{
        depth:p.future ? depth*.22 : depth, curveSegments:close ? 8 : 2,
        bevelEnabled:true, bevelSize:bevel, bevelOffset:-bevel-gap,
        bevelThickness:bevel, bevelSegments:close ? 4 : 2
      });
      const ink = new THREE.Color(p.future ? inks.wood : inks[p.kind]);
      const raised = p.waiting && !p.moving;
      if (raised) ink.lerp(new THREE.Color(inks.wood),.65);
      const material = new THREE.MeshStandardMaterial({color:ink,roughness:.76,metalness:0});
      const obj = new THREE.Mesh(geometry,material);
      obj.castShadow = true;
      obj.receiveShadow = true;
      obj.position.z = bevel + (raised ? depth : 0);
      if (p.moving) active = {obj,base:bevel};
      group.add(obj);
    }
  }

  function frame(t) {
    if (active) {
      // First slide above the socket, then seat the block flush with its neighbors.
      const ease = x => x*x*(3-2*x);
      const down = ease(Math.min(t/.78,1));
      const press = ease(Math.max(0,(t-.64)/.36));
      active.obj.position.y = lift*(1-down);
      active.obj.position.z = active.base + 28*(1-press);
    }
    renderer.render(scene,camera);
  }
  return {set,frame};
}
