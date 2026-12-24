import "./ray-menu.tsx";
import { readRays, flags, onOpticalChange } from "./optics.ts";
import { attachLight } from "./light.ts";
import gfx from "longshot/gfx";
import settings from "longshot/settings";
import log from "longshot/log";
import { update } from "longshot/game";
import { MaterialBindings } from "./bindings.ts";

// The game can switch existing pickups to a fade program while spawning.
// Match both passes to the same index stream. Only the puzzle token uses
// a wildcard, restricted to its own 312-index mesh and vertex stride.
const pickup = {indices:96, stride:24, indexHash:"4e3527114946839a"};
const token = {indices:312, stride:24, indexHash:"23e866b4272ab15c"};
const silver = 4096, dyedFade = 8192, gold = 12288, puzzle = 16384;
const programs = [
  {key:"a5ab9e9efb5f0553", mode:0, mesh:pickup, family:"dyed"},
  {key:"3ec004c5a3ad99ec", mode:gold, mesh:pickup, family:"gold"},
  {key:"111fafae01ad286e", mode:silver, mesh:pickup, family:"silver"},
  {key:"96ce8fd70efbfd9a", mode:silver, mesh:pickup, family:"silver"},
  {key:"e2bb45349c57c184", mode:dyedFade, mesh:pickup, family:"dyed"},
  {key:"d8416b28fe18fa6b", mode:gold, mesh:pickup, family:"gold"},
  {key:"*", mode:silver | puzzle, mesh:token, family:"token"},
] as const;

// Keep requests alive even when starting with Original rupees enabled.
// The host releases these handles at mod shutdown. Only the replacements
// below change with the settings. The token needs a draw to identify its key.
const shader = "effects/better-rupees.material.glsl";
const preloads = new Map<string, ReturnType<typeof gfx.programs.preloadMaterial>>();
for (const {key} of programs) {
  if (key === "*" || preloads.has(key)) continue;
  try {
    preloads.set(key, gfx.programs.preloadMaterial(key, {shader}));
  } catch (error) {
    log.warn(`Better Rupees preload unavailable for ${key}. Will request the material on use. ${error}`);
  }
}
if (preloads.size) log.debug(`Better Rupees requested preloads for ${[...preloads.keys()].join(", ")}`);

const materials = new MaterialBindings(programs, (program, error) =>
  log.warn(`Better Rupees material unavailable for ${program}. Using stock material for that program. ${error}`));
let stability = 0;
function apply() {
  if (settings.get("original_rupees")) {
    materials.clear();
    return;
  }
  const rt=readRays();
  const features=flags(rt) + (rt.shellFocus ? 256 : 0)
    + (settings.get("echo_finish") ? 512 : 0)
    + (settings.get("raytracing") ? 1024 : 0)
    + (settings.get("internal_cuts") ? 2048 : 0);
  // First five vec4s in effects/better-rupees.material.glsl. Append the optical
  // flags and palette as the last component for each matching draw.
  const params = [
    1, 1, 1, settings.get("ior")/100,
    settings.get("thickness"), 0.87, settings.get("strength")/100, settings.get("shine")/100,
    settings.get("color_density")/100, settings.get("glass_roughness")/100,
    settings.get("facet_detail")/100, settings.get("corner_glow")/100,
    settings.get("inner_cut"), settings.get("edge_polish"), rt.shadow_strength/100, rt.washout/100,
    settings.get("halation")/100, stability/7, rt.refraction/100,
  ];
  materials.configure(JSON.stringify([...params,features]), ({key:program,mode,mesh}) => {
    const tint = mode === 0 || mode === dyedFade ? {buffer:5, word:32} : {};
    return gfx.programs.replaceMaterial(program, {
      shader, params:[...params,features | mode],
      ...mesh, ...tint, blend:true, rigidView:true,
    });
  });
}
settings.changed.on(["original_rupees","ior","thickness","strength","shine","echo_finish",
  "inner_cut","facet_detail","color_density","corner_glow","glass_roughness","edge_polish",
  "halation","raytracing","internal_cuts"], apply);
onOpticalChange(apply);
update.on(() => materials.tick());
attachLight(level => {
  if (stability === level) return;
  stability=level;
  apply();
}, (kind, token) => materials.canLight(kind, token));
apply();
