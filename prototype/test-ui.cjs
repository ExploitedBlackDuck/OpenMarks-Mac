/* Offline unit test. Uses linkedom to check markup and state without running a browser. */
const path=require('node:path');
const {readFileSync}=require('node:fs');
const assert=require('node:assert/strict');
const vm=require('node:vm');
const {parseHTML}=require('node:module').createRequire(path.resolve(process.argv[2]||'.','package.json'))('linkedom');
const html=readFileSync(path.join(__dirname,'OpenMarks.html'),'utf8');
for (const width of [390,810,1240]) {
 const {document}=parseHTML(html);
 const el=id=>document.getElementById(id);
 const fakeWindow={matchMedia:()=>({addEventListener(){}}), scrollTo(){}};
 let exportBlob;
 class LocalURL extends URL {static createObjectURL(blob){exportBlob=blob;return 'blob:sample'} }
 const scope=vm.createContext({document,window:fakeWindow,navigator:{platform:'MacIntel'},innerWidth:width,URL:LocalURL,Blob,setTimeout(){},clearTimeout(){}});
 const exec=s=>vm.runInContext(s,scope);
 for(const name of ['order','group','reading'])Object.defineProperty(el(name),'value',{writable:true,value:'new'});
 el('editor').showModal=()=>{el('editor').open=true};
 el('editor').close=()=>{el('editor').open=false};
 el('website').setCustomValidity=txt=>{el('website').msg=txt};
 const count=()=>el('list').querySelectorAll('.row').length;
 const action=selector=>{const target=document.querySelector(selector);assert.ok(target,selector);el('list').onclick({target})};
 const query=s=>{el('q').value=s;el('q').oninput()};
 exec(document.querySelector('script').textContent);
 assert.equal(count(),9);
 query('ownership borrowing');assert.equal(count(),1);
 query('missing item');assert.equal(count(),0);
 el('reset').onclick();el('cards').onclick();assert.ok(el('list').classList.contains('grid'));
 el('rows').onclick();action('[data-star="demo-0"]');exec("view('favorites')");assert.equal(count(),2);
 exec("view('all')");el('add').onclick();
 for (const url of ['javascript:alert(1)','https://u:p@example.org','file:///tmp/hello']){
   el('website').value=url;assert.equal(exec('validate()'),false);assert.ok(el('open').hidden);
 }
 el('website').value='https://doc.rust-lang.org/book/';el('website').oninput();
 assert.equal(el('submit').textContent,'Keep both');
 el('name').value='<b>Demo</b>';el('notes').value='Café';el('tags').value='security, design';
 el('form').onsubmit({preventDefault(){}});
 assert.equal(count(),10);assert.equal(el('list').querySelector('.title b'),null);
 query('Café');assert.equal(count(),1);action('[data-id="new-1"]');el('trash').onclick();assert.equal(count(),0);
 el('toast').querySelector('button').onclick();assert.equal(count(),1);
 action('[data-id="new-1"]');el('name').value='Edited';el('form').onsubmit({preventDefault(){}});
 assert.equal(el('list').querySelector('.title').textContent,'Edited');
 exec("view('t:security')");assert.equal(count(),3);exec("view('all')");
 el('export').onclick();assert.ok(exportBlob.size>100);
 console.log('PASS simulated width',width,'search, views, favorites, tags, URL rules, duplicate, editor, trash, undo and export creation');
}
