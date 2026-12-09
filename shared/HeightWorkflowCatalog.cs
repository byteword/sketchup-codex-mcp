using System;
using System.Linq;
using System.Collections.Generic;
namespace SketchUpPipeProbe {
 public static class HeightWorkflowCatalog {
  public const string Name="sketchup_addon_height";
  public static object Tool() {
   var path=new {type="array",minItems=1,maxItems=32,items=new {type="string",pattern="^[1-9][0-9]{0,18}$"}};
   return new {name=Name,description="Read building height for explicit SketchUp objects. Configure a model georeference/anchor once, then query with targets only (plus exact session/model). Probe extracts footprint samples, queries hg first, automatically queues missing/ambiguous heights to an initialized 3D viewer, and returns paged durable results. No model edits or permission ownership. facility_only skips hg. viewer returns the one-time key-entry window URL; never send credentials through MCP. Poll get until completed; inspect unresolved reasons, source/confidence, source_changed, and browser readiness. Jobs survive adapter disconnect but not Probe shutdown. Results never create geometry automatically.",
    inputSchema=new {type="object",properties=new {action=new {type="string",@enum=new[]{"configure","query","get","cancel","viewer"}},addon_id=new {type="string",@default="vworld",pattern="^[a-z][a-z0-9-]{0,39}$"},session_id=new {type="string",format="uuid"},model_id=new {type="string",format="uuid"},anchor_path=path,alignment=new {type="object",description="+Y north, model mm. lon0,lat0,origin_mm:[x,y],mm_per_lon_degree,mm_per_lat_degree. No rotation."},targets=new {type="array",minItems=1,maxItems=25,items=path},mode=new {type="string",@enum=new[]{"hg_first","facility_only"},@default="hg_first"},request_id=new {type="string",format="uuid"},job_id=new {type="string",format="uuid"},offset=new {type="integer",minimum=0,maximum=2000,@default=0},limit=new {type="integer",minimum=1,maximum=25,@default=25}},required=new[]{"action"},additionalProperties=false},annotations=new {readOnlyHint=false,destructiveHint=false,idempotentHint=false,openWorldHint=true}};
  }
  public static void Validate(Dictionary<string,object> a){
   string action=Lib.Str(a,"action");string[] required,allowed;
   switch(action){case "configure":required=new[]{"session_id","model_id","anchor_path","alignment"};break;case "query":required=new[]{"session_id","model_id","targets","request_id"};break;case "get":case "cancel":required=new[]{"job_id"};break;case "viewer":required=new string[0];break;default:throw new ArgumentException("Unknown height action");}
   allowed=required.Concat(new[]{"action","addon_id"}).Concat(action=="get"?new[]{"offset","limit"}:action=="query"?new[]{"mode"}:new string[0]).ToArray();
   if(required.Any(k=>!a.ContainsKey(k))||a.Keys.Any(k=>!allowed.Contains(k)))throw new ArgumentException("Height action arguments do not match schema");
   if(a.ContainsKey("addon_id"))Lib.Id(a,"addon_id","[a-z][a-z0-9-]{0,39}");
   foreach(string k in new[]{"session_id","model_id","request_id","job_id"})if(a.ContainsKey(k)){Guid id;if(!Guid.TryParseExact(Lib.Str(a,k),"D",out id))throw new ArgumentException("Invalid UUID: "+k);}
   if(a.ContainsKey("anchor_path"))Path(a["anchor_path"]);
   if(a.ContainsKey("targets")){var paths=Lib.Arr(a["targets"]);if(paths.Count<1||paths.Count>25)throw new ArgumentException("Target count 1..25");foreach(object p in paths)Path(p);}
   if(a.ContainsKey("mode")&&!new[]{"hg_first","facility_only"}.Contains(Lib.Str(a,"mode")))throw new ArgumentException("Unknown height mode");
   Lib.Int(a,"offset",0,0,2000);Lib.Int(a,"limit",25,1,25);
   if(Lib.Json(a).Length>16384)throw new ArgumentException("Height input limit");
  }
  static void Path(object p){var a=Lib.Arr(p);if(a.Count<1||a.Count>32||a.Cast<object>().Any(x=>!(x is string)||!System.Text.RegularExpressions.Regex.IsMatch((string)x,"^[1-9][0-9]{0,18}$")))throw new ArgumentException("Invalid full instance path");}
 }
}
