(function(root){
'use strict';var g=root.ProbeGeometry,h=g.helpers,fail=h.fail,add=h.add,sub=h.sub,mul=h.mul,dot=h.dot,cross=h.cross,norm=h.norm,unit=h.unit,point=h.point,points=h.points,number=h.number,integer=h.integer,range=h.range,planar=h.planarPolygon,get=h.get;
function offset(p,distance){distance=number(distance,-1e6,1e6);var basis=planar(p,true),origin=basis[0],u=basis[1],v=basis[2],xy=basis[4],area=basis[5];
 var lines=xy.map(function(a,i){var b=xy[(i+1)%xy.length],dx=b[0]-a[0],dy=b[1]-a[1],len=Math.sqrt(dx*dx+dy*dy),out=mul([dy/len,-dx/len],area>0?1:-1);return [add(a,mul(out,distance)),[dx,dy],out];});
 var result=lines.map(function(line,i){var previous=lines[(i-1+lines.length)%lines.length],a=previous[0],d=previous[1],b=line[0],e=line[1],det=d[0]*e[1]-d[1]*e[0];if(Math.abs(det)<1e-10)fail('invalid_geometry','Parallel offset edges');return add(a,mul(d,((b[0]-a[0])*e[1]-(b[1]-a[1])*e[0])/det));});
 if(!result.every(function(p){return lines.every(function(l){return dot(sub(p,l[0]),l[2])<=0.001;});}))fail('invalid_geometry','Offset collapsed or inverted');
 var output=result.map(function(p){return add(origin,add(mul(u,p[0]),mul(v,p[1])));});planar(output,true);return output;
}
function arcThree(p){p=points(p,3,3);var a=p[0],b=p[1],c=p[2],ab=sub(b,a),ac=sub(c,a),n=cross(ab,ac),squared=dot(n,n);
 if(squared<1e-8)fail('invalid_geometry','Arc points must be distinct and noncollinear');
 var center=add(a,mul(add(mul(cross(ac,n),dot(ab,ab)),mul(cross(n,ab),dot(ac,ac))),1/(2*squared))),radius=norm(sub(a,center));
 if(radius<1||radius>1e6)fail('invalid_geometry','Arc radius outside supported bounds');
 var u=unit(sub(a,center)),normal=unit(n),v=cross(normal,u),angle=Math.atan2(dot(sub(c,center),v),dot(sub(c,center),u));if(angle<=0)angle+=2*Math.PI;return [center,u,normal,radius,0,angle];
}
function curve(arc,count){if(!Array.isArray(arc)||arc.length!==6)fail('invalid_arguments','Invalid arc');integer(count,1,2048);var c=point(arc[0]),u=point(arc[1]),n=point(arc[2]),r=number(arc[3],0.001,1e6),start=number(arc[4],-1e6,1e6),sweep=number(arc[5],-1e6,1e6),v=cross(n,u);
 return range(count+1).map(function(i){var angle=start+sweep*i/count;return add(c,mul(add(mul(u,Math.cos(angle)),mul(v,Math.sin(angle))),r));});
}
function validateMesh(p,faces){
 if(!Array.isArray(faces)||faces.length<4||faces.length>256||faces.reduce(function(s,f){return s+(Array.isArray(f)?f.length:2049);},0)>2048)fail('invalid_geometry','Invalid polyhedron face count');
 faces.forEach(function(f){if(!Array.isArray(f)||f.length<3||f.length>64||!f.every(function(v,i){return Number.isInteger(v)&&v>=0&&v<p.length&&f.indexOf(v)===i;}))fail('invalid_geometry','Invalid face indices');planar(f.map(function(i){return p[i];}),false);});
 return h.consistent(p,faces,true);
}
function revolution(p,pivot,axis,sweep,count){p=points(p,3,32);pivot=point(pivot);axis=unit(point(axis));sweep=number(sweep,-360,360);integer(count,3,128);if(Math.abs(sweep)<1e-8)fail('invalid_geometry','Revolution sweep is zero');planar(p,false);
 var radial=null;for(var i=0;i<p.length;i++){var d=sub(p[i],pivot),candidate=sub(d,mul(axis,dot(d,axis)));if(norm(candidate)>0.01){radial=candidate;break;}}
 if(!radial)fail('invalid_geometry','Profile lies on rotation axis');radial=unit(radial);var normal=cross(axis,radial);
 if(!p.every(function(q){var d=sub(q,pivot);return Math.abs(dot(d,normal))<=0.001&&dot(d,radial)>=-0.001;}))fail('unsupported_profile','Revolution profile must lie in one half-plane through axis');
 var closed=Math.abs(Math.abs(sweep)-360)<1e-8,rows=closed?count:count+1,vertices=[],index={};
 var rings=range(rows).map(function(i){var angle=sweep*Math.PI/180*i/count;return p.map(function(q){var d=sub(q,pivot),rotated=add(add(mul(d,Math.cos(angle)),mul(cross(axis,d),Math.sin(angle))),mul(axis,dot(axis,d)*(1-Math.cos(angle)))),v=add(pivot,rotated),k=v.map(function(x){return h.roundAway(x*10000);}).join(',');if(!h.has(index,k)){index[k]=vertices.length;vertices.push(v);}return index[k];});});
 var faces=[];for(var i=0;i<count;i++){var a=rings[i],b=rings[(i+1)%rows];p.forEach(function(q,j){var k=(j+1)%p.length,f=[a[j],a[k],b[k],b[j]].filter(function(x,i,list){return list.indexOf(x)===i;});if(f.length>=3)faces.push(f);});}
 if(!closed)faces.push(rings[0].slice().reverse(),rings[rings.length-1]);return [vertices,validateMesh(vertices,faces)];
}
function windowPlan(o){
 function num(k,d,lo,hi){return number(get(o,k,d),lo,hi);}
 var w=num('width_mm',null,600,6000),hh=num('height_mm',null,400,3600),d=num('depth_mm',null,80,300),fw=num('frame_width_mm',40,30,100),sw=num('sash_width_mm',35,20,80),glass=num('glass_thickness_mm',6,3,12),overlap=num('overlap_mm',sw+5,20,160),fraction=num('open_fraction',0,0,1),moving=get(o,'open_sash','none');
 if(['none','left','right'].indexOf(moving)<0)fail('invalid_arguments','open_sash must be none, left or right');if(moving==='none'&&fraction>0)fail('invalid_arguments','Choose a sash for a nonzero opening');
 if(overlap<sw||overlap>2*sw-4)fail('invalid_arguments','Overlap must fit meeting stiles');
 var r=fw+5,leafW=(w-2*r+overlap)/2,leafH=hh-2*r,thick=0.24*d;
 if(leafW-2*sw-1<100||leafH-2*sw-1<100)fail('invalid_arguments','Insufficient glass/handle clearance');if(thick-glass<12)fail('invalid_arguments','Depth is too small for glass');
 var paneFront=(thick-glass)/2,paneBack=(thick+glass)/2;
 var outer=[[0,0],[d,0],[d,fw],[0.88*d,fw],[0.88*d,fw-2],[0.70*d,fw-2],[0.70*d,r],[0.66*d,r],[0.66*d,fw-2],[0.34*d,fw-2],[0.34*d,r],[0.30*d,r],[0.30*d,fw-2],[0.12*d,fw-2],[0.12*d,fw],[0,fw]];
 var profile=[[0,0],[thick,0],[thick,sw],[paneBack+3,sw],[paneBack+3,sw+2],[paneBack+1,sw+2],[paneBack+1,sw+4],[paneBack+0.2,sw+4],[paneBack+0.2,sw],[paneFront-0.2,sw],[paneFront-0.2,sw+4],[paneFront-1,sw+4],[paneFront-1,sw+2],[paneFront-3,sw+2],[paneFront-3,sw],[0,sw]];
 var travel=w-2*r-leafW,left=r+(moving==='left'?travel*fraction:0),right=w-r-leafW-(moving==='right'?travel*fraction:0);
 function orient(mesh){if(h.volume(mesh.points,mesh.faces)<0)mesh.faces=mesh.faces.map(function(f){return f.slice().reverse();});return mesh;}
 function ring(section,left,bottom,w,hh,y,profile,brown,handle){
  var p=[];profile.forEach(function(pr){var depth=pr[0],r=pr[1];p.push([left+r,y+depth,bottom+r],[left+w-r,y+depth,bottom+r],[left+w-r,y+depth,bottom+hh-r],[left+r,y+depth,bottom+hh-r]);});
  var faces=[],roles=[],n=profile.length,handleBounds=null;
  for(var i=0;i<n;i++)for(var k=0;k<4;k++){var f=[i*4+k,i*4+(k+1)%4,((i+1)%n)*4+(k+1)%4,((i+1)%n)*4+k];
   if(handle&&i===n-1&&k===(handle==='left'?3:1)){
    var poly=f.map(function(j){return p[j];}),mx=poly.reduce(function(s,p){return s+p[0];},0)/4,mz=poly.reduce(function(s,p){return s+p[2];},0)/4,xmin=handle==='left'?left+(sw-13)/2:left+w-(sw+13)/2,xmax=xmin+13,zmin=bottom+hh/2-45,zmax=zmin+90;
    var q=p.length;poly.forEach(function(a){p.push([a[0]>mx?xmax:xmin,y,a[2]>mz?zmax:zmin]);});var rr=p.length;for(var j=0;j<4;j++)p.push([p[q+j][0],y+3,p[q+j][2]]);
    for(var j=0;j<4;j++){faces.push([f[j],f[(j+1)%4],q+(j+1)%4,q+j]);roles.push('frame');}
    for(var j=0;j<4;j++){faces.push([q+j,q+(j+1)%4,rr+(j+1)%4,rr+j]);roles.push('hardware');}
    faces.push([rr,rr+1,rr+2,rr+3]);roles.push('hardware');handleBounds={min:[xmin,y,zmin],max:[xmax,y+3,zmax]};
   }else{faces.push(f);roles.push(brown.indexOf(i)>=0?'seal':'frame');}
  }
  return orient({section:section,points:p,faces:faces,roles:roles,handle_bounds:handleBounds});
 }
 function pane(mesh,x,y,z,w,d,hh){var box=orient({points:[[x,y,z],[x+w,y,z],[x+w,y+d,z],[x,y+d,z],[x,y,z+hh],[x+w,y,z+hh],[x+w,y+d,z+hh],[x,y+d,z+hh]],faces:[[0,3,2,1],[4,5,6,7],[0,1,5,4],[1,2,6,5],[2,3,7,6],[3,0,4,7]]});var offset=mesh.points.length;mesh.points=mesh.points.concat(box.points);mesh.faces=mesh.faces.concat(box.faces.map(function(f){return f.map(function(i){return i+offset;});}));mesh.roles=mesh.roles.concat(['glass','glass','glass','glass','glass','glass']);}
 var sections=[ring('fixed',0,0,w,hh,0,outer,[],null)];
 [['left',left,0.20*d],['right',right,0.56*d]].forEach(function(item){var m=ring(item[0],item[1],r,leafW,leafH,item[2],profile,[5,6,7,9,10,11],item[0]);pane(m,item[1]+sw+0.5,item[2]+paneFront,r+sw+0.5,leafW-2*sw-1,glass,leafH-2*sw-1);sections.push(m);});
 sections.forEach(function(m){if(m.points.length>256||m.faces.length>256)fail('invalid_geometry','Recipe budget exceeded');h.consistent(m.points,m.faces,true);});
 return {recipe:'sliding_two_panel_v1',size_mm:[w,hh,d],size_axes_xyz_mm:[w,d,hh],frame_width_mm:fw,sash_width_mm:sw,glass_thickness_mm:glass,overlap_mm:overlap,leaf_size_mm:[leafW,leafH,thick],travel_mm:travel,sash_depth_gap_mm:0.12*d,open_sash:moving,open_fraction:fraction,group_count:4,sections:sections};
}
g.methods.arc_curve=function(p,count){var a=arcThree(p);return {arc:a,points:curve(a,count)};};
g.methods.offset_polygon=offset;g.methods.arc_three=arcThree;g.methods.curve_points=curve;g.methods.revolution=revolution;g.methods.sliding_window=windowPlan;
})(this);
