using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
namespace SketchUpPipeProbe
{
    // Same-user, local-only numerical service. One request per connection;
    // no model/lease information and no native model mutations are accepted.
    public sealed class GeometryHub : IDisposable
    {
#if PROBE_TEST
        public const string PipeName="SketchUpCodexMcp.Test.Geometry.v1";
#else
        public const string PipeName="SketchUpCodexMcp.Geometry.v1";
#endif
        readonly Action<string> log;
        readonly CancellationTokenSource lifetime=new CancellationTokenSource();
        readonly SemaphoreSlim slots=new SemaphoreSlim(2,2);
        readonly ConcurrentDictionary<string,NamedPipeServerStream> clients=new ConcurrentDictionary<string,NamedPipeServerStream>();
        readonly object sync=new object();
        readonly object cacheLock=new object();
        readonly Dictionary<string,string> cache=new Dictionary<string,string>();
        readonly Queue<string> cacheOrder=new Queue<string>();
        int cacheBytes;
        NamedPipeServerStream listener;
        bool stopping;
        [DllImport("kernel32.dll",SetLastError=true)]
        static extern bool GetNamedPipeClientProcessId(IntPtr pipe,out uint pid);
        public GeometryHub(Action<string> logger){log=logger;}
        public async Task RunAsync()
        {
            while(!lifetime.IsCancellationRequested)
            {
                NamedPipeServerStream stream=null;
                try
                {
                    lock(sync){if(stopping)return;listener=stream=PipeHub.CreateListener(PipeName);}
                    await Task.Factory.FromAsync(stream.BeginWaitForConnection,stream.EndWaitForConnection,null).ConfigureAwait(false);
                    lock(sync){if(stopping){stream.Dispose();return;}listener=null;}
                    if(clients.Count>=8){stream.Dispose();continue;}
                    string id=Guid.NewGuid().ToString("N");clients[id]=stream;
                    Wire.Observe(ServeAsync(id,stream),error=>log("Planner: "+error.Message));stream=null;continue;
                }
                catch(Exception error)
                {
                    if(stream!=null)stream.Dispose();if(lifetime.IsCancellationRequested)return;
                    log("Planner listener: "+error.Message);
                }
                await Task.Delay(500).ConfigureAwait(false);
            }
        }
        async Task ServeAsync(string connection,NamedPipeServerStream stream)
        {
            bool entered=false;string id="";object failure=null;
            using(var channel=new JsonLines(stream,stream))
            using(var stop=CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token))
            {
                try
                {
                    uint pid;if(!GetNamedPipeClientProcessId(stream.SafePipeHandle.DangerousGetHandle(),out pid))throw new IOException("Cannot verify planner client PID");
                    var read=channel.ReadAsync();
                    if(await Task.WhenAny(read,Task.Delay(5000)).ConfigureAwait(false)!=read){stream.Dispose();Wire.Observe(read,e=>{});throw new IOException("Planner request timeout");}
                    var request=Lib.Parse(await read.ConfigureAwait(false));
                    id=Lib.Str(request,"id");Guid parsed;
                    if(!Guid.TryParseExact(id,"N",out parsed)||Lib.Int(request,"v",0,1,1)!=1||Lib.Str(request,"planner_version")!=GeometryEngine.Protocol||
                        request.Keys.Any(k=>!new[]{"v","id","planner_version","method","arguments"}.Contains(k)))
                        throw new LibraryFault("planner_protocol_mismatch","Unsupported planner envelope");
                    string method=Lib.Str(request,"method");
                    if(!GeometryEngine.Methods.Contains(method))throw new LibraryFault("invalid_arguments","Unsupported numeric planner");
                    entered=await slots.WaitAsync(100,lifetime.Token).ConfigureAwait(false);
                    if(!entered)throw new LibraryFault("planner_busy","Two calculation workers are already active; retry before applying geometry");
                    stop.CancelAfter(11000);
                    var watch=Stopwatch.StartNew();
                    var input=Lib.Map("method",method,"arguments",request["arguments"]);
                    string key=Lib.Digest(input),cached;
                    lock(cacheLock){cache.TryGetValue(key,out cached);}
                    var result=cached!=null?Lib.Parse(cached):Lib.Obj(await LibraryWorker.RunAsync(Lib.Map("kind","geometry","timeout_ms",5000,"memory_mib",128,"input",input),stop.Token).ConfigureAwait(false));
                    if(cached==null && Lib.Bool(result,"ok"))
                    {
                        string encoded=Lib.Json(result);
                        lock(cacheLock)
                        {
                            if(!cache.ContainsKey(key))
                            {
                                while(cache.Count>=32 || cacheBytes+encoded.Length>8*1024*1024){string oldest=cacheOrder.Dequeue();cacheBytes-=cache[oldest].Length;cache.Remove(oldest);}
                                cache[key]=encoded;cacheOrder.Enqueue(key);cacheBytes+=encoded.Length;
                            }
                        }
                    }
                    result["cache_hit"]=cached!=null;
                    result["v"]=1;result["id"]=id;result["backend"]="pipe_probe";result["host_pid"]=Process.GetCurrentProcess().Id;
                    await channel.SendAsync(result).ConfigureAwait(false);
                    log("Planner "+method+" / client PID "+pid+" / worker PID "+result["worker_pid"]+" / "+watch.ElapsedMilliseconds+" ms"+(cached!=null?" / cache":""));
                }
                catch(Exception error)
                {
                    if(!lifetime.IsCancellationRequested)
                    {
                        var fault=error as LibraryFault;
                        string code=fault!=null?fault.Code:error is OperationCanceledException?"planner_timeout":"planner_error";
                        string message=error.Message.Length>256?error.Message.Substring(0,256):error.Message;
                        failure=Lib.Map("v",1,"id",id,"ok",false,"code",code,"message",message,"backend","pipe_probe","planner_version",GeometryEngine.Protocol);
                    }
                }
                finally
                {
                    if(entered)slots.Release();NamedPipeServerStream ignored;clients.TryRemove(connection,out ignored);
                }
                if(failure!=null){try{await channel.SendAsync(failure).ConfigureAwait(false);}catch(Exception){}}
            }
        }
        public void Dispose()
        {
            lock(sync){if(stopping)return;stopping=true;lifetime.Cancel();if(listener!=null)listener.Dispose();foreach(var client in clients.Values)client.Dispose();}
        }
    }
}
