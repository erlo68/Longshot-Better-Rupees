import { LimitError } from "longshot";

// Create one reader per update. Other mods may already hold part of the
// game's 64-actor pose pool. A null pose still has a usable actor transform.
export function limitedPose<A, B>(read: (actor:A) => B | null) {
  let remaining = 64;
  return (actor:A):B | null => {
    if (remaining === 0) return null;
    --remaining;
    try {
      return read(actor);
    } catch (error) {
      if (!(error instanceof LimitError)) throw error;
      remaining = 0;
      return null;
    }
  };
}

const delays = [30, 120, 600];

// Keep working effects and retry only the missing slots. A player can
// restart the bounded schedule by switching Exterior light off and on.
export class LightPasses<T> {
  readonly passes:T[] = [];
  private attempt = 0;
  private wait = 0;

  constructor(private readonly create:()=>T, private readonly warn:(error:unknown)=>void) {}

  restart() {
    this.attempt = 0;
    this.wait = 0;
  }

  releaseAll(release:(pass:T)=>void) {
    for (const pass of this.passes) release(pass);
    this.passes.length = 0;
    this.restart();
  }

  allocate(needed:number) {
    if (this.wait < 0 || (this.wait > 0 && --this.wait > 0)) return;
    while (this.passes.length < Math.min(8,needed)) {
      try {
        this.passes.push(this.create());
        this.restart();
      } catch (error) {
        if (this.attempt === 0) this.warn(error);
        this.wait = delays[this.attempt++] ?? -1;
        return;
      }
    }
  }
}
