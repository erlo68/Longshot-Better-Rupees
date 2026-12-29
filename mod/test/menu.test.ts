import type { Tests } from "longshot/testing";

const mod = "erlo68/better-rupees";
const main = {
  original_rupees:false, internal_cuts:true, raytracing:true, echo_finish:true,
  inner_cut:4, facet_detail:70, edge_polish:0, color_density:40, corner_glow:50,
  glass_roughness:0, halation:100, temporal_filter:0, motion_damping:0, exterior:true,
  ior:260, thickness:30, strength:100, shine:100, spawn_color:0, spawn_count:8,
};
const rays = {
  rt_deep:true, rt_fresnel:false, shadow_strength:20, caustics:50, rt_caustics:true,
  refraction:100, innerPaths:true, dispersion:true, absorption:true, scatter:true,
  micro:false, soft:true, shellFocus:true, washout:20,
};

export default {
  "Controller reaches each tracing group and Back returns to the opening row": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test");
      await game.start();
      const ui=game.ui;
      ui.host(mod,"settings",{width:900,height:400});
      await game.frames(12);
      const focused=(key:string)=>ui.focused().control===ui.find({focusKey:key}).id;
      async function reach(key:string, direction:"down"|"up"="down") {
        for(let i=0;i<16 && !focused(key);i++) {
          ui.nav(direction);
          await game.frames(2);
        }
        assert.ok(focused(key),direction+" reaches "+key);
      }
      await reach("openRaytracing");
      const groups=["soft","scatter","micro"];
      for (const [i,last] of groups.entries()) {
        ui.nav("confirm");
        await game.frames(12);
        if(i>0) assert.ok(focused(groups[i-1]),"Reopening restores the last tracing control");
        await reach("rt_group",i===0?"down":"up");
        if(i>0) {
          ui.nav("right");
          await game.frames(5);
        }
        // The reachability walk moves focus. Select the intended return row afterwards.
        assert.deepEqual(ui.reachable({focusKeyOnly:true}).missed.map(n=>n.props?.focusKey),[]);
        await reach(last);
        ui.nav("back");
        await game.frames(12);
        assert.ok(focused("openRaytracing"),"Back restores focus after "+last);
        for(const delay of [6,12,24]) {
          ui.nav("confirm");
          await game.frames(delay);
          assert.ok(focused(last),"Reopening restores "+last+" after "+delay+" frames");
          ui.nav("back");
          await game.frames(delay);
          assert.ok(focused("openRaytracing"),"Back returns to Raytracing settings");
        }
      }
      assert.equal(game.spawned.live.length,0);
      assert.equal(game.faults.length,0);
    }
  },
  "General reset restores every main row without changing the saved tracing groups": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test");
      await game.start();
      const ui=game.ui;
      ui.host(mod);
      await game.frames(3);
      for (const [id,value] of Object.entries(main)) assert.equal(game.setting(id),value,id);
      assert.deepEqual(ui.reachable().missed.map(n=>n.props?.focusKey),[]);
      assert.equal(ui.nodes("slot").filter(n=>n.props?.focusKey==="resetGeneral").length,0);
      assert.equal(ui.nodes("settings").filter(n=>n.props?.focusKey==="resetGeneral").length,1);
      ui.activate(ui.find({focusKey:"openRaytracing"}));
      await game.frames(3);
      ui.change(ui.find({focusKey:"shadow_strength"}),90);
      await game.frames(3);
      ui.activate(ui.find({focusKey:"@back"}));
      await game.frames(3);
      const changed = {
        original_rupees:true, internal_cuts:false, raytracing:false, echo_finish:false,
        inner_cut:7, facet_detail:0, edge_polish:3, color_density:75, corner_glow:10,
        glass_roughness:50, halation:40, temporal_filter:2, motion_damping:60, exterior:false,
        ior:150, thickness:45, strength:80, shine:50, spawn_color:5, spawn_count:2,
      };
      for (const [id,value] of Object.entries(changed)) game.setSetting(id,value);
      await game.frames(3);
      ui.activate(ui.find({focusKey:"resetGeneral"}));
      await game.frames(4);
      for (const [id,value] of Object.entries(main)) assert.equal(game.setting(id),value,id);
      assert.deepEqual(game.storedData("profile")?.betterRupeesRaytracing,{...rays,shadow_strength:90});
      assert.equal(game.spawned.live.length,0);
      assert.equal(game.faults.length,0);
    }
  },
  "Reset in the Reflections group restores the three groups without changing any main rows": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test");
      await game.start();
      const ui=game.ui;
      ui.host(mod);
      await game.frames(3);
      ui.activate(ui.find({focusKey:"openRaytracing"}));
      await game.frames(3);
      assert.equal(ui.query({focusKey:"loadSpoke"}),null);
      assert.equal(ui.query({focusKey:"restoreLook"}),null);
      assert.equal(ui.text().includes("Interior cut"),false);
      assert.equal(ui.text().includes("Facet detail"),false);
      assert.equal(ui.query({kind:"Pressable",label:"Raytracing"}),null);
      ui.change(ui.find({focusKey:"caustics"}),10);
      await game.frames(2);
      ui.change(ui.find({focusKey:"rt_group"}),1);
      await game.frames(2);
      ui.activate(ui.find({focusKey:"absorption"}));
      await game.frames(2);
      ui.change(ui.find({focusKey:"rt_group"}),2);
      await game.frames(2);
      ui.activate(ui.find({focusKey:"rt_fresnel"}));
      game.setSetting("spawn_count",3).setSetting("spawn_color",2).setSetting("color_density",25);
      game.setSetting("inner_cut",1).setSetting("facet_detail",0).setSetting("raytracing",false);
      await game.frames(3);
      assert.deepEqual(game.storedData("profile")?.betterRupeesRaytracing,
        {...rays,caustics:10,absorption:false,rt_fresnel:true});
      ui.activate(ui.find({focusKey:"resetRays"}));
      await game.frames(3);
      assert.deepEqual(game.storedData("profile")?.betterRupeesRaytracing,rays);
      assert.equal(game.setting("inner_cut"),1);
      assert.equal(game.setting("facet_detail"),0);
      assert.equal(game.setting("raytracing"),false);
      assert.equal(game.setting("spawn_count"),3);
      assert.equal(game.setting("spawn_color"),2);
      assert.equal(game.setting("color_density"),25);
      assert.equal(game.faults.length,0);
    }
  },
  "Paused presses keep their color and count, and a map load cancels a queued group": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test").setPlayer({position:{x:1,y:2,z:3}});
      await game.start();
      const ui=game.ui;
      ui.host(mod);
      game.setState({mode:"paused"}).setSetting("spawn_color",2).setSetting("spawn_count",3);
      await game.frames(3);
      ui.activate(ui.find({focusKey:"spawnNow"}));
      await game.frames(3);
      game.setSetting("spawn_color",6).setSetting("spawn_count",1);
      ui.activate(ui.find({focusKey:"spawnNow"}));
      await game.frames(3);
      assert.equal(game.spawned.live.length,0);
      game.setState({mode:"play"});
      await game.waitFor(()=>game.spawned.live.length===4 && game.spawned.live.every(s=>s.state==="made"),180);
      assert.equal(game.spawned.live.filter(a=>a.type==="Obj_Rupee_Blue").length,3);
      assert.equal(game.spawned.live.filter(a=>a.type==="Obj_Rupee_Gold").length,1);
      game.setState({mode:"paused"});
      await game.frames(3);
      ui.activate(ui.find({focusKey:"spawnNow"}));
      await game.frames(3);
      game.setState({mode:"loading"});
      await game.frames(2);
      game.enterMap("other");
      await game.frames(90);
      assert.equal(game.spawned.live.length,0);
      assert.equal(game.faults.length,0);
    }
  },
} satisfies Tests;
