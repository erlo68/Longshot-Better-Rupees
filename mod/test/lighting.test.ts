import { lightOrientation, renderedFrame, inView } from "../src/view.ts";
import type { Tests } from "longshot/testing";
import { MaterialBindings } from "../src/bindings.ts";
import { LightPasses, limitedPose } from "../src/light-budget.ts";
import { LimitError } from "longshot";

export default {
  "The exterior pass keeps one floor and pickup in place across camera roll": {
    fake:true, run:async (_game,assert)=>{
      // Frame a pickup straight ahead, looking down at a 30 degree angle.
      const eye={x:0,y:3,z:0}, c=Math.sqrt(3)/2, s=0.5;
      const gem={x:0,y:1,z:-4*c}, floor={...gem,y:0};
      for (const degrees of [0,45,90,-90,180]) {
        const a=degrees*Math.PI/180, ca=Math.cos(a), sa=Math.sin(a);
        const frame=renderedFrame({position:eye,target:gem,fov:90},gem,p=>{
          const up=(p.y-eye.y)*c-p.z*s, z=-(p.y-eye.y)*s-p.z*c;
          return {x:960+540*(p.x*ca+up*sa)/z,y:540-540*(up*ca-p.x*sa)/z,behind:z<0};
        },{width:1920,height:1080,scale:1})!;
        const packed=lightOrientation(frame);
        assert.equal(packed & 65535,49152);
        // Reconstruct height with all three camera axes as in light.glsl.
        const roll=(packed>>>16)*2*Math.PI/16384;
        const height=(p:typeof gem)=>{
          const v=inView(frame,p);
          return eye.y+c*(v.x*Math.sin(roll)+v.y*Math.cos(roll))-v.z*s;
        };
        assert.equal(Math.abs(height(gem)-1)<1e-5,true);
        assert.equal(Math.abs(height(floor))<1e-5,true);
        assert.equal(Math.abs(height({...floor,x:1,z:floor.z+1}))<1e-5,true);
      }
    }
  },
  "A fully rough gem skips empty light passes and restores bloom on polish": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test").setPlayer({position:{x:0,y:0,z:0}});
      game.camera.set({position:{x:0,y:0,z:0},target:{x:0,y:0,z:1},fov:67});
      await game.start();
      const ui=game.ui;
      ui.host("erlo68/better-rupees");
      await game.frames(3);
      ui.activate(ui.find({focusKey:"openRaytracing"}));
      await game.frames(3);
      ui.change(ui.find({focusKey:"caustics"}),0);
      game.setSetting("glass_roughness",100);
      const file="Obj_Rupee_Red";
      game.setActor("red",{file,type:file,visible:true,position:{x:0,y:0,z:3}});
      await game.frames(4);
      assert.equal(game.gfx.effects.length,0);
      for (const roughness of [0,100,0]) {
        game.setSetting("glass_roughness",roughness);
        await game.frames(3);
        assert.equal(game.gfx.effects.filter(e=>e.enabled).length,roughness===100?0:1);
      }
      game.setSetting("color_density",0);
      await game.frames(3);
      assert.equal(game.gfx.effects.some(e=>e.enabled),false);
      ui.change(ui.find({focusKey:"caustics"}),50);
      game.setSetting("glass_roughness",100);
      await game.frames(3);
      assert.equal(game.gfx.effects.filter(e=>e.enabled).length,1);
      assert.equal(game.faults.length,0);
    }
  },
  "Explicit opt-out frees every live effect and re-enabling allocates again": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test").setPlayer({position:{x:0,y:0,z:0}});
      game.camera.set({position:{x:0,y:0,z:0},target:{x:0,y:0,z:1},fov:67});
      await game.start();
      const file="Obj_Rupee_Green";
      for(let i=0;i<64;i++)
        game.setActor("green"+i,{file,type:file,visible:true,position:{x:i%8,y:0,z:10+Math.floor(i/8)}});
      for (const id of ["exterior","original_rupees"]) {
        await game.frames(4);
        assert.equal(game.gfx.effects.filter(e=>e.enabled).length,8);
        game.setSetting(id,id==="original_rupees");
        await game.frames(3);
        assert.equal(game.gfx.effects.length,0);
        game.setSetting(id,id==="exterior");
      }
      await game.frames(4);
      assert.equal(game.gfx.effects.filter(e=>e.enabled).length,8);
      assert.equal(game.faults.length,0);
    }
  },
  "Released slots are available to another mod and a new pool retries a shortage": {
    fake:true, run:async (_game,assert)=>{
      let free=8;
      const pool=new LightPasses(()=>{
        if (!free) throw new LimitError("No free effects");
        --free;
        return {release(){ ++free; }};
      },()=>{});
      pool.allocate(8);
      pool.releaseAll(fx=>fx.release());
      assert.equal(free,8);
      free-=3;
      pool.allocate(8);
      assert.equal(pool.passes.length,5);
      free+=3;
      for(let i=0;i<30;i++) pool.allocate(8);
      assert.equal(pool.passes.length,8);
      assert.equal(free,0);
    }
  },
  "Pose reads stop at 64 or earlier when another mod holds the remaining slots": {
    fake:true, run:async (game,assert)=>{
      let reads = 0;
      const pose = limitedPose((i:number) => { ++reads; return i; });
      for (let i=0; i<128; ++i) assert.equal(pose(i), i<64 ? i : null);
      assert.equal(reads,64);
      const crowded = limitedPose((i:number) => {
        ++reads;
        if (i===2) throw new LimitError("Pose pool full");
        return i;
      });
      for (let i=0; i<65; ++i) assert.equal(crowded(i), i<2 ? i : null);
      assert.equal(reads,67);
      assert.equal(limitedPose((i:number)=>i)(5),5);
    }
  },
  "A temporary effect shortage retains earlier passes and retries only missing slots": {
    fake:true, run:async (game,assert)=>{
      let attempts=0, available=1, warnings=0;
      const pool = new LightPasses(() => {
        ++attempts;
        if (available===0) throw new LimitError("Effects full");
        --available;
        return attempts;
      }, () => { ++warnings; });
      pool.allocate(2);
      assert.deepEqual(pool.passes,[1]);
      available=1;
      for (let i=0; i<29; ++i) pool.allocate(2);
      assert.equal(attempts,2);
      pool.allocate(2);
      assert.deepEqual(pool.passes,[1,3]);
      for (let i=0; i<1000; ++i) pool.allocate(3);
      assert.equal(attempts,7);
      assert.equal(warnings,2);
      available=1;
      pool.restart();
      pool.allocate(3);
      assert.deepEqual(pool.passes,[1,3,8]);
    }
  },
  "A nearby token keeps its lighting across the 64-pickup limit": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test").setPlayer({position:{x:0,y:0,z:0}});
      game.camera.set({position:{x:0,y:0,z:0},target:{x:0,y:0,z:1},fov:67});
      await game.start();
      function countToken(){
        return game.gfx.effects.filter(e=>e.enabled)
          .flatMap(e=>[...e.params.ax,...e.params.bx]).filter(v=>v<0).length;
      }
      const token="Obj_RupeeToken_Silver",far="Obj_Rupee_Green";
      game.setActor("near",{file:token,type:token,visible:true,position:{x:0,y:0,z:3}});
      function green(i:number){
         game.setActor("far"+i,{file:far,type:far,visible:true,position:{x:2+(i%8)*0.48,y:0,z:14+Math.floor(i/8)}});
      }
      for(let i=0;i<63;i++) green(i);
      await game.frames(6);
      assert.equal(countToken(),1);
      green(63);
      await game.frames(6);
      assert.equal(countToken(),1);
      const packed=game.gfx.effects.filter(e=>e.enabled).flatMap(e=>[...e.params.ax,...e.params.bx]);
      assert.equal(packed.filter(v=>v!==0).length,64);
      assert.equal(game.faults.length,0);
    }
  },
  "When a fade is unavailable only that pickup family loses lighting and the failed hook is retried": {
    fake:true, run:async (game,assert)=>{
      const programs=[
        {key:"a",family:"dyed"},{key:"b",family:"dyed"},{key:"c",family:"gold"},
        {key:"d",family:"silver"},{key:"*",family:"token"}
      ] as const;
      const warnings:string[]=[], released:string[]=[], attempts:string[]=[];
      const state=new MaterialBindings(programs,key=>warnings.push(key));
      let conflict=true;
      const register=({key}:{key:string})=>{
        attempts.push(key);
        if (conflict && key==="b") throw Error("owned");
        return {release(){ released.push(key); }};
      };
      state.configure("1",register);
      assert.equal(state.canLight(0,false),false);
      assert.equal(state.canLight(7,false),true);
      assert.equal(state.canLight(6,true),true);
      assert.equal(state.canLight(6,false),true);
      for(let i=0;i<29;i++) state.tick();
      assert.equal(attempts.length,5);
      conflict=false;
      state.tick();
      assert.equal(attempts.length,6);
      assert.equal(attempts[5],"b");
      assert.equal(released.length,0);
      assert.equal(state.canLight(0,false),true);
      assert.deepEqual(warnings,["b"]);
      state.clear();
      assert.equal(released.length,5);
      assert.equal(state.canLight(0,false),false);
    }
  },
  "An exhausted selector does not consume another family's retries": {
    fake:true, run:async (game,assert)=>{
      const state=new MaterialBindings([{key:"a",family:"token"},{key:"b",family:"gold"}],()=>{});
      let blocked=false;
      const register=({key}:{key:string})=>{
        if (key==="a" || blocked) throw Error("owned");
        return {release(){}};
      };
      state.configure("one",register);
      for (let i=0;i<800;i++) state.tick();
      assert.equal(state.canLight(7,false),true);
      blocked=true;
      state.configure("two",register);
      assert.equal(state.canLight(7,false),false);
      blocked=false;
      for (let i=0;i<30;i++) state.tick();
      assert.equal(state.canLight(7,false),true);
      assert.equal(state.canLight(6,true),false);
    }
  },
  "Camera changes do not restart failed requests or keep retrying while disabled": {
    fake:true, run:async (game,assert)=>{
      const state=new MaterialBindings([{key:"a",family:"token"}],()=>{});
      let attempts=0;
      const fail=()=>{ attempts++; throw Error("owned"); };
      for(let i=0;i<1000;i++){
        state.configure(String(i),fail);
        state.tick();
      }
      assert.equal(attempts,4);
      assert.equal(state.canLight(6,true),false);
      state.clear();
      state.configure("again",fail);
      state.clear();
      for(let i=0;i<100;i++) state.tick();
      assert.equal(attempts,5);
    }
  }
} satisfies Tests;
