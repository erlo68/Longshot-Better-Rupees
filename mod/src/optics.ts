import settings from "longshot/settings";
import { profile } from "longshot/storage";

export const seed = {
  rt_deep: true, rt_fresnel: false, shadow_strength: 20, caustics: 50, rt_caustics: true, refraction: 100,
  innerPaths: true, dispersion: true, absorption: true, scatter: true, micro: false,
  soft: true, shellFocus: true, washout: 20,
};
export type Optics = typeof seed;
const key = "betterRupeesRaytracing";
export function flags(rt:Optics) {
  return Number(rt.innerPaths) + 2*Number(rt.dispersion) + 4*Number(rt.absorption) + 8*Number(rt.scatter)
    + 16*Number(rt.micro) + 32*Number(rt.rt_deep) + 64*Number(rt.rt_fresnel) + 128*Number(rt.soft);
}
let changed: (()=>void) | undefined;
export function onOpticalChange(f:()=>void) { changed=f; }
export function readRays():Optics {
  const values = profile.get(key) as Partial<Optics> | null;
  if (!values || typeof values !== "object") return seed;
  const result={...seed};
  for (const id of Object.keys(seed) as (keyof Optics)[]) {
    const value=values[id];
    if (id==="washout" || id==="shadow_strength" || id==="caustics" || id==="refraction") {
      const step=id==="caustics" ? 10 : 5;
      if(typeof value==="number" && Number.isFinite(value))
        result[id]=Math.min(id==="caustics"?160:100,Math.max(0,step*Math.round(value/step)));
    } else if (typeof value==="boolean") result[id]=value;
  }
  return result;
}
export function writeRays(next:Optics) {
  profile.set(key,{...next});
  changed?.();
}

// null restores the mod.toml defaults, just like an individual row reset.
const general = [
  "raytracing","inner_cut","facet_detail","original_rupees","internal_cuts","echo_finish","edge_polish","color_density",
  "corner_glow","glass_roughness","halation","temporal_filter","motion_damping","exterior",
  "ior","thickness","strength","shine","spawn_color","spawn_count",
] as const;
export function resetGeneral() {
  for (const id of general) settings.set(id,null);
}
