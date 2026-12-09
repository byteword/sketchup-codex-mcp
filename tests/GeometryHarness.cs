using System;
using System.IO;
using System.Threading.Tasks;
using SketchUpPipeProbe;
static class GeometryHarness
{
    static int Main(string[] args)
    {
        if(LibraryWorker.TryMain(args))return 0;
        object sync=new object();
        Action<string> log=s=>{if(args.Length>0)lock(sync)File.AppendAllText(args[0],s+Environment.NewLine);};
        using(var hub=new GeometryHub(log))
        {
            Wire.Observe(Task.Run(()=>hub.RunAsync()),e=>Console.Error.WriteLine(e));
            Console.WriteLine("GEOMETRY_READY");Console.ReadLine();
        }
        return 0;
    }
}
