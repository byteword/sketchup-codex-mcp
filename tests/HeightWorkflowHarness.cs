using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Collections.Generic;
using System.Net;
using SketchUpPipeProbe;
class HeightWorkflowHarness {
 static int count;static string anchor="anchor",geometry="geometry";static int reads;
 static bool splitParent;static int parentCount=1;
 static readonly string session=Guid.NewGuid().ToString(),model=Guid.NewGuid().ToString();
 static object[] ring={new[]{0,0,0},new[]{10000,0,0},new[]{10000,10000,0},new[]{0,10000,0}};
 static void Check(bool value,string name){if(!value)throw new Exception(name);count++;Console.WriteLine("PASS "+name);}
 static Dictionary<string,object> Request(string action){return Lib.Map("action",action,"session_id",session,"model_id",model);}
 static Task<Dictionary<string,object>> Native(string method,Dictionary<string,object> a,CancellationToken ct){
  ct.ThrowIfCancellationRequested();reads++;
  Check(!a.ContainsKey("owner_id")&&!a.ContainsKey("command_id"),"native read has no execution owner/command");
  object data;
  if(method=="get_model_summary")data=Lib.Map("path","test.skp");
  else if(method=="get_entity_info")data=Lib.Map("item",Lib.Arr(a["instance_path"]).Count>1?
   Lib.Map("type","Face","instance_path",a["instance_path"],"vertices_mm",ring,"hole_count",0):
   Lib.Map("type","Group","instance_path",a["instance_path"],"child_entity_count",parentCount,"direct_children",new[]{Lib.Map("type","Face","instance_path",new[]{"2","3"})},"next_child_offset",null));
  else if(method=="get_plan_snapshot"){
   if(splitParent&&Convert.ToString(Lib.Arr(a["instance_path"])[0])=="2")return Task.FromResult(Lib.Map("ok",false,"status","snapshot_limit"));
   data=Lib.Map("fingerprint",Convert.ToString(Lib.Arr(a["instance_path"])[0])=="1"?anchor:geometry,"next_offset",null,"snapshot",Lib.Map("entities",new[]{Lib.Map("type","Face","instance_path",new[]{"2","3"},"loops",new[]{ring})}));
  }
  else throw new Exception("Unexpected native mutation");
  return Task.FromResult(Lib.Map("ok",true,"data",data));
 }
 static async Task<Dictionary<string,object>> Get(AddOnHeightService h,string id,string state){
  var until=DateTime.UtcNow.AddSeconds(40);while(DateTime.UtcNow<until){var r=Lib.Obj(await h.HandleAsync(Lib.Map("action","get","job_id",id),Native));string s=Lib.Str(r,"state");if(s==state)return r;if(new[]{"completed","failed","canceled"}.Contains(s))throw new Exception("Unexpected terminal state "+Lib.Json(r));await Task.Delay(100);}throw new Exception("Job deadline");
 }
 static async Task<string> Start(AddOnHeightService h,string mode){var a=Request("query");a["targets"]=new[]{new[]{"2"}};a["mode"]=mode;a["request_id"]=Guid.NewGuid().ToString();var r=Lib.Obj(await h.HandleAsync(a,Native));var again=Lib.Obj(await h.HandleAsync(a,Native));Check(Lib.Str(r,"job_id")==Lib.Str(again,"job_id"),"request idempotence");return Lib.Str(r,"job_id");}
 static Dictionary<string,object> Poll(AddOnHeightService h){var items=Lib.Arr(Lib.Obj(h.Poll())["items"]);Check(items.Count==1,"one requested footprint queued");return Lib.Obj(items[0]);}
 static void Submit(AddOnHeightService h,Dictionary<string,object> item){var points=Lib.Arr(item["points"]);var values=points.Cast<object>().Take(3).Select((p,i)=>Lib.Map("longitude",Lib.Arr(p)[0],"latitude",Lib.Arr(p)[1],"surface_m",49+i,"terrain_m",40,"relative_m",9+i)).ToArray();h.Submit(Lib.Map("id",item["id"],"samples",values));}
 static async Task Run(string repo,string root){
  string folder=Path.Combine(root,"AddOns","vworld");Directory.CreateDirectory(folder);
  foreach(string name in new[]{"addon.json","addon.js","terrain.html","height.js","height.html"})File.Copy(Path.Combine(repo,"AddOns","vworld",name),Path.Combine(folder,name));
  var a=new AddOnService(Path.Combine(root,"AddOns"),Path.Combine(root,"settings"));var p=a.Load("vworld");a.SaveSettings(p,true,new Dictionary<string,string>{{"api_key","test-height-key"}},new HashSet<string>());
  double hg=12;int calls=0;
  a.Fetch=(uri,ct)=>{calls++;var coords=ring.Select(v=>new[]{127+Convert.ToDouble(Lib.Arr(v)[0])/90000000,37+Convert.ToDouble(Lib.Arr(v)[1])/111000000}).ToList();coords.Add(coords[0]);return Task.FromResult(Lib.Json(Lib.Map("type","FeatureCollection","features",new[]{Lib.Map("type","Feature","id","f1","properties",Lib.Map("pnu","123","hg",hg),"geometry",Lib.Map("type","Polygon","coordinates",new[]{coords}))})));};
  using(var h=new AddOnHeightService(a,Path.Combine(root,"workflows"))){
   var config=Request("configure");config["anchor_path"]=new[]{"1"};config["alignment"]=Lib.Map("lon0",127,"lat0",37,"origin_mm",new[]{0,0},"mm_per_lon_degree",90000000,"mm_per_lat_degree",111000000);
   await h.HandleAsync(config,Native);
   var id=await Start(h,"hg_first");var r=await Get(h,id,"completed");var row=Lib.Obj(Lib.Arr(r["rows"])[0]);Check(Convert.ToDouble(row["height_m"])==12&&Lib.Str(row,"method")=="hg","automatic object to hg");Check(Lib.Bool(r,"usable"),"completed results usable");
   hg=0;id=await Start(h,"hg_first");await Get(h,id,"waiting_viewer");var item=Poll(h);
   bool bad=false;try{h.Submit(Lib.Map("id",item["id"],"samples",new[]{Lib.Map("longitude",0,"latitude",0,"surface_m",49,"terrain_m",40,"relative_m",9)}));}catch(ArgumentException){bad=true;}Check(bad,"unsolicited coordinates rejected");
   Submit(h,item);r=await Get(h,id,"completed");row=Lib.Obj(Lib.Arr(r["rows"])[0]);Check(Convert.ToDouble(row["height_m"])==10&&Lib.Str(row,"method")=="facility_relative","zero hg automatically falls back to measured median");
   int before=calls;id=await Start(h,"facility_only");await Get(h,id,"waiting_viewer");item=Poll(h);Submit(h,item);await Get(h,id,"completed");Check(calls==before,"facility-only avoids WFS");
   id=await Start(h,"facility_only");await Get(h,id,"waiting_viewer");item=Poll(h);geometry="moved";Submit(h,item);r=await Get(h,id,"failed");Check(!Lib.Bool(r,"usable")&&Lib.Str(r,"error").Contains("source_changed"),"changed object invalidates results");geometry="geometry";
   id=await Start(h,"facility_only");await Get(h,id,"waiting_viewer");await h.HandleAsync(Lib.Map("action","cancel","job_id",id),Native);await Get(h,id,"canceled");Check(true,"pending sampling cancels");
   splitParent=true;id=await Start(h,"facility_only");await Get(h,id,"waiting_viewer");item=Poll(h);parentCount=2;Submit(h,item);r=await Get(h,id,"failed");Check(!Lib.Bool(r,"usable")&&Lib.Str(r,"error").Contains("source_changed"),"large parent membership changes invalidate results");splitParent=false;parentCount=1;
   string viewer=h.Viewer("vworld");var request=(HttpWebRequest)WebRequest.Create(viewer.Split('#')[0]+"poll");bool denied=false;try{using(var response=await request.GetResponseAsync()) {}}catch(WebException e){denied=((HttpWebResponse)e.Response).StatusCode==HttpStatusCode.Forbidden;}Check(denied,"loopback queue requires capability token");
   anchor="moved";id=await Start(h,"hg_first");r=await Get(h,id,"failed");Check(Lib.Str(r,"error").Contains("anchor changed"),"moved georeference anchor rejected");
   Check(Directory.GetFiles(Path.Combine(root,"workflows"),"*.json").All(f=>!File.ReadAllText(f).Contains("test-height-key")),"workflow records have no API key");
  }
 }
 static int Main(string[] args){if(LibraryWorker.TryMain(args))return 0;string root=Path.Combine(Path.GetTempPath(),"probe-height-test-"+Guid.NewGuid().ToString("N"));try{Run(args[0],root).GetAwaiter().GetResult();Console.WriteLine("Height workflow checks: "+count+" passed");return 0;}catch(Exception e){Console.Error.WriteLine(e);return 1;}finally{if(Directory.Exists(root))Directory.Delete(root,true);}}
}
