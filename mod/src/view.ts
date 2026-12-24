// camera.state() describes the gameplay eye. The built-in Free camera
// replaces the final view matrix afterwards. ui.project() uses that matrix,
// including when a point is outside the picture. Recover it once per frame
// and use it for the centre, scale, depth, shading and ground of every gem.
type Point = {x:number;y:number;z:number};
type Screen = {width:number;height:number;scale:number};
type Image = {x:number;y:number;behind:boolean};
type Project = (p:Point)=>Image|null;
type View = {position:Point;target:Point;fov:number|null};
export type Frame = {eye:Point;forward:Point;right:Point;up:Point;tanY:number;aspect?:number};
const xyz=(x:number,y:number,z:number)=>({x,y,z});
const dot=(a:Point,b:Point)=>a.x*b.x+a.y*b.y+a.z*b.z;
const length=(a:Point)=>Math.hypot(a.x,a.y,a.z);
const add=(a:Point,b:Point,k:number)=>xyz(a.x+k*b.x,a.y+k*b.y,a.z+k*b.z);
const scale=(a:Point,k:number)=>xyz(k*a.x,k*a.y,k*a.z);
const dirs=[xyz(1,1,1),xyz(1,-1,-1),xyz(-1,1,-1),xyz(-1,-1,1)];

export function gameplayFrame(view:View):Frame|null {
  const d=add(view.target,view.position,-1);
  const h=Math.hypot(d.x,d.z);
  if (!view.fov || h<0.0001) return null;
  const forward=scale(d,1/length(d));
  const right=xyz(-d.z/h,0,d.x/h);
  const up=xyz(-forward.y*d.x/h,h/length(d),-forward.y*d.z/h);
  return {eye:view.position,forward,right,up,tanY:Math.tan(view.fov*Math.PI/360)};
}

function measure(base:Point,p:Image,step:number,project:Project):Frame|null {
  // Opposite displacements have projected lengths proportional to
  // 1/(Z +/- dz). Their relative difference gives dz/Z without a depth API.
  // Four tetrahedron directions sum to zero. Replace the least reliable
  // measurement (a ray parallel to the view has no screen displacement).
  const samples=[];
  let weakest=0, sum=0;
  for (const dir of dirs) {
    const plus=project(add(base,dir,step)), minus=project(add(base,dir,-step));
    if (!plus || !minus || plus.behind || minus.behind) return null;
    const a=Math.hypot(plus.x-p.x,plus.y-p.y);
    const b=Math.hypot(minus.x-p.x,minus.y-p.y);
    const k=a+b>1e-10 ? (b-a)/(a+b) : 0;
    samples.push({dir,plus,minus,k,span:a+b});
    if (a+b<samples[weakest].span) weakest=samples.length-1;
    sum+=k;
  }
  samples[weakest].k-=sum;
  let f=xyz(0,0,0), x=xyz(0,0,0), y=xyz(0,0,0);
  for (const {dir,plus,minus,k} of samples) {
    if (Math.abs(k)>=1) return null;
    f=add(f,dir,k);
    x=add(x,dir,((plus.x-p.x)*(1+k)-(minus.x-p.x)*(1-k))/2);
    y=add(y,dir,((p.y-plus.y)*(1+k)-(p.y-minus.y)*(1-k))/2);
  }
  // Sum(dir * transpose(dir)) = 4 I. The two screen derivatives have
  // a component along forward equal to the negative image-plane offset.
  const norm=length(f);
  if (!(norm>1e-9)) return null;
  const z=4*step/norm, forward=scale(f,1/norm);
  const sx=dot(x,forward), sy=dot(y,forward);
  const r=add(x,forward,-sx), u=add(y,forward,-sy);
  const rx=length(r), uy=length(u);
  if (!(rx>0 && uy>0) || Math.abs(rx/uy-1)>0.001) return null;
  const right=scale(r,1/rx), up=scale(u,1/uy);
  if (Math.abs(dot(right,up))>0.001) return null;
  const eye=add(add(add(base,forward,-z),right,z*sx/rx),up,z*sy/uy);
  // Longshot uses a 1080-unit reference height and holds width on
  // narrower displays. The fragment shader applies that correction once.
  const tanY=540*norm/uy;
  if (!(tanY>0.01 && tanY<24 && Number.isFinite(length(eye)))) return null;
  // The actual projection can be wider than the temporary output
  // texture on the first frame or a new profile's first launch.
  const cx=p.x+sx/norm, cy=p.y-sy/norm;
  const aspect=cx/cy;
  return {eye,forward,right,up,tanY,aspect};
}

export function renderedFrame(view:View,anchor:Point,project:Project,screen:Screen|null):Frame|null {
  const normal=gameplayFrame(view);
  if (!normal) return null;
  const middle=add(normal.eye,normal.forward,4);
  const p=project(middle);
  if (!p) return normal;
  if (!p.behind) {
    // Common path. Check an off-axis point too, since moving straight
    // along the optical axis leaves the centre exactly where it was.
    if (screen && screen.scale>0) {
      const cx=screen.width/(2*screen.scale), cy=screen.height/(2*screen.scale);
      if (Math.hypot(p.x-cx,p.y-cy)<0.06) {
        const q=project(add(add(middle,normal.right,1),normal.up,1));
        const pixels=135/normal.tanY;
        if (q && !q.behind && Math.hypot(q.x-cx-pixels,q.y-cy+pixels)<0.06) return {...normal,aspect:cx/cy};
      }
    }
    const frame=measure(middle,p,1,project);
    if (frame) return frame;
  }
  // Looking back towards the player or flying past the gameplay camera.
  // At least one of these four probes is well in front for every view
  // within the entire 30 m pickup range, even if the pickup is behind us.
  for (const dir of dirs) {
    const base=add(anchor,dir,96);
    const q=project(base);
    if (!q || q.behind) continue;
    const frame=measure(base,q,8,project);
    if (frame) return frame;
  }
  return normal;
}

export function inView(frame:Frame,p:Point) {
  const d=add(p,frame.eye,-1);
  return xyz(dot(d,frame.right),dot(d,frame.up),dot(d,frame.forward));
}

// A turn about forward leaves the heading unchanged. Recover that turn from
// both measured axes even when the camera is looking almost straight down.
// Match light.glsl: 16 bits of heading and 14 of roll in one finite word.
export function lightOrientation(v:Frame):number {
  const heading=Math.atan2(v.forward.z,v.forward.x);
  const levelRight=xyz(-Math.sin(heading),0,Math.cos(heading));
  const roll=Math.atan2(-dot(v.up,levelRight),dot(v.right,levelRight));
  const turn=(angle:number,steps:number)=>Math.round(angle*steps/(2*Math.PI)) & (steps-1);
  return turn(heading,65536) + 65536*turn(roll,16384);
}

// Effects are published for the next scene. Move the last measured
// camera by one rigid step, including the arc when orbiting a target.
// Reset on discontinuities instead of extending a cut or teleport.
export function nextCamera(last:Frame|undefined, v:Frame):Frame {
  if (!last || Math.abs((last.aspect??0)-(v.aspect??0))>.002 || Math.abs(v.tanY-last.tanY)>.09 ||
      dot(last.forward,v.forward)<.94 || dot(last.right,v.right)<.94) return v;
  const travel=add(v.eye,last.eye,-1);
  if (length(travel)>2.5) return v;
  function step(d:Point){
    return add(add(scale(v.right,dot(d,last!.right)),v.up,dot(d,last!.up)),v.forward,dot(d,last!.forward));
  }
  return {...v,eye:add(v.eye,step(travel),1),right:step(v.right),up:step(v.up),forward:step(v.forward)};
}

// Convert movement to a fraction of the displayed height. Do not mix
// past colors into the frame, which would add trails of its own.
export function motionAmount(last:Frame|undefined,v:Frame){
  if (!last) return 0;
  const rotation=Math.max(length(add(v.forward,last.forward,-1)),length(add(v.right,last.right,-1)));
  const shift=length(add(v.eye,last.eye,-1))/3;
  return Math.min(1,(rotation+shift+Math.abs(v.tanY-last.tanY))/(0.14*v.tanY));
}
