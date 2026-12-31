const fs=require('node:fs'), vm=require('node:vm'), assert=require('node:assert/strict');
const read=f=>fs.readFileSync('shared/optimizer/'+f,'utf8');
const library={methods:JSON.parse(read('methods.json')),sources:JSON.parse(read('sources.json')),online:read('online.txt'),intent:read('intent.txt'),improvement:read('improvement.txt')};
const context=vm.createContext({});
vm.runInContext(read('editor.js'),context);
const make=(raw,methods=library.methods)=>context.editor({...library,raw,methods});
let failures=0;
for(const c of require('./prompts.json')){
 const e=make(c.raw), r=e.special()||e.fallback();
 try{
  if(c.keep) assert.equal(r.body,c.raw);
  else if(c.ask) assert(r.question && !r.body);
  else assert(r.body && !r.question);
  for(const w of c.has||[]) assert(r.body.includes(w),w);
  for(const w of c.no||[]) assert(!r.body.includes(w),w);
  if(c.method) assert(r.refs.some(x=>x.name===library.methods.find(m=>m.id===c.method).name));
  if(c.keep||c.ask) assert(!r.refs.length);
  const ablated=make(c.raw,[]).fallback();
  assert(!ablated.refs.length);
  if(c.method) assert.notEqual(r.body,ablated.body);
 }catch(err){failures++; console.error(c.goal,c.raw,r.body,err.message)}
}
const raw='这是一段原话'.repeat(100), e=make(raw);
const body=raw+'，定位首次异常。';
for(const answer of [body,JSON.stringify({body}),JSON.stringify({body,refs:[{},null,{id:'M9'}]})]) assert.equal(e.receive(answer).body,body);
const ref={id:'M4',quote:'定位首次异常',why:'区分症状与成因'};
assert.equal(e.receive(JSON.stringify({body,refs:[ref,ref,{...ref,quote:'未出现在结果'},{...ref,quote:raw}]})).refs.length,1);
assert.equal(e.receive(raw).body,raw);
assert.equal(e.receive('{"question":"你希望交付什么？"}').body,'');
assert.equal(e.receive(' '),null);
assert.equal(e.receive('{"keep":true}').body,raw);
const req=e.request();
assert.equal(JSON.parse(req.user).text,raw);
for(const m of library.methods) {
 assert(req.system.includes(m.action));
 for(const id of m.sources) assert(library.sources[id].url.startsWith('https://'));
}
assert(!req.system.includes('https://'));
assert(context.codexMessage({id:2,result:{thread:{}}},req).failed);
assert.equal(context.codexMessage({id:2,result:{thread:{id:'id',ephemeral:true},isolatedDynamicTools:true}},req).params.input[0].text,req.user);
console.log('Failures:',failures);
process.exitCode=failures?1:0;
