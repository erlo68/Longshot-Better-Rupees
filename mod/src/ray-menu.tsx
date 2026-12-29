import { mount, useGame, useState } from "longshot/ui";
import { Page, Pages, PageBody, Button, Choice, Checkbox, Link, SubPage, Slider, Field, Section } from "longshot/ui/kit";
import { readRays, writeRays, seed, resetGeneral, type Optics } from "./optics.ts";
import { canSpawn, requestSpawn } from "./spawn.ts";

type Level = "washout" | "shadow_strength" | "caustics" | "refraction";
function RayMenu(){
  const [open,setOpen]=useState(false);
  const [group,setGroup]=useState(0);
  const [rt,refresh]=useState(readRays);
  const ready=useGame(canSpawn);
  function change<K extends keyof Optics>(id:K,value:Optics[K]){
    const next={...rt,[id]:value};
    writeRays(next);
    refresh(next);
  }
  const toggle=(id:Exclude<keyof Optics,Level>,label:string,help:string)=>
    <Checkbox label={label} focusKey={id} help={help} value={rt[id]}
      onChange={v=>change(id,v)} onReset={()=>change(id,seed[id])}/>;
  const level=(id:Level,label:string,help:string)=>
    <Field label={label}><Slider focusKey={id} label={label} help={help} unit="%" min={0}
      max={id==="caustics"?160:100} step={id==="caustics"?10:5} value={rt[id]}
      onChange={v=>change(id,v)} onReset={()=>change(id,seed[id])}/></Field>;

  // The host can build a page over several frames. Wait for the last row
  // before switching so focus can return even to a control below the fold.
  return <Pages at={open?"rays":"main"} keep={["main","rays"]}
    page={(key,_shown,end)=>key==="main" ? (
      <PageBody page="better-rupees-main">
        <Button variant="row" focusKey="resetGeneral" label="Reset general settings"
          help="Restore the main settings, including the cut and spawn choices. Keep the advanced raytracing controls."
          onPress={resetGeneral}>Reset</Button>
        <Button variant="row" focusKey="spawnNow" label="Spawn rupees" disabled={!ready}
          help="Place the selected number and color of pickups around Link. If paused, they appear when play resumes."
          onPress={requestSpawn}>Spawn rupees</Button>
        <Link focusKey="openRaytracing" label="Raytracing settings"
          help="Tune caustics, transmission and reflections. Use the Raytracing switch on the main page to enable them."
          onPress={()=>{refresh(readRays());setOpen(true);}}/>
        {end}
      </PageBody>
    ) : (
      <PageBody page="better-rupees-rays">
        <SubPage back="Back" title="Raytracing" onBack={()=>setOpen(false)}>
          <Button variant="row" focusKey="resetRays" label="Reset raytracing"
            help="Restore Caustics, Transmission and Reflections. Keep all main settings."
            onPress={()=>{writeRays(seed);refresh(readRays());}}>Reset</Button>
          <Field label="Group"><Choice label="Group" focusKey="rt_group" options={["Caustics","Transmission","Reflections"]} value={group} onChange={setGroup}/></Field>
          {group===0 ? <Section title="Caustics" collapsible={false}>
            {level("shadow_strength","Internal caustics","Requires at least one source. Enable Trace inner faces with Facet detail above zero, or Include outer facets.")}
            {level("washout","Caustic washout","Spread the internal highlights and soften their peaks. Ground caustics and the glass stay sharp.")}
            {level("caustics","Ground caustics","Requires Exterior light. Leaves the native sun and moon shadows alone.")}
            {toggle("innerPaths","Trace inner faces","Trace the selected internal cut when you enable Internal cuts and raise Facet detail above zero. The outer glass can reflect with this off.")}
            {toggle("shellFocus","Include outer facets","Concentrate light at the outer edges and soften it across the faces. Switch off to isolate the internal cuts.")}
            {toggle("rt_caustics","Ray-traced ground","Follow beams through the crystal to the ground. Off gives a cheaper estimate.")}
            {toggle("soft","Soft caustics","Sample a wider light source on larger stones. Most expensive with ray-traced ground on.")}
          </Section> : group===1 ? <Section title="Transmission" collapsible={false}>
            {level("refraction","Refraction strength","How much the background bends through the stone.")}
            {toggle("dispersion","Spectral dispersion","Separate the red and blue light paths at polished faces. Most visible against fine background detail.")}
            {toggle("absorption","Chromatic absorption","Deepen the tint as light travels farther through the glass. Glass color controls the dose.")}
            {toggle("scatter","Internal scattering","Scatter a little light along long paths through the gem.")}
          </Section> : <Section title="Reflections" collapsible={false}>
            {toggle("rt_deep","Deep reflections","Increase the limit for trapped rays from three reflections to eight.")}
            {toggle("rt_fresnel","Fresnel reflections","Trace an extra reflection at the outer surface and another at the inner cut when present. More expensive on large stones.")}
            {toggle("micro","Microfacet glints","Vary the reflected direction across the polish. Glass roughness spreads the glints.")}
          </Section>}
        </SubPage>
        {end}
      </PageBody>
    )}/>;
}
mount(<Page><RayMenu/></Page>,{surface:"settings"});
