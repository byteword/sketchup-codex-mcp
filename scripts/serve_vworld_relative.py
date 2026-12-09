"""Loopback-only relative-height viewer; API key stays in the browser."""
import argparse,json,secrets,sys
from http.server import BaseHTTPRequestHandler,HTTPServer
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
from vworld_full_block import load,write
from vworld_massing_geometry import triangles,signed_area
ROOT=Path(__file__).resolve().parent.parent
def main():
 p=argparse.ArgumentParser();p.add_argument('--output',required=True);p.add_argument('--port',type=int,default=8774);args=p.parse_args();out=Path(args.output)
 a=load(out/'alignment.json');ds=load(out/'decisions.json')['decisions'];items=[]
 def geo(x,y):return [a['lon0']+(x-a['origin_mm'][0])/a['mm_per_lon_degree'],a['lat0']+(y-a['origin_mm'][1])/a['mm_per_lat_degree']]
 for d in ds:
  if d['status']=='create' or d['reason'] in ('invalid_outline','outline_has_holes','outline_not_horizontal','outline_vertex_limit'):continue
  try:ts=sorted(triangles(d['ring_mm']),key=lambda t:abs(signed_area(t)),reverse=True)
  except ValueError:continue
  points=[]
  for t in ts[:5]:
   x=sum(p[0] for p in t)/3;y=sum(p[1] for p in t)/3;points.append(geo(x,y))
  if len(points)<3:
   t=ts[0]
   for weights in ((.5,.25,.25),(.25,.5,.25),(.25,.25,.5)):
    points.append(geo(sum(t[i][0]*weights[i] for i in range(3)),sum(t[i][1]*weights[i] for i in range(3))))
  c=d['point_mm'];items.append(dict(path=d['path'],points=points[:5],center=geo(*c[:2]),tile=[int(c[0]//60000),int(c[1]//60000)]))
 job=dict(token=secrets.token_hex(24),model=load(out/'source.json')['ids'],center=[a['lon0'],a['lat0']],items=items)
 class Handler(BaseHTTPRequestHandler):
  def log_message(self,*args):pass
  def do_GET(self):
   if self.path=='/':data=(ROOT/'workflows/vworld-relative-height.html').read_bytes();mime='text/html; charset=utf-8'
   elif self.path=='/job.json':data=json.dumps(job).encode();mime='application/json'
   else:self.send_error(404);return
   self.send_response(200);self.send_header('Content-Type',mime);self.send_header('Cache-Control','no-store');self.end_headers();self.wfile.write(data)
  def do_POST(self):
   try:
    if self.path!='/result':raise ValueError()
    n=int(self.headers.get('Content-Length',0))
    if not 0<n<10000000:raise ValueError()
    d=json.loads(self.rfile.read(n))
    if not secrets.compare_digest(str(d.pop('token','')),job['token']) or d['model']!=job['model'] or len(d['rows'])>len(items):raise ValueError()
    write(out/'relative-samples.json',d);self.send_response(200);self.end_headers();self.wfile.write(b'OK')
   except (ValueError,KeyError,TypeError):self.send_error(400)
 print('Relative-height viewer http://127.0.0.1:'+str(args.port)+' ; '+str(len(items))+' footprints',flush=True)
 HTTPServer(('127.0.0.1',args.port),Handler).serve_forever()
if __name__=='__main__':main()
