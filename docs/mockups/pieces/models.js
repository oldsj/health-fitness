'use strict';

// A rounded rectangle swept from front to back. Each ring describes an inset,
// its distance behind the face, and the outward and forward normal components.
// Explicit normals keep even the broad ceramic bevels smooth in grazing light.
function surface(piece,set) {
  const {w,h,r} = piece;
  const b = set.bevel, half = depth/2;
  const rim = [];
  if (set.chamfer) {
    // A wide plane between two small, rolled edges.
    rim.push([b,0,0,1],[b-.45,.09,.38,.924],[b-.84,.36,.707,.707],
      [.36,b-.84,.707,.707],[.09,b-.45,.924,.38],[0,b,1,0]);
  } else {
    for (let j=0; j<=8; j++) {
      const angle = j*Math.PI/16, s=Math.sin(angle), c=Math.cos(angle);
      rim.push([b*(1-s),b*(1-c),s,c]);
    }
  }
  const rings = [null,...rim,...rim.toReversed().map(([inset,z,a,n])=>[inset,depth-z,a,-n]),null];
  const steps=10, count=(steps+1)*4;
  const mesh = new THREE.PlaneGeometry(1,1,count,rings.length-1);
  const {position,normal} = mesh.attributes;
  for (let k=0; k<rings.length; k++) {
    for (let j=0; j<=count; j++) {
      const i = k*(count+1)+j;
      if (!rings[k]) {
        position.setXYZ(i,0,0,k ? -half:half);
        normal.setXYZ(i,0,0,k ? -1:1);
        continue;
      }
      const [inset,z,outward,forward] = rings[k];
      const side = Math.floor((j%count)/(steps+1));
      const angle = Math.PI/2*(side+(j%(steps+1))/steps);
      const x = (side===0 || side===3 ? 1:-1)*(w/2-r);
      const y = (side<2 ? 1:-1)*(h/2-r);
      const cx=Math.cos(angle), cy=Math.sin(angle);
      position.setXYZ(i,x+(r-inset)*cx,y+(r-inset)*cy,half-z);
      normal.setXYZ(i,outward*cx,outward*cy,forward);
    }
  }
  return mesh;
}

function extrude(path,thickness,bevel=0) {
  const shape = new THREE.Shape();
  for (const [op,x,y,a,b] of path) {
    if (op==='M') shape.moveTo(x,-y);
    else if (op==='L') shape.lineTo(x,-y);
    else shape.quadraticCurveTo(x,-y,a,-b);
  }
  shape.closePath();
  return new THREE.ExtrudeGeometry(shape,{
    depth:thickness-2*bevel,curveSegments:6,bevelEnabled:bevel>0,
    bevelOffset:-bevel,bevelSize:bevel,bevelThickness:bevel,bevelSegments:4
  });
}

// One WebGL context for all three examples. Each visible canvas keeps its own
// last frame. Nothing needs a running loop when the pieces are at rest.
function studio() {
  const canvas = document.createElement('canvas');
  const context = canvas.getContext('webgl2',{alpha:true,antialias:true});
  if (!context || !window.THREE) return null;
  const renderer = new THREE.WebGLRenderer({canvas,context,alpha:true,antialias:true});
  // The same 2x buffer also smooths the stamps on low-density screens.
  renderer.setPixelRatio(2);
  renderer.setSize(W,H,false);
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.PCFSoftShadowMap;

  const camera = new THREE.OrthographicCamera(-W/2,W/2,H/2,-H/2,1,1600);
  camera.position.set(-62,326,760);
  camera.lookAt(0,95,0);
  const scene = new THREE.Scene();
  const daylight = new THREE.HemisphereLight(0xfffcf5,0xc6cfe1,1.45);
  const key = new THREE.DirectionalLight(0xfff6e8,2.15);
  key.position.set(-310,390,490);
  key.castShadow = true;
  Object.assign(key.shadow.camera,{left:-225,right:225,top:220,bottom:-180,near:1,far:1000});
  key.shadow.camera.updateProjectionMatrix();
  key.shadow.mapSize.set(1024,1024);
  key.shadow.normalBias=.28;
  key.shadow.bias=-.00015;
  const fill = new THREE.DirectionalLight(0xdce8ff,.85);
  fill.position.set(240,75,160);
  const edge = new THREE.DirectionalLight(0xfffaf2,.54);
  edge.position.set(35,160,-135);
  scene.add(daylight,key,fill,edge);
  const models = new Map();

  function solid(parent,geometry,material,x,y,z,shadow=true) {
    const m = new THREE.Mesh(geometry,material);
    m.position.set(x,y,z);
    m.castShadow = shadow;
    m.receiveShadow = shadow;
    parent.add(m);
    return m;
  }

  function prepare(sample) {
    const {row,set,dark,finished} = sample;
    const group = new THREE.Group();
    group.position.x = -W/2;
    const base = new THREE.MeshStandardMaterial({color:dark ? '#566574':'#c1cbd1',roughness:.72});
    solid(group,extrude(footing(row),depth+4,1.35),base,0,baseH,-depth/2-2+1.35);
    // A darker floor in the recess lets its depth read against a white page.
    const recess = new THREE.MeshStandardMaterial({color:dark ? '#334250':'#93a1ac',roughness:.88});
    const back = new THREE.MeshStandardMaterial({color:dark ? '#17202a':'#52606a',roughness:.95});
    let loose;
    for (const p of row) {
      const part = new THREE.Group();
      solid(group,extrude(box(-p.peg.w/2,0,p.peg.w,1,.36),depth+2),
        recess,p.x,baseH-p.peg.h-.34,-depth/2-1);
      solid(group,extrude(box(-p.peg.w/2,0,p.peg.w,p.peg.h+.4,.45),1.5),
        back,p.x,baseH,-depth/2-1);
      part.position.set(p.x,baseH+.4,0);
      group.add(part);
      if (p.i===today) loose=part;
      const muted = p.i>today && !finished;
      const tone = types[p.kind];
      const ink = muted ? (dark ? '#a7b2bf':'#74808d') : tone.ink;
      const paint = muted ? (dark ? '#3d4c58':'#d6dfe4') : tone.color;
      const mat = new THREE.MeshStandardMaterial({color:paint,roughness:set.chamfer ? .43:.62});
      solid(part,surface(p,set),mat,0,p.h/2,0);
      const peg = box(-p.peg.w/2,-5,p.peg.w,5+p.peg.h,1.3);
      const foot = new THREE.MeshStandardMaterial({color:new THREE.Color(paint).multiplyScalar(.78),roughness:.76});
      solid(part,extrude(peg,depth-5,.7),foot,0,0,-depth/2+3.2);
      const stamp = new THREE.MeshBasicMaterial({color:ink});
      for (const path of marks[p.kind]) {
        solid(part,extrude(path,.14),stamp,0,p.h/2,depth/2+.03,false);
      }
    }
    return {group,loose};
  }

  function dispose() {
    for (const {group} of models.values()) {
      group.traverse(item=>{
        if (item.isMesh) {
          item.geometry.dispose();
          item.material.dispose();
        }
      });
    }
    models.clear();
  }
  function draw(sample,rise) {
    if (!models.has(sample)) models.set(sample,prepare(sample));
    const {group,loose} = models.get(sample);
    loose.position.y = baseH+.4+rise;
    scene.add(group);
    renderer.render(scene,camera);
    scene.remove(group);
    const output = sample.canvas;
    if (output.width!==canvas.width || output.height!==canvas.height) {
      output.width=canvas.width;
      output.height=canvas.height;
    }
    const ctx = output.getContext('2d');
    ctx.clearRect(0,0,output.width,output.height);
    ctx.drawImage(canvas,0,0);
  }
  return {draw,dispose,canvas};
}
