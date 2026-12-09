// Read-only helper for the source workflow. Keys are handled solely by AddOnService.
using System;
using System.IO;
using System.Net;
using System.Threading;
using System.Threading.Tasks;
using System.Reflection;
using System.Web;
using SketchUpPipeProbe;
class VWorldQuery {
    static int Main(string[] args) {
        if(LibraryWorker.TryMain(args))return 0;
        try {
            if(args.Length!=3 && args.Length!=4)return 2;
            ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
            var service=new AddOnService(Path.Combine(args[0],"AddOns"),Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"SketchUpCodexMcp","AddOns"));
            // Diagnostic capture uses the same approved source and fixed endpoint checks.
            // Capture only successful GeoJSON; remove reflected credentials before writing.
            if(args.Length==4) {
                var download=typeof(AddOnService).GetMethod("Download",BindingFlags.NonPublic|BindingFlags.Static);
                Func<Uri,CancellationToken,Task<string>> capture=async (uri,token)=> {
                    var body=await ((Task<string>)download.Invoke(null,new object[]{uri,token})).ConfigureAwait(false);
                    string safe=body;
                    var query=HttpUtility.ParseQueryString(uri.Query);
                    foreach(string key in new[]{"key","api_key"}) {
                        string secret=query[key];if(String.IsNullOrEmpty(secret))continue;
                        safe=safe.Replace(secret,"[redacted]").Replace(Uri.EscapeDataString(secret),"[redacted]").Replace(Lib.Json(secret).Trim('"'),"[redacted]");
                    }
                    try {var data=Lib.Parse(safe);if(Lib.Str(data,"type")=="FeatureCollection")File.WriteAllText(args[3],Lib.Json(data),Lib.Utf8);}catch(ArgumentException){}
                    return body;
                };
                typeof(AddOnService).GetField("Fetch",BindingFlags.NonPublic|BindingFlags.Instance).SetValue(service,capture);
            }
            var result=service.QueryAsync("vworld",Lib.Parse(File.ReadAllText(args[1])),CancellationToken.None).GetAwaiter().GetResult();
            // Host has already removed reflected credentials; never log request URLs/exceptions.
            File.WriteAllText(args[2],Lib.Json(result),Lib.Utf8);return 0;
        }catch(Exception){Console.Error.WriteLine("VWorld query helper failed. Check local activation and runtime files.");return 1;}
    }
}
