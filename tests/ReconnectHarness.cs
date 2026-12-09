using System;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using System.Collections.Concurrent;
using SketchUpPipeProbe;
class ReconnectHarness {
 sealed class Connection:IDisposable {
  public NamedPipeClientStream Pipe;public JsonLines Channel;public string Owner;
  public void Dispose(){Channel.Dispose();Pipe.Dispose();}
 }
 static int passed;
 static void Check(bool ok,string name){if(!ok)throw new Exception(name);passed++;Console.WriteLine("PASS "+name);}
 static async Task<Connection> Connect(string token){var pipe=new NamedPipeClientStream(".",ControlHub.PipeName,PipeDirection.InOut,PipeOptions.Asynchronous);await Task.Run(()=>pipe.Connect(5000));var channel=new JsonLines(pipe,pipe);await channel.SendAsync(new{type="hello",v=1,name="reconnect-test",version="1",protocol="2025-11-25",resume_token=token});var welcome=JsonLines.Parse(await channel.ReadAsync());return new Connection{Pipe=pipe,Channel=channel,Owner=Lib.Str(welcome,"client_id")};}
 static async Task Wait(Func<bool> condition,int ms){var end=DateTime.UtcNow.AddMilliseconds(ms);while(!condition()){if(DateTime.UtcNow>end)throw new Exception("Condition timeout");await Task.Delay(50);}}
 static async Task Run(){
  using(var hub=new PipeHub(s=>{}))using(var control=new ControlHub(hub,s=>{})){
   var server=control.RunAsync();string token=Guid.NewGuid().ToString("N");var first=await Connect(token);string owner=first.Owner;first.Dispose();
   await Task.Delay(100);var next=await Connect(token);Check(next.Owner==owner,"same verified process/token resumes owner");
   await Task.Delay(600);Check(control.Clients.Count==1&&control.Clients.ContainsKey(owner),"old cleanup does not remove resumed connection");
   var other=await Connect(Guid.NewGuid().ToString("N"));Check(other.Owner!=owner,"another token cannot inherit owner");other.Dispose();
   await Wait(()=>control.Clients.Count==1,6500);Check(control.Clients.ContainsKey(owner),"unrelated connection exit preserves current owner");
   next.Dispose();await Wait(()=>!control.Clients.ContainsKey(owner),6500);Check(true,"unresumed connection releases after grace");
   using(var fresh=await Connect(token)){Check(fresh.Owner!=owner,"expired resume cannot retain old grant identity");}
   await Wait(()=>control.Clients.Count==0,6500);
   using(var adapter=new BridgeConnection(false)){
    adapter.Start("production-reconnect-test","1","2025-11-25");await Wait(()=>control.Clients.Values.Any(c=>c.Name=="production-reconnect-test"),5000);
    string productionOwner=control.Clients.Values.Single(c=>c.Name=="production-reconnect-test").Id;
    var response=await adapter.CallAsync("sketchup_list_instances",Lib.Map(),CancellationToken.None);Check(response!=null,"production adapter responds before interruption");
    var streams=(ConcurrentDictionary<string,NamedPipeServerStream>)typeof(ControlHub).GetField("streams",BindingFlags.NonPublic|BindingFlags.Instance).GetValue(control);
    streams.Values.Single().Dispose();
    await Task.Delay(1700);await adapter.CallAsync("sketchup_list_instances",Lib.Map(),CancellationToken.None);
    Check(control.Clients.Values.Single(c=>c.Name=="production-reconnect-test").Id==productionOwner,"production adapter reconnect preserves verified identity");
   }
   control.Dispose();await server;Check(true,"bridge shutdown finishes cleanup");
  }
 }
 static int Main(string[] args){if(LibraryWorker.TryMain(args))return 0;try{Run().GetAwaiter().GetResult();Console.WriteLine("Reconnect checks: "+passed+" passed");return 0;}catch(Exception e){Console.Error.WriteLine(e);return 1;}}
}
