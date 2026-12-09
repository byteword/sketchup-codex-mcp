(function(){'use strict';
var catalog=window.FEATURE_CATALOG,active='',search=document.getElementById('search'),cards=document.getElementById('cards'),nav=document.getElementById('categories');
var categories={};catalog.categories.forEach(function(c){categories[c.id]=c;});
function el(tag,text){var node=document.createElement(tag);if(text!==undefined)node.textContent=text;return node;}
function copy(text){var box=el('textarea');box.value=text;box.setAttribute('aria-hidden','true');box.style.position='fixed';box.style.left='-9999px';document.body.appendChild(box);box.select();var ok=document.execCommand('copy');document.body.removeChild(box);document.getElementById('toast').textContent=ok?'요청 예시를 복사했습니다. 채팅에 붙여 넣고 치수와 대상을 알려주세요.':'복사를 지원하지 않는 환경입니다. 도구 이름을 참고해 채팅에서 요청하세요.';}
function render(){
 var query=search.value.toLowerCase().trim();cards.textContent='';
 var visible=catalog.tools.filter(function(t){return (!active||t.category===active)&&(!query||(t.title+' '+t.name+' '+categories[t.category].title).toLowerCase().indexOf(query)>=0);});
 document.getElementById('heading').textContent=active?categories[active].title:'전체 기능';document.getElementById('description').textContent=active?categories[active].description:'조회부터 형상 제작, 컴포넌트 규칙과 외부 데이터까지 '+catalog.tools.length+'개 기능을 지원합니다.';
 document.getElementById('total').textContent=visible.length+' / '+catalog.tools.length;document.getElementById('empty').hidden=visible.length!==0;
 Array.prototype.forEach.call(nav.children,function(button){button.setAttribute('aria-current',String(button.dataset.category===active));});
 visible.forEach(function(t){var card=el('article');card.className='card';card.appendChild(el('h3',t.title));var badge=el('span',categories[t.category].title+' · '+(t.readOnly?'조회':'실행·변경'));badge.className='badge'+(t.readOnly?'':' write');card.appendChild(badge);var details=el('details');details.appendChild(el('summary','도구 이름'));details.appendChild(el('code',t.name));card.appendChild(details);var button=el('button','요청 예시 복사');button.type='button';button.setAttribute('aria-label',t.title+' 요청 예시 복사');button.onclick=function(){copy(t.prompt);};card.appendChild(button);cards.appendChild(card);});
}
window.selectCategory=function(id){active=categories[id]?id:'';search.value='';render();};
[{id:'',title:'전체 기능',svg:''}].concat(catalog.categories).forEach(function(c){var button=el('button');button.type='button';button.dataset.category=c.id;if(c.svg){var icon=el('span');icon.setAttribute('aria-hidden','true');icon.innerHTML=c.svg;button.appendChild(icon);}button.appendChild(el('span',c.title));var count=el('span',String(c.id?catalog.tools.filter(function(t){return t.category===c.id;}).length:catalog.tools.length));count.className='count';button.appendChild(count);button.onclick=function(){window.selectCategory(c.id);};nav.appendChild(button);});
search.addEventListener('input',render);render();if(window.sketchup&&window.sketchup.catalogReady)window.sketchup.catalogReady();
})();
