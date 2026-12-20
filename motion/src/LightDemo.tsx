import { AbsoluteFill, useCurrentFrame, Easing, interpolate } from "remotion";
import { Slice, Stack } from "./scenes/Changes";
import { Guard } from "./scenes/Actions";
import { defaults } from "./theme";

const colors = {
  window:"#ffffff", panel:"#eaf3fa", card:"#f9fbfe", line:"#cbdbe9",
  ground:"#171e39", light:"#f1f6fa", ink:"#171e39", muted:"#526780",
  accent:"#2562a8", success:"#00765b", error:"#ac4050", warning:"#97481e",
  add:"#ddf5ea", remove:"#fde6e5"
};
const smooth=(f:number,a:number,b:number)=>interpolate(f,[a,b],[0,1],{
  easing:Easing.bezier(.45,0,.16,1), extrapolateLeft:"clamp",extrapolateRight:"clamp"
});
export function LightDemo({detail=false}:{detail?:boolean}){
  const f=useCurrentFrame();
  const props={...defaults,colors,labels:{...defaults.labels,limits:"Guardrails"}};
  const mix=detail?0:smooth(f,128,146);
  const reset=smooth(f,detail?192:322,detail?215:359);
  const zoom=detail?.15*(smooth(f,24,64)-smooth(f,100,152)):
    .08*(smooth(f,12,44)-smooth(f,62,105))+.115*(smooth(f,213,244)-smooth(f,283,318));
  return <AbsoluteFill style={{background:"white",fontFamily:"'Segoe UI',Arial,sans-serif",color:colors.ink,fontSize:26}}>
    <style>{`*{box-sizing:border-box} .feature>div{border:0!important;border-radius:0!important;box-shadow:none!important} .feature *{font-variant-numeric:tabular-nums}`}</style>
    <div style={{position:"absolute",width:900,height:540,left:50,top:19,transform:"scale(1.115,1.073)",transformOrigin:"center"}}>
      <AbsoluteFill style={{scale:String(1+zoom),transformOrigin:f<170?"27% 32%":"22% 87%"}}>
        {mix<1&&<AbsoluteFill className="feature" style={{opacity:(1-mix)*(1-reset)}}>
          {detail?<Guard {...props} f={f}/>:<Slice {...props} f={Math.min(f,126)}/>}
        </AbsoluteFill>}
        {mix>0&&<AbsoluteFill className="feature" style={{opacity:mix*(1-reset)}}>
          <Stack {...props} f={Math.min(168,f-126)}/>
        </AbsoluteFill>}
        {reset>0&&<AbsoluteFill className="feature" style={{opacity:reset}}>
          {detail?<Guard {...props} f={0}/>:<Slice {...props} f={0}/>}
        </AbsoluteFill>}
      </AbsoluteFill>
    </div>
  </AbsoluteFill>
}
