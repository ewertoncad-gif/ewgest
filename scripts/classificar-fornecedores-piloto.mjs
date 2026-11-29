// Classificação exclusivamente no piloto, via RPC e sessão Auth real.
// Por padrão apenas verifica o plano; --apply cadastra os vínculos sintéticos.
// Não cria pedidos, não altera flags, não assume sessões de outro dispositivo.
import assert from 'node:assert/strict';
import {readFile,lstat,realpath} from 'node:fs/promises';
import {resolve,relative,isAbsolute} from 'node:path';
import {fileURLToPath} from 'node:url';
const ref='evvoqgkldmpesmyyivzt',base='https://'+ref+'.supabase.co';
assert.equal(process.env.EWGEST_PILOT_PROJECT_REF,ref,'Somente projeto isolado.');
const args=process.argv.slice(2);
assert.ok(args.length===0||(args.length===1&&args[0]==='--apply'),'Argumento inválido.');
const apply=args.length===1;
const key=process.env.EWGEST_PILOT_PUBLIC_KEY||'';
function anon(k){try{const p=JSON.parse(Buffer.from(k.split('.')[1],'base64url'));return p.ref===ref&&p.role==='anon';}catch{return false;}}
assert.ok(anon(key)||/^sb_publishable_[A-Za-z0-9_-]{20,200}$/.test(key),'Chave pública obrigatória.');
const root=await realpath(fileURLToPath(new URL('../',import.meta.url)));
const file=resolve(process.env.EWGEST_PILOT_CREDENTIALS_FILE||root);
const st=await lstat(file);assert.ok(st.isFile()&&!st.isSymbolicLink(),'Arquivo externo regular obrigatório.');
const rel=relative(root,await realpath(file));
assert.ok(rel.startsWith('..'+(process.platform==='win32'?'\\':'/'))||isAbsolute(rel),'Credenciais fora do Git.');
if(process.platform!=='win32')assert.equal(st.mode&0o077,0,'Arquivo protegido obrigatório.');
const rows=(await readFile(file,'utf8')).trim().split(/\r?\n/).map(JSON.parse);
assert.ok([2,11].includes(rows.length));
const admins=rows.filter(x=>x.nivel===1);
assert.equal(admins.length,2);assert.equal(new Set(admins.map(x=>x.empresa_id)).size,2);
const uuid=x=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(x);
for(const x of admins)assert.ok(uuid(x.id)&&uuid(x.empresa_id)&&typeof x.email==='string'&&typeof x.password==='string');
const call=(path,{method='GET',token=key,body}={})=>fetch(base+path,{method,headers:{apikey:key,Authorization:'Bearer '+token,'Content-Type':'application/json'},body:body===undefined?undefined:JSON.stringify(body),redirect:'error',signal:AbortSignal.timeout(20000)});
const check=(r,label)=>assert.ok(r.ok,label+' HTTP '+r.status);
const rpc=(token,name,body)=>call('/rest/v1/rpc/'+name,{method:'POST',token,body});
async function getRpc(token,name,body){const r=await rpc(token,name,body);check(r,name);return r.json();}
async function withAccount(x,fn){
 const r=await call('/auth/v1/token?grant_type=password',{method:'POST',body:{email:x.email,password:x.password}});
 check(r,'Login sintético');const s=await r.json();assert.equal(s.user.id,x.id);
 let acquired=false;
 try{
  const status=await getRpc(s.access_token,'ew_controlar_sessao_unica',{p_acao:'consultar'});
  assert.equal(status.autorizado,true,'Conta ocupada: não substituir sessão existente.');
  acquired=true;
  const access=await getRpc(s.access_token,'ew_meu_nivel',{p_empresa_id:x.empresa_id});
  assert.equal(access.nivel,1);assert.equal(access.flags?.['compras.gerenciar_grupos'],true);
  await fn(s.access_token);
 }finally{
  try{if(acquired)check(await rpc(s.access_token,'ew_controlar_sessao_unica',{p_acao:'sair'}),'Saída');}
  finally{check(await call('/auth/v1/logout?scope=local',{method:'POST',token:s.access_token}),'Logout local');}
 }
}
function plan(catalog,label){
 assert.ok(Array.isArray(catalog.grupos)&&Array.isArray(catalog.fornecedores),'Catálogo inválido.');
 const groups=catalog.grupos.filter(g=>g.codigo==='PERFIS'&&g.ativo);
 assert.equal(groups.length,1);assert.ok(uuid(groups[0].id));
 const group=groups[0].id,items=[];
 for(const suffix of ['01','02']){
  const matches=catalog.fornecedores.filter(f=>f.nome==='FORNECEDOR SINTETICO '+label+' - PERFIS '+suffix&&f.ativo);
  assert.equal(matches.length,1,'Fornecedor sintético ausente ou duplicado.');
  const f=matches[0];assert.ok(uuid(f.id)&&Array.isArray(f.grupos)&&f.grupos.every(uuid));
  items.push({id:f.id,groups:[...new Set([...f.grupos,group])].sort(),needs:!f.grupos.includes(group)});
 }
 return {group,items};
}
try{
 // Identifica a empresa pelo nome oficial, nunca pela ordem do arquivo.
 const labels=new Set();
 for(const x of admins)await withAccount(x,async token=>{
  const res=await call('/rest/v1/empresas?select=id,nome&id=eq.'+x.empresa_id,{token});
  check(res,'Empresa');const companies=await res.json();assert.equal(companies.length,1);
  assert.equal(companies[0].id,x.empresa_id);
  const m=/^EWGEST PILOTO SINTETICO ([AB])$/.exec(companies[0].nome);
  assert.ok(m&&!labels.has(m[1]),'Empresa fora do piloto ou repetida.');labels.add(m[1]);x.label=m[1];
  const other=admins.find(y=>y!==x);
  const denied=await rpc(token,'ew_compras_grupos_catalogo',{p_empresa_id:other.empresa_id});
  assert.ok(!denied.ok&&denied.status>=400&&denied.status<500,'Consulta cruzada não foi negada.');
  plan(await getRpc(token,'ew_compras_grupos_catalogo',{p_empresa_id:x.empresa_id}),x.label);
 });
 assert.equal(labels.size,2);
 for(const x of admins)await withAccount(x,async token=>{
  const payload={p_empresa_id:x.empresa_id};
  const p=plan(await getRpc(token,'ew_compras_grupos_catalogo',payload),x.label);
  if(apply){
   for(const f of p.items.filter(f=>f.needs)){
    check(await rpc(token,'ew_compras_salvar_grupos_fornecedor',{...payload,p_fornecedor_id:f.id,p_grupos:f.groups}),'Classificação de fornecedor');
   }
   const after=plan(await getRpc(token,'ew_compras_grupos_catalogo',payload),x.label);
   assert.ok(after.items.every(f=>!f.needs),'Classificação incompleta.');
   assert.deepEqual(after.items.map(f=>f.groups),p.items.map(f=>f.groups),'Vínculos anteriores alterados.');
  }
  console.log((apply?'PASS classificação':'PLANO somente leitura')+' empresa '+x.label+': '+p.items.length+' fornecedores sintéticos, '+p.items.filter(f=>f.needs).length+' vínculos novos.');
 });
}catch{
 console.error('Classificação interrompida. Confira a sessão e os vínculos no piloto antes de repetir. Nenhuma credencial registrada.');
 process.exitCode=1;
}
