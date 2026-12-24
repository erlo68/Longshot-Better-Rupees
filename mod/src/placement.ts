import type { ActorInfo, BoneState, Rotation, Vec3 } from "longshot";

export const spawnedSilver = ":OpaqueSilver";

// Only files whose 3D model is the item. The chest reward is a distinct
// event object. The chest itself, song placeholders and signboards stay intact.
export const variants = new Map<string, number>([
  ["Obj_Rupee_Green",0], ["Obj_Rupee_Blue",1], ["Obj_Rupee_Red",2], ["Obj_Rupee_Purple",3],
  ["Obj_Rupee_Huge",4], ["Obj_Rupee_Orange",5], ["Obj_Rupee_Silver",6], ["Obj_Rupee_Gold",7],
  [spawnedSilver,6], ["Obj_RupeeToken_Silver",6], ["Obj_OrnamentalRupee_Green",0],
  ["Obj_OrnamentalRupee_Green_MiniGame",0], ["Obj_OrnamentalRupee_Blue_MiniGame",1],
  ["Obj_OrnamentalRupee_Red_MiniGame",2], ["Obj_MiniGame_ChoiceTreasure_HitPrize",7],
  ["TBox_Rupee_Green",0], ["TBox_Rupee_Blue",1], ["TBox_Rupee_Red",2],
  ["TBox_Rupee_Purple",3], ["TBox_Rupee_Gold",7],
]);

const rad = Math.PI / 180;
const zero = { x:0, y:0, z:0 };
const unit = { x:1, y:1, z:1 };
type Basis = { right: Vec3; up: Vec3; front: Vec3 };
type Frame = { axes: Basis; pos: Vec3; scale: Vec3 };

function basis(facing: Rotation | null): Basis {
  const {yaw=0,pitch=0,roll=0}=facing ?? {};
  const sy=Math.sin(yaw*rad), cy=Math.cos(yaw*rad);
  const sp=Math.sin(pitch*rad), cp=Math.cos(pitch*rad);
  const sr=Math.sin(roll*rad), cr=Math.cos(roll*rad);
  return {
    right:{x:cy*cr-sy*sp*sr, y:cp*sr, z:-sy*cr-cy*sp*sr},
    up:{x:-cy*sr-sy*sp*cr, y:cp*cr, z:sy*sr-cy*sp*cr},
    front:{x:sy*cp, y:sp, z:cy*cp},
  };
}
function rotate(b: Basis,p: Vec3) {
  return {
    x:b.right.x*p.x+b.up.x*p.y+b.front.x*p.z,
    y:b.right.y*p.x+b.up.y*p.y+b.front.y*p.z,
    z:b.right.z*p.x+b.up.z*p.y+b.front.z*p.z,
  };
}
function product(a: Vec3,b: Vec3) {
  return {x:a.x*b.x, y:a.y*b.y, z:a.z*b.z};
}
function at(f: Frame,p: Vec3) {
  const d=rotate(f.axes,product(f.scale,p));
  return {x:f.pos.x+d.x, y:f.pos.y+d.y, z:f.pos.z+d.z};
}
function child(parent: Frame, p: Vec3, rot: Rotation, scale: Vec3): Frame {
  const b=basis(rot);
  return {pos:at(parent,p), scale:product(parent.scale,scale), axes:{
    right:rotate(parent.axes,b.right), up:rotate(parent.axes,b.up), front:rotate(parent.axes,b.front)
  }};
}
function angles({right,up,front}: Basis) {
  const vertical=Math.abs(front.y)>0.99999;
  return [vertical ? Math.atan2(-right.z,right.x) : Math.atan2(front.x,front.z),
    Math.asin(Math.max(-1,Math.min(1,front.y))), vertical ? 0 : Math.atan2(right.y,up.y)];
}
function actorFrame(a: ActorInfo): Frame {
  return {pos:a.position!, axes:basis(a.rotation), scale:a.scale ?? unit};
}

export type Placement = {pos:Vec3; angles:number[]; scale:number; token:boolean};
export function placement(a: ActorInfo, root: BoneState | undefined, pivot: BoneState | undefined, turn:number): Placement {
  const token=a.file==="Obj_RupeeToken_Silver";
  // Ordinary gems are weighted to the elevated pivot. Silver tokens
  // have their height offset in the mesh, below a zero-height pivot.
  const base=child(actorFrame(a), root?.translation ?? zero, {
    yaw:turn, pitch:root?.rotation.pitch ?? 0, roll:root?.rotation.roll ?? 0
  },root?.scale ?? unit);
  const local=pivot ? child(base,pivot.translation,pivot.rotation,pivot.scale) : base;
  const offset=token ? 0.35194 : pivot ? 0 : 0.19850;
  return {pos:at(local,{x:0,y:offset,z:0}), angles:angles(local.axes),
    scale:local.scale.y*(token ? 0.29288/0.19128 : 1), token};
}

// A counter has one frame plus five independently animated sockets.
// Draw only explicitly occupied ones. Never hide the board or query
// the player's progress to guess at the visible count.
export function counterStones(a: ActorInfo, bones:readonly BoneState[], slots: readonly {name:string|null}[]): Placement[] {
  const filled = new Set<number>();
  for (const {name} of slots) {
    const m=/^SilverRupeeCounter_(Loop_0([1-5])|Get_0([1-5])_Ed)$/.exec(name ?? "");
    if (m) filled.add(Number(m[2] ?? m[3]));
  }
  if (!filled.size) return [];
  const large=a.file.endsWith("_02") || a.file.endsWith("_06");
  const frame=actorFrame(a), frames=new Map<number,Frame>();
  const out: Placement[]=[];
  for (const bone of bones) {
    const parent=bone.parent<0 ? frame : frames.get(bone.parent);
    if (!parent) continue;
    const here=child(parent,bone.translation,bone.rotation,bone.scale);
    frames.set(bone.index,here);
    const m=/^Body0([1-5])$/.exec(bone.name);
    if (!m || !filled.has(Number(m[1]))) continue;
    out.push({pos:at(here,{x:0,y:large?0.37716:0.35194,z:0}), angles:angles(here.axes),
      scale:here.scale.y*(large?0.33532:0.29288)/0.19128, token:true});
  }
  return out;
}
