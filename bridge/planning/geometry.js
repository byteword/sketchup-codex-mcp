/* Fixed, model-free planners executed only in Pipe Probe's isolated Jint worker.
 * All coordinates are model-axis millimeters. No host objects or dynamic code. */
(function(root) {
'use strict';
function fail(code,message){var e=new Error(message);e.code=code;throw e;}
function has(o,k){return Object.prototype.hasOwnProperty.call(o,k);}
function get(o,k,d){return has(o,k)?o[k]:d;}
function number(v,lo,hi){if(typeof v!=='number'||!isFinite(v)||v<lo||v>hi)fail('invalid_arguments','Number outside supported range');return v;}
function integer(v,lo,hi){number(v,lo,hi);if(Math.floor(v)!==v)fail('invalid_arguments','Precision/count must be an integer');return v;}
function point(v){if(!Array.isArray(v)||v.length!==3)fail('invalid_arguments','Expected numeric triple');return v.map(function(x){return number(x,-1e9,1e9);});}
function points(v,lo,hi){if(!Array.isArray(v)||v.length<lo||v.length>hi)fail('invalid_arguments','Invalid point count');return v.map(point);}
function add(a,b){return a.map(function(x,i){return x+b[i];});}
function sub(a,b){return a.map(function(x,i){return x-b[i];});}
function mul(a,k){return a.map(function(x){return x*k;});}
function dot(a,b){return a.reduce(function(s,x,i){return s+x*b[i];},0);}
function cross(a,b){return [a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]];}
function norm(a){return Math.sqrt(dot(a,a));}
function unit(a){var n=norm(a);if(n<1e-8)fail('invalid_geometry','Zero or degenerate vector');return mul(a,1/n);}
function roundAway(x){return (x<0?-1:1)*Math.floor(Math.abs(x)+0.5);}
function key(a,scale){return a.map(function(x){return roundAway(x*scale);}).join(',');}
function range(n){var out=[];for(var i=0;i<n;i++)out.push(i);return out;}
function area(p){return p.reduce(function(s,a,i){var b=p[(i+1)%p.length];return s+a[0]*b[1]-a[1]*b[0];},0)*0.5;}
function orient(a,b,c){return (b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0]);}
function planarPolygon(p,convex){
 p=points(p,3,64);var unique={};p.forEach(function(a){var k=JSON.stringify(a);if(has(unique,k))fail('invalid_geometry','Polygon needs distinct vertices');unique[k]=true;});
 var origin=p[0],u=unit(sub(p[1],origin)),normal=null;
 for(var i=2;i<p.length;i++){var c=cross(u,sub(p[i],origin));if(norm(c)>1e-6){normal=c;break;}}
 if(!normal)fail('invalid_geometry','Collinear polygon');
 var n=unit(normal),v=cross(n,u);
 if(p.some(function(a){return Math.abs(dot(sub(a,origin),n))>0.001;}))fail('invalid_geometry','Polygon is not planar');
 var xy=p.map(function(a){var d=sub(a,origin);return [dot(d,u),dot(d,v)];});
 xy.forEach(function(a,i){var b=xy[(i+1)%xy.length];
  if(norm(sub(p[i],p[(i+1)%p.length]))<0.01)fail('invalid_geometry','Polygon edge too short');
  xy.forEach(function(c,j){if(j<=i||j===i+1||(i===0&&j===xy.length-1))return;var d=xy[(j+1)%xy.length];
   var overlap=[0,1].every(function(k){return Math.min(a[k],b[k])<=Math.max(c[k],d[k])+1e-8&&Math.min(c[k],d[k])<=Math.max(a[k],b[k])+1e-8;});
   if(overlap&&orient(a,b,c)*orient(a,b,d)<=1e-12&&orient(c,d,a)*orient(c,d,b)<=1e-12)fail('invalid_geometry','Self-intersecting/touching polygon');
  });
 });
 var signed=area(xy);if(Math.abs(signed)<0.01)fail('invalid_geometry','Polygon area too small');
 if(convex&&!xy.every(function(a,i){return orient(a,xy[(i+1)%xy.length],xy[(i+2)%xy.length])*(signed>0?1:-1)>1e-6;}))fail('unsupported_profile','Offset requires a strictly convex polygon');
 return [origin,u,v,n,xy,signed];
}
function triangulate(p){
 var basis=planarPolygon(p,false),xy=basis[4],ids=range(p.length),out=[];if(basis[5]<0)ids.reverse();
 while(ids.length>3){var ear=-1;
  for(var j=0;j<ids.length;j++){var a=ids[(j-1+ids.length)%ids.length],b=ids[j],c=ids[(j+1)%ids.length];
   if(orient(xy[a],xy[b],xy[c])<=1e-8)continue;
   var occupied=ids.some(function(k){return k!==a&&k!==b&&k!==c&&[[a,b],[b,c],[c,a]].every(function(e){return orient(xy[e[0]],xy[e[1]],xy[k])>=-1e-8;});});
   if(occupied)continue;ear=j;out.push([a,b,c]);break;
  }
  if(ear<0)fail('invalid_geometry','Polygon cannot be triangulated; remove collinear or touching corners');ids.splice(ear,1);
 }
 out.push(ids);return out;
}
function clip(poly,a,b){var out=[];
 poly.forEach(function(p,i){var q=poly[(i+1)%poly.length],dp=orient(a,b,p),dq=orient(a,b,q);
  if(dp>=-1e-8)out.push(p);
  if(dp>1e-8&&dq<-1e-8||dp<-1e-8&&dq>1e-8)out.push(add(p,mul(sub(q,p),dp/(dp-dq))));
 });
 var compact=[];out.forEach(function(p){if(!compact.length||norm(sub(p,compact[compact.length-1]))>1e-6)compact.push(p);});out=compact;
 if(out.length>1&&norm(sub(out[out.length-1],out[0]))<1e-6)out.pop();return out;
}
function intersection(poly,target){var t=area(target)<0?target.slice().reverse():target;
 for(var i=0;i<t.length&&poly.length;i++)poly=clip(poly,t[i],t[(i+1)%t.length]);return poly;
}
function volume(p,faces){var ref=p[0];return faces.reduce(function(sum,t){var a=sub(p[t[0]],ref);for(var j=1;j<t.length-1;j++)sum+=dot(a,cross(sub(p[t[j]],ref),sub(p[t[j+1]],ref)))/6;return sum;},0);}
function consistent(p,faces,closed){
 var usage={},seen={};faces.forEach(function(t){var sorted=t.slice().sort(function(a,b){return a-b;}).join(',');if(has(seen,sorted))fail('invalid_geometry','Overlapping duplicate faces');seen[sorted]=true;
 t.forEach(function(a,i){var b=t[(i+1)%t.length],k=Math.min(a,b)+','+Math.max(a,b);(usage[k]||(usage[k]=[])).push([a,b]);});});
 Object.keys(usage).forEach(function(k){var e=usage[k];if(e.length>2||e.length===2&&(e[0][0]!==e[1][1]||e[0][1]!==e[1][0]))fail('invalid_geometry','Non-manifold or inconsistent mesh');if(closed&&e.length!==2)fail('invalid_geometry','Solid profile did not close');});
 if(closed){var vol=volume(p,faces);if(Math.abs(vol)<0.001)fail('invalid_geometry','Solid has zero volume');if(vol<0)faces=faces.map(function(t){return t.slice().reverse();});}return faces;
}
function mesh(polygons,closed){var p=[],lookup={},faces=[];closed=!!closed;
 polygons.forEach(function(poly){if(poly.length<3)return;
  var ids=poly.map(function(q){q=point(q);var k=key(q,100000);if(!has(lookup,k)){lookup[k]=p.length;p.push(q);}return lookup[k];});
  for(var i=1;i<ids.length-1;i++){var t=[ids[0],ids[i],ids[i+1]];
   if(t[0]===t[1]||t[1]===t[2]||t[2]===t[0]||norm(cross(sub(p[t[1]],p[t[0]]),sub(p[t[2]],p[t[0]])))<=0.001)fail('invalid_geometry','Precision creates a collapsed/tiny triangle');faces.push(t);
  }
  if(p.length>8192||faces.length>8192)fail('geometry_too_large','Shape budget is 8192 points / triangles');
 });
 if(!faces.length)fail('invalid_geometry','No surface was produced');return {points:p,triangles:consistent(p,faces,closed),closed:closed};
}
function project(outline,mode,o,guide){
 if(guide&&!Array.isArray(guide)){if(mode==='profile'&&has(guide,'profile_face'))guide=profileFace(guide.profile_face,get(o,'profile_axis','X'));else if(mode==='surface'&&Array.isArray(guide.surface_faces)&&guide.surface_faces.length<=64){var tris=[];guide.surface_faces.forEach(function(p){triangulate(p).forEach(function(t){tris.push(t.map(function(i){return p[i];}));});});guide=tris;}else fail('invalid_arguments','Invalid projection snapshot');}
 outline=points(outline,3,64);if(outline.some(function(p){return Math.abs(p[2]-outline[0][2])>0.001;}))fail('invalid_geometry','Plan outline must be horizontal in model XY');
 var footprints=triangulate(outline).map(function(t){var p=t.map(function(i){return outline[i];});return area(p)<0?p.reverse():p;}),polygons=[];
 if(mode==='profile'){
  var axis=get(o,'profile_axis','X');if(axis!=='X'&&axis!=='Y')fail('invalid_arguments','profile_axis must be X or Y');var k=axis==='X'?0:1,side=1-k;
  guide=points(guide,2,64);if(!guide.every(function(p){return Math.abs(p[side]-guide[0][side])<0.001;}))fail('invalid_geometry','Height guide must lie in XZ or YZ');
  if(guide[0][k]>guide[guide.length-1][k])guide.reverse();
  for(var i=0;i<guide.length-1;i++)if(guide[i+1][k]-guide[i][k]<=0.01)fail('invalid_geometry','Height guide must be strictly monotonic');
  if(outline.some(function(p){return p[k]<guide[0][k]-1e-6||p[k]>guide[guide.length-1][k]+1e-6;}))fail('projection_incomplete','Height guide does not cover outline');
  for(var g=0;g<guide.length-1;g++){
   var a=guide[g],b=guide[g+1];footprints.forEach(function(t){
    var poly=k===0?clip(clip(t,[a[0],1,0],[a[0],0,0]),[b[0],0,0],[b[0],1,0]):clip(clip(t,[0,a[1],0],[1,a[1],0]),[1,b[1],0],[0,b[1],0]);
    if(poly.length>=3&&Math.abs(area(poly))>=1e-6)polygons.push(poly.map(function(p){return [p[0],p[1],a[2]+(b[2]-a[2])*(p[k]-a[k])/(b[k]-a[k])];}));
   });
  }
 }else{
  if(mode!=='surface')fail('invalid_arguments','Projection mode must be profile or surface');
  if(!Array.isArray(guide)||guide.length>256)fail('geometry_too_large','Target has more than 256 triangles');
  var projected=guide.map(function(tri){tri=points(tri,3,3);var n=cross(sub(tri[1],tri[0]),sub(tri[2],tri[0]));if(Math.abs(n[2])<1e-8)fail('unsupported_surface','Z projection cannot use vertical/degenerate faces');return [tri,n];});
  footprints.forEach(function(foot){var pieces=[];
   projected.forEach(function(item){var tri=item[0],n=item[1],hit=intersection(foot,tri);if(hit.length<3||Math.abs(area(hit))<1e-6)return;
    if(pieces.some(function(p){var overlap=intersection(hit,p);return overlap.length>=3&&Math.abs(area(overlap))>0.001;}))fail('ambiguous_projection','Target faces overlap in Z projection');pieces.push(hit);
    polygons.push(hit.map(function(p){return [p[0],p[1],tri[0][2]-(n[0]*(p[0]-tri[0][0])+n[1]*(p[1]-tri[0][1]))/n[2]];}));
   });
   var covered=pieces.reduce(function(s,p){return s+Math.abs(area(p));},0),expected=Math.abs(area(foot));
   if(Math.abs(covered-expected)>Math.max(0.001,expected*1e-7))fail('projection_incomplete','Target surface does not cover outline');
  });
 }
 var direction=get(o,'direction','both');if(['both','up','down'].indexOf(direction)<0)fail('invalid_arguments','Invalid projection direction');
 if(direction!=='both'){var sign=direction==='up'?1:-1;if(polygons.some(function(poly){return poly.some(function(p){return (p[2]-outline[0][2])*sign<-0.001;});}))fail('projection_direction','Surface is behind requested direction');}
 return mesh(polygons,false);
}
function profileFace(p,axis){p=points(p,3,64);var k=axis==='X'?0:1,side=1-k;
 if(axis!=='X'&&axis!=='Y')fail('invalid_arguments','profile_axis must be X or Y');
 if(!p.every(function(q){return Math.abs(q[side]-p[0][side])<0.001;}))fail('invalid_geometry','Profile face must lie in XZ or YZ');
 return p.map(function(q){return q[k];}).filter(function(x,i,a){return a.indexOf(x)===i;}).sort(function(a,b){return a-b;}).map(function(x){var heights=[];
  p.forEach(function(a,i){var b=p[(i+1)%p.length];if(x<Math.min(a[k],b[k])-1e-8||x>Math.max(a[k],b[k])+1e-8)return;if(Math.abs(b[k]-a[k])<1e-8)heights.push(a[2],b[2]);else heights.push(a[2]+(b[2]-a[2])*(x-a[k])/(b[k]-a[k]));});
  var q=p[0].slice();q[k]=x;q[2]=Math.max.apply(null,heights);return q;
 });
}
function spiral(o){
 var origin=point(get(o,'origin_mm',[0,0,0])),r0=number(get(o,'radius_start_mm',1000),0.1,1e6),r1=number(get(o,'radius_end_mm',r0),0.1,1e6),turns=number(get(o,'turns',1),0.01,20),start=number(get(o,'start_degrees',0),-360,360)*Math.PI/180;
 var hand=get(o,'handedness','ccw'),kind=get(o,'kind','curve');if(['ccw','cw'].indexOf(hand)<0||['curve','ribbon','stairs','thread'].indexOf(kind)<0)fail('invalid_arguments','Unknown spiral kind or handedness');
 if(has(o,'pitch_mm')&&has(o,'slope_degrees'))fail('invalid_arguments','Choose pitch or slope, not both');
 var pitch=number(get(o,'pitch_mm',0),-1e6,1e6),slope=number(get(o,'slope_degrees',0),-80,80)*Math.PI/180;
 var n=Math.ceil(turns*integer(get(o,'segments_per_turn',48),8,256));if(kind==='stairs')n=integer(get(o,'steps',16),1,512);if(n>2048)fail('geometry_too_large','Spiral limited to 2048 longitudinal segments');
 var angle=turns*2*Math.PI,dr=(r1-r0)/angle,sign=hand==='ccw'?1:-1;
 function primitive(r){return 0.5*(r*Math.sqrt(r*r+dr*dr)+dr*dr*Math.log(r+Math.sqrt(r*r+dr*dr)));}
 function arc(t){return Math.abs(dr)<1e-9?r0*t:(primitive(r0+dr*t)-primitive(r0))/dr;}
 var frames=range(n+1).map(function(i){var t=angle*i/n;return [start+sign*t,r0+dr*t,has(o,'slope_degrees')?arc(t)*Math.tan(slope):pitch*t/(2*Math.PI)];});
 function locate(f,radial,height){return [origin[0]+(f[1]+radial)*Math.cos(f[0]),origin[1]+(f[1]+radial)*Math.sin(f[0]),origin[2]+f[2]+height];}
 var loopClosed=Math.abs(turns-1)<1e-9&&Math.abs(r1-r0)<1e-6&&Math.abs(frames[n][2])<1e-6;
 if(turns>1&&Math.abs(r1-r0)<1e-6&&Math.abs(frames[n][2])<1e-6)fail('invalid_geometry','Flat repeated circle overlaps');
 if(kind==='curve')return {points:frames.map(function(f){return locate(f,0,0);}),curve:true,closed:false};
 var width=number(get(o,'width_mm',300),0.1,1e6),thickness=number(get(o,'thickness_mm',0),0,1e6);
 if(kind==='stairs'){
  if(angle/n>=Math.PI)fail('invalid_geometry','Each tread must span less than 180 degrees');thickness=number(get(o,'thickness_mm',40),0.1,1e6);
  for(var i=0;i<n;i++)if(Math.abs(frames[i+1][2]-frames[i][2])<=thickness+0.01)fail('invalid_geometry','Stair treads overlap or have zero rise');
  if(Math.min(r0,r1)<=width/2+0.01)fail('invalid_geometry','Stair width crosses axis');
  var count=integer(get(o,'tread_segments',4),1,16),parts=[];
  for(var step=0;step<n;step++){var a=frames[step],b=frames[step+1],polys=[];
   var ring=range(count+1).map(function(j){var f=[a[0]+(b[0]-a[0])*j/count,a[1]+(b[1]-a[1])*j/count,b[2]];return [locate(f,-width/2,0),locate(f,width/2,0)];});
   for(var r=0;r<count;r++){var top=[ring[r][0],ring[r][1],ring[r+1][1],ring[r+1][0]];polys.push(top,top.slice().reverse().map(function(p){return add(p,[0,0,-thickness]);}));}
   var boundary=ring.map(function(x){return x[0];}).concat(ring.slice().reverse().map(function(x){return x[1];}));
   boundary.forEach(function(p,j){var q=boundary[(j+1)%boundary.length];polys.push([p,q,add(q,[0,0,-thickness]),add(p,[0,0,-thickness])]);});parts.push(mesh(polys,true));
  }
  if(parts.reduce(function(s,p){return s+p.triangles.length;},0)>8192)fail('geometry_too_large','Staircase exceeds 8192 triangles');return {parts:parts,closed:true};
 }
 var section=get(o,'section_mm',null);
 if(section!==null){if(!Array.isArray(section)||section.length<2||section.length>16||!section.every(function(p){return Array.isArray(p)&&p.length===2;}))fail('invalid_arguments','section_mm needs radial/Z pairs');section=section.map(function(p){return p.map(function(v){return number(v,-1e6,1e6);});});}
 else if(kind==='thread'){var depth=number(get(o,'thread_depth_mm',20),0.1,1e6),height=number(get(o,'thread_height_mm',Math.abs(pitch)*0.6),0.1,1e6);section=[[0,-height/2],[depth,0],[0,height/2]];}
 else{var bank=number(get(o,'cross_slope_degrees',0),-80,80)*Math.PI/180;section=[[-width/2,-width/2*Math.tan(bank)],[width/2,width/2*Math.tan(bank)]];}
 var closed=kind==='thread'||thickness>0;
 if(section.some(function(p){return Math.min(r0,r1)+p[0]<=0.01;}))fail('invalid_geometry','Section crosses rotation axis');
 if(kind==='ribbon'&&thickness>0)section=section.concat(section.slice().reverse().map(function(p){return [p[0],p[1]-thickness];}));
 var cap=closed?triangulate(section.map(function(p){return [p[0],0,p[1]];})):null;
 var zs=section.map(function(p){return p[1];}),rs=section.map(function(p){return p[0];}),heightRange=Math.max.apply(null,zs)-Math.min.apply(null,zs);
 if(turns>=1&&!loopClosed){var radialClear=Math.abs(r1-r0)/turns,radialWidth=Math.max.apply(null,rs)-Math.min.apply(null,rs),minRise=Infinity;
  for(var f=0;f<n;f++)minRise=Math.min(minRise,Math.abs(frames[f+1][2]-frames[f][2]));minRise=minRise*n/turns;
  if(radialClear<radialWidth+0.01&&minRise<=heightRange+0.01)fail('invalid_geometry','Adjacent spiral turns overlap');
 }
 var rings=frames.map(function(f){return section.map(function(p){return locate(f,p[0],p[1]);});}),polygons=[];
 for(var i=0;i<n;i++){var a=rings[i],b=rings[i+1];for(var j=0;j<(closed?section.length:section.length-1);j++){var k=(j+1)%section.length;polygons.push([a[j],a[k],b[k]],[a[j],b[k],b[j]]);}}
 if(closed&&!loopClosed)cap.forEach(function(t){var d=sub(section[t[1]],section[t[0]]),e=sub(section[t[2]],section[t[0]]);if((d[0]*e[1]-d[1]*e[0])*area(section)<0)t=t.slice().reverse();polygons.push(t.slice().reverse().map(function(j){return rings[0][j];}),t.map(function(j){return rings[n][j];}));});
 return mesh(polygons,closed);
}
function bezierPoints(control,count){control=points(control,2,64);integer(count,1,2048);
 return range(count+1).map(function(i){var t=i/count,work=control.map(function(p){return p.slice();});while(work.length>1){var next=[];for(var j=0;j<work.length-1;j++)next.push(add(mul(work[j],1-t),mul(work[j+1],t)));work=next;}return work[0];});
}
function bezier(kind,control,o){
 if(kind==='curve'){var p=bezierPoints(control,integer(get(o,'segments',48),2,2048));for(var i=0;i<p.length-1;i++)if(norm(sub(p[i+1],p[i]))<0.01)fail('invalid_geometry','Bezier curve collapses');return {points:p,curve:true,closed:false};}
 if(kind!=='surface')fail('invalid_arguments','Bezier kind must be curve or surface');
 if(!Array.isArray(control)||control.length<2||control.length>8||!Array.isArray(control[0])||control[0].length<2||control[0].length>8||!control.every(function(row){return Array.isArray(row)&&row.length===control[0].length;}))fail('invalid_arguments','Control grid must be rectangular, 2..8 rows and columns');
 var nu=integer(get(o,'segments_u',16),1,64),nv=integer(get(o,'segments_v',16),1,64),rows=control.map(function(row){return bezierPoints(row,nu);}),grid=range(nu+1).map(function(i){return bezierPoints(rows.map(function(row){return row[i];}),nv);}),polys=[];
 for(var u=0;u<nu;u++)for(var v=0;v<nv;v++)polys.push([grid[u][v],grid[u+1][v],grid[u+1][v+1]],[grid[u][v],grid[u+1][v+1],grid[u][v+1]]);return mesh(polys,false);
}
var methods={shape_project:project,shape_spiral:spiral,shape_bezier:bezier,shape_profile:profileFace,shape_triangulate:triangulate,bezier_points:bezierPoints};
function dispatch(request){
 try{if(!request||typeof request!=='object'||!has(methods,request.method)||!Array.isArray(request.arguments)||request.arguments.length>6)fail('invalid_arguments','Unsupported numeric planner request');
 var result=methods[request.method].apply(null,request.arguments);return {ok:true,plan:result};
 }catch(error){return {ok:false,code:error.code||'invalid_arguments',message:String(error.message).slice(0,256)};}
}
root.ProbeGeometry={dispatch:dispatch,methods:methods,helpers:{add:add,sub:sub,mul:mul,dot:dot,cross:cross,norm:norm,unit:unit,number:number,integer:integer,point:point,points:points,planarPolygon:planarPolygon,range:range,volume:volume,consistent:consistent,fail:fail,roundAway:roundAway,get:get,has:has}};
})(this);
