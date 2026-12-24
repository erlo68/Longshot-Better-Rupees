type Family = "dyed" | "silver" | "gold" | "token";
type Selector = {key:string; family:Family};
type Hook = {release():void};
const delays = [30, 120, 600];

// Each family can use a different program during a fade. We cannot see
// which one an actor uses this frame, so require every selector in a family.
export class MaterialBindings<T extends Selector> {
  private readonly active = new Map<string,Hook>();
  private readonly missing = new Map<string,{attempt:number; wait:number}>();
  private readonly ready = new Set<Family>();
  private signature = "";
  private bind?: (selector:T)=>Hook;

  constructor(private readonly programs:readonly T[],
              private readonly warn:(key:string,error:unknown)=>void) {}

  private release() {
    for (const hook of this.active.values()) hook.release();
    this.active.clear();
    this.ready.clear();
  }

  clear() {
    this.release();
    this.missing.clear();
    this.bind = undefined;
    this.signature = "";
  }

  configure(signature:string, bind:(selector:T)=>Hook) {
    if (signature === this.signature && this.bind) return;
    this.release();
    this.signature = signature;
    this.bind = bind;
    // Keep retries bounded even when camera damping changes every frame.
    this.register(false);
  }

  private register(retry:boolean) {
    if (!this.bind) return;
    for (const p of this.programs) {
      const previous = this.missing.get(p.key);
      if (this.active.has(p.key) || (previous && (!retry || previous.wait !== 0))) continue;
      try {
        this.active.set(p.key, this.bind(p));
        this.missing.delete(p.key);
      } catch (error) {
        if (!previous) this.warn(p.key,error);
        const attempt = previous?.attempt ?? 0;
        this.missing.set(p.key, {attempt:attempt+1, wait:delays[attempt] ?? -1});
      }
    }
    this.ready.clear();
    for (const p of this.programs) this.ready.add(p.family);
    for (const p of this.programs) if (!this.active.has(p.key)) this.ready.delete(p.family);
  }

  tick() {
    if (!this.missing.size) return;
    let due = false;
    for (const request of this.missing.values()) {
      if (request.wait > 0 && --request.wait === 0) due = true;
    }
    if (due) this.register(true);
  }

  canLight(kind:number, token:boolean) {
    return this.ready.has(token ? "token" : kind === 6 ? "silver" : kind === 7 ? "gold" : "dyed");
  }
}
