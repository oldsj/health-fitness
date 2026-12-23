'use strict';

// Three bars below, four prisms above. In front the shared sloping cut
// widens toward the top. The large Sunday block spans the rear left corner.
function cube(host) {
  const size=111, loose=[177,75,0];
  const cut=(i,l,r,b,t,z,end,slant=0)=>({
    i,face:[[l,b],[r,b],[r+slant,t],[l+slant,t]],
    z,end
  });
  const blocks=[
    cut(0,0,.2,0,.33,0,1),cut(1,.2,.66,0,.33,0,1),cut(2,.66,1,0,.33,0,1),
    cut(6,0,.72,.33,1,0,.48),cut(5,.72,1,.33,1,0,.48),
    cut(4,0,.48,.33,1,.48,1),cut(3,.48,1,.33,1,.48,1)
  ];
  blocks[5].face[2][0]=.36;
  blocks[6].face[3][0]=.36;
  const canvas=document.createElement('canvas');
  const context=canvas.getContext('webgl2',{antialias:true,alpha:true});
  const camera=new THREE.OrthographicCamera(-175,175,102,-102,1,1500);
  camera.position.set(430,340,650);
  camera.lookAt(0,0,0);
  camera.updateMatrixWorld();
  const origin=[-70,-16,0];
  function project(x,y,z) {
    const v = new THREE.Vector3(...[x,y,z].map((n,i)=>(n-.5)*size+origin[i])).project(camera);
    return [175+v.x*175,102-v.y*102];
  }
  const anchor=project(0,0,0);
  const shift=project(...loose.map(x=>x/size)).map((n,i)=>n-anchor[i]);
  let renderer, scene, active;
  if (context) {
    renderer=new THREE.WebGLRenderer({canvas,context,antialias:true,alpha:true});
    renderer.setPixelRatio(2);
    renderer.setSize(350,204,false);
    scene=new THREE.Scene();
    scene.add(new THREE.HemisphereLight(0xfffdf9,0xd7e0ed,1.73));
    const key=new THREE.DirectionalLight(0xfff9ed,2.05);
    key.position.set(-390,430,510);
    scene.add(key);
    const group=new THREE.Group();
    group.position.set(...origin);
    scene.add(group);
    for (const box of blocks) {
      const shape=new THREE.Shape();
      box.face.forEach(([x,y],i)=>shape[i?'lineTo':'moveTo']((x-.5)*size,(y-.5)*size));
      shape.closePath();
      const geo=new THREE.ExtrudeGeometry(shape,{depth:(box.end-box.z)*size-3,
        bevelEnabled:true,bevelSize:1.1,bevelOffset:-1.7,bevelThickness:.96,bevelSegments:3});
      box.mesh=new THREE.Mesh(geo,new THREE.MeshStandardMaterial({roughness:.67}));
      box.mesh.position.z=(box.z-.5)*size+1.5;
      group.add(box.mesh);
      if (box.i===today) active=box.mesh;
    }
  }
  const bed=cut(-1,-.035,1.035,-.09,0,-.035,1.035);
  function faces({face,z,end},extra) {
    const pts=face.map(([x,y])=>project(x,y,end));
    const rear=face.map(([x,y])=>project(x,y,z));
    const side=[pts[1],pts[2],rear[2],rear[1]];
    const top=[pts[2],pts[3],rear[3],rear[2]];
    return `<g ${extra}><path d="${poly(side)}" style="filter:brightness(.78)"/><path d="${poly(top)}" style="filter:brightness(1.1)"/><path d="${poly(pts)}"/></g>`;
  }
  const parts=blocks.map(box=>{
    const {i,face,z,end}=box;
    const top=end<1;
    const x=face.reduce((sum,p)=>sum+p[0]/4,0);
    const pos=project(x,top ? 1 : (face[0][1]+face[2][1])/2,top ? (z+end)/2 : end);
    return `<g class="part day${i}" style="--fill:${week[i].fill};--mark:${week[i].ink}">
    ${renderer ? '' : faces(box,'class="solid"')}${stamp(i,...pos,i===0||i===5?.72:.88)}</g>`;
  });
  // After the run fits, show how the finished cube joins earlier weeks.
  const prior=faces(cut(-1,0,1,0,1,0,1),'fill="var(--base)"');
  const stack=`<g class="stack" transform="translate(230 35) scale(.34)">
    <g transform="translate(0 216)">${prior}</g>
    <g transform="translate(0 108)">${prior}</g>
    ${blocks.map(b=>faces(b,`fill="${week[b.i].fill}"`)).join('')}
    <path d="M117 65V-10" stroke="var(--ink)" stroke-width="5"/>
    <path d="M117 -10L169 6 117 23Z" fill="var(--ink)"/>
    </g>`;
  host.innerHTML=`<svg viewBox="0 0 350 204">${faces(bed,'fill="var(--base)"')}</svg>
    <svg viewBox="0 0 350 204">${parts.join('')}${stack}</svg>`;
  if (renderer) host.insertBefore(canvas,host.lastElementChild);
  const run=host.querySelector('.day3');
  const tower=host.querySelector('.stack');
  return (t,dark,done)=>{
    tower.style.visibility=done ? 'visible':'hidden';
    run.setAttribute('transform',`translate(${shift[0]*(1-t)} ${shift[1]*(1-t)})`);
    if (!renderer) return;
    for (const b of blocks) b.mesh.material.color.set(b.i>today && !done ?
      (dark ? '#50606c':'#d6dfe6') : week[b.i].fill);
    active.position.x=loose[0]*(1-t);
    active.position.y=loose[1]*(1-t);
    renderer.render(scene,camera);
  };
}
