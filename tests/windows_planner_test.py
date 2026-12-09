"""Live isolated numeric pipe; HeadlessHub (PROBE_TEST) must be running."""
import json, math, os, pathlib, time, uuid
ROOT=pathlib.Path(__file__).resolve().parents[1]
PIPE=r"\\.\pipe\SketchUpCodexMcp.Test.Geometry.v1"
def rpc(method,arguments,**fields):
 request=dict(v=1,id=uuid.uuid4().hex,planner_version="geometry/1",method=method,arguments=arguments)
 request.update(fields)
 deadline=time.monotonic()+5
 while True:
  try: stream=open(PIPE,"r+b",buffering=0);break
  except OSError:
   if time.monotonic()>deadline:raise
   time.sleep(.02)
 with stream:
  stream.write((json.dumps(request)+"\n").encode())
  data=bytearray()
  while not data.endswith(b"\n"):
   part=stream.read(65536)
   if not part:raise AssertionError("Truncated planner response")
   data.extend(part)
   assert len(data)<=1048576
 response=json.loads(data)
 assert response["id"]==request["id"] and response["v"]==1 and response["backend"]=="pipe_probe"
 assert response["planner_version"]=="geometry/1"
 return response

def same(actual,expected):
 if isinstance(expected,bool) or expected is None or isinstance(expected,str):assert actual==expected;return
 if isinstance(expected,(float,int)):
  assert math.isfinite(actual) and abs(actual-expected)<=1e-6+abs(expected)*1e-12,(actual,expected);return
 assert type(actual)==type(expected),(type(actual),type(expected))
 if isinstance(expected,dict):
  assert actual.keys()==expected.keys()
  for key in expected:same(actual[key],expected[key])
 else:
  assert len(actual)==len(expected)
  for a,b in zip(actual,expected):same(a,b)
cases=json.loads((ROOT/"bridge/planning/handoff/fixtures/golden.json").read_text(encoding="utf-8"))+json.loads((ROOT/"tests/fixtures/legacy-planner-golden.json").read_text(encoding="utf-8"))
for case in cases:
 response=rpc(case["method"],case["arguments"])
 assert response["ok"]==case["expected"]["ok"],(case["id"],response)
 if response["ok"]:
  assert response["worker_pid"]>0 and response["worker_pid"] not in (os.getpid(),response["host_pid"])
  same(response["plan"],case["expected"]["plan"])
 else:assert response["code"]==case["expected"]["code"],(case["id"],response)
 print("PASS "+case["id"],flush=True)
for kwargs,code in [({"method":"eval"},"invalid_arguments"),({"planner_version":"geometry/999"},"planner_protocol_mismatch"),({"lease":"fake-authority"},"planner_protocol_mismatch")]:
 method=kwargs.pop("method","shape_spiral")
 result=rpc(method,[{}],**kwargs)
 assert not result["ok"] and result["code"]==code,result
first=rpc("shape_spiral",[{"radius_start_mm":333,"segments_per_turn":12}])
second=rpc("shape_spiral",[{"radius_start_mm":333,"segments_per_turn":12}])
assert first["ok"] and second["ok"] and second["cache_hit"]
same(first["plan"],second["plan"])
print("Numeric IPC: 35 checks passed (31 reference cases, isolation, protocol rejection and cache)",flush=True)
