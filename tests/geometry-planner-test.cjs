const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict'),path=require('node:path');
const context={};vm.createContext(context);
for(const name of ['geometry.js','geometry-extra.js']){const file=path.join(__dirname,'../bridge/planning',name);if(fs.existsSync(file))vm.runInContext(fs.readFileSync(file,'utf8'),context);}
const cases=JSON.parse(fs.readFileSync(path.join(__dirname,'../bridge/planning/handoff/fixtures/golden.json'),'utf8')).concat(JSON.parse(fs.readFileSync(path.join(__dirname,'fixtures/legacy-planner-golden.json'),'utf8')));
function same(a,b,label){
 if(typeof a==='number'&&typeof b==='number'){assert.ok(Number.isFinite(a)&&Math.abs(a-b)<=1e-6+Math.abs(b)*1e-12,`${label}: ${a} vs ${b}`);return;}
 if(a&&b&&typeof a==='object'&&typeof b==='object'){
  assert.deepEqual(Object.keys(a).sort(),Object.keys(b).sort(),label);
  for(const k of Object.keys(a))same(a[k],b[k],label+'.'+k);return;
 }
 assert.equal(a,b,label);
}
let count=0;
for(const c of cases){const actual=JSON.parse(JSON.stringify(context.ProbeGeometry.dispatch(c)));
 if(!c.expected.ok){assert.equal(actual.ok,false,c.id);assert.equal(actual.code,c.expected.code,c.id);}
 else{assert.equal(actual.ok,true,c.id+': '+actual.message);same(actual.plan,c.expected.plan,c.id);}
 count++;
}
const curve=context.ProbeGeometry.dispatch({method:'shape_spiral',arguments:[{radius_start_mm:100,radius_end_mm:200,slope_degrees:30,segments_per_turn:256}]}).plan.points;
for(let i=1;i<curve.length;i++){const a=curve[i-1],b=curve[i];assert.ok(Math.abs((b[2]-a[2])/Math.hypot(b[0]-a[0],b[1]-a[1])-Math.tan(Math.PI/6))<0.0001);}count++;
for(const request of [{method:'eval',arguments:['process.exit()']},{method:'shape_spiral',arguments:[{turns:21}]},{method:'shape_bezier',arguments:['surface',[[[0,0,0],[1,0,0]],[[0,1,0]]],{}]}]){assert.equal(context.ProbeGeometry.dispatch(request).ok,false);count++;}
console.log(`Geometry planner: ${count} checks passed (31 frozen reference cases, slope and invalid inputs)`);
