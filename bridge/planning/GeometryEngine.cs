using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.CompilerServices;
using Jint;
namespace SketchUpPipeProbe
{
    // Fixed numeric programs only. Never expose a model object, CLR, filesystem,
    // user-supplied source, or the MCP authority to the calculation engine.
    public static class GeometryEngine
    {
        public const string Protocol = "geometry/1";
        public static readonly string[] Methods = { "shape_project", "shape_spiral", "shape_bezier", "shape_profile", "shape_triangulate", "bezier_points", "offset_polygon", "arc_curve", "arc_three", "curve_points", "revolution", "sliding_window" };
        [MethodImpl(MethodImplOptions.NoInlining)]
        public static object Execute(Dictionary<string,object> request)
        {
            var input=Lib.Obj(request["input"]);
            if(input.Keys.Any(k=>k!="method"&&k!="arguments") || !Methods.Contains(Lib.Str(input,"method")))
                throw new LibraryFault("invalid_arguments","Unsupported numeric planner");
            if(Lib.Arr(input["arguments"]).Count>6)throw new LibraryFault("invalid_arguments","Too many planner arguments");
            var engine=new Engine(options=>options.Strict().LimitRecursion(64).LimitMemory(128L*1024*1024)
                .MaxStatements(5000000).TimeoutInterval(TimeSpan.FromMilliseconds(5000)));
            engine.SetValue("INPUT_JSON",Lib.Json(input));
            string script=Lib.Resource("geometry.js")+"\n"+Lib.Resource("geometry-extra.js")+
                "\nJSON.stringify(ProbeGeometry.dispatch(JSON.parse(INPUT_JSON)))";
            string output=engine.Evaluate(script).AsString();
            if(Lib.Utf8.GetByteCount(output)>900000)throw new LibraryFault("geometry_too_large","Planner output budget exceeded");
            var result=Lib.Parse(output);
            result["worker_pid"]=Process.GetCurrentProcess().Id;
            result["planner_version"]=Protocol;
            return result;
        }
    }
}
