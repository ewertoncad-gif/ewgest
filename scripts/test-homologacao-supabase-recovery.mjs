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
// Real EWGEST session and permission routines with synthetic company membership.
sql(await readFile(new URL('./test-homologacao-supabase-sessao.sql',import.meta.url),'utf8'));
const ea=randomUUID(),eb=randomUUID();
sql(`INSERT INTO public.usuarios_login VALUES ('${a.id}','${ea}','gerente',true,NULL,2),('${b.id}','${eb}','consulta',true,NULL,6);
INSERT INTO public.usuarios_empresas VALUES ('${a.id}','${ea}','gerente',2),('${b.id}','${eb}','consulta',6);
INSERT INTO public.ew_niveis_permissoes VALUES ('${ea}',2,'financeiro.consultar',true),('${eb}',6,'financeiro.consultar',true);
INSERT INTO public.ew_ci_documentos VALUES ('${randomUUID()}','${ea}','empresa A'),('${randomUUID()}','${eb}','empresa B');`);
const controle=(token,p_acao)=>request('/rest/v1/rpc/ew_controlar_sessao_unica',{method:'POST',token,body:{p_acao}});
const docs=token=>request('/rest/v1/ew_ci_documentos?select=empresa_id,descricao',{token});
const exigir=token=>request('/rest/v1/rpc/ew_exigir_sessao_atual',{method:'POST',token,body:{}});
let pronto=false;for(let i=0;i<20;i++){const q=await controle(sa.access_token,'consultar');if(q.ok){pronto=true;break;}await new Promise(r=>setTimeout(r,500));}assert.ok(pronto,'Cache PostgREST não atualizado');
assert.equal(expect(await controle(sb.access_token,'assumir'),'Sessão B').autorizado,true);
assert.deepEqual(expect(await docs(sa.access_token),'Documentos A'),[{empresa_id:ea,descricao:'empresa A'}]);
assert.deepEqual(expect(await docs(sb.access_token),'Documentos B'),[{empresa_id:eb,descricao:'empresa B'}]);
const second=await login(emailA);
assert.equal(expect(await controle(second.access_token,'consultar'),'Segundo login consulta').autorizado,false);
assert.equal(expect(await controle(second.access_token,'assumir'),'Segundo login assume').autorizado,true);
deny(await exigir(sa.access_token),'Sessão antiga substituída');
assert.deepEqual(expect(await docs(sa.access_token),'Sessão substituída sem documentos'),[]);
assert.equal(expect(await controle(sa.access_token,'assumir'),'Primeira sessão reassume').autorizado,true);
deny(await exigir(second.access_token),'Segunda sessão substituída');
sql(`UPDATE public.ew_niveis_permissoes SET permitido=false WHERE empresa_id='${ea}' AND nivel=2;`);
assert.deepEqual(expect(await docs(sa.access_token),'Flag revogada'),[]);
sql(`UPDATE public.ew_niveis_permissoes SET permitido=true WHERE empresa_id='${ea}' AND nivel=2;`);
assert.deepEqual(expect(await docs(sa.access_token),'Flag restaurada'),[{empresa_id:ea,descricao:'empresa A'}]);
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
deny(await exigir(sa.access_token),'JWT antigo não autoriza após revogação');
const oldDocs=await docs(sa.access_token);if(oldDocs.ok)assert.deepEqual(oldDocs.data,[]);else deny(oldDocs,'JWT revogado sem documentos');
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
assert.equal(expect(await controle(ra.access_token,'assumir'),'Sessão recuperada A').autorizado,true);
assert.equal(expect(await controle(rb.access_token,'assumir'),'Sessão recuperada B').autorizado,true);
assert.deepEqual(expect(await docs(ra.access_token),'Dados recuperados A'),[{empresa_id:ea,descricao:'empresa A'}]);
assert.deepEqual(expect(await docs(rb.access_token),'Dados recuperados B'),[{empresa_id:eb,descricao:'empresa B'}]);
deny(await exigir(sa.access_token),'JWT original não readquire acesso após restauração');
deny(await download(ra.access_token),'Arquivo ausente antes da recuperação');
expect(await request('/storage/v1/object/'+path,{method:'POST',token:ra.access_token,body:exported.buffer}),'Restaurar bytes');
const restored=await download(ra.access_token);
assert.ok(restored.ok);assert.equal(createHash('sha256').update(restored.buffer).digest('hex'),hash);
deny(await download(rb.access_token),'Download cruzado após recuperar');
deny(await download(ANON_KEY),'Anônimo após recuperar');
deny(await request('/auth/v1/token?grant_type=refresh_token',{method:'POST',body:{refresh_token:sa.refresh_token}}),'Refresh original após recuperar');
console.log('PASS: Auth local, dois UUIDs preservados, login após restauração, refresh revogado, Storage privado recuperado e acesso cruzado negado');

// Run the exact hosted import policies against real local Auth, with all ten levels.
// The earlier recovery fixture is left intact; the import policies are isolated by bucket.
const pilotBucket='ewgest-piloto-importacoes';
expect(await admin('/storage/v1/bucket','POST',{id:pilotBucket,name:pilotBucket,public:false}),'Criar bucket de importações');
const migration=await readFile(new URL('../database/pilot/09_storage_importacoes_sinteticas.sql',import.meta.url),'utf8');
const start=migration.indexOf(' pred := format('),end=migration.indexOf(' -- Sem UPDATE/DELETE;',start);
assert.ok(start>=0&&end>start,'Bloco de políticas ausente');
const policyBlock=migration.slice(start,end);
assert.equal((policyBlock.match(/CREATE POLICY/g)||[]).length,2);
sql(`DO $pilot$ DECLARE a uuid:='${ea}'; b uuid:='${eb}'; pred text; BEGIN
${policyBlock}
END $pilot$;
INSERT INTO public.ew_niveis_permissoes
SELECT e,n,k,CASE WHEN k='obras.consultar' THEN n<=7 ELSE n<=3 END
FROM (VALUES ('${ea}'::uuid),('${eb}'::uuid)) AS empresas(e)
CROSS JOIN generate_series(1,10) n CROSS JOIN (VALUES ('obras.consultar'),('obras.importar')) AS flags(k);`);
const importPath=(e,n)=>pilotBucket+'/'+e+'/importacoes/'+n+'.txt';
const importPut=(token,p)=>request('/storage/v1/object/'+p,{method:'POST',token,body});
const importGet=(token,p)=>request('/storage/v1/object/authenticated/'+p,{token,binary:true});
const basePath=importPath(ea,'base');
expect(await importPut(ra.access_token,basePath),'Importação A');
assert.deepEqual((await importGet(ra.access_token,basePath)).buffer,body);
deny(await importGet(rb.access_token,basePath),'Importação cruzada B');
deny(await importPut(rb.access_token,importPath(ea,'cross')),'Envio cruzado B');
deny(await importPut(ra.access_token,pilotBucket+'/invalido/importacoes/teste.txt'),'Prefixo inválido');
deny(await importGet(second.access_token,basePath),'Sessão antiga');
deny(await importGet(ANON_KEY,basePath),'Anônimo');
// Exact SELECT policies from migration 13; disposable tables and real local Auth only.
// This is not a hosted login test, nor a full stock-movement schema test.
const stockMigration=await readFile(new URL('../database/pilot/13_leitura_estoque_fornecedores_sinteticos.sql',import.meta.url),'utf8');
const stockTables=['ew_estoque_movimentacoes','ew_estoque_obras_movimentos','ew_locais_fisicos'];
const stockPolicies=[...stockMigration.matchAll(/CREATE POLICY piloto_(?:estoque_leitura|estoque_obra_leitura|locais_leitura)[\s\S]*?;/g)].map(m=>m[0]);
assert.equal(stockPolicies.length,3);
for(const t of stockTables){
 sql(`CREATE TABLE public.${t}(empresa_id uuid NOT NULL, descricao text NOT NULL);
 ALTER TABLE public.${t} ENABLE ROW LEVEL SECURITY;
 REVOKE ALL ON public.${t} FROM PUBLIC,anon,authenticated,service_role;
 GRANT SELECT ON public.${t} TO authenticated;
 INSERT INTO public.${t} VALUES ('${ea}','sintetico A'),('${eb}','sintetico B');`);
}
sql(stockPolicies.join('\n'));
const stockLevels=[1,2,3,4,6,7]; // internal level identifiers, not display order
// Minimal fixture flags representing the currently configured stock and purchasing roles.
sql(`INSERT INTO public.ew_niveis_permissoes
 SELECT e,n,k,CASE WHEN k='estoque.consultar' THEN n IN(1,2,3,4,6,7) ELSE n<=7 END
 FROM (VALUES ('${ea}'::uuid),('${eb}'::uuid)) AS empresas(e)
 CROSS JOIN generate_series(1,10) n CROSS JOIN (VALUES ('estoque.consultar'),('compras.consultar')) AS flags(k);
 NOTIFY pgrst,'reload schema';`);
const stockRead=(token,t)=>request('/rest/v1/'+t+'?select=empresa_id,descricao',{token});
// Cache reload is asynchronous; check every relation, not just the first.
// Retry only the known missing-schema-cache response, never authorization errors.
async function waitSchema(label,probe){
 for(let i=0;i<40;i++){
  const q=await probe();
  if(q.ok)return;
  assert.ok((q.status===404&&q.data?.code==='PGRST205')||(q.status===404&&q.data?.code==='PGRST202'),label+' HTTP '+q.status+' código '+String(q.data?.code||'ausente'));
  await new Promise(r=>setTimeout(r,500));
 }
 throw Error('Cache PostgREST não atualizado: '+label);
}
for(const t of stockTables)await waitSchema(t,()=>stockRead(ra.access_token,t));
for(const t of stockTables){
 assert.deepEqual(expect(await stockRead(ra.access_token,t),'Estoque A'),[{empresa_id:ea,descricao:'sintetico A'}]);
 assert.deepEqual(expect(await stockRead(rb.access_token,t),'Estoque B'),[{empresa_id:eb,descricao:'sintetico B'}]);
 deny(await stockRead(ANON_KEY,t),'Estoque anônimo');
 deny(await request('/rest/v1/'+t,{method:'POST',token:ra.access_token,body:{empresa_id:ea,descricao:'escrita indevida'}}),'Escrita direta negada');
}
sql(`UPDATE public.ew_niveis_permissoes SET permitido=false WHERE empresa_id='${ea}' AND nivel=2 AND chave='estoque.consultar';`);
assert.deepEqual(expect(await stockRead(ra.access_token,stockTables[0]),'Flag revogada'),[]);
sql(`UPDATE public.ew_niveis_permissoes SET permitido=true WHERE empresa_id='${ea}' AND nivel=2 AND chave='estoque.consultar';`);
assert.deepEqual(expect(await stockRead(ra.access_token,stockTables[0]),'Flag restaurada'),[{empresa_id:ea,descricao:'sintetico A'}]);
for(let n=1;n<=10;n++){
 const email='nivel-'+n+'-'+suffix+'@example.com';
 const u=expect(await admin('/auth/v1/admin/users','POST',{email,password,email_confirm:true}),'Criar nível '+n);
 assert.match(u.id,/^[a-f0-9-]{36}$/);
 sql(`INSERT INTO public.usuarios_login VALUES ('${u.id}','${ea}','consulta',true,NULL,${n});
 INSERT INTO public.usuarios_empresas VALUES ('${u.id}','${ea}','consulta',${n});`);
 const session=await login(email),token=session.access_token;
 assert.equal(session.user.id,u.id);
 assert.equal(expect(await controle(token,'assumir'),'Sessão nível '+n).autorizado,true);
 for(const t of stockTables){
  const permitted=t==='ew_locais_fisicos'?n<=7:stockLevels.includes(n);
  assert.deepEqual(expect(await stockRead(token,t),'Leitura estoque nível '+n+' '+t),permitted?[{empresa_id:ea,descricao:'sintetico A'}]:[]);
 }
 const get=await importGet(token,basePath);
 if(n<=7){assert.ok(get.ok,'Leitura nível '+n);assert.deepEqual(get.buffer,body);}else deny(get,'Leitura nível '+n);
 const put=await importPut(token,importPath(ea,'nivel-'+n));
 if(n<=3)expect(put,'Envio nível '+n);else deny(put,'Envio nível '+n);
 deny(await importPut(token,importPath(eb,'cross-'+n)),'Envio outra empresa nível '+n);
 expect(await request('/auth/v1/logout?scope=global',{method:'POST',token}),'Logout nível '+n);
 deny(await importGet(token,basePath),'Sessão revogada nível '+n);
 for(const t of stockTables){const revoked=await stockRead(token,t);if(revoked.ok)assert.deepEqual(revoked.data,[]);else deny(revoked,'Estoque após logout nível '+n);}
}
console.log('PASS: políticas de importação da migração 09 em Auth/Storage local reais, dez níveis, empresas cruzadas e sessão revogada. Não é homologação hospedada.');

console.log('PASS: políticas exatas de leitura de estoque 13, Auth local real, dez níveis, isolamento A/B, revogação e negação de escrita direta.');

 // Test the exact legacy receipt RPC against real local Auth, never hosted data.
const receiptMigration=await readFile(new URL('../database/pilot/15_flag_recebimento_legado.sql',import.meta.url),'utf8');
const receiptDefinition=receiptMigration.match(/CREATE OR REPLACE FUNCTION public\.ew_quantidades_recebidas_obra[\s\S]*?\$function\$;/)?.[0];
assert.ok(receiptDefinition,'Definição candidata ausente');
const obraA=randomUUID(),obraB=randomUUID(),expense=randomUUID(),expenseItem=randomUUID(),variation=randomUUID();
sql(`CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid NOT NULL);
CREATE TABLE public.ew_obra_despesas(id uuid PRIMARY KEY,empresa_id uuid,status text);
CREATE TABLE public.ew_obra_despesas_itens(id uuid PRIMARY KEY,empresa_id uuid,despesa_id uuid);
CREATE TABLE public.ew_nfe_recebimentos(empresa_id uuid,obra_id uuid,despesa_item_id uuid,variacao_id uuid,comprimento_mm integer,unidade text,quantidade numeric,estornado_em timestamptz);
ALTER TABLE public.obras ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_obra_despesas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_obra_despesas_itens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_nfe_recebimentos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.obras,public.ew_obra_despesas,public.ew_obra_despesas_itens,public.ew_nfe_recebimentos FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO public.obras VALUES ('${obraA}','${ea}'),('${obraB}','${eb}');
INSERT INTO public.ew_obra_despesas VALUES ('${expense}','${ea}','aprovada');
INSERT INTO public.ew_obra_despesas_itens VALUES ('${expenseItem}','${ea}','${expense}');
INSERT INTO public.ew_nfe_recebimentos VALUES
 ('${ea}','${obraA}','${expenseItem}','${variation}',6000,'BARRA',3,NULL),
 ('${ea}','${obraA}','${expenseItem}','${variation}',6000,'BARRA',7,NULL),
 ('${ea}','${obraA}','${expenseItem}','${variation}',6000,'BARRA',100,now());
${receiptDefinition}
REVOKE ALL ON FUNCTION public.ew_quantidades_recebidas_obra(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_quantidades_recebidas_obra(uuid,uuid) TO authenticated;
UPDATE public.usuarios_empresas SET perfil='administrador' WHERE usuario_id='${a.id}';
UPDATE public.usuarios_login SET perfil='administrador' WHERE usuario_id='${a.id}';
INSERT INTO public.ew_niveis_permissoes VALUES ('${ea}',2,'estoque.receber',true);
NOTIFY pgrst,'reload schema';`);
const receipt=(token,company,work)=>request('/rest/v1/rpc/ew_quantidades_recebidas_obra',{method:'POST',token,body:{p_empresa_id:company,p_obra_id:work}});
await waitSchema('RPC de recebimento',()=>receipt(ra.access_token,ea,obraA));
const expectedReceipt=[{variacao_id:variation,comprimento_mm:6000,unidade:'BARRA',quantidade:10}];
assert.deepEqual(expect(await receipt(ra.access_token,ea,obraA),'Recebimento autorizado'),expectedReceipt);
deny(await receipt(ra.access_token,ea,obraB),'Obra cruzada');
deny(await receipt(rb.access_token,ea,obraA),'Empresa cruzada');
deny(await receipt(ANON_KEY,ea,obraA),'Anônimo');
sql(`UPDATE public.ew_niveis_permissoes SET permitido=false WHERE empresa_id='${ea}' AND nivel=2 AND chave='estoque.receber';`);
deny(await receipt(ra.access_token,ea,obraA),'Perfil sem flag de recebimento');
sql(`UPDATE public.ew_niveis_permissoes SET permitido=true WHERE empresa_id='${ea}' AND nivel=2 AND chave='estoque.receber';`);
assert.deepEqual(expect(await receipt(ra.access_token,ea,obraA),'Flag restaurada'),expectedReceipt);
console.log('PASS: recebimento legado respeita sessão, flag, perfil, empresa/obra e exclui entradas estornadas. Fixture local.');

 // Exact candidate shipment routine, disposable fixture with real local Auth.
const shipmentMigration=await readFile(new URL('../database/pilot/16_flag_expedicao_legado.sql',import.meta.url),'utf8');
const shipmentDefinition=shipmentMigration.match(/CREATE OR REPLACE FUNCTION public\.registrar_saida_producao[\s\S]*?\$function\$\s*;/)?.[0];
assert.ok(shipmentDefinition,'Definição de saída ausente');
const itemA=randomUUID(),itemB=randomUUID(),tipA=randomUUID(),tipB=randomUUID(),shipmentId=randomUUID();
sql(`CREATE TABLE public.tipologias(id uuid PRIMARY KEY,empresa_id uuid);
CREATE TABLE public.esquadrias(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,tipologia_id uuid,descricao text,qtd_liberada integer);
CREATE TABLE public.saidas_producao(id uuid PRIMARY KEY,esquadria_id uuid,tipo text,quantidade integer,data_saida date,usuario_id uuid,cancelado_em timestamptz);
CREATE TABLE public.esquadrias_saida_config(esquadria_id uuid PRIMARY KEY,folhas_por_unidade integer,configurado_por uuid);
CREATE TABLE public.liberacoes_corte(esquadria_id uuid,tipo_componente text,quantidade integer,data_liberacao date,cancelado_em timestamptz);
CREATE TABLE public.romaneios(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,criado_por uuid,status text,criado_em timestamptz);
CREATE SCHEMA ew_expedicao_interna;
CREATE FUNCTION ew_expedicao_interna.estado_item(uuid) RETURNS text LANGUAGE sql AS 'SELECT NULL::text';
DO $acl$ DECLARE t text; BEGIN FOREACH t IN ARRAY ARRAY['tipologias','esquadrias','saidas_producao','esquadrias_saida_config','liberacoes_corte','romaneios'] LOOP
 EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC,anon,authenticated,service_role',t);
END LOOP; END $acl$;
INSERT INTO public.tipologias VALUES ('${tipA}','${ea}'),('${tipB}','${eb}');
INSERT INTO public.esquadrias VALUES ('${itemA}','${ea}','${obraA}','${tipA}','Janela sintética',2),('${itemB}','${eb}','${obraB}','${tipB}','Janela sintética',2);
INSERT INTO public.liberacoes_corte VALUES ('${itemA}','completo',2,current_date,NULL),('${itemB}','completo',2,current_date,NULL);
${shipmentDefinition}
REVOKE ALL ON FUNCTION public.registrar_saida_producao(uuid,uuid,text,integer,date,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.registrar_saida_producao(uuid,uuid,text,integer,date,integer) TO authenticated;
INSERT INTO public.ew_niveis_permissoes VALUES ('${ea}',2,'romaneios.emitir',false);
NOTIFY pgrst,'reload schema';`);
const shipmentDate=sql('SELECT current_date;');
const shipment=(token,item,id=shipmentId,qty=1)=>request('/rest/v1/rpc/registrar_saida_producao',{method:'POST',token,body:{p_registro_id:id,p_esquadria_id:item,p_tipo:'completo',p_quantidade:qty,p_data_saida:shipmentDate,p_folhas_por_unidade:null}});
// Start with the flag enabled solely in the disposable local test.
sql(`UPDATE public.ew_niveis_permissoes SET permitido=true WHERE empresa_id='${ea}' AND nivel=2 AND chave='romaneios.emitir';`);
await waitSchema('RPC de saída',()=>shipment(ra.access_token,itemA));
assert.equal(expect(await shipment(ra.access_token,itemA),'Repetição idempotente').repetido,true);
assert.equal(sql('SELECT count(*) FROM public.saidas_producao;'),'1');
deny(await shipment(ra.access_token,itemB,randomUUID()),'Saída cruzada');
deny(await shipment(rb.access_token,itemA,randomUUID()),'Empresa cruzada');
deny(await shipment(ANON_KEY,itemA,randomUUID()),'Anônimo');
deny(await shipment(ra.access_token,itemA,randomUUID(),2),'Excesso de liberação');
sql(`UPDATE public.ew_niveis_permissoes SET permitido=false WHERE empresa_id='${ea}' AND nivel=2 AND chave='romaneios.emitir';`);
deny(await shipment(ra.access_token,itemA,randomUUID()),'Perfil sem flag de emissão');
deny(await shipment(ra.access_token,itemA),'Repetição sem flag');
assert.equal(sql('SELECT count(*) FROM public.saidas_producao;'),'1');
console.log('PASS: saída legada respeita flag de emissão, empresa, idempotência e saldo liberado. Fixture local.');
