import { has, type Vec3 } from "longshot";
import { spawn } from "longshot/actors";
import { mapLoading, state, update } from "longshot/game";
import log from "longshot/log";
import player from "longshot/player";
import settings from "longshot/settings";

import { opaqueSilver as spawnedSilver, silverResolver } from "./silver.ts";
const requestPickup = silverResolver(text => log.warn(text));

// Keep the same silver pickup across both appearance modes.
const pickups = [
  "Obj_Rupee_Green", "Obj_Rupee_Blue", "Obj_Rupee_Red",
  "Obj_Rupee_Purple", spawnedSilver, "Obj_Rupee_Gold",
];
const bursts: { frame: number; count: number }[] = [];
const fullTurn = Math.PI * 2;

async function spawnRupees(count: number, fixed: number, at: Vec3, frame: number) {
  // Reserve a whole burst against Longshot's 32 requests per 60 frames.
  while (bursts.length && (frame < bursts[0].frame || frame - bursts[0].frame >= 60)) bursts.shift();
  if (bursts.reduce((n, b) => n + b.count, 0) + count > 32) return;
  bursts.push({ frame, count });

  // Angle jitter stays within a sector so pickups won't pile up on Link.
  const phase = fullTurn * Math.random();
  const requests: Promise<string | null>[] = [];
  let previous = -1;
  for (let i = 0; i < count; i++) {
    const angle = phase + fullTurn * (i + 0.44 * (Math.random() - 0.5)) / count;
    const radius = 1.65 + 0.95 * Math.random();
    let index = fixed;
    if (index < 0) {
      index = Math.floor(Math.random() * (pickups.length - (i ? 1 : 0)));
      if (i && index >= previous) index++;
    }
    previous = index;
    const position = {
      x: at.x + Math.cos(angle) * radius,
      y: at.y + 0.85 + 0.45 * Math.random(),
      z: at.z + Math.sin(angle) * radius,
    };
    try {
      // Attach rejection handling immediately, including when a later
      // request hits the world's live actor limit synchronously.
      requests.push(requestPickup(pickups[index], type => spawn({ type, position })).catch(() => null));
    } catch (error) {
      log.warn(`Rupee spawn stopped: ${error}`);
      break;
    }
  }
  const made = (await Promise.all(requests)).filter(key => key !== null).length;
  if (made < requests.length && state().mode === "play")
    log.warn(`Longshot created ${made} of ${requests.length} requested rupees.`);
}

// A settings press can happen during a pause, when Link has no readable
// position. Remember the choices at the press and place the group in play.
const queued: {count:number; fixed:number}[] = [];
let resume: ReturnType<typeof update.on> | undefined;
function clearQueue() {
  resume?.off();
  resume = undefined;
  queued.length = 0;
}
mapLoading.on(clearQueue);

export function canSpawn() {
  const { mode, map } = state();
  return map !== null && (mode === "play" || mode === "paused") && has("actors.spawn");
}

export function requestSpawn() {
  if (!canSpawn()) return;
  const count = settings.get("spawn_count");
  if (queued.reduce((total, group) => total + group.count, 0) + count > 32) return;
  queued.push({ count, fixed: settings.get("spawn_color") - 1 });
  if (resume) return;
  const map = state().map;
  let waiting = 0;
  resume = update.on(() => {
    const now = state();
    if (now.map !== map || !canSpawn()) return clearQueue();
    if (now.mode === "paused") return;
    // The player's position can arrive a frame after the mode returns to play.
    const at = player.state()?.position;
    if (!at || ![at.x,at.y,at.z].every(Number.isFinite)) {
      if (++waiting >= 60) clearQueue();
      return;
    }
    const groups = queued.splice(0);
    clearQueue();
    for (const group of groups)
      spawnRupees(group.count, group.fixed, at, now.frame).catch(error => log.warn(`Rupee spawn unavailable: ${error}`));
  });
}
