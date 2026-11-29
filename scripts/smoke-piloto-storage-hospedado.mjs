// Teste operacional de Storage hospedado, somente contas e arquivos sintéticos.
// Requer arquivo de credenciais externo autorizado; não executado no CI público.
import assert from 'node:assert/strict';
import {readFile,lstat} from 'node:fs/promises';
import {resolve,relative,isAbsolute} from 'node:path';
import {fileURLToPath} from 'node:url';
import {randomUUID} from 'node:crypto';
const ref='evvoqgkldmpesmyyivzt',base='https://'+ref+'.supabase.co';
assert.equal(process.env.EWGEST_PILOT_PROJECT_REF,ref);
const key=process.env.EWGEST_PILOT_PUBLIC_KEY||'';
function anon(k){try{const p=JSON.parse(Buffer.from(k.split('.')[1],'base64url'));return p.ref===ref&&p.role==='anon';}catch{return false;}}
assert.ok(anon(key)||/^sb_publishable_[A-Za-z0-9_-]{20,200}$/.test(key),'Chave pública obrigatória');
const root=fileURLToPath(new URL('../',import.meta.url));
const file=resolve(process.env.EWGEST_PILOT_CREDENTIALS_FILE||root),rel=relative(root,file);
assert.ok(rel.startsWith('..')||isAbsolute(rel));
const st=await lstat(file);assert.ok(st.isFile()&&!st.isSymbolicLink());
if(process.platform!=='win32')assert.equal(st.mode&0o077,0);
const rows=(await readFile(file,'utf8')).trim().split(/\r?\n/).map(JSON.parse);
assert.ok([2,11].includes(rows.length));
const admins=rows.filter(x=>x.nivel===1);assert.equal(admins.length,2);
const [a,b]=admins;assert.notEqual(a.empresa_id,b.empresa_id);
for(const x of rows){assert.match(x.empresa_id,/^[0-9a-f-]{36}$/);assert.ok(x.empresa_id===a.empresa_id||x.empresa_id===b.empresa_id);assert.match(x.id,/^[0-9a-f-]{36}$/);}
assert.equal(new Set(rows.map(x=>x.id)).size,rows.length);
if(rows.length===11)assert.deepEqual(rows.filter(x=>x.empresa_id===a.empresa_id).map(x=>x.nivel).sort((a,b)=>a-b),[1,2,3,4,5,6,7,8,9,10]);
const call=async(path,{method='GET',token=key,body,type='application/json',extra={}}={})=>fetch(base+path,{method,headers:{apikey:key,Authorization:'Bearer '+token,'Content-Type':type,...extra},body:body===undefined?undefined:type==='application/json'?JSON.stringify(body):body,redirect:'error',signal:AbortSignal.timeout(20000)});
const ok=(r,label)=>assert.ok(r.ok,label+' HTTP '+r.status);
const deny=(r,label)=>assert.ok(!r.ok&&[400,401,403,404].includes(r.status),label+' HTTP '+r.status);
const rpc=(token,name,body)=>call('/rest/v1/rpc/'+name,{method:'POST',token,body});
async function withAccount(x,fn){
 const r=await call('/auth/v1/token?grant_type=password',{method:'POST',body:{email:x.email,password:x.password}});ok(r,'Login');const s=await r.json();assert.equal(s.user.id,x.id);
 let acquired=false;
 try{
  // Consultar inicia a sessão somente se não houver outro dispositivo.
  // Nunca substituir o administrador que possa estar operando no navegador.
  const t=await rpc(s.access_token,'ew_controlar_sessao_unica',{p_acao:'consultar'});ok(t,'Sessão');
  const status=await t.json();
  assert.equal(status.autorizado,true,'Conta sintética ocupada: encerre a sessão anterior antes do ensaio.');
  acquired=true;
  const n=await rpc(s.access_token,'ew_meu_nivel',{p_empresa_id:x.empresa_id});ok(n,'Nível');
  const access=await n.json();
  assert.equal(access.nivel,x.nivel);
  assert.equal(access.flags?.['obras.consultar'],x.nivel<=7,'Matriz de consulta divergente; preservar flags e interromper.');
  assert.equal(access.flags?.['obras.importar'],x.nivel<=3,'Matriz de importação divergente; preservar flags e interromper.');
  await fn(s.access_token);
 }finally{
  try{if(acquired)ok(await rpc(s.access_token,'ew_controlar_sessao_unica',{p_acao:'sair'}),'Saída da sessão de teste');}
  finally{ok(await call('/auth/v1/logout?scope=local',{method:'POST',token:s.access_token}),'Logout local de teste');}
 }
}
const run=randomUUID(),bucket='ewgest-piloto-importacoes',body='EWGEST PILOTO SINTETICO '+run;
const path=(company,suffix='')=>company+'/importacoes/'+run+suffix+'.txt';
const put=(token,name,upsert=false)=>call('/storage/v1/object/'+bucket+'/'+name,{method:'POST',token,body,type:'text/plain',extra:{'x-upsert':String(upsert)}});
const get=(token,name)=>call('/storage/v1/object/authenticated/'+bucket+'/'+name,{token});
const check=async(token,name)=>{const r=await get(token,name);ok(r,'Download próprio');assert.equal(await r.text(),body);};
try{
 for(const x of admins){const other=x===a?b:a;await withAccount(x,async token=>{
  ok(await put(token,path(x.empresa_id)),'Upload próprio');
  await check(token,path(x.empresa_id));
  deny(await put(token,path(other.empresa_id,'-cross')),'Upload cruzado');
  deny(await put(token,path(x.empresa_id),true),'Substituição');
  deny(await put(token,'invalido/importacoes/'+run+'.txt'),'Prefixo inválido');
 });}
 for(const x of rows){const other=x.empresa_id===a.empresa_id?b:a;await withAccount(x,async token=>{
  deny(await get(token,path(other.empresa_id)),'Leitura cruzada');
  if(x.nivel<=7)await check(token,path(x.empresa_id));else deny(await get(token,path(x.empresa_id)),'Sem consulta');
  const r=await put(token,path(x.empresa_id,'-nivel-'+x.nivel));
  if(x.nivel<=3)ok(r,'Upload autorizado');else deny(r,'Upload sem flag');
 });}
 deny(await get(key,path(a.empresa_id)),'Leitura anônima');
 deny(await put(key,path(a.empresa_id,'-anon')),'Upload anônimo');
 console.log('PASS '+(rows.length===2?'PARCIAL (2 administradores)':'11 contas / dez níveis')+': Storage hospedado, leitura e envio por empresa; arquivos sintéticos preservados, sem exclusão.');
}catch(e){console.error('FAIL: '+e.message);process.exitCode=1;}
