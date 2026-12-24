import { actor, tree } from "longshot/content";

// Only our spawner selects this actor. Keep the native model and pickup
// logic, changing just the half-alpha input of the silver startup action.
const opaqueRoot = tree({
  id: "OpaqueSilverAI",
  from: "AI/Obj_Rupee_Silver.root.ainb",
  patch: [{ op: "input", node: "OneShotSetGameModelAlpha", name: "Alpha", value: 1 }],
});
actor({
  id: "OpaqueSilver",
  from: "Obj_Rupee_Silver",
  components: { AIInfo: { RootAIRef: opaqueRoot } },
});
