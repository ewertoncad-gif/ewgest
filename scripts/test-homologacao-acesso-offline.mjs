// Ensaio offline de regras puras da Edge Function, sem importar Deno nem acessar rede.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
const source=readFileSync('supabase/functions/ewgest-acesso/index.ts','utf8');
function extract(name,next){
 const start=source.indexOf('function '+name+'(');
 const end=source.indexOf(next,start+1);
 assert(start>=0 && end>start,'Função mudou; revisar extração');
 return source.slice(start,end);
}
const normalize=extract('normalizeLogin','function validName(');
const validName=extract('validName','function validPassword(');
const manager=extract('requireManager','async function requireTargetEditable(');
const fullAdmin=extract('isFullAdmin','function requireManager(');
const marker="      !caller.flags.has('usuarios.gerenciar')) {";
assert(manager.includes(marker),'Regra de produção mudou; reauditar');
const staging=manager.replace(marker,"      ![1,2].includes(caller.member.nivel_acesso) ||\n"+marker);
function load(rule){
 return vm.runInNewContext(normalize+validName+fullAdmin+rule+'\n({normalizeLogin,validName,isFullAdmin,requireManager})');
}
const prod=load(manager),hom=load(staging);
const allowed=(fn,c)=>{try{fn(c);return true}catch{return false}};
const role=n=>({1:'administrador',2:'gerenciador',3:'tecnico',4:'almoxarife'}[n]||'consulta');
for(let n=1;n<=8;n++){
 for(const flag of [false,true]){
  const c={account:{perfil:role(n),nivel_acesso:n},member:{perfil:role(n),nivel_acesso:n},flags:new Set(flag?['usuarios.gerenciar']:[])};
  assert.equal(allowed(prod.requireManager,c),flag,'Regra de produção observada');
  assert.equal(allowed(hom.requireManager,c),flag&&n<=2,'Regra adicional de homologação observada');
  assert.equal(prod.isFullAdmin(c),n===1);
  assert.equal(hom.isFullAdmin(c),n===1);
  const mismatch={...c,member:{...c.member,nivel_acesso:n===8?7:n+1}};
  assert.equal(allowed(prod.requireManager,mismatch),false);
  assert.equal(allowed(hom.requireManager,mismatch),false);
 }
}
for(const api of [prod,hom]){
 assert.equal(api.normalizeLogin('  Teste   Login  '),'Teste Login');
 assert.equal(api.normalizeLogin('Ｔｅｓｔｅ'),'Teste');
 assert.equal(api.validName('  Pessoa   Teste  '),'Pessoa Teste');
 for(const v of [null,'ab','login!','a'.repeat(101)])assert.throws(()=>api.normalizeLogin(v));
 for(const v of [null,'A','a'.repeat(101)])assert.throws(()=>api.validName(v));
}
console.log('PASS: regras puras de login e autorização; diferenças entre ambientes explicitadas; nenhuma chamada externa');
