using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;

namespace SketchUpPipeProbe
{
    public sealed class McpClientState
    {
        public string Id, Name, Version, Protocol;
        public uint Pid;
        public volatile string LastTool = "";
        public int Active;
    }

    public sealed class ControlHub : IDisposable
    {
#if PROBE_TEST
        public const string PipeName = "SketchUpCodexMcp.Test.Control.v1";
#else
        public const string PipeName = "SketchUpCodexMcp.Control.v1";
#endif
        public readonly ConcurrentDictionary<string, McpClientState> Clients = new ConcurrentDictionary<string, McpClientState>();
        readonly ConcurrentDictionary<string, NamedPipeServerStream> streams = new ConcurrentDictionary<string, NamedPipeServerStream>();
        readonly ConcurrentDictionary<string,string> resumeOwners = new ConcurrentDictionary<string,string>();
        readonly PipeHub hub;
        readonly LibraryService library = new LibraryService();
        public readonly AddOnService AddOns = new AddOnService();
        readonly AddOnHeightService heights;
        readonly GeometryHub geometry;
        public string LibraryDirectory {get {return library.DirectoryPath;}}
        public string HeightViewer(string addon){return heights.Viewer(addon);}
        readonly Action<string> log;
        readonly object sync = new object();
        NamedPipeServerStream listener;
        volatile bool stopping;
        public volatile string Status = "Starting";
        public volatile string LastError = "";

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetNamedPipeClientProcessId(IntPtr pipe, out uint pid);

        public ControlHub(PipeHub pipeHub, Action<string> logger) {
            hub = pipeHub; log = logger;
            heights=new AddOnHeightService(AddOns);
            geometry=new GeometryHub(logger);
            Wire.Observe(geometry.RunAsync(),error=>logger("Planner service: "+error.Message));
            hub.LibraryActivityProvider=library.ModelActivity;
            hub.EmergencyStopHandler=(session,model)=>library.StopModelJobs(session,model);
        }

        public async Task RunAsync()
        {
            while (!stopping)
            {
                NamedPipeServerStream stream = null;
                try
                {
                    lock (sync)
                    {
                        if (stopping) return;
                        listener = stream = PipeHub.CreateListener(PipeName);
                    }
                    Status = "Listening";
                    await Task.Factory.FromAsync(stream.BeginWaitForConnection, stream.EndWaitForConnection, null).ConfigureAwait(false);
                    lock (sync)
                    {
                        if (stopping) { stream.Dispose(); return; }
                        listener = null;
                        string id = Guid.NewGuid().ToString();
                        streams[id] = stream;
                        Wire.Observe(ServeAsync(id, stream), error => log("MCP control: " + error.Message));
                        stream = null;
                    }
                    continue;
                }
                catch (Exception error)
                {
                    if (stream != null) stream.Dispose();
                    if (stopping) return;
                    Status = "Error";
                    LastError = error.Message;
                    log("MCP listener: " + error.Message);
                }
                await Task.Delay(1500).ConfigureAwait(false);
            }
        }

        async Task ServeAsync(string connection, NamedPipeServerStream stream)
        {
            string owner=connection,resumeKey=null;
            var calls = new ConcurrentDictionary<string, CancellationTokenSource>();
            var tasks = new List<Task>();
            var client = new McpClientState { Id = owner };
            using (var channel = new JsonLines(stream, stream))
            using (var lifetime = new CancellationTokenSource())
            {
                try
                {
                    Task<string> greeting = channel.ReadAsync();
                    if (await Task.WhenAny(greeting, Task.Delay(10000)).ConfigureAwait(false) != greeting)
                    {
                        Wire.Observe(greeting, error => { });
                        throw new IOException("MCP control handshake timeout");
                    }
                    var hello = JsonLines.Parse(await greeting.ConfigureAwait(false));
                    if (JsonLines.Text(hello, "type") != "hello" || JsonLines.Text(hello, "v") != "1")
                        throw new IOException("Invalid MCP control hello");
                    uint pid;
                    if (!GetNamedPipeClientProcessId(stream.SafePipeHandle.DangerousGetHandle(), out pid))
                        throw new IOException("Cannot verify MCP adapter PID");
                    client.Pid = pid;
                    string resume=JsonLines.Text(hello,"resume_token");
                    if(resume.Length>0) {
                        Guid parsed;if(resume.Length!=32 || !Guid.TryParseExact(resume,"N",out parsed))throw new IOException("Invalid resume token");
                        resumeKey=pid+":"+resume;
                    }
                    client.Name = JsonLines.Text(hello, "name");
                    client.Version = JsonLines.Text(hello, "version");
                    client.Protocol = JsonLines.Text(hello, "protocol");
                    if (client.Name.Length < 1 || client.Name.Length > 128 || client.Version.Length > 64 || client.Protocol.Length > 32)
                        throw new IOException("Invalid MCP client information");
                    lock(sync){if(resumeKey!=null)owner=resumeOwners.GetOrAdd(resumeKey,connection);client.Id=owner;Clients[owner]=client;}
                    log("MCP connected: " + client.Name + " / PID " + pid);
                    await channel.SendAsync(new { type = "welcome", v = 1, client_id = owner }).ConfigureAwait(false);
                    string line;
                    while ((line = await channel.ReadAsync().ConfigureAwait(false)) != null)
                    {
                        var message = JsonLines.Parse(line);
                        string id = JsonLines.Text(message, "id");
                        if (id.Length < 1 || id.Length > 128) throw new IOException("Invalid control request ID");
                        string type = JsonLines.Text(message, "type");
                        if (type == "cancel")
                        {
                            lock (calls)
                            {
                                CancellationTokenSource active;
                                if (calls.TryGetValue(id, out active)) active.Cancel();
                            }
                            continue;
                        }
                        if (type != "request") throw new IOException("Invalid control request");
                        if (calls.Count >= 16) throw new IOException("Too many concurrent calls");
                        var cancellation = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
                        if (!calls.TryAdd(id, cancellation)) { cancellation.Dispose(); throw new IOException("Duplicate control request ID"); }
                        tasks.RemoveAll(t => t.IsCompleted);
                        tasks.Add(HandleAsync(channel, client, id, message, cancellation, calls));
                    }
                }
                catch (Exception error)
                {
                    if (!stopping) { LastError = error.Message; log("MCP disconnected: " + error.Message); }
                }
                finally
                {
                    lifetime.Cancel();
                    channel.Dispose();
                }
                // C# 5 cannot await in finally. Cleanup still runs after every caught exit.
                // Drain dispatch before release: a delayed start cannot follow release_owner.
                try { await Task.WhenAll(tasks).ConfigureAwait(false); } catch (Exception) { }
                // A pipe interruption is different from an adapter process exit.
                // Permit this exact OS-verified process/token to reconnect briefly.
                // No command is resent, and another process cannot inherit control.
                if(resumeKey!=null && !stopping) {
                    for(int i=0;i<20;i++) {
                        McpClientState replacement;
                        if(Clients.TryGetValue(owner,out replacement) && !Object.ReferenceEquals(replacement,client))break;
                        try {using(var process=System.Diagnostics.Process.GetProcessById((int)client.Pid)){if(process.HasExited)break;}}catch(ArgumentException){break;}
                        await Task.Delay(250).ConfigureAwait(false);
                    }
                }
                bool replaced;
                lock(sync) {
                    McpClientState current;replaced=Clients.TryGetValue(owner,out current) && !Object.ReferenceEquals(current,client);
                    if(!replaced) {
                        McpClientState ignored;Clients.TryRemove(owner,out ignored);string removedOwner;if(resumeKey!=null)resumeOwners.TryRemove(resumeKey,out removedOwner);
                        foreach(Peer peer in hub.Peers.Values)Wire.Observe(peer.RequestAsync("release_owner",new Dictionary<string,object>{{"owner_id",owner}},CancellationToken.None),error=>log("MCP owner cleanup: "+error.Message));
                    }
                }
                NamedPipeServerStream removed;
                streams.TryRemove(connection, out removed);
                log((replaced?"MCP transport resumed: ":"MCP closed; owner released: ") + client.Name + " / PID " + client.Pid);
            }
        }

        async Task HandleAsync(JsonLines channel, McpClientState client, string id, Dictionary<string, object> message,
            CancellationTokenSource cancellation, ConcurrentDictionary<string, CancellationTokenSource> calls)
        {
            Interlocked.Increment(ref client.Active);
            string tool = JsonLines.Text(message, "tool");
            client.LastTool = tool;
            try
            {
                object result;
                try
                {
                    result = await ExecuteAsync(client, tool, JsonLines.Object(message, "arguments"), cancellation.Token).ConfigureAwait(false);
                }
                catch (OperationCanceledException) { result = ToolCatalog.Error(CommandCatalog.IsWrite(tool) ? "outcome_unknown" : "canceled",
                    CommandCatalog.IsWrite(tool) ? "Command may have completed. Query sketchup_get_command_result with its command_id; do not automatically retry." : "Request canceled; any accepted demo is being stopped."); }
                catch (TimeoutException error) { result = ToolCatalog.Error(CommandCatalog.IsWrite(tool) ? "outcome_unknown" : "bridge_error",
                    error.Message + (CommandCatalog.IsWrite(tool) ? " Query sketchup_get_command_result; do not automatically retry." : "")); }
                catch (Exception error)
                {
                    LastError = error.Message;
                    log("MCP tool error: " + error.Message);
                    result = ToolCatalog.Error(CommandCatalog.IsWrite(tool) ? "outcome_unknown" : "bridge_error",
                        error.Message + (CommandCatalog.IsWrite(tool) ? " Query sketchup_get_command_result; do not automatically retry." : ""));
                }
                await channel.SendAsync(new { type = "result", id = id, result = result }).ConfigureAwait(false);
            }
            catch (Exception error) { log("MCP response: " + error.Message); }
            finally
            {
                lock (calls)
                {
                    CancellationTokenSource ignored;
                    calls.TryRemove(id, out ignored);
                    cancellation.Dispose();
                }
                Interlocked.Decrement(ref client.Active);
            }
        }

        async Task<object> ExecuteAsync(McpClientState client, string name, Dictionary<string, object> args, CancellationToken token)
        {
            ToolCatalog.Validate(name, args);
            token.ThrowIfCancellationRequested();
            // Existing adapters already expose addon_query. Keep object-height
            // workflows reachable while a newly installed adapter awaits restart.
            if(name=="sketchup_addon_query" && Lib.Str(Lib.Obj(args["inputs"]),"operation","")=="height_workflow") {
                var workflow=new Dictionary<string,object>(Lib.Obj(args["inputs"]));workflow.Remove("operation");
                if(workflow.ContainsKey("addon_id"))throw new ArgumentException("Use the outer addon_id only");
                workflow["addon_id"]=args["addon_id"];HeightWorkflowCatalog.Validate(workflow);args=workflow;name=HeightWorkflowCatalog.Name;
            }
            if(name==HeightWorkflowCatalog.Name) {
                var output=await heights.HandleAsync(args,async (readMethod,readFields,ct)=>{
                    Peer target;if(!hub.Peers.TryGetValue(Lib.Str(readFields,"session_id"),out target))throw new ArgumentException("Model instance disconnected");
                    if(!new[]{"get_model_summary","get_entity_info","get_plan_snapshot"}.Contains(readMethod))throw new ArgumentException("Height workflow model reads only");
                    return await target.RequestAsync(readMethod,readFields,ct).ConfigureAwait(false);
                }).ConfigureAwait(false);
                return ToolCatalog.Result(new {ok=true,data=output});
            }
            if(name=="sketchup_addon_list")return ToolCatalog.Result(new {addons=AddOns.List()});
            if(name=="sketchup_addon_query") {
                var result=Lib.Obj(await AddOns.QueryAsync(Lib.Str(args,"addon_id"),Lib.Obj(args["inputs"]),token).ConfigureAwait(false));
                return ToolCatalog.Result(result,!Lib.Bool(result,"ok"));
            }
            if (name == "sketchup_bridge_status")
                return ToolCatalog.Result(new { version = BuildInfo.Version, sketchup_listener = hub.Status, mcp_listener = Status,
                    instances = hub.Peers.Count, clients = Clients.Values.Select(c => new { name = c.Name, version = c.Version, pid = c.Pid, protocol = c.Protocol }).ToArray(), last_error = LastError });
            if (name == "sketchup_list_instances")
                return ToolCatalog.Result(new { instances = hub.Peers.Values.OrderBy(p => p.ClientPid).Select(Snapshot).ToArray() });
            if (LibraryCatalog.Contains(name)) {
                var output = await library.HandleAsync(name,args,async (nativeMethod,nativeFields,ct)=>{
                    Peer target;
                    if(!hub.Peers.TryGetValue(Lib.Str(nativeFields,"session_id"),out target))throw new LibraryFault("instance_not_found","Refresh connected instances");
                    nativeFields=new Dictionary<string,object>(nativeFields);nativeFields["owner_id"]=client.Id;
                    return await target.RequestAsync(nativeMethod,nativeFields,ct).ConfigureAwait(false);
                }).ConfigureAwait(false);
                return ToolCatalog.Result(output,!Lib.Bool(Lib.Obj(output),"ok"));
            }
            Peer peer;
            if (!hub.Peers.TryGetValue(JsonLines.Text(args, "session_id"), out peer))
                return ToolCatalog.Error("instance_not_found", "Refresh sketchup_list_instances and choose an explicit target.");
            var fields = new Dictionary<string, object>(args);
            fields["owner_id"] = client.Id;
            string method;
            switch (name)
            {
                case "sketchup_get_instance": method = "get_state"; break;
                case "sketchup_get_model_summary": method = "get_model_summary"; break;
                case "sketchup_get_selection_info": method = "get_selection_info"; break;
                case "sketchup_find_entities": method = "find_entities"; break;
                case "sketchup_get_children": method = "get_children"; break;
                case "sketchup_get_entity_info": method = "get_entity_info"; break;
                case "sketchup_ping": method = "ping"; if (!fields.ContainsKey("text")) fields["text"] = "ChatGPT → SketchUp: 한글 왕복 / 日本語 / 🙂"; break;
                case "sketchup_start_demo": method = "demo"; break;
                case "sketchup_get_job": method = "get_job"; break;
                case "sketchup_cancel_job": method = "cancel"; break;
                default:
                    if (!CommandCatalog.Contains(name)) throw new ArgumentException("Unknown tool");
                    method = CommandCatalog.Method(name); break;
            }
            var response = await peer.RequestAsync(method, fields, token).ConfigureAwait(false);
            return ToolCatalog.Result(response, JsonLines.Text(response, "ok") != "True");
        }

        static object Snapshot(Peer peer)
        {
            var state = new Dictionary<string, object>(peer.State);
            state.Remove("lease");
            state.Remove("type");
            state["session_id"] = peer.SessionId;
            state["pid"] = peer.ClientPid;
            state["cached"] = true;
            state["heartbeat_age_seconds"] = Math.Round((DateTime.UtcNow - peer.LastSeenUtc).TotalSeconds, 1);
            return state;
        }

        public void Dispose()
        {
            geometry.Dispose();
            library.Dispose();
            heights.Dispose();
            lock (sync)
            {
                stopping = true;
                Status = "Stopped";
                if (listener != null) listener.Dispose();
                foreach (var stream in streams.Values) stream.Dispose();
            }
        }
    }
}
