"""Collect every face in a 3D block, query complete VWorld tiles, then plan massing.

Keeps raw, credential-redacted API evidence and per-footprint decisions outside the
installed add-on. Uses only its approved endpoint/source through VWorldQuery.
"""
import argparse,importlib.util,json,math,subprocess,sys,time,uuid
from pathlib import Path
from datetime import datetime
sys.path.insert(0,str(Path(__file__).resolve().parent))
from vworld_massing_geometry import align_site,bounds
ROOT=Path(__file__).resolve().parent.parent
def load(p):return json.loads(Path(p).read_text(encoding='utf-8-sig'))
def write(p,v):Path(p).write_text(json.dumps(v,ensure_ascii=False,indent=2),encoding='utf8')
class Session:
    def __init__(self,mcp,output):
        spec=importlib.util.spec_from_file_location('probe_client',ROOT/'skills/sketchup-self-test/scripts/run_native_tests.py');mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod)
        self.c=mod.Client([str(mcp)],60);self.output=output;self.jobs=[]
        self.c.rpc('initialize',dict(protocolVersion='2025-11-25',capabilities={},clientInfo=dict(name='vworld-full-block',version='1')))
        self.c.send(dict(jsonrpc='2.0',method='notifications/initialized',params={}))
        models=[i for i in self.tool('list_instances')['instances'] if i['title']=='261023_대지']
        if len(models)!=1:raise ValueError('Expected exactly one site model')
        self.ids={k:models[0][k] for k in ('session_id','model_id')}
        self.root()
    def tool(self,name,**kw):return self.c.tool('sketchup_'+name,kw)
    def root(self):
        s=self.tool('get_model_summary',**self.ids)['data']
        if s['edit_context']['depth'] or s['edit_context'].get('path_truncated'):raise ValueError('Exit edit context to root')
        return s
    def children(self,path):
        out=[];cursor=None
        while True:
            kw=dict(self.ids,parent_path=path,limit=25)
            if cursor:kw['cursor']=cursor
            p=self.tool('get_children',**kw)['data'];out+=p['items'];cursor=p['next_cursor']
            if not cursor:return out
    def info(self,path):return self.tool('get_entity_info',**self.ids,instance_path=path,child_limit=25)['data']['item']
    def wait(self,start):
        jid=start['data']['job_id'];self.jobs.append(jid);write(self.output/'jobs.json',self.jobs)
        for _ in range(120):
            r=self.tool('library_job',action='get',job_id=jid,wait_ms=1000)['data']
            if r['state']=='succeeded':return r['result']
            if r['state'] in ('failed','canceled','outcome_unknown'):raise RuntimeError(json.dumps(r,ensure_ascii=False))
        raise TimeoutError('Inspect pending job '+jid+'; never replay')

def collect(args):
    output=Path(args.output)
    if output.exists() and any(output.iterdir()):raise ValueError('Use a new empty output folder; preserve earlier command receipts')
    output.mkdir(parents=True,exist_ok=True)
    session=Session(Path(args.probe)/'SketchUpMcp.exe',output)
    query_no=0
    def query(params):
        nonlocal query_no
        query_no+=1;base=output/('query-%04d'%query_no);inp=Path(str(base)+'-input.json');result=Path(str(base)+'-result.json');raw=Path(str(base)+'-raw.json')
        write(inp,params)
        subprocess.run([str(args.helper),args.probe,str(inp),str(result),str(raw)],check=True,timeout=40,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
        data=load(result)
        return data,load(raw) if raw.exists() else None
    try:
        roots=session.children([]);source=next(x for x in roots if x['name'].lower()=='3d block');site=next(x for x in roots if x['name']=='SITE')
        write(output/'model-before.json',session.root());write(output/'roots-before.json',roots)
        detail=session.info(site['instance_path']);f=next(x for x in detail['direct_children'] if x['type']=='Face');site_mm=session.info(f['instance_path'])['vertices_mm']
        geo=[]
        for pnu in ['1130510300100530025','1130510300100530026']:
            r,raw=query(dict(operation='parcels',pnu=pnu,limit=100))
            if not r.get('ok') or r['data']['possibly_truncated']:raise ValueError('Parcel query incomplete')
            for f in r['data']['geojson']['features']:
                polys=f['geometry']['coordinates'] if f['geometry']['type']=='MultiPolygon' else [f['geometry']['coordinates']]
                geo.extend(p for poly in polys for p in poly[0])
        alignment=align_site(site_mm,geo);write(output/'alignment.json',alignment)
        block=session.info(source['instance_path']);b=block['model_bounds'];lo=b['min'];hi=b['max']
        scan_site=[[lo[0]-1,lo[1]-1,0],[hi[0]+1,lo[1]-1,0],[hi[0]+1,hi[1]+1,0],[lo[0]-1,hi[1]+1,0]]
        ref=session.tool('library_get',library_id='user',technique_id='geo.footprint-scan',sections=['contract'])['data']['technique_ref']
        children=session.children(source['instance_path']);footprints=[];scan_audit=[]
        for i,child in enumerate(children):
            report=session.wait(session.tool('library_run',**ref,request_id=str(uuid.uuid4()),mode='plan',params=dict(site_mm=scan_site,radius_mm=0),bindings=dict(session.ids,expected_context=[],targets=dict(source=child['instance_path']))))
            metrics=report['report']['metrics'];footprints+=metrics['footprints'];scan_audit.append(dict(path=child['instance_path'],faces_examined=metrics['faces_examined'],returned=len(metrics['footprints'])))
            write(output/'footprints.json',footprints);write(output/'scan-audit.json',scan_audit)
            print('Scan',i+1,'/',len(children),'footprints',len(footprints),flush=True)
        write(output/'source.json',dict(path=source['instance_path'],bounds=b,ids=session.ids))
        a=alignment
        def geographic(x,y):return [a['lon0']+(x-a['origin_mm'][0])/a['mm_per_lon_degree'],a['lat0']+(y-a['origin_mm'][1])/a['mm_per_lat_degree']]
        features={};tile_audit=[]
        def tile(x0,y0,x1,y1,depth=0):
            bbox=geographic(x0,y0)+geographic(x1,y1)
            r,raw=query(dict(operation='buildings',bbox=bbox,limit=100))
            if not r.get('ok'):
                if 'Response too large' not in r.get('error',''):raise RuntimeError(str(r))
                split=True
            else:split=r['data']['possibly_truncated']
            if split:
                if depth>=8:raise ValueError('Cannot complete dense tile')
                if x1-x0>=y1-y0:
                    mid=(x0+x1)/2;tile(x0,y0,mid,y1,depth+1);tile(mid,y0,x1,y1,depth+1)
                else:
                    mid=(y0+y1)/2;tile(x0,y0,x1,mid,depth+1);tile(x0,mid,x1,y1,depth+1)
                return
            if raw is None:raise ValueError('Missing raw evidence')
            for f in raw['features']:
                # WFS fid is request-specific here. Deduplicate identical data,
                # never by PNU alone (a parcel can contain several buildings).
                key=json.dumps([f['properties'],f['geometry']],sort_keys=True)
                features[key]=f
            tile_audit.append(dict(bbox=bbox,count=len(raw['features']),query=query_no))
            write(output/'features.json',list(features.values()));write(output/'tile-audit.json',tile_audit)
            print('Query',query_no,'complete tiles',len(tile_audit),'unique buildings',len(features),flush=True)
        # 100 m tiles, including a 15 m apron for footprints crossing the extent.
        for x in range(math.floor(lo[0]-15000),math.ceil(hi[0]+15000),100000):
            for y in range(math.floor(lo[1]-15000),math.ceil(hi[1]+15000),100000):tile(x,y,min(x+100000,hi[0]+15000),min(y+100000,hi[1]+15000))
        write(output/'collection.json',dict(footprints=len(footprints),features=len(features),tiles=len(tile_audit),source=source['instance_path'],alignment=alignment))
        print('Collection complete:',len(footprints),'footprints,',len(features),'API buildings',flush=True)
    finally:session.c.close()

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--probe',required=True);p.add_argument('--helper',required=True);p.add_argument('--output',required=True)
    collect(p.parse_args())
