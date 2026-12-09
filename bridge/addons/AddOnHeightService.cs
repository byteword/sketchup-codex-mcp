using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Net;
using System.Net.Sockets;
using System.Threading;
using System.Threading.Tasks;
using System.Collections.Generic;
using System.Collections.Concurrent;
using System.Security.Cryptography;

namespace SketchUpPipeProbe {
 // Generic approved add-on height workflow. Model reads only; no control owner.
 // Pure geometry/height rules and the external SDK viewer remain source add-ons.
 public sealed class AddOnHeightService:IDisposable {
  public delegate Task<Dictionary<string,object>> Native(string method,Dictionary<string,object> args,CancellationToken token);
  sealed class Job {
   public string Id,Addon,Hash,State="queued",Error="",Stage="queued";public Dictionary<string,object> Args,Profile;
   public List<object> Rows=new List<object>();public int Total;public CancellationTokenSource Cancel=new CancellationTokenSource();public readonly object Sync=new object();
  }
  sealed class Sample {
   public string Id;public Job Job;public Dictionary<string,object> Footprint;public DateTime Lease;
   public TaskCompletionSource<object[]> Result=new TaskCompletionSource<object[]>(TaskCreationOptions.RunContinuationsAsynchronously);
  }
  readonly AddOnService addons;readonly string root;readonly object serverLock=new object();
  readonly ConcurrentDictionary<string,Job> jobs=new ConcurrentDictionary<string,Job>();
  readonly ConcurrentDictionary<string,Sample> samples=new ConcurrentDictionary<string,Sample>();
  readonly SemaphoreSlim workers=new SemaphoreSlim(2,2);readonly CancellationTokenSource lifetime=new CancellationTokenSource();
  TcpListener listener;string url,token,viewerAddon;DateTime viewerSeen=DateTime.MinValue;
  public AddOnHeightService(AddOnService service,string folder=null){addons=service;root=folder??Path.Combine(service.SettingsRoot,"HeightWorkflows");Directory.CreateDirectory(root);}
  static Dictionary<string,object> Data(Dictionary<string,object> r){if(!Lib.Bool(r,"ok"))throw new ArgumentException("Model read failed: "+Lib.Str(r,"status"));return Lib.Obj(r["data"]);}
  static Dictionary<string,object> ModelArgs(Dictionary<string,object> a){return Lib.Map("session_id",a["session_id"],"model_id",a["model_id"]);}
  static string InfoFingerprint(object value){var item=new Dictionary<string,object>(Lib.Obj(value));item.Remove("direct_geometry");return Lib.Digest(item);}
  string ProfilePath(string addon,Dictionary<string,object> a){return Path.Combine(root,"profile-"+addon+"-"+Lib.Str(a,"model_id")+".json");}
  void Save(Job j){lock(j.Sync)Lib.Atomic(Path.Combine(root,"job-"+j.Id+".json"),Lib.Map("job_id",j.Id,"addon_id",j.Addon,"source_hash",j.Hash,"arguments",j.Args,"state",j.State,"stage",j.Stage,"error",j.Error,"total",j.Total,"rows",j.Rows,"updated_at",DateTime.UtcNow.ToString("o")));}
  void State(Job j,string state,string stage){lock(j.Sync){j.State=state;j.Stage=stage;}Save(j);}
  public async Task<object> HandleAsync(Dictionary<string,object> a,Native native){
   HeightWorkflowCatalog.Validate(a);string action=Lib.Str(a,"action"),addon=Lib.Str(a,"addon_id","vworld");
   if(action=="get"||action=="cancel"){
    string id=Lib.Str(a,"job_id");Job j;
    if(!jobs.TryGetValue(id,out j)){
     string file=Path.Combine(root,"job-"+id+".json");if(!File.Exists(file))throw new ArgumentException("Height job not found");var old=Lib.Parse(File.ReadAllText(file,Lib.Utf8));
     if(action=="cancel")return Lib.Map("job_id",id,"state","interrupted");
     if(!new[]{"completed","failed","canceled"}.Contains(Lib.Str(old,"state"))){old["state"]="interrupted";old["error"]="Probe restarted; submit a new query, no model changes were made";}return Page(old,a);
    }
    if(action=="cancel"){j.Cancel.Cancel();return Lib.Map("job_id",id,"state","cancel_requested");}
    lock(j.Sync)return Page(Lib.Map("job_id",id,"state",j.State,"stage",j.Stage,"error",j.Error,"total",j.Total,"rows",j.Rows,"source_hash",j.Hash,"viewer_ready",(DateTime.UtcNow-viewerSeen).TotalSeconds<10,"viewer_url",url==null?null:url+"#"+token),a);
   }
   var package=addons.ApprovedHeight(addon);
   if(action=="viewer")return Lib.Map("url",Viewer(addon),"ready",(DateTime.UtcNow-viewerSeen).TotalSeconds<10,"note","Enter key once in this window, then leave it open. Queries run automatically; no key is read by Probe.");
   var model=Data(await native("get_model_summary",ModelArgs(a),lifetime.Token).ConfigureAwait(false));
   if(action=="configure"){
    var alignment=Lib.Obj(a["alignment"]);
    // Validate through the same source calculation used by actual requests.
    await AddOnService.Script(package,"height_extract",Lib.Map("alignment",alignment,"face",Lib.Map("path",a["anchor_path"],"loops",new object[]{new object[]{new[]{0,0,0},new[]{1000,0,0},new[]{0,1000,0}}})),lifetime.Token).ConfigureAwait(false);
    var query=ModelArgs(a);query["instance_path"]=a["anchor_path"];query["query"]="target-subtree/1";query["max_entities"]=2048;
    var anchor=Data(await native("get_plan_snapshot",query,lifetime.Token).ConfigureAwait(false));
    var profile=Lib.Map("session_id",a["session_id"],"model_id",a["model_id"],"model_path",model["path"],"alignment",alignment,"anchor_path",a["anchor_path"],"anchor_fingerprint",anchor["fingerprint"],"configured_at",DateTime.UtcNow.ToString("o"));
    Lib.Atomic(ProfilePath(addon,a),profile);return Lib.Map("configured",true,"model_id",a["model_id"],"profile_path",ProfilePath(addon,a));
   }
   string profilePath=ProfilePath(addon,a);if(!File.Exists(profilePath))throw new ArgumentException("Configure this model georeference and anchor once before height query");
   var p=Lib.Parse(File.ReadAllText(profilePath,Lib.Utf8));if(!Lib.Equal(p["session_id"],a["session_id"])||!Lib.Equal(p["model_path"],model["path"]))throw new ArgumentException("Model identity changed; configure georeference again");
   string jobId=Lib.Str(a,"request_id");Job existing;
   if(jobs.TryGetValue(jobId,out existing)){if(!Lib.Equal(existing.Args,a))throw new ArgumentException("request_id conflict");return Lib.Map("job_id",jobId,"state",existing.State);}
   if(File.Exists(Path.Combine(root,"job-"+jobId+".json")))throw new ArgumentException("request_id already recorded; get its outcome before a new query");
   if(jobs.Count>=64)throw new ArgumentException("Height job session limit (64); restart Probe after active jobs complete");
   var job=new Job{Id=jobId,Addon=addon,Hash=package.Hash,Args=Lib.Obj(Lib.Clone(a)),Profile=p};
   if(!jobs.TryAdd(jobId,job))throw new ArgumentException("Concurrent duplicate request_id; get existing job");Save(job);
   Wire.Observe(Task.Run(()=>Run(job,package,native)),e=>{job.Error="Height workflow failed";State(job,"failed","error");});
   return Lib.Map("job_id",jobId,"state","queued","model_effect","none");
  }
  static object Page(Dictionary<string,object> record,Dictionary<string,object> a){
   var all=Lib.Arr(record["rows"]);int offset=Lib.Int(a,"offset",0,0,2000),limit=Lib.Int(a,"limit",25,1,25);var rows=new List<object>();int i=offset;
   for(;i<all.Count&&rows.Count<limit;i++){
    var row=new Dictionary<string,object>(Lib.Obj(all[i]));
    if(row.ContainsKey("source_paths")){var aliases=Lib.Arr(row["source_paths"]);row["source_path_count"]=aliases.Count;row["source_paths"]=aliases.Cast<object>().Take(32).ToArray();row["source_paths_truncated"]=aliases.Count>32;}
    if(rows.Count>0&&Lib.Utf8.GetByteCount(Lib.Json(rows.Concat(new[]{row})))>40000)break;rows.Add(row);
   }
   var result=new Dictionary<string,object>(record);result.Remove("arguments");result["usable"]=Lib.Str(record,"state")=="completed";result["rows"]=rows;result["completed_count"]=all.Count;result["offset"]=offset;result["next_offset"]=i<all.Count?(object)i:null;return result;
  }
  async Task CheckAnchor(Job j,Native native,CancellationToken ct){var q=ModelArgs(j.Args);q["instance_path"]=j.Profile["anchor_path"];q["query"]="target-subtree/1";q["max_entities"]=2048;var data=Data(await native("get_plan_snapshot",q,ct).ConfigureAwait(false));if(!Lib.Equal(data["fingerprint"],j.Profile["anchor_fingerprint"]))throw new ArgumentException("Georeference anchor changed; configure again");}
  async Task Collect(Job j,Native native,object path,List<object> faces,List<Dictionary<string,object>> checks,HashSet<string> visited,CancellationToken ct){
   ct.ThrowIfCancellationRequested();if(!visited.Add(Lib.Json(path)))return;if(visited.Count>4096||faces.Count>2000)throw new ArgumentException("Footprint collection limit; split targets");
   var infoArgs=ModelArgs(j.Args);infoArgs["instance_path"]=path;infoArgs["child_limit"]=25;
   var item=Lib.Obj(Data(await native("get_entity_info",infoArgs,ct).ConfigureAwait(false))["item"]);
   if(Lib.Str(item,"type")=="Face"){
    checks.Add(Lib.Map("method","get_entity_info","arguments",new Dictionary<string,object>(infoArgs),"fingerprint",InfoFingerprint(item)));
    if(Lib.Int(item,"hole_count",0,0,256)>0){faces.Add(Lib.Map("path",path,"error","face_with_holes_requires_container"));return;}
    if(Lib.Arr(item["vertices_mm"]).Count>=128){faces.Add(Lib.Map("path",path,"error","large_face_requires_container"));return;}
    faces.Add(Lib.Map("path",path,"loops",new[]{item["vertices_mm"]}));return;
   }
   var q=ModelArgs(j.Args);q["instance_path"]=path;q["query"]="target-subtree/1";q["max_entities"]=2048;
   var first=await native("get_plan_snapshot",q,ct).ConfigureAwait(false);
   if(Lib.Bool(first,"ok")){
    string fingerprint=null;var response=first;
    while(true){var data=Data(response);if(fingerprint!=null&&fingerprint!=Lib.Str(data,"fingerprint"))throw new ArgumentException("Source changed while collecting");fingerprint=Lib.Str(data,"fingerprint");var snap=Lib.Obj(data["snapshot"]);
     foreach(var e in Lib.Arr(snap["entities"]).Cast<object>().Select(Lib.Obj))if(Lib.Str(e,"type")=="Face"&&visited.Add(Lib.Json(e["instance_path"])))faces.Add(Lib.Map("path",e["instance_path"],"loops",e["loops"]));
     if(Lib.Get(data,"next_offset")==null)break;q["offset"]=data["next_offset"];response=await native("get_plan_snapshot",q,ct).ConfigureAwait(false);
    }
    q.Remove("offset");checks.Add(Lib.Map("method","get_plan_snapshot","arguments",q,"fingerprint",fingerprint));return;
   }
   // A large parent is split through real native child paths; never fabricate paths.
   int offset=0;
   while(true){if(offset>20000)throw new ArgumentException("Parent child limit; split targets");infoArgs["child_offset"]=offset;item=Lib.Obj(Data(await native("get_entity_info",infoArgs,ct).ConfigureAwait(false))["item"]);
    checks.Add(Lib.Map("method","get_entity_info","arguments",new Dictionary<string,object>(infoArgs),"fingerprint",InfoFingerprint(item)));
    foreach(var c in Lib.Arr(item["direct_children"]).Cast<object>().Select(Lib.Obj))if(new[]{"Face","Group","ComponentInstance"}.Contains(Lib.Str(c,"type")))await Collect(j,native,c["instance_path"],faces,checks,visited,ct).ConfigureAwait(false);
    if(Lib.Get(item,"next_child_offset")==null)break;offset=Convert.ToInt32(item["next_child_offset"]);
   }
  }
  async Task<object[]> Features(Job j,double[] bbox,AddOnPackage p,CancellationToken ct,int depth=0){
   var result=Lib.Obj(await addons.QueryAsync(j.Addon,Lib.Map("operation","buildings","bbox",bbox,"limit",100),ct).ConfigureAwait(false));
   bool ok=Lib.Bool(result,"ok"),split=ok&&Lib.Bool(Lib.Obj(result["data"]),"possibly_truncated");
   if(!ok){if(Lib.Str(result,"error").IndexOf("too large",StringComparison.OrdinalIgnoreCase)<0)throw new ArgumentException("API query unavailable");split=true;}
   if(!split){if(Lib.Str(result,"source_hash")!=p.Hash)throw new ArgumentException("Add-on source changed");return Lib.Arr(Lib.Obj(Lib.Obj(result["data"])["geojson"])["features"]).Cast<object>().ToArray();}
   if(depth>=6)throw new ArgumentException("API coverage incomplete; narrow target extent");double[] left=(double[])bbox.Clone(),right=(double[])bbox.Clone();int axis=bbox[2]-bbox[0]>=bbox[3]-bbox[1]?0:1;double mid=(bbox[axis]+bbox[axis+2])/2;left[axis+2]=mid;right[axis]=mid;
   return (await Features(j,left,p,ct,depth+1).ConfigureAwait(false)).Concat(await Features(j,right,p,ct,depth+1).ConfigureAwait(false)).ToArray();
  }
  async Task Run(Job j,AddOnPackage package,Native native){
   bool entered=false;
   using(var deadline=CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token,j.Cancel.Token)){
    deadline.CancelAfter(TimeSpan.FromMinutes(30));var ct=deadline.Token;
    try{
     await workers.WaitAsync(ct).ConfigureAwait(false);entered=true;State(j,"running","collecting");await CheckAnchor(j,native,ct).ConfigureAwait(false);
     var faces=new List<object>();var checks=new List<Dictionary<string,object>>();var visited=new HashSet<string>();
     foreach(object path in Lib.Arr(j.Args["targets"]))await Collect(j,native,path,faces,checks,visited,ct).ConfigureAwait(false);
     if(faces.Count>2000)throw new ArgumentException("Footprint limit 2000; split targets");
     var footprints=new List<Dictionary<string,object>>();var xy=new Dictionary<string,Dictionary<string,object>>();
     foreach(var face in faces.Select(Lib.Obj)){
      if(face.ContainsKey("error")){lock(j.Sync)j.Rows.Add(Lib.Map("path",face["path"],"status","unresolved","reason",face["error"]));continue;}
      try{var f=Lib.Obj(await AddOnService.Script(package,"height_extract",Lib.Map("alignment",j.Profile["alignment"],"face",face),ct).ConfigureAwait(false));
       var key=String.Join(";",Lib.Arr(f["ring_mm"]).Cast<object>().Select(v=>Lib.Json(Lib.Arr(v).Cast<object>().Take(2).ToArray())).OrderBy(v=>v,StringComparer.Ordinal));
       Dictionary<string,object> same;if(xy.TryGetValue(key,out same))((List<object>)same["source_paths"]).Add(f["path"]);
       else {f["source_paths"]=new List<object>{f["path"]};xy[key]=f;footprints.Add(f);}
      }catch(OperationCanceledException){throw;}catch(Exception e){if(!e.Message.Contains("outline_not_horizontal"))lock(j.Sync)j.Rows.Add(Lib.Map("path",face["path"],"status","unresolved","reason","invalid_outline_or_geometry_budget"));}
     }
     if(footprints.Count==0&&j.Rows.Count==0)throw new ArgumentException("No usable horizontal footprints in targets");j.Total=footprints.Count+j.Rows.Count;Save(j);
     var cache=new Dictionary<string,object[]>();var waiting=new List<Tuple<Sample,Dictionary<string,object>>>();
     foreach(var f in footprints){ct.ThrowIfCancellationRequested();if(addons.ApprovedHeight(j.Addon).Hash!=package.Hash)throw new ArgumentException("Add-on approval/source changed");
      Dictionary<string,object> d;string mode=Lib.Str(j.Args,"mode","hg_first");
      if(mode=="facility_only")d=Lib.Map("path",f["path"],"status","needs_relative","reason","facility_only","method",null,"height_m",null,"height_mm",null,"confidence","unresolved");
      else try{
       var a=Lib.Obj(j.Profile["alignment"]);double sx=Convert.ToDouble(a["mm_per_lon_degree"]),sy=Convert.ToDouble(a["mm_per_lat_degree"]),lon=Convert.ToDouble(a["lon0"]),lat=Convert.ToDouble(a["lat0"]);
       var b=Lib.Arr(f["bbox"]).Cast<object>().Select(Convert.ToDouble).ToArray();var tile=new[]{lon+Math.Floor((b[0]-lon)*sx/100000)*100000/sx,lat+Math.Floor((b[1]-lat)*sy/100000)*100000/sy,lon+Math.Ceiling((b[2]-lon)*sx/100000)*100000/sx,lat+Math.Ceiling((b[3]-lat)*sy/100000)*100000/sy};
       string key=Lib.Json(tile);object[] features;if(!cache.TryGetValue(key,out features)){if(cache.Count>=256)throw new ArgumentException("Query tile limit");features=await Features(j,tile,package,ct).ConfigureAwait(false);cache[key]=features;}
       d=Lib.Obj(await AddOnService.Script(package,"height_match",Lib.Map("alignment",a,"footprint",f,"features",features),ct).ConfigureAwait(false));
      }catch(OperationCanceledException){throw;}catch(Exception){d=Lib.Map("path",f["path"],"status","needs_relative","reason","api_query_failed","method",null,"height_m",null,"height_mm",null,"confidence","unresolved");}
      d["point_mm"]=f["point_mm"];d["source_paths"]=f["source_paths"];d["queried_at"]=DateTime.UtcNow.ToString("o");
      if(Lib.Str(d,"status")=="resolved"){lock(j.Sync)j.Rows.Add(d);}
      else {Viewer(j.Addon);var sample=new Sample{Id=Guid.NewGuid().ToString(),Job=j,Footprint=f};samples[sample.Id]=sample;waiting.Add(Tuple.Create(sample,d));}
      if(j.Rows.Count%10==0)Save(j);
     }
     if(waiting.Count>0)State(j,"waiting_viewer","facility_sampling");
     foreach(var pair in waiting){
      object[] values;using(ct.Register(()=>pair.Item1.Result.TrySetCanceled()))values=await pair.Item1.Result.Task.ConfigureAwait(false);
      var d=Lib.Obj(await AddOnService.Script(package,"height_resolve",Lib.Map("decision",pair.Item2,"samples",values),ct).ConfigureAwait(false));lock(j.Sync)j.Rows.Add(d);Save(j);
     }
     State(j,"running","verifying_sources");await CheckAnchor(j,native,ct).ConfigureAwait(false);
     foreach(var c in checks){var data=Data(await native(Lib.Str(c,"method"),Lib.Obj(c["arguments"]),ct).ConfigureAwait(false));string hash=Lib.Str(c,"method")=="get_plan_snapshot"?Lib.Str(data,"fingerprint"):InfoFingerprint(data["item"]);if(hash!=Lib.Str(c,"fingerprint"))throw new ArgumentException("source_changed: query again before using heights");}
     if(addons.ApprovedHeight(j.Addon).Hash!=package.Hash)throw new ArgumentException("Add-on approval/source changed");
     State(j,"completed","done");
    }catch(OperationCanceledException){j.Error="Canceled or deadline exceeded";State(j,"canceled","stopped");}
    catch(Exception e){j.Error=e is ArgumentException?e.Message:"Height workflow failed; inspect source and service readiness";State(j,"failed","error");}
    finally{foreach(var s in samples.Values.Where(s=>s.Job==j)){Sample removed;samples.TryRemove(s.Id,out removed);}if(entered)workers.Release();}
   }
  }
  public string Viewer(string addon){lock(serverLock){addons.ApprovedHeight(addon);if(listener!=null){if(viewerAddon!=addon)throw new ArgumentException("Another add-on owns the sampling viewer");return url+"#"+token;}
   viewerAddon=addon;var bytes=new byte[32];using(var rng=RandomNumberGenerator.Create())rng.GetBytes(bytes);token=Convert.ToBase64String(bytes).Replace("+","-").Replace("/","_").TrimEnd('=');
   listener=new TcpListener(IPAddress.Loopback,0);listener.Start();url="http://127.0.0.1:"+((IPEndPoint)listener.LocalEndpoint).Port+"/";
   Wire.Observe(Task.Run(async()=>{while(!lifetime.IsCancellationRequested){TcpClient c;try{c=await listener.AcceptTcpClientAsync().ConfigureAwait(false);}catch{break;}Wire.Observe(Serve(c),e=>{});}}),e=>{});return url+"#"+token;
  }}
  internal object Poll(){lock(serverLock){
   viewerSeen=DateTime.UtcNow;var p=addons.ApprovedHeight(viewerAddon);var take=samples.Values.Where(s=>!s.Result.Task.IsCompleted&&s.Job.Hash==p.Hash&&!s.Job.Cancel.IsCancellationRequested&&s.Lease<DateTime.UtcNow).OrderBy(s=>Lib.Json(s.Footprint["tile"])).Take(10).ToArray();
   foreach(var s in take)s.Lease=DateTime.UtcNow.AddMinutes(5);
   return Lib.Map("items",take.Select(s=>Lib.Map("id",s.Id,"job_id",s.Job.Id,"path",s.Footprint["path"],"points",s.Footprint["points"],"extra_points",s.Footprint["extra_points"],"center",s.Footprint["center"],"tile",s.Footprint["tile"])).ToArray());
  }}
  internal void Submit(Dictionary<string,object> body){
   Sample s;if(!samples.TryGetValue(Lib.Str(body,"id"),out s)||s.Result.Task.IsCompleted||s.Job.Cancel.IsCancellationRequested)throw new ArgumentException("Unknown/finished sample");
   if(addons.ApprovedHeight(s.Job.Addon).Hash!=s.Job.Hash)throw new ArgumentException("Source approval changed");
   var values=Lib.Arr(body["samples"]);var expected=Lib.Arr(s.Footprint["points"]).Cast<object>().Concat(Lib.Arr(s.Footprint["extra_points"]).Cast<object>()).ToArray();
   if(values.Count>expected.Length)throw new ArgumentException("Sample count mismatch");var seen=new HashSet<string>();
   foreach(var v in values.Cast<object>().Select(Lib.Obj)){
    double x=Convert.ToDouble(v["longitude"]),y=Convert.ToDouble(v["latitude"]);string key=x.ToString("R",System.Globalization.CultureInfo.InvariantCulture)+","+y.ToString("R",System.Globalization.CultureInfo.InvariantCulture);
    if(!seen.Add(key)||!expected.Any(e=>Math.Abs(Convert.ToDouble(Lib.Arr(e)[0])-x)<1e-9&&Math.Abs(Convert.ToDouble(Lib.Arr(e)[1])-y)<1e-9))throw new ArgumentException("Unrequested sample location");
    foreach(string k in new[]{"surface_m","terrain_m","relative_m"})if(v[k]!=null&&(!Lib.Numeric(v[k])||Double.IsNaN(Convert.ToDouble(v[k]))||Double.IsInfinity(Convert.ToDouble(v[k]))))throw new ArgumentException("Nonfinite sample");
   }
   viewerSeen=DateTime.UtcNow;s.Result.TrySetResult(values.Cast<object>().ToArray());
  }
  async Task Serve(TcpClient client){using(client)using(var timeout=CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token)){timeout.CancelAfter(20000);var ct=timeout.Token;
   using(ct.Register(client.Close))try{using(var stream=client.GetStream()){
    var header=new MemoryStream();var one=new byte[1];while(header.Length<16384){if(await stream.ReadAsync(one,0,1,ct).ConfigureAwait(false)!=1)return;header.WriteByte(one[0]);var b=header.GetBuffer();int n=(int)header.Length;if(n>=4&&b[n-4]==13&&b[n-3]==10&&b[n-2]==13&&b[n-1]==10)break;}
    string[] lines=Encoding.ASCII.GetString(header.ToArray()).Split(new[]{"\r\n"},StringSplitOptions.None),request=lines[0].Split(' ');if(request.Length!=3) return;
    var headers=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);foreach(string line in lines.Skip(1)){int sep=line.IndexOf(':');if(sep>0)headers[line.Substring(0,sep)]=line.Substring(sep+1).Trim();}
    string host,origin,auth;bool validHost=headers.TryGetValue("Host",out host)&&host==new Uri(url).Authority;
    if(!validHost||(headers.TryGetValue("Origin",out origin)&&origin!=url.TrimEnd('/'))) {await Reply(stream,403,"text/plain","Forbidden",ct);return;}
    if(request[0]=="GET"&&request[1]=="/"){await Reply(stream,200,"text/html; charset=utf-8",addons.ApprovedHeight(viewerAddon).WorkflowViewer,ct);return;}
    if(!headers.TryGetValue("Authorization",out auth)||auth!="Bearer "+token){await Reply(stream,403,"text/plain","Forbidden",ct);return;}
    object response;
    if(request[0]=="GET"&&request[1]=="/poll")response=Poll();
    else if(request[0]=="GET"&&request[1]=="/heartbeat"){addons.ApprovedHeight(viewerAddon);viewerSeen=DateTime.UtcNow;response=Lib.Map("ok",true);}
    else if(request[0]=="POST"&&request[1]=="/result"){
     string length;int size;if(!headers.TryGetValue("Content-Length",out length)||!Int32.TryParse(length,out size)||size<1||size>65536)throw new ArgumentException("Body limit");var bytes=new byte[size];int n=0;
     while(n<size){int got=await stream.ReadAsync(bytes,n,size-n,ct).ConfigureAwait(false);if(got==0)return;n+=got;}Submit(Lib.Parse(Lib.Utf8.GetString(bytes)));response=Lib.Map("ok",true);
    }else {await Reply(stream,404,"text/plain","Not found",ct);return;}
    await Reply(stream,200,"application/json",Lib.Json(response),ct);
   }}catch(Exception){/* Never log headers, tokens, or browser credentials. */}
  }}
  static async Task Reply(NetworkStream s,int status,string mime,string body,CancellationToken ct){var b=Lib.Utf8.GetBytes(body);var h=Encoding.ASCII.GetBytes("HTTP/1.1 "+status+" "+(status==200?"OK":"Error")+"\r\nContent-Type: "+mime+"\r\nContent-Length: "+b.Length+"\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n");await s.WriteAsync(h,0,h.Length,ct);await s.WriteAsync(b,0,b.Length,ct);}
  public void Dispose(){lifetime.Cancel();lock(serverLock){if(listener!=null)listener.Stop();}foreach(var j in jobs.Values)j.Cancel.Cancel();}
 }
}
