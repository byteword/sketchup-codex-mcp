from pathlib import Path
import argparse,json,shutil,subprocess,tempfile,time,os
parser=argparse.ArgumentParser(description="Run native checks in a COPY of an explicitly supplied fixture")
parser.add_argument("--fixture",type=Path,required=True)
parser.add_argument("--sketchup",default="C:/Program Files/SketchUp/SketchUp 2020/SketchUp.exe")
args=parser.parse_args()
root=Path(__file__).resolve().parents[1]
out=root/'dist/native-acceptance'
if out.exists(): out.rename(root/('dist/native-acceptance-'+str(int(time.time()))))
out.mkdir(exist_ok=True)
folder=Path(tempfile.mkdtemp(prefix='probe-planner-018-'))
fixture=folder/'probe_planner_fixture.skp'
shutil.copyfile(args.fixture,fixture)
source=folder/'extension';shutil.copytree(root/'extension/su_pipe_probe',source)
for p in source.rglob('*.rb'):
 s=p.read_text(encoding='utf-8-sig').replace('SUPipeProbe','ProbePlannerNative');p.write_text(s,encoding='utf-8')
startup=folder/'startup.rb'
quoted=lambda p:json.dumps(str(p).replace('\\','/'),ensure_ascii=False)
startup.write_text("# encoding: UTF-8\nrequire 'sketchup.rb'\nrequire 'json'\nENV['SUPIPE_TEST']='1'\nUI.start_timer(2,false) do\n begin\n  require "+quoted(source/'command_executor.rb')+"\n  module ProbeNativeAcceptance\n   EXPECTED_MODEL="+quoted(fixture)+"\n   OUTPUT="+quoted(out)+"\n  end\n  load "+quoted(root/'tests/native_planner_acceptance.rb')+"\n rescue Exception=>e\n  File.write("+quoted(out/'startup-error.json')+",JSON.pretty_generate({message:e.message,trace:e.backtrace}))\n end\nend\n",encoding='utf-8')
host=subprocess.Popen([str(root/'dist/GeometryHarness.exe'),str(out/'geometry-hub.log')],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,creationflags=subprocess.CREATE_NO_WINDOW)
app=None
try:
 assert host.stdout.readline().decode().strip()=='GEOMETRY_READY'
 si=subprocess.STARTUPINFO();si.dwFlags|=subprocess.STARTF_USESHOWWINDOW;si.wShowWindow=0
 app=subprocess.Popen([args.sketchup,str(fixture),'-RubyStartup',str(startup)],startupinfo=si)
 (out/'launched.json').write_text(json.dumps({'pid':app.pid,'fixture':str(fixture),'startup':str(startup),'isolated_source':str(source),'host_pid':host.pid},ensure_ascii=False,indent=2),encoding='utf-8')
 print(json.dumps({'launched_pid':app.pid,'fixture':str(fixture)},ensure_ascii=False),flush=True)
 deadline=time.monotonic()+300;last=-1
 while time.monotonic()<deadline:
  error=next((p for p in [out/'startup-error.json',out/'fatal.json'] if p.exists()),None)
  if error:raise RuntimeError(error.read_text(encoding='utf-8'))
  result=out/'native-planner-results.json'
  if result.exists():
   try:data=json.loads(result.read_text(encoding='utf-8'))
   except (json.JSONDecodeError,PermissionError):time.sleep(0.1);continue
   if len(data['checks'])!=last:
    last=len(data['checks']);print(json.dumps({'completed':last,'passed':sum(c['passed'] for c in data['checks']),'done':data['done']},ensure_ascii=False),flush=True)
   if data['done']:
    print(json.dumps(data,ensure_ascii=False),flush=True)
    if not data['passed']:raise RuntimeError('Native acceptance has failures')
    break
  if app.poll() is not None:raise RuntimeError('SketchUp exited before native acceptance')
  time.sleep(0.5)
 else:raise RuntimeError('Native acceptance timeout; inspect the dedicated SketchUp window')
finally:
 if host.poll() is None:host.stdin.write(b'stop\n');host.stdin.flush()
 try:host.wait(timeout=15)
 except subprocess.TimeoutExpired:host.kill();host.wait()
