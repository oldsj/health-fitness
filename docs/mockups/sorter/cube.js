'use strict';

// The two cuts share the same camera, light and scale. One offscreen renderer
// supplies still frames for both previews and the whole stack.
const W=244,H=266;
function createStudio() {
  const canvas=document.createElement('canvas');
  const gl=canvas.getContext('webgl2',{antialias:true,alpha:true});
  const scene=new THREE.Scene();
  const camera=new THREE.OrthographicCamera(-W/2,W/2,H/2,-H/2,1,1600);
  camera.position.set(390,356,820);
  camera.lookAt(0,0,0);
  camera.updateMatrixWorld();
  const project=(x,y,z=80)=>{
    const v=new THREE.Vector3(x-80,y-80,z).project(camera);
    return [W/2+v.x*W/2,H/2-v.y*H/2];
  };
  const origin=project(0,0);
  const axis=(x,y)=>project(x,y).map((n,i)=>n-origin[i]);
  const basis=[...axis(1,0),...axis(0,-1)].join(' ');
  const layer=project(0,0)[1]-project(0,173)[1];
  let renderer;
  if(gl) {
    renderer=new THREE.WebGLRenderer({canvas,context:gl,alpha:true,antialias:true});
    renderer.setPixelRatio(2);
    renderer.setSize(W,H,false);
    const key=new THREE.DirectionalLight(0xfffcf1,2.3);
    key.position.set(-360,510,430);
    const rim=new THREE.DirectionalLight(0xe9f2ff,.78);
    rim.position.set(300,190,-360);
    scene.add(new THREE.HemisphereLight(0xfffefd,0xd6def0,1.62),key,rim);
  }

  // A shallow S along each shared edge. The two halves have equal area,
  // leaving the volume of a piece equal to its original share of the cube.
  function profile({w,h,left,right},bevel,depth=160) {
    const a=-w/2+.36,b=-a,c=-h/2+.36,d=-c;
    const r=Math.min(3,h*.1),wave=Math.min(7,h*.106);
    const path=new THREE.Shape();
    path.moveTo(a+r,c);
    path.lineTo(b-r,c);
    path.quadraticCurveTo(b,c,b,c+r);
    if(right) {
      path.quadraticCurveTo(b+wave,c*.55,b,0);
      path.quadraticCurveTo(b-wave,d*.55,b,d-r);
    } else path.lineTo(b,d-r);
    path.quadraticCurveTo(b,d,b-r,d);
    path.lineTo(a+r,d);
    path.quadraticCurveTo(a,d,a,d-r);
    if(left) {
      path.quadraticCurveTo(a-wave,d*.55,a,0);
      path.quadraticCurveTo(a+wave,c*.55,a,c+r);
    } else path.lineTo(a,c+r);
    path.quadraticCurveTo(a,c,a+r,c);
    path.closePath();
    return new THREE.ExtrudeGeometry(path,{depth:depth-2*bevel,
      bevelEnabled:true,bevelOffset:-bevel,bevelThickness:bevel,bevelSize:bevel,
      curveSegments:8,bevelSegments:5});
  }
  const cell=gl && profile({w:32,h:32},1.7,31.28);
  const base=gl && profile({w:170,h:11},1.7);
  function render(canvasOut,layout,tones,baseColor) {
    const group=new THREE.Group();
    const materials=new Map();
    const generated=[];
    function add(geo,color,x,y,z) {
      if(!materials.has(color)) materials.set(color,new THREE.MeshStandardMaterial({color,roughness:.53}));
      const mesh=new THREE.Mesh(geo,materials.get(color));
      mesh.position.set(x-80,y-80,z);
      group.add(mesh);
    }
    add(base,baseColor,80,-6.3,-80+1.7);
    layout.forEach((p,i)=>{
      if(!p.beams) {
        const geo=profile(p,2);
        generated.push(geo);
        add(geo,tones[i],p.cx,p.cy,-78);
      } else {
        for (const [x,y] of p.beams) {
          for(let z=0;z<5;z++) add(cell,tones[i],x*32+16,y*32+16,z*32-80+2.06);
        }
      }
    });
    scene.add(group);
    renderer.render(scene,camera);
    canvasOut.width=canvas.width;
    canvasOut.height=canvas.height;
    canvasOut.getContext('2d').drawImage(canvas,0,0);
    scene.remove(group);
    generated.forEach(g=>g.dispose());
    materials.forEach(m=>m.dispose());
  }
  // Project the same pieces onto the three visible faces without WebGL.
  function flat(layout,tones,baseColor) {
    const face=(pts,color,brightness)=>`<path d="M${pts.map(p=>project(...p).join(' ')).join('L')}Z" stroke="var(--paper)" stroke-width=".9" stroke-linejoin="round" fill="${color}" style="filter:brightness(${brightness})"/>`;
    function prism(x,y,w,h,z,depth,color,outer=false) {
      const r=x+w,t=y+h,f=z+depth;
      return (outer || r>=159.99 ? face([[r,y,f],[r,y,z],[r,t,z],[r,t,f]],color,.74):'')+
        (outer || t>=159.99 ? face([[r,t,f],[r,t,z],[x,t,z],[x,t,f]],color,1.07):'')+
        (outer || f===80 ? face([[x,y,f],[r,y,f],[r,t,f],[x,t,f]],color,1):'');
    }
    let out=prism(-5,-12,170,11,-80,160,baseColor,true);
    layout.forEach((p,i)=>{
      if(p.beams) {
        for(const [x,y] of p.beams) for(let z=0;z<5;z++) out+=prism(x*32,y*32,32,32,z*32-80,32,tones[i]);
      } else out+=prism(p.x,p.y,p.w,p.h,-80,160,tones[i]);
    });
    return out;
  }
  // Widen the seams between clusters on all three visible faces. Two days
  // of the same kind should still read as separate pieces.
  function seams(layout) {
    const owner=Array.from({length:5},()=>[]);
    layout.forEach(({beams},i)=>beams.forEach(([x,y])=>owner[x][y]=i));
    const segments=[];
    function trace(...points) {
      segments.push('M'+points.map(p=>project(...p).join(' ')).join('L'));
    }
    for(let x=0;x<5;x++) for(let y=0;y<5;y++) {
      const a=x*32,b=y*32;
      if(x && owner[x][y]!==owner[x-1][y]) {
        trace([a,b+(y===0?2:0)],[a,b+32]);
        if(y===4) trace([a,160],[a,160,-77]);
      }
      if(y && owner[x][y]!==owner[x][y-1]) {
        trace([a+(x===0?2:0),b],[a+32,b]);
        if(x===4) trace([160,b],[160,b,-77]);
      }
    }
    return `<path d="${segments.join('')}" fill="none" stroke="#10212d" stroke-opacity=".36" stroke-linecap="round" stroke-width="1.85"/>`;
  }
  function draw(host,model,style,progress,dark) {
    const {row,today}=model;
    const layout=style==='A'?chunks(model):clusters(model);
    const tones=row.map((d,i)=>{
      if(i<progress) return kinds[d.kind].fill;
      const neutral=(dark?['#48545f','#36414c']:['#d5dee5','#e6ecef'])[i%2];
      if(i!==today) return neutral;
      return '#'+[1,3,5].map(start=>{
        const channel=color=>parseInt(color.slice(start,start+2),16);
        return Math.round(.67*channel(neutral)+.33*channel(kinds[d.kind].fill)).toString(16).padStart(2,'0');
      }).join('');
    });
    const food=dark?'#758492':'#a5b4bd';
    const labels=layout.map(({cx,cy,size},i)=>{
      const kind=kinds[row[i].kind],placed=i<progress;
      const active=i===today && progress<=today;
      const scale=size/(row[i].kind==='long'?118:100);
      const ink=placed?kind.ink:active?kind.ink:dark?'#c4d2de':'#596b79';
      const paint=placed ? `fill="${ink}"`:`fill="${active?kind.fill:'none'}" stroke="${ink}" stroke-width="${active?7:8}"${active?' stroke-dasharray="16 11"':''}`;
      return `<g transform="matrix(${basis} ${project(cx,cy).join(' ')})"><path ${i===today?'class="destination"':''} d="${kind.d}" ${paint} transform="scale(${scale})" stroke-linejoin="round"/></g>`;
    }).join('');
    host.innerHTML=`${renderer?'<canvas></canvas>':''}<svg viewBox="0 0 ${W} ${H}">${renderer?'':flat(layout,tones,food)}${style==='B'?seams(layout):''}${labels}</svg>`;
    if(renderer) render(host.firstElementChild,layout,tones,food);
  }
  return {draw,layer};
}
