// Deterministic height techniques. No network, credentials, clock, or model edits.
var Height = (function(){
 'use strict';
 function finite(x){return typeof x==='number'&&isFinite(x);}
 function cross(a,b,c){return (b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0]);}
 function area(r){var a=0;for(var i=0;i<r.length;i++){var p=r[i],q=r[(i+1)%r.length];a+=p[0]*q[1]-q[0]*p[1];}return a/2;}
 function clean(r){if(!Array.isArray(r)||r.length<3||r.length>256)throw Error('invalid_outline');r=r.map(function(p){if(!Array.isArray(p)||p.length<2||!finite(p[0])||!finite(p[1]))throw Error('invalid_outline');return p.slice();});if(r.length>3&&r[0][0]===r[r.length-1][0]&&r[0][1]===r[r.length-1][1])r.pop();return r;}
 function inside(p,r){var v=false;for(var i=0,j=r.length-1;i<r.length;j=i++){var a=r[i],b=r[j];if((a[1]>p[1])!==(b[1]>p[1])&&p[0]<(b[0]-a[0])*(p[1]-a[1])/(b[1]-a[1])+a[0])v=!v;}return v;}
 function triangles(r){r=clean(r);if(area(r)<0)r.reverse();var ids=r.map(function(_,i){return i;}),out=[],budget=r.length*r.length;
  while(ids.length>3&&budget-->0){var found=false;for(var i=0;i<ids.length;i++){var ai=ids[(i+ids.length-1)%ids.length],bi=ids[i],ci=ids[(i+1)%ids.length],a=r[ai],b=r[bi],c=r[ci];if(cross(a,b,c)<=1e-5)continue;
   if(ids.some(function(k){if(k===ai||k===bi||k===ci)return false;var p=r[k];return cross(a,b,p)>=-1e-6&&cross(b,c,p)>=-1e-6&&cross(c,a,p)>=-1e-6;}))continue;
   out.push([a,b,c]);ids.splice(i,1);found=true;break;}if(!found)throw Error('invalid_outline');}
  if(ids.length!==3||Math.abs(area(ids.map(function(i){return r[i];})))<1e-5)throw Error('invalid_outline');out.push(ids.map(function(i){return r[i];}));return out;
 }
 function intersection(a,b){var poly=a.slice();if(area(b)<0)b=b.slice().reverse();for(var i=0;i<3&&poly.length;i++){var p=b[i],q=b[(i+1)%3],next=[];for(var j=0;j<poly.length;j++){var u=poly[j],v=poly[(j+1)%poly.length],du=cross(p,q,u),dv=cross(p,q,v),iu=du>=-1e-6,iv=dv>=-1e-6;if(iu)next.push(u);if(iu!==iv){var t=du/(du-dv);next.push([u[0]+t*(v[0]-u[0]),u[1]+t*(v[1]-u[1])]);}}poly=next;}return poly.length>2?Math.abs(area(poly)):0;}
 function box(r){return [Math.min.apply(null,r.map(function(p){return p[0];})),Math.min.apply(null,r.map(function(p){return p[1];})),Math.max.apply(null,r.map(function(p){return p[0];})),Math.max.apply(null,r.map(function(p){return p[1];}))];}
 function alignment(a){if(!a||!finite(a.lon0)||Math.abs(a.lon0)>180||!finite(a.lat0)||Math.abs(a.lat0)>85||!Array.isArray(a.origin_mm)||a.origin_mm.length!==2||!a.origin_mm.every(finite)||!finite(a.mm_per_lon_degree)||!finite(a.mm_per_lat_degree)||a.mm_per_lon_degree<1e6||a.mm_per_lon_degree>2e8||a.mm_per_lat_degree<1e6||a.mm_per_lat_degree>2e8)throw Error('invalid_georeference');return a;}
 function geo(p,a){return [a.lon0+(p[0]-a.origin_mm[0])/a.mm_per_lon_degree,a.lat0+(p[1]-a.origin_mm[1])/a.mm_per_lat_degree];}
 function model(p,a){return [a.origin_mm[0]+(p[0]-a.lon0)*a.mm_per_lon_degree,a.origin_mm[1]+(p[1]-a.lat0)*a.mm_per_lat_degree];}
 function extract(input){var a=alignment(input.alignment),f=input.face,r=clean(f.loops[0]),holes=f.loops.slice(1).map(clean),ts=triangles(r),b=box(r),points=[];
  var zs=r.map(function(p){return p[2]||0;});if(Math.max.apply(null,zs)-Math.min.apply(null,zs)>.1)throw Error('outline_not_horizontal');
  function add(p){if(inside(p,r)&&!holes.some(function(h){return inside(p,h);})&&!points.some(function(q){return Math.pow(q[0]-p[0],2)+Math.pow(q[1]-p[1],2)<100;}))points.push(p);}
  ts.sort(function(x,y){return Math.abs(area(y))-Math.abs(area(x));});
  [[1/3,1/3,1/3],[.5,.25,.25],[.25,.5,.25],[.25,.25,.5]].forEach(function(w){ts.forEach(function(t){if(points.length<9)add([w[0]*t[0][0]+w[1]*t[1][0]+w[2]*t[2][0],w[0]*t[0][1]+w[1]*t[1][1]+w[2]*t[2][1]]);});});
  var center=[(b[0]+b[2])/2,(b[1]+b[3])/2],gb=geo([b[0]-15000,b[1]-15000],a).concat(geo([b[2]+15000,b[3]+15000],a));
  if(gb[2]-gb[0]>.02||gb[3]-gb[1]>.02)throw Error('outline_extent_limit');
  return {path:f.path,loops:f.loops,ring_mm:r,point_mm:center.concat([zs[0]]),center:geo(center,a),tile:[Math.floor(center[0]/60000),Math.floor(center[1]/60000)],points:points.slice(0,5).map(function(p){return geo(p,a);}),extra_points:points.slice(5,9).map(function(p){return geo(p,a);}),bbox:gb};
 }
 function match(input){var f=input.footprint,a=alignment(input.alignment),r=f.ring_mm,ts=triangles(r),ar=Math.abs(area(r)),b=box(r),seen={},scores=[];
  (input.features||[]).forEach(function(feature){try{var props=feature.properties||{},g=feature.geometry,stable={};Object.keys(props).sort().forEach(function(k){if(k!=='feature_id')stable[k]=props[k];});var key=JSON.stringify([g,stable]);if(seen[key])return;seen[key]=true;if(!g||['Polygon','MultiPolygon'].indexOf(g.type)<0)return;
   var ps=g.type==='Polygon'?[g.coordinates]:g.coordinates,parts=[],all=[],ca=0,rings=[];
   ps.forEach(function(poly){poly.forEach(function(loop,i){var rr=clean(loop.map(function(p){return model(p,a);})),sign=i===0?1:-1;all=all.concat(rr);ca+=sign*Math.abs(area(rr));rings.push({sign:sign,ring:rr});});});
   if(ca<1)return;var cb=box(all),dist=Math.sqrt(Math.pow((b[0]+b[2]-cb[0]-cb[2])/2,2)+Math.pow((b[1]+b[3]-cb[1]-cb[3])/2,2)),ratio=ar/ca,near=dist<=5000&&ratio>=.5&&ratio<=2,overlap=0;
   var overlaps=b[0]<=cb[2]&&b[2]>=cb[0]&&b[1]<=cb[3]&&b[3]>=cb[1];if(!overlaps&&!near)return;
   if(overlaps){rings.forEach(function(rr){triangles(rr.ring).forEach(function(t){parts.push({sign:rr.sign,t:t});});});ts.forEach(function(t){parts.forEach(function(u){overlap+=u.sign*intersection(t,u.t);});});}overlap=Math.max(0,overlap);
   if(overlap<1&&!near)return;var cover=Math.min(1,overlap/ar),iou=overlap/Math.max(1,ar+ca-overlap),raw=props.source_height_raw!==undefined?props.source_height_raw:props.hg,h=raw===null||raw===undefined||String(raw).trim()===''?null:Number(raw);
   scores.push({pnu:props.pnu||null,feature_id:feature.id||null,hg:finite(h)&&h>=.5&&h<=300?h:null,raw_hg:raw===undefined?null:raw,coverage:cover,iou:iou,near:near,center_distance_mm:dist,score:iou+.03*cover});
  }catch(e){/* Invalid API geometry is not a height candidate. */}});
  scores.sort(function(x,y){return y.score-x.score;});var best=scores[0],reason=!best?'no_corresponding_building':null,quality=null;
  if(best){if(best.coverage>=.45&&best.iou>=.25)quality='overlap';else if(best.coverage>=.2&&best.iou>=.1)quality='relaxed_overlap';else if(best.near)quality='nearby_5m';else reason='outline_mismatch';if(scores[1]&&scores[1].score>=Math.max(.01,best.score)*.9)reason='ambiguous_candidates';if(!reason&&best.hg===null)reason='hg_unavailable';}
  return {path:f.path,status:reason?'needs_relative':'resolved',height_m:reason?null:best.hg,height_mm:reason?null:best.hg*1000,method:reason?null:'hg',reason:reason,match_quality:quality,candidate_hg:best?best.hg:null,candidates:scores.slice(0,3),confidence:reason?'unresolved':quality==='overlap'?'attribute_matched':'approximate_match'};
 }
 function resolve(input){var d=JSON.parse(JSON.stringify(input.decision));if(d.method==='hg'&&d.status==='resolved')return d;var values=[],samples=input.samples||[];
  samples.forEach(function(s){if([s.surface_m,s.terrain_m,s.relative_m].every(finite)&&Math.abs(s.surface_m-s.terrain_m-s.relative_m)<.01&&s.relative_m>=1.5&&s.relative_m<=150)values.push(s.relative_m);});values.sort(function(x,y){return x-y;});
  var n=values.length,median=n?(values[Math.floor(n/2)]+values[Math.floor((n-1)/2)])/2:null,spread=n?values[n-1]-values[0]:null;d.relative_samples=samples;d.valid_samples=n;d.relative_candidate_m=median===null?null:Math.round(median*100)/100;d.relative_spread_m=spread===null?null:Math.round(spread*100)/100;
  d.relative_status=n<3?'insufficient_surface_samples':spread>Math.max(5,median*.5)?'unstable_surface_samples':'accepted';
  if(d.relative_status==='accepted'){d.prior_reason=d.reason;d.reason=null;d.height_m=d.relative_candidate_m;d.height_mm=d.height_m*1000;d.method='facility_relative';d.status='resolved';d.confidence='sampled_approximation';}
  else {d.status='unresolved';d.height_m=null;d.height_mm=null;d.confidence='unresolved';}return d;
 }
 return {extract:extract,match:match,resolve:resolve,alignment:alignment,inside:inside,triangles:triangles};
})();
function height_extract(input){return Height.extract(input);}
function height_match(input){return Height.match(input);}
function height_resolve(input){return Height.resolve(input);}

function build(ctx){var result=height_extract(JSON.parse(ctx.params.payload_chunks.join('')));return {format_version:'probe-report/1',summary:'VWorld 윤곽 내부 표본 자동 추출',metrics:result,findings:[]};}
