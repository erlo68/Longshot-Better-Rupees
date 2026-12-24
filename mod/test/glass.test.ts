import type { Tests } from "longshot/testing";

export default {
  "Starting with original rupees requests each known program once, including fades and excluding the token wildcard": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test").setSetting("original_rupees",true);
      await game.start();
      const prefix="Better Rupees requested preloads for ";
      const requests=()=>game.logs.filter(l=>l.text.startsWith(prefix))
        .flatMap(l=>l.text.slice(prefix.length).split(", ")).sort();
      const expected=["a5ab9e9efb5f0553","3ec004c5a3ad99ec","111fafae01ad286e",
        "96ce8fd70efbfd9a","e2bb45349c57c184","d8416b28fe18fa6b"].sort();
      assert.deepEqual(requests(),expected);
      assert.equal(game.setting("original_rupees"),true);
      for (const original of [false,true,false]) {
        game.setSetting("original_rupees",original);
        await game.frames(2);
        game.setSetting("color_density",original?0:60);
        await game.frames(2);
        assert.deepEqual(requests(),expected);
      }
      assert.equal(game.logs.filter(l=>l.text.includes("preload unavailable") ||
        l.text.includes("Better Rupees material unavailable")).length,0);
      assert.equal(game.faults.length,0);
    }
  },
  "A refused startup preload leaves live material registration available after permission is granted": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test").setSetting("original_rupees",true).revoke("gfx.material");
      await game.start();
      const failures=()=>game.logs.filter(l=>l.text.includes("Better Rupees preload unavailable"));
      assert.equal(failures().length,6);
      game.grant("gfx.material").setSetting("original_rupees",false);
      await game.frames(3);
      assert.equal(failures().length,6);
      assert.equal(game.logs.filter(l=>l.text.includes("Better Rupees material unavailable")).length,0);
      assert.equal(game.setting("original_rupees"),false);
      assert.equal(game.faults.length,0);
    }
  },
  "Repeated Spawn rupees keeps existing pickups and stays in crystal mode through 64 actors": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test").setPlayer({position:{x:0,y:0,z:0}});
      game.setSetting("spawn_count",8);
      await game.start();
      game.ui.host("erlo68/better-rupees");
      await game.frames(3);
      for (let group=0;group<8;group++) {
        if (group===4) await game.frames(61);
        const existing=game.spawned.live.map(s=>s.key);
        game.setSetting("spawn_color",(group+1)%7);
        game.ui.activate(game.ui.find({focusKey:"spawnNow"}));
        await game.waitFor(()=>game.spawned.live.length===(group+1)*8 &&
          game.spawned.live.every(s=>s.state==="made"),180);
        assert.equal(existing.every(key=>game.spawned.live.some(s=>s.key===key)),true);
        assert.equal(game.setting("original_rupees"),false);
        assert.equal(game.gfx.world.shapes.length,0);
      }
      assert.equal(game.logs.filter(l=>l.text.includes("Better Rupees material unavailable")).length,0);
      assert.equal(game.faults.length,0);
    }
  },
  "Map silver and puzzle tokens share glass controls without touching the counter or spawning actors": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test").setPlayer({position:{x:0,y:0,z:0}});
      game.camera.set({position:{x:0,y:0,z:0},target:{x:0,y:0,z:1},fov:67});
      await game.start();
      const files=["Obj_Rupee_Silver","Obj_RupeeToken_Silver","Obj_Rupee_SilverCounter_01"];
      files.forEach((file,i)=>game.setActor("map"+i,{file,type:file,visible:true,position:{x:0,y:0,z:4+i}}));
      for (const original of [false,true,false]) {
        game.setSetting("original_rupees",original);
        await game.frames(6);
        const fx=game.gfx.effects.filter(e=>e.enabled);
        assert.equal(fx.length,original?0:1);
        if (!original) {
          const x=fx[0].params.ax;
          assert.equal(x.filter(v=>v>0).length,1);
          assert.equal(x.filter(v=>v<0).length,1);
        }
        assert.equal(game.gfx.world.shapes.length,0);
        assert.equal(game.spawned.live.length,0);
        assert.equal(game.logs.filter(l=>l.text.includes("Better Rupees material unavailable")).length,0);
        assert.equal(game.faults.length,0);
      }
    }
  },
  "Silver and gold accept clear glass, live tint changes and repeated material switches": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test").setPlayer({position:{x:0,y:0,z:0}});
      game.setSetting("spawn_count",2);
      game.setSetting("color_density",0);
      await game.start();
      game.ui.host("erlo68/better-rupees");
      await game.frames(3);
      for (const color of [5,6]) {
        game.setSetting("spawn_color",color);
        const total = game.spawned.live.length + 2;
        game.ui.activate(game.ui.find({focusKey:"spawnNow"}));
        await game.waitFor(()=>game.spawned.live.length===total,180);
      }
      assert.equal(game.spawned.live.filter(a=>a.type.includes("OpaqueSilver")).length,2);
      assert.equal(game.spawned.live.filter(a=>a.type==="Obj_Rupee_Gold").length,2);
      for (let i=0;i<20;i++) {
        game.setSetting("internal_cuts", i%2===0);
        game.setSetting("color_density",[0,40,100,0][i%4]);
        await game.frames(2);
        game.setSetting("original_rupees",true);
        await game.frames(2);
        game.setSetting("original_rupees",false);
        await game.frames(2);
      }
      assert.equal(game.setting("color_density"),0);
      assert.equal(game.setting("original_rupees"),false);
      assert.equal(game.spawned.live.length,4);
      assert.equal(game.gfx.world.shapes.length,0);
      assert.equal(game.logs.filter(l=>l.text.includes("Better Rupees material unavailable")).length,0);
      assert.equal(game.faults.length,0);
    }
  },
  "Only the settings button spawns pickups and the material toggle keeps the same actors": {
    fake: true, run: async (game, assert) => {
      game.enterMap("test").setPlayer({position:{x:23,y:8,z:-13}});
      await game.start();
      await game.frames(2);
      game.input.tapKey("Num4");
      game.input.tapKey("Num5");
      await game.frames(6);
      assert.equal(game.spawned.live.length,0);
      assert.equal(game.setting("original_rupees"), false);
      game.ui.host("erlo68/better-rupees");
      await game.frames(3);
      game.ui.press(game.ui.find({focusKey:"spawnNow"}));
      await game.waitFor(() => game.spawned.live.length === 8 && game.spawned.live.every(s=>s.state==="made"),180);
      for (const a of game.spawned.live) {
        game.setActor(a.testKey, {type:a.type,file:a.type,visible:true,position:a.position});
      }
      await game.frames(2);
      const identities = () => JSON.stringify(game.spawned.live.map(a=>[a.key,a.type,a.position]));
      const initial = identities();
      game.setSetting("original_rupees",true);
      await game.frames(4);
      assert.equal(game.setting("original_rupees"), true);
      game.setSetting("strength", 68);
      game.setSetting("original_rupees",false);
      await game.frames(4);
      assert.equal(game.setting("original_rupees"), false);
      game.setSetting("ior", 172);
      await game.frames(4);
      assert.equal(game.setting("ior"),172);
      assert.equal(identities(), initial);
      assert.equal(game.spawned.ended.length,0);
      assert.equal(game.gfx.world.shapes.length,0);
      assert.equal(game.gfx.effects.every(e=>e.shader==="effects/light.glsl"),true);
      assert.equal(game.logs.filter(l=>l.text.includes("Better Rupees material unavailable")).length,0);
      assert.equal(game.faults.length,0);
    }
  },
  "All eight cuts work live with independent exterior light": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test").setPlayer({position:{x:0,y:0,z:0}});
      game.camera.set({position:{x:0,y:0,z:0},target:{x:0,y:0,z:1},fov:67});
      await game.start();
      for (let i=0;i<16;i++) {
        const file=i%2 ? "Obj_Rupee_Gold" : "Obj_Rupee_Green";
        game.setActor("a"+i,{file,type:file,visible:true,position:{x:i%4-2,y:0,z:4+i*.06}});
      }
      await game.frames(6);
      const active=()=>game.gfx.effects.filter(e=>e.enabled);
      assert.equal(active().length,2);
      game.setSetting("color_density",0);
      game.setSetting("strength",100);
      game.setSetting("thickness",30);
      await game.frames(3);
      assert.equal(active().length,2);
      assert.equal(game.setting("color_density"),0);
      assert.equal(game.setting("strength"),100);
      assert.equal(game.setting("thickness"),30);
      for (let i=0;i<8;i++) {
        game.setSetting("inner_cut",i);
        await game.frames(2);
        assert.equal(game.setting("inner_cut"),i);
        assert.equal(active().length,2);
      }
      game.setSetting("facet_detail",70);
      for (const cuts of [false,true,false,true]) {
        game.setSetting("internal_cuts",cuts);
        await game.frames(2);
        assert.equal(active().length,2);
        assert.equal(game.setting("inner_cut"),7);
        assert.equal(game.setting("facet_detail"),70);
        assert.equal(game.setting("strength"),100);
        assert.equal(game.gfx.world.shapes.length,0);
      }
      game.setSetting("exterior",false);
      await game.frames(2);
      assert.equal(active().length,0);
      game.setSetting("exterior",true);
      await game.frames(2);
      assert.equal(active().length,2);
      game.setSetting("original_rupees",true);
      await game.frames(4);
      assert.equal(active().length,0);
      game.setSetting("original_rupees",false);
      await game.frames(4);
      assert.equal(active().length,2);
      assert.equal(game.gfx.world.shapes.length,0);
      assert.equal(game.logs.filter(l=>l.text.includes("Better Rupees material unavailable")).length,0);
      assert.equal(game.faults.length,0);
    }
  }
} satisfies Tests;
