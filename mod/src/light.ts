import { readRays, type Optics } from "./optics.ts";
import { has, type ActorInfo } from "longshot";
import { list, pose } from "longshot/actors";
import camera from "longshot/camera";
import { project as onScreen, screen } from "longshot/ui";
import { nextCamera, motionAmount, lightOrientation, renderedFrame, inView, type Frame } from "./view.ts";
import { state, update } from "longshot/game";
import gfx from "longshot/gfx";

import log from "longshot/log";
import settings from "longshot/settings";
import { now } from "longshot/time";

import { variants, spawnedSilver, placement } from "./placement.ts";
import { LightPasses, limitedPose } from "./light-budget.ts";

// Bias a 30-bit word into the finite, normal range of an IEEE float.
// No precision is lost when the JS number is converted back to f32.
const floats = new Float32Array(1);
const words = new Uint32Array(floats.buffer);
function word(payload: number) {
  words[0] = 0x30000000 + payload;
  return floats[0];
}
const wrap = (t: number, count: number) => Math.round(t * count) & (count - 1);
const clamp = (n: number, max: number) => Math.min(max, Math.max(0, Math.round(n)));

// Quantize once for both the CPU gate and the shader. Full transmission
// with zero tint removes the studio light, including its spill.
function bloomLevel() {
  if (settings.get("glass_roughness") === 100 || settings.get("shine") === 0) return 0;
  const tint = Math.min(1,settings.get("color_density") / 30);
  const clear = settings.get("strength")/100 * (1 - tint*tint*(3-2*tint));
  return Math.round(settings.get("halation") * (1-clear) / 10);
}

// Pack the measured lens, source aspect and washout in one positive
// normal float. Exact multiples of 1/90 include 16:9, 43:18 and 32:9.
// Leave other ratios to textureSize. Even the maximum code stays finite.
function lensSize(tanY:number,rt:Optics,aspect=0,stability=0) {
  const width=Math.round(aspect*90);
  const wide=width>=120 && width<=288 && Math.abs(width-aspect*90)<0.002 ? width-119 : 0;
  if (!wide && rt.washout===0 && stability===0) return tanY;
  const levels=wide*21+Math.round(rt.washout/5);
  // Low three bits carry temporal filtering. FOV resolution is 1/180 degree.
  words[0]=0x42000000 + levels*262144 + 8*clamp(Math.atan(tanY)*64800/Math.PI,32399)+stability;
  return floats[0];
}

// The exterior pass only needs ground intensity. The material shader
// handles internal caustics separately. 16 pitch bits, 4 cut/finish bits,
// 34 ground codes and 21 bloom levels fit in 30 bits (34*21 < 1024).
function elevation(up:number, options:number, focus:number, trace:boolean, bloom:number) {
  const ground = focus + (trace && focus > 0 ? 17 : 0);
  const pitch = 32768 + Math.round(Math.asin(Math.max(-1, Math.min(1, up))) * 65534 / Math.PI);
  return word(pitch + 65536 * (options + 16 * (ground + 34*bloom)));
}

type Candidate = {

  token: boolean;
  x: number;
  y: number;
  z: number;
  scale: number;
  kind: number;
  angles: number[];
};

function encode(group: Candidate[], start: number, size: number) {
  const x = [0, 0, 0, 0], y = [0, 0, 0, 0], z = [0, 0, 0, 0];
  for (let lane = 0; lane < size; lane++) {
    const p = group[start + lane];
    const [yaw, pitch, roll] = p.angles;
    // Slopes preserve the projected centre independently of z precision.
    const sx = clamp(32768 + 8192 * p.x / p.z, 65535);
    const sy = clamp(32768 + 8192 * p.y / p.z, 65535);
    const dist = clamp(Math.sqrt(2 * p.z) * 1024, 8191);
    const ticks = clamp(p.scale * 64, 255);
    const scale = ticks >>> 2;
    // Opposite faces match, so roll only needs a half-turn.
    const turn=wrap(yaw/(2*Math.PI),8192);
    x[lane] = word(sx + 65536 * turn);
    y[lane] = word(sy + 65536 * clamp(512 + pitch * 1022 / Math.PI, 1023) + 67108864 * p.kind);
    z[lane] = word(dist + 8192 * scale + 524288 * wrap(roll / Math.PI, 1024));
    // x selects the deeper puzzle token. The remaining two signs
    // retain the low scale bits without reducing the batch size.
    if (p.token) x[lane] *= -1;
    if (ticks & 2) y[lane] *= -1;
    if (ticks & 1) z[lane] *= -1;
  }
  return {x, y, z};
}

function controls() {
  // Mixed radix keeps all six independent sliders in 29 bits.
  let value = settings.get("ior") - 100;
  value = value * 101 + settings.get("color_density");
  value = value * 21 + (settings.get("internal_cuts") ? Math.round(settings.get("facet_detail") / 5) : 0);
  value = value * 21 + Math.round(settings.get("glass_roughness") / 5);
  value = value * 41 + Math.round(settings.get("shine") / 5);
  return word(value);
}

const pool = new LightPasses(() => {
  const fx = gfx.effect({shader:"effects/light.glsl",at:"beforeUpscale",inputs:["depth"]});
  try {
    fx.setEnabled(false);
    return fx;
  } catch (error) {
    fx.release();
    throw error;
  }
}, error => log.warn(`Exterior lighting unavailable: ${error}`));
const passes = pool.passes;
const enabled:boolean[]=[];
let lastView:Frame|undefined;
let previousMode="";
let previousTime=now(), motion=0;
let noAlias=false;
function off(){
  for (let i=0;i<passes.length;i++) {
    if(enabled[i]) passes[i].setEnabled(false);
    enabled[i]=false;
  }
}
export function attachLight(stabilize:(level:number)=>void, canLight:(kind:number, token:boolean)=>boolean) {
  settings.changed.on(["exterior","original_rupees"], () => {
    if (!settings.get("exterior") || settings.get("original_rupees")) {
      pool.releaseAll(fx => fx.release());
      enabled.length=0;
    }
  });
  update.on(() => {
    const time=now(), previousTick=previousTime;
    const delta=Math.min(0.1,Math.max(0,(time-previousTime)/1000));
    previousTime=time;
    const mode=state().mode;
    if (settings.get("original_rupees") ||
        (mode!=="play" && mode!=="paused" && mode!=="movie")) {
      off(); lastView=undefined; motion=0; return;
    }
    const rt=readRays(), tracing=settings.get("raytracing");
    const bloom=bloomLevel();
    const focus=tracing ? Math.round(rt.caustics/10) : 0;
    const exterior=settings.get("exterior") && settings.get("strength")>0 && (focus>0 || bloom>0);
    const pressure=settings.get("motion_damping")/100;
    const temporal=settings.get("temporal_filter");
    const floor=temporal===2 ? 5 : temporal===1 ? 2 : 0;
    if (!exterior && pressure===0) {
      off(); lastView=undefined; motion=0; stabilize(floor); return;
    }
    const view=camera.state();
    if (previousMode!==mode || time-previousTick>200) {lastView=undefined;motion=0;}
    previousMode=mode;
    let measured:Frame|null|undefined;
    let frameView:Frame|null|undefined;
    const cut = settings.get("inner_cut");
    const echo = settings.get("echo_finish");

    const candidates: Candidate[] = [];
    // Collect visible actors of every supported family before limiting pose
    // work. Freecam can have a different eye than the gameplay camera.
    const nearby: {actor:ActorInfo; kind:number; distance:number}[] = [];
    for (const [file,kind] of variants) {
      const token=file==="Obj_RupeeToken_Silver";
      if (file!==spawnedSilver && !token && !file.startsWith("Obj_Rupee_")) continue;
      if ((file===spawnedSilver && noAlias) || !canLight(kind,token)) continue;
      let matches:readonly ActorInfo[];
      try { matches=list({file,limit:1024}); }
      catch(error) {
        if(file!==spawnedSilver) throw error;
        noAlias=true;
        continue;
      }
      for (const a of matches) {
        if (!a.visible || !a.position || (file!==spawnedSilver && a.file!==file) || !view?.fov) continue;
        if (frameView===undefined) {
          measured=renderedFrame(view,a.position,onScreen,screen());
          frameView=measured ? nextCamera(lastView,measured) : null;
        }
        if (!frameView) continue;
        const {x,y,z}=inView(frameView,a.position);
        // Keep a margin for the elevated pivot and animated bones.
        const margin=2.5;
        if (z < -margin || z>30+margin || Math.abs(x)>4*Math.max(z,0)+margin ||
            Math.abs(y)>Math.max(z,0)*Math.min(4,1.85*frameView.tanY)+margin) continue;
        nearby.push({actor:a,kind,distance:x*x+y*y+z*z});
      }
    }
    const tanY=frameView?.tanY ?? 1;
    const up=frameView?.forward.y ?? 0;
    motion=measured ? Math.max(motionAmount(lastView,measured),motion*Math.exp(-16*delta)) : 0;
    lastView=measured ?? undefined;
    const stability=floor+Math.round((7-floor)*motion*pressure);
    stabilize(stability);
    if (!exterior || !frameView) {off();return;}

    // Try the closest 64 poses first. Up to 64 additional actors can fill
    // unused slots using their root transforms without further pose reads.
    nearby.sort((a,b)=>a.distance-b.distance);
    const readPose=has("actors.pose") ? limitedPose(pose) : null;
    for (let i=0;i<Math.min(nearby.length,128);i++) {
      const {actor:a,kind}=nearby[i];
      if (!canLight(kind,a.file==="Obj_RupeeToken_Silver")) continue;
      const bones=readPose?.(a.actor) ?? null;
      const root=bones?.find(b=>b.name==="Root"), pivot=bones?.find(b=>b.name==="Skl_Root");
      const {scale,angles,pos,token}=placement(a,root,pivot,root?.rotation.yaw ?? 0);
      if (!(scale>=0.015625 && scale<4)) continue;
      const {x,y,z}=inView(frameView,pos);
      const r=0.192*scale;
      if (z<=0.04 || z>30 || Math.abs(x)>3.999*z || Math.abs(y)>3.999*z ||
          Math.abs(y)>1.85*tanY*z+2*r || Math.abs(x)>3.75*tanY*z+3*r) continue;
      candidates.push({x,y,z,scale,kind,angles,token});
    }
    const distance=(p:Candidate)=>p.x*p.x+p.y*p.y+p.z*p.z;
    candidates.sort((a,b)=>distance(a)-distance(b));
    pool.allocate(Math.ceil(candidates.length/8));
    const count=Math.min(candidates.length,passes.length*8);
    candidates.length=count;
    // The effect composites the retained groups from far to near.
    candidates.sort((a,b)=>a.z-b.z);
    const needed = Math.ceil(count / 8);
    // The signs of Y and Z select a wide emitter and the internal cut.
    const options = cut + (echo ? 8 : 0);
    const inner = rt.innerPaths && settings.get("internal_cuts");
    const frame = [
      lensSize(tanY,rt,frameView.aspect,stability),
      (rt.soft ? -1 : 1)*elevation(up,options,focus,rt.rt_caustics,bloom),
      (inner ? -1 : 1)*word(lightOrientation(frameView)),
      controls(),
    ];
    for (let i = 0; i < passes.length; i++) {
      const fx = passes[i];
      if (i >= needed) {
        if (enabled[i]) fx.setEnabled(false);
        enabled[i] = false;
        continue;
      }
      const start = 8 * (needed - 1 - i);
      const size = Math.min(8, count - start);
      const a = encode(candidates, start, Math.min(4, size));
      const b = encode(candidates, start + 4, Math.max(0, size - 4));
      fx.set({viewFrame: frame, ax:a.x, ay:a.y, az:a.z, bx:b.x, by:b.y, bz:b.z});
      if (!enabled[i]) fx.setEnabled(true);
      enabled[i] = true;

    }
  });
}
