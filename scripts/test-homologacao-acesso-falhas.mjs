// Ensaio offline do handler versionado. Auth, tabelas e requisições são fictícios.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
const source=readFileSync('supabase/functions/ewgest-acesso/index.ts','utf8');
const start=source.indexOf('Deno.serve(async (req) => {');
assert(start>=0,'Handler mudou; revisar fixture');
const handlerSource=source.slice(start);
const caller={user:{id:'admin-fixture'},account:{empresa_id:'empresa-fixture',nivel_acesso:1},member:{nivel_acesso:1}};
const target={usuario_id:'usuario-fixture',empresa_id:'empresa-fixture',login:'original',nome:'Pessoa Teste',perfil:'tecnico',nivel_acesso:3,ativo:true,excluido_em:null};
function fixture(action,failures=[]){
 let handler;
 const initial=action==='criar'?{auth:false,ban:false,account:null,member:null}:{auth:true,ban:action==='reativar',account:{...target,ativo:action!=='reativar'},member:action==='reativar'?null:{perfil:'tecnico',nivel_acesso:3}};
 const state=structuredClone(initial),calls=[];
 const fail=key=>{calls.push(key);return failures.includes(key)};
 const err={message:'falha sintética'};
 const table=name=>{
  let op='select',values;
  const key=name==='usuarios_login'?'account':name==='usuarios_empresas'?'member':null;
  assert(key,'Tabela inesperada');
  const exec=()=>{
   if(fail(key+'.'+op))return {error:err,data:null};
   if(op==='select')return {data:null,error:null};
   if(op==='delete')state[key]=null;
   if(op==='insert'||op==='upsert')state[key]={...values};
   if(op==='update'&&state[key])Object.assign(state[key],values);
   return {data:null,error:null};
  };
  const chain={select(){op='select';return chain},insert(v){op='insert';values=v;return chain},update(v){op='update';values=v;return chain},upsert(v){op='upsert';values=v;return chain},delete(){op='delete';return chain},eq(){return chain},neq(){return chain},is(){return chain},maybeSingle(){return Promise.resolve(exec())},then(resolve,reject){return Promise.resolve(exec()).then(resolve,reject)}};
  return chain;
 };
 const admin={from:table,auth:{admin:{
  async createUser(){if(fail('auth.create'))return {error:err};state.auth=true;return {data:{user:{id:'usuario-fixture'}},error:null}},
  async deleteUser(){if(fail('auth.delete'))return {error:err};state.auth=false;return {error:null}},
  async updateUserById(id,values){if(fail('auth.update'))return {error:err};state.ban=values.ban_duration!=='none';return {error:null}}
 }}};
 const globals={Deno:{serve(fn){handler=fn}},admin,Error,crypto:{randomUUID:()=> 'fixture-only'},allowedOrigins:new Set(),reply:(status,body)=>({status,body}),accountForToken:async()=>caller,requireManager:()=>{},targetAccount:async()=>({...state.account}),isFullAdmin:()=>true,normalizeLogin:v=>v,validName:v=>v,normalizeLevel:v=>v,validPassword:v=>v,levelProfiles:{3:'tecnico',4:'almoxarife'}};
 vm.runInNewContext(handlerSource,globals);
 assert.equal(typeof handler,'function');
 const payload={acao:action,usuario_id:target.usuario_id,login:'novo login',nome:'Pessoa Nova',nivel_acesso:4,senha:'fixture-only'};
 return {state,calls,run:()=>handler({method:'POST',headers:{get:()=>null},text:async()=>JSON.stringify(payload)})};
}
const aligned=s=>s.auth&&s.account?.ativo&&!s.account.excluido_em&&s.member&&s.account.perfil===s.member.perfil&&s.account.nivel_acesso===s.member.nivel_acesso&&!s.ban;
for(const action of ['criar','editar','desativar','reativar','excluir']){
 const f=fixture(action);const response=await f.run();assert.equal(response.status,action==='criar'?201:200);
 if(['criar','editar','reativar'].includes(action))assert(aligned(f.state));
 else {assert.equal(f.state.account.ativo,false);assert.equal(f.state.member,null);assert.equal(f.state.ban,true);assert.equal(f.state.auth,true);}
 if(action==='excluir'){assert(f.state.account.excluido_em);assert.equal(f.state.account.excluido_por,caller.user.id);}
}
for(const failure of ['auth.create','account.insert','member.insert']){
 const f=fixture('criar',[failure]);assert.equal((await f.run()).status,400);assert.equal(f.state.auth,false);assert.equal(f.state.account,null);assert.equal(f.state.member,null);
}
const cases=[
 ['criar',['member.insert','account.delete'],s=>s.account!==null],
 ['editar',['account.update'],s=>s.account.login==='original'&&s.member.nivel_acesso===3],
 ['editar',['member.update'],s=>s.account.nivel_acesso!==s.member.nivel_acesso],
 ['desativar',['auth.update'],s=>s.account.ativo&&s.member!==null&&!s.ban],
 ['desativar',['member.delete'],s=>s.ban&&s.account.ativo&&s.member!==null],
 ['desativar',['account.update'],s=>s.ban&&s.account.ativo&&s.member===null],
 ['reativar',['auth.update'],s=>s.ban&&!s.account.ativo&&s.member===null],
 ['reativar',['member.upsert'],s=>!s.ban&&!s.account.ativo&&s.member===null],
 ['reativar',['account.update'],s=>!s.ban&&!s.account.ativo&&s.member!==null],
 ['excluir',['member.delete'],s=>s.ban&&s.account.ativo],
 ['excluir',['account.update'],s=>s.auth&&s.ban&&s.member===null&&!s.account.excluido_em]
];
for(const [action,failures,expected] of cases){
 const f=fixture(action,failures);assert.equal((await f.run()).status,400);assert(expected(f.state),'Estado inesperado: '+action+' / '+failures.join(','));
}
console.log('PASS: 5 fluxos completos, 3 falhas de criação com compensação e 11 falhas intermediárias caracterizadas. Estados parciais não são correções aprovadas.');
