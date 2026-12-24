import type { Tests } from "longshot/testing";
import { silverResolver, opaqueSilver } from "../src/silver.ts";

export default {
  "Cold start registers a separate silver pickup with alpha one": {
    fake:true, run:async (game,assert)=>{
      game.enterMap("test").setPlayer({position:{x:0,y:0,z:0}});
      await game.start();
      const content=game.content!;
      assert.equal(content.error,null);
      const file=content.names.OpaqueSilver;
      assert.equal(!!file && file!=="Obj_Rupee_Silver",true);
      const {decls}=content.plan as {decls:{kind:string;def:{from:string;patch?:unknown;components:{AIInfo:{RootAIRef:string}}}}[]};
      assert.equal(decls.length,2);
      assert.equal(decls[0].def.from,"AI/Obj_Rupee_Silver.root.ainb");
      assert.deepEqual(decls[0].def.patch,[{op:"input",node:"OneShotSetGameModelAlpha",name:"Alpha",value:1}]);
      assert.equal(decls[1].def.from,"Obj_Rupee_Silver");
      const override=content.outputs["packs/"+file+"/AIInfo.json"];
      if (typeof override==="string") throw Error("Missing silver AI override");
      assert.deepEqual(override.ops,[{op:"set",path:"RootAIRef",value:"Work/AI/Root/"+decls[1].def.components.AIInfo.RootAIRef+".ain"}]);
      assert.equal(game.setting("spawn_color"),0);
      game.setSetting("spawn_color",5);
      game.ui.host("erlo68/better-rupees");
      await game.frames(3);
      game.ui.activate(game.ui.find({focusKey:"spawnNow"}));
      await game.waitFor(()=>game.spawned.live.length===8 && game.spawned.live.every(s=>s.state==="made"),180);
      assert.equal(game.spawned.live.every(s=>s.type===file),true);
      const keys=game.spawned.live.map(s=>s.key);
      game.setSetting("original_rupees",true);
      await game.frames(4);
      assert.deepEqual(game.spawned.live.map(s=>s.key),keys);
      assert.equal(game.faults.length,0);
    }
  },
  "A missing startup actor falls back to stock silver and the rest of the ring still spawns": {
    fake: true, run: async (_game, assert) => {
      const notes:string[] = [], made:string[] = [], tried:string[] = [];
      const resolve = silverResolver(text => notes.push(text));
      for (const id of ["green", opaqueSilver, "red", opaqueSilver, "gold", "blue"]) {
        resolve(id, name => {
          tried.push(name);
          if (name === opaqueSilver)
            throw Error('ArgumentError: longshot/actors spawn(): ":OpaqueSilver" is not an actor of this mod\'s content');
          made.push(name);
        });
      }
      assert.equal(made.join(","), "green,Obj_Rupee_Silver,red,Obj_Rupee_Silver,gold,blue");
      assert.equal(tried.length,7);
      assert.equal(notes.length,1);
    }
  },
  "Opaque silver stays opaque when available and actor limits never trigger a retry": {
    fake: true, run: async (_game, assert) => {
      const resolve = silverResolver(() => {});
      assert.equal(resolve(opaqueSilver, name => name), opaqueSilver);
      let count=0, threw=false;
      try {
        resolve(opaqueSilver, () => { count++; throw Error("LimitError: 64 actors"); });
      } catch { threw=true; }
      assert.equal(count,1);
      assert.equal(threw,true);
    }
  }
} satisfies Tests;
