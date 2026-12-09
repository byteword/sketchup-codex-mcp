// Execute the shipped browser coordinator with a fake SDK frame and loopback API.
const fs=require('fs'),vm=require('vm'),assert=require('assert');
const html=fs.readFileSync('AddOns/vworld/height.html','utf8');
const ids=Object.fromEntries(['key','domain','start','stop','status','map'].map(k=>[k,{value:'',textContent:'',disabled:false}]));
const timers=[],sent=[],calls=[];let message,items=[],fail=false,count=0;
ids.map.contentWindow={postMessage:m=>sent.push(m)};
const ctx=vm.createContext({document:{getElementById:k=>ids[k]},location:{hash:'#test-capability',pathname:'/'},history:{replaceState(){}},crypto:{randomUUID:()=> 'viewer-session'},
 window:{addEventListener:(name,f)=>{if(name==='message')message=f;}},setInterval:(f,ms)=>timers.push({f,ms}),
 fetch:async(path,options)=>{calls.push({path,options});return {ok:!fail,json:async()=>({items})};},console});
vm.runInContext(html.slice(html.indexOf('<script>')+8,html.lastIndexOf('</script>')),ctx);
const tick=async()=>{for(let n=0;n<10;n++)await Promise.resolve();};
const event=(type,value,source=ids.map.contentWindow)=>message({source,data:{relativeSession:'viewer-session',type,value}});
function check(name,f){f();count++;console.log('PASS '+name);}
(async()=>{
 ids.key.value='test-key';ids.domain.value='https://example.test/';ids.start.onclick();
 check('SDK key stays in iframe and input cleared',()=>{assert(ids.map.srcdoc.includes('apiKey=test-key'));assert.equal(ids.key.value,'');});
 items=[{id:'sample-1',points:[[127,37]],extra_points:[],center:[127,37],tile:[0,0]}];
 const poll=timers.find(t=>t.ms===1500).f,heartbeat=timers.find(t=>t.ms===5000).f;
 await poll();check('no polling before ready',()=>assert.equal(calls.length,0));
 event('ready','ready',{});await poll();check('unrelated frame cannot mark ready',()=>assert.equal(calls.length,0));
 event('ready','ready');await poll();
 check('ready viewer automatically receives queued objects',()=>assert.equal(sent[0].items[0].id,'sample-1'));
 check('local capability attached without API key',()=>{assert.equal(calls[0].options.headers.Authorization,'Bearer test-capability');assert(!JSON.stringify(calls).includes('test-key'));});
 await poll();check('busy batch does not poll twice',()=>assert.equal(calls.length,1));
 const sample={id:'sample-1',samples:[{longitude:127,latitude:37,relative_m:9,surface_m:49,terrain_m:40}]};
 event('sample',sample);event('sample',sample);event('done','done');await tick();
 check('each sample posted once',()=>assert.equal(calls.filter(c=>c.path==='/result').length,1));
 items=[];await poll();check('next poll begins after result upload',()=>assert.equal(calls.filter(c=>c.path==='/poll').length,2));
 await heartbeat();await tick();check('heartbeat advertises map readiness',()=>assert(calls.some(c=>c.path==='/heartbeat')));
 event('error','SDK failed');await poll();check('SDK failure pauses automatic requests',()=>assert.equal(calls.filter(c=>c.path==='/poll').length,2));
 ids.stop.onclick();check('stop destroys SDK and allows re-entry',()=>{assert.equal(ids.map.srcdoc,'');assert.equal(ids.start.disabled,false);});
 console.log('Height viewer coordinator: '+count+' passed');
})().catch(e=>{console.error(e);process.exitCode=1;});
