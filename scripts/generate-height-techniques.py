"""Keep registered pure techniques identical to the approved add-on rules."""
import json
from pathlib import Path
ROOT=Path(__file__).resolve().parent.parent
source=(ROOT/'AddOns/vworld/height.js').read_text(encoding='utf-8')
alignment=dict(lon0=127,lat0=37,origin_mm=[0,0],mm_per_lon_degree=90000000,mm_per_lat_degree=111000000)
face=dict(path=['1','2'],loops=[[[0,0,0],[10000,0,0],[10000,10000,0],[0,10000,0]]])
jobs=[
 ('vworld-height-samples','VWorld 윤곽 내부 표본 자동 추출','height_extract',dict(alignment=alignment,face=face),dict(path=face['path'])),
 ('vworld-height-select','VWorld 건물 hg 우선 높이 선택','height_match',dict(alignment=alignment,footprint=dict(path=face['path'],ring_mm=face['loops'][0]),features=[]),dict(status='needs_relative',reason='no_corresponding_building')),
 ('vworld-height-fallback','VWorld 시설물 상대높이 보완 판정','height_resolve',dict(decision=dict(path=face['path'],status='needs_relative',reason='hg_unavailable',method=None),samples=[dict(surface_m=40+v,terrain_m=40,relative_m=v) for v in [8,9,10]]),dict(status='resolved',method='facility_relative',height_m=9))
]
for name,title,fn,payload,expected in jobs:
 folder=ROOT/'techniques'/name;folder.mkdir(parents=True,exist_ok=True)
 manifest=dict(format_version='probe-technique/1',id='geo.'+name,title=title,summary='Pure deterministic step used by sketchup_addon_height; no network or model changes.',keywords=['VWorld','height','자동화'],kind='analyzer',entrypoint='technique.js',input_schema='inputs.schema.json',tests='tests.json',runtime='probe-js/1',output='probe-report/1',requires=[],material_roles=[],dependencies=[],reads=[],budgets=dict(plan_ms=5000,memory_mib=64,max_nodes=64,max_points=4096,max_faces=2048,max_plan_bytes=48000))
 schema=dict(type='object',properties=dict(payload_chunks=dict(type='array',minItems=1,maxItems=32,items=dict(type='string',minLength=1,maxLength=4096))),required=['payload_chunks'],additionalProperties=False)
 build="\nfunction build(ctx){var result="+fn+"(JSON.parse(ctx.params.payload_chunks.join('')));return {format_version:'probe-report/1',summary:'"+title+"',metrics:result,findings:[]};}\n"
 tests=dict(format_version='probe-tests/1',cases=[dict(id='valid',params=dict(payload_chunks=[json.dumps(payload)]),expect=dict(ok=True,**(dict(metrics=expected) if expected else {})))])
 for file,value in [('manifest.json',manifest),('inputs.schema.json',schema),('tests.json',tests)]:
  (folder/file).write_text(json.dumps(value,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
 (folder/'technique.js').write_text(source+build,encoding='utf-8')
print('Generated 3 height techniques from AddOns/vworld/height.js')
