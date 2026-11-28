// Isolated, synthetic recovery experiment using real Auth and Storage APIs.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
const envFile=process.argv[2];assert.ok(envFile,'Arquivo de configuração local obrigatório');
const config=Object.fromEntries((await readFile(envFile,'utf8')).split(/\r?\n/).filter(x=>/^[A-Z_]+="/.test(x)).map(x=>{const i=x.indexOf('=');return [x.slice(0,i),JSON.parse(x.slice(i+1))];}));
const {API_URL,ANON_KEY,SERVICE_ROLE_KEY,DB_URL}=config;
const api=new URL(API_URL),db=new URL(DB_URL);
assert.equal(api.protocol,'http:');assert.ok(['127.0.0.1','localhost'].includes(api.hostname)&&api.port==='54321');
assert.ok(['127.0.0.1','localhost'].includes(db.hostname)&&db.port==='54322');
assert.ok(ANON_KEY&&SERVICE_ROLE_KEY&&ANON_KEY!==SERVICE_ROLE_KEY);
function cmd(name,args,input){
 const q=spawnSync(name,args,{input,maxBuffer:16*1024*1024});
 if(q.status!==0)throw Error(name+' falhou (saída não publicada para proteger credenciais)');
 return q.stdout;
}
const ids=cmd('docker',['ps','--filter','name=supabase_db_','--format','{{.ID}}']).toString().trim().split(/\s+/).filter(Boolean);
assert.equal(ids.length,1,'Somente uma instância local de banco é permitida');
const docker=(args,input)=>cmd('docker',['exec','-i',ids[0],...args],input);
const sql=text=>docker(['psql','-X','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-qAt'],text).toString().trim();
assert.equal(sql('SELECT count(*) FROM auth.users;'), '0','Banco local deve estar vazio');
async function request(path,{method='GET',token=ANON_KEY,key=ANON_KEY,body,binary=false}={}){
 const headers={apikey:key,Authorization:'Bearer '+token};
 if(body!==undefined)headers['Content-Type']=Buffer.isBuffer(body)?'application/octet-stream':'application/json';
 const res=await fetch(new URL(path,api),{method,headers,body:body===undefined?undefined:Buffer.isBuffer(body)?body:JSON.stringify(body),redirect:'error',signal:AbortSignal.timeout(20000)});
 const buffer=Buffer.from(await res.arrayBuffer());
 if(binary)return {status:res.status,ok:res.ok,buffer};
 let data;try{data=JSON.parse(buffer.toString());}catch{data=null;}
 return {status:res.status,ok:res.ok,data};
}
const admin=(path,method,body)=>request(path,{method,body,key:SERVICE_ROLE_KEY,token:SERVICE_ROLE_KEY});
const expect=(q,label)=>{assert.ok(q.ok,label+' HTTP '+q.status);return q.data;};
const deny=(q,label)=>assert.ok(!q.ok&&q.status>=400&&q.status<500,label+' HTTP '+q.status);
const password='Synthetic-'+randomUUID()+'!9';
const suffix=randomUUID().slice(0,8);
const emailA='a-'+suffix+'@example.com',emailB='b-'+suffix+'@example.com';
const a=expect(await admin('/auth/v1/admin/users','POST',{email:emailA,password,email_confirm:true}),'Criar A');
const b=expect(await admin('/auth/v1/admin/users','POST',{email:emailB,password,email_confirm:true}),'Criar B');
assert.match(a.id,/^[a-f0-9-]{36}$/);assert.match(b.id,/^[a-f0-9-]{36}$/);assert.notEqual(a.id,b.id);
const login=async email=>expect(await request('/auth/v1/token?grant_type=password',{method:'POST',body:{email,password}}),'Login sintético');
const sa=await login(emailA),sb=await login(emailB);assert.equal(sa.user.id,a.id);assert.equal(sb.user.id,b.id);
const bucket='ewgest-recovery-ci';
expect(await admin('/storage/v1/bucket','POST',{id:bucket,name:bucket,public:false}),'Criar bucket privado');
sql(`CREATE POLICY ci_recovery_select ON storage.objects FOR SELECT TO authenticated USING (bucket_id='ewgest-recovery-ci' AND (storage.foldername(name))[1]=auth.uid()::text);
CREATE POLICY ci_recovery_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id='ewgest-recovery-ci' AND (storage.foldername(name))[1]=auth.uid()::text);
CREATE POLICY ci_recovery_delete ON storage.objects FOR DELETE TO authenticated USING (bucket_id='ewgest-recovery-ci' AND (storage.foldername(name))[1]=auth.uid()::text);`);
const path=bucket+'/'+a.id+'/documento.bin';
const body=Buffer.from('Documento sintético EWGEST '+randomUUID());
const upload=token=>request('/storage/v1/object/'+path,{method:'POST',token,body});
const download=token=>request('/storage/v1/object/authenticated/'+path,{token,binary:true});
expect(await upload(sa.access_token),'Upload A');
const exported=await download(sa.access_token);assert.ok(exported.ok);assert.deepEqual(exported.buffer,body);
const hash=createHash('sha256').update(exported.buffer).digest('hex');
deny(await download(sb.access_token),'Download B');
deny(await upload(sb.access_token),'Upload B');
deny(await download(ANON_KEY),'Download anônimo');
// Auth backup of only the two synthetic accounts. Do not preserve sessions or refresh tokens.
const dump=docker(['pg_dump','-U','postgres','-d','postgres','-Fc','--data-only','-t','auth.users','-t','auth.identities']);
assert.ok(dump.length>0);
const identities=sql("SELECT count(*) FROM auth.identities WHERE user_id IN ('"+a.id+"','"+b.id+"');");assert.equal(identities,'2');
expect(await request('/auth/v1/logout?scope=global',{method:'POST',token:sa.access_token}),'Revogar sessões A');
expect(await request('/auth/v1/logout?scope=global',{method:'POST',token:sb.access_token}),'Revogar sessões B');
deny(await request('/auth/v1/token?grant_type=refresh_token',{method:'POST',body:{refresh_token:sa.refresh_token}}),'Refresh revogado');
// Delete bytes through Storage API before deleting the accounts, never directly from storage.objects.
expect(await admin('/storage/v1/object/'+bucket,'DELETE',{prefixes:[a.id+'/documento.bin']}),'Remover objeto');
expect(await admin('/auth/v1/admin/users/'+a.id,'DELETE'),'Remover A');
expect(await admin('/auth/v1/admin/users/'+b.id,'DELETE'),'Remover B');
assert.equal(sql('SELECT count(*) FROM auth.users;'),'0');
docker(['pg_restore','-U','postgres','-d','postgres','--data-only','--exit-on-error'],dump);
assert.equal(sql('SELECT count(*) FROM auth.users;'),'2');
assert.equal(sql("SELECT count(*) FROM auth.identities WHERE user_id IN ('"+a.id+"','"+b.id+"');"),identities);
const ra=await login(emailA),rb=await login(emailB);
assert.equal(ra.user.id,a.id);assert.equal(rb.user.id,b.id);
deny(await download(ra.access_token),'Arquivo ausente antes da recuperação');
expect(await request('/storage/v1/object/'+path,{method:'POST',token:ra.access_token,body:exported.buffer}),'Restaurar bytes');
const restored=await download(ra.access_token);
assert.ok(restored.ok);assert.equal(createHash('sha256').update(restored.buffer).digest('hex'),hash);
deny(await download(rb.access_token),'Download cruzado após recuperar');
deny(await download(ANON_KEY),'Anônimo após recuperar');
deny(await request('/auth/v1/token?grant_type=refresh_token',{method:'POST',body:{refresh_token:sa.refresh_token}}),'Refresh original após recuperar');
console.log('PASS: Auth local, dois UUIDs preservados, login após restauração, refresh revogado, Storage privado recuperado e acesso cruzado negado');
