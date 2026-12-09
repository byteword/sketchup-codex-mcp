const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
let clipboard='';
class Element {
 constructor(tag){this.tag=tag;this.children=[];this.dataset={};this.style={};this.attributes={};this.listeners={};this.value='';this._text='';}
 set textContent(v){this._text=v;this.children=[];}get textContent(){return this._text+this.children.map(x=>x.textContent).join('');}
 appendChild(e){this.children.push(e);return e;}removeChild(e){this.children.splice(this.children.indexOf(e),1);}
 setAttribute(k,v){this.attributes[k]=v;}addEventListener(k,v){this.listeners[k]=v;}select(){clipboard=this.value;}
}
const nodes=Object.fromEntries(['search','cards','categories','heading','description','total','empty','toast'].map(k=>[k,new Element(k)]));
const document={body:new Element('body'),getElementById:k=>nodes[k],createElement:t=>new Element(t),execCommand:k=>k==='copy'};
const context={window:{},document};vm.createContext(context);
for(const file of ['feature_catalog.js','feature_browser.js'])vm.runInContext(fs.readFileSync(path.join(__dirname,'../extension/su_pipe_probe',file),'utf8'),context);
let checks=0;function check(fn){fn();checks++;}
check(()=>{assert.equal(nodes.cards.children.length,72);assert.equal(nodes.categories.children.length,12);});
check(()=>{nodes.search.value='베지어';nodes.search.listeners.input();assert.equal(nodes.cards.children.length,1);assert.match(nodes.cards.textContent,/베지어/);});
check(()=>{context.window.selectCategory('components');assert.equal(nodes.cards.children.length,8);assert.equal(nodes.search.value,'');assert.equal(nodes.heading.textContent,'컴포넌트·동적 규칙');});
check(()=>{nodes.search.value='zzzz-not-found';nodes.search.listeners.input();assert.equal(nodes.cards.children.length,0);assert.equal(nodes.empty.hidden,false);});
check(()=>{context.window.selectCategory('draw');let card=nodes.cards.children.find(c=>c.textContent.includes('나사산'));card.children.at(-1).onclick();assert.match(clipboard,/나선형 계단/);assert.match(nodes.toast.textContent,/복사했습니다/);assert.equal(document.body.children.length,0);});
check(()=>{context.window.selectCategory('invalid');assert.equal(nodes.cards.children.length,72);assert.equal(nodes.empty.hidden,true);});
console.log('Feature browser local DOM checks: '+checks+' passed (no browser rendering).');
