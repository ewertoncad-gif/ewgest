// Hosted synthetic pilot. Auth admin API only, never SQL writes to auth.users.
// Operator runs in a trusted environment with secrets supplied out of band.
import assert from 'node:assert/strict';
import {randomUUID,randomBytes} from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {open,readFile,lstat} from 'node:fs/promises';
import {resolve,dirname,relative,isAbsolute} from 'node:path';
import {fileURLToPath} from 'node:url';
const ref='evvoqgkldmpesmyyivzt',root=resolve(dirname(fileURLToPath(import.meta.url)),'..');
const url='https://'+ref+'.supabase.co';
assert.equal(process.env.EWGEST_PILOT_PROJECT_REF,ref,'Somente projeto isolado de restauração.');
const key=process.env.EWGEST_PILOT_PUBLIC_KEY||'',adminKey=process.env.EWGEST_PILOT_SERVICE_KEY||'';
const dbUrl=new URL(process.env.EWGEST_PILOT_DB_URL||'postgres://invalid.invalid');
const credentials=resolve(process.env.EWGEST_PILOT_CREDENTIALS_FILE||resolve(root,'invalid'));
const rel=relative(root,credentials);
assert.ok(rel.startsWith('..'+(process.platform==='win32'?'\\':'/'))||isAbsolute(rel),'Arquivo de credenciais deve estar fora do repositório.');
function jwtRole(token,role){
 try{const payload=JSON.parse(Buffer.from(token.split('.')[1],'base64url'));return payload.role===role&&payload.ref===ref;}catch{return false;}
}
assert.ok(jwtRole(key,'anon')||/^sb_publishable_[A-Za-z0-9_-]{20,200}$/.test(key),'Chave pública inválida.');
assert.ok(jwtRole(adminKey,'service_role')||/^sb_secret_[A-Za-z0-9_-]{20,200}$/.test(adminKey),'Chave de serviço de homologação obrigatória.');
assert.ok(dbUrl.protocol==='postgres:'||dbUrl.protocol==='postgresql:');
assert.ok(dbUrl.hostname==='db.'+ref+'.supabase.co'&&decodeURIComponent(dbUrl.username)==='postgres'&&dbUrl.pathname==='/postgres','Conexão direta ao banco de homologação obrigatória.');
assert.ok(dbUrl.password,'Senha do banco obrigatória.');
const dbEnv={...process.env,PGHOST:dbUrl.hostname,PGPORT:dbUrl.port||'5432',PGUSER:'postgres',PGPASSWORD:decodeURIComponent(dbUrl.password),PGDATABASE:'postgres',PGSSLMODE:'verify-full'};
delete dbEnv.EWGEST_PILOT_SERVICE_KEY;delete dbEnv.EWGEST_PILOT_DB_URL;
const sql=text=>{
 const q=spawnSync('psql',['-X','-qAt','-v','ON_ERROR_STOP=1'],{input:text,encoding:'utf8',env:dbEnv,maxBuffer:1024*1024});
 if(q.status!==0)throw Error('Falha SQL no piloto; nenhuma credencial foi publicada. Verifique a conexão/CA e o catálogo.');
 return q.stdout.trim();
};
const identities=JSON.parse(sql("SELECT jsonb_agg(jsonb_build_object('codigo',codigo,'empresa_id',empresa_id) ORDER BY codigo) FROM ew_financeiro_interna.piloto_empresas_sinteticas;"));
assert.equal(identities.length,2);assert.deepEqual(identities.map(x=>x.codigo),['A','B']);
const [a,b]=identities.map(x=>x.empresa_id);for(const id of [a,b])assert.match(id,/^[0-9a-f-]{36}$/);
assert.equal(sql("SELECT count(*) FROM public.usuarios_login WHERE empresa_id NOT IN(SELECT empresa_id FROM ew_financeiro_interna.piloto_empresas_sinteticas);"),'0','Há conta operacional; parar.');
 // A partially completed attempt must be reconciled before a fresh run.
assert.equal(sql("SELECT count(*) FROM auth.users WHERE email LIKE 'ewgest-pilot-%@example.com';"),'0','Já existem contas Auth sintéticas; concilie a tentativa anterior antes de repetir.');
const existingPath=process.env.EWGEST_PILOT_EXISTING_ADMINS_FILE;
const existing=[];
if(existingPath){
 const source=resolve(existingPath),sourceRel=relative(root,source);
 assert.ok(sourceRel.startsWith('..'+(process.platform==='win32'?'\\':'/'))||isAbsolute(sourceRel),'Arquivo dos administradores deve estar fora do repositório.');
 assert.notEqual(source,credentials,'Arquivo de saída deve ser novo e distinto.');
 const st=await lstat(source);assert.ok(st.isFile()&&!st.isSymbolicLink());
 if(process.platform!=='win32')assert.equal(st.mode&0o077,0,'Permissões excessivas.');
 const rows=(await readFile(source,'utf8')).trim().split(/\r?\n/).map(JSON.parse);
 assert.equal(rows.length,2,'São necessários exatamente dois administradores existentes.');
 for(const e of [a,b]){
  const matching=rows.filter(x=>x.empresa_id===e&&x.nivel===1);
  assert.equal(matching.length,1);
  const x=matching[0];assert.match(x.id,/^[0-9a-f-]{36}$/);assert.match(x.email,/^[a-zA-Z0-9._-]+@example\.com$/);assert.ok(typeof x.password==='string'&&x.password.length>0);
  existing.push({id:x.id,empresa_id:x.empresa_id,nivel:1,email:x.email,password:x.password});
 }
 assert.notEqual(existing[0].id,existing[1].id);
 const catalog=JSON.parse(sql("SELECT coalesce(jsonb_agg(jsonb_build_object('id',l.usuario_id,'empresa_id',l.empresa_id,'nivel',l.nivel_acesso,'email',u.email) ORDER BY l.empresa_id),'[]'::jsonb) FROM public.usuarios_login l JOIN public.usuarios_empresas m ON m.usuario_id=l.usuario_id AND m.empresa_id=l.empresa_id AND m.nivel_acesso=l.nivel_acesso AND m.perfil=l.perfil JOIN auth.users u ON u.id=l.usuario_id WHERE l.ativo AND l.excluido_em IS NULL AND l.nivel_acesso=1 AND l.perfil='administrador' AND l.empresa_id IN(SELECT empresa_id FROM ew_financeiro_interna.piloto_empresas_sinteticas);"));
 const sort=x=>x.slice().sort((x,y)=>x.empresa_id.localeCompare(y.empresa_id));
 assert.deepEqual(sort(catalog),sort(existing.map(({password,...x})=>x)),'Administradores não correspondem ao catálogo autorizado.');
 assert.equal(sql("SELECT count(*) FROM public.usuarios_login WHERE empresa_id IN(SELECT empresa_id FROM ew_financeiro_interna.piloto_empresas_sinteticas);"),'2','Já existem vínculos do piloto além dos dois administradores; não duplicar.');
 assert.equal(sql("SELECT count(*) FROM public.usuarios_empresas WHERE empresa_id IN(SELECT empresa_id FROM ew_financeiro_interna.piloto_empresas_sinteticas);"),'2','Já existem associações do piloto além dos dois administradores; não duplicar.');
}else{
 assert.equal(sql("SELECT count(*) FROM public.usuarios_login WHERE empresa_id IN(SELECT empresa_id FROM ew_financeiro_interna.piloto_empresas_sinteticas);"),'0','Já existem vínculos do piloto; não duplicar.');
 assert.equal(sql("SELECT count(*) FROM public.usuarios_empresas WHERE empresa_id IN(SELECT empresa_id FROM ew_financeiro_interna.piloto_empresas_sinteticas);"),'0','Já existem associações do piloto; não duplicar.');
}
async function request(path,{method='POST',body,token=key,apikey=key}={}){
 const response=await fetch(url+path,{method,headers:{apikey,Authorization:'Bearer '+token,'Content-Type':'application/json'},body:body===undefined?undefined:JSON.stringify(body),redirect:'error',signal:AbortSignal.timeout(20000)});
 const data=await response.json().catch(()=>null);
 return {ok:response.ok,status:response.status,data};
}
const ok=(x,label)=>{assert.ok(x.ok,label+' HTTP '+x.status);return x.data;};
const deny=(x,label)=>assert.ok(!x.ok&&x.status>=400&&x.status<500,label+' HTTP '+x.status);
const apiAdmin=(path,method,body)=>request(path,{method,body,token:adminKey,apikey:adminKey});
const roles={1:'administrador',2:'gerenciador',3:'tecnico',4:'almoxarife',5:'consulta',6:'consulta',7:'consulta',8:'consulta',9:'consulta',10:'consulta'};
const uuid=x=>{assert.match(x,/^[0-9a-f-]{36}$/);return "'"+x+"'::uuid";};
const safe=x=>{assert.match(x,/^[a-zA-Z0-9@._-]+$/);return "'"+x+"'";};
const accounts=[];
const handle=await open(credentials,'wx',0o600);
try{
 // Keep credentials outside Git and fail rather than overwrite an existing file.
 const run=randomUUID().replaceAll('-','').slice(0,12);
 for(const row of existing){await handle.write(JSON.stringify(row)+'\n');await handle.sync();}
 const plan=existing.length?[[a,[2,3,4,5,6,7,8,9,10]]]:[[a,[1,2,3,4,5,6,7,8,9,10]],[b,[1]]];
 for(const [company,levels] of plan){
  for(const nivel of levels){
   const email='ewgest-pilot-'+run+'-'+(company===a?'a':'b')+'-'+nivel+'@example.com';
   const password='P!'+randomBytes(24).toString('base64url')+'9a';
   const u=ok(await apiAdmin('/auth/v1/admin/users','POST',{email,password,email_confirm:true}),'Criação Auth sintética');
   assert.match(u.id,/^[0-9a-f-]{36}$/);
   const row={id:u.id,empresa_id:company,nivel,email,password};
   accounts.push(row);
   await handle.write(JSON.stringify(row)+'\n');await handle.sync();
  }
 }
 // One database transaction binds all Auth-created UUIDs, with no real account changes.
 assert.equal(accounts.length,existing.length?9:11);
 const values=accounts.map(x=>'('+[uuid(x.id),uuid(x.empresa_id),safe(roles[x.nivel]),x.nivel,safe(x.email)].join(',')+')').join(',\n');
 sql("BEGIN; CREATE TEMP TABLE piloto_novos(usuario_id uuid,empresa_id uuid,perfil text,nivel_acesso smallint,email text) ON COMMIT DROP; INSERT INTO piloto_novos VALUES "+values+";\n"+
 "DO $$ BEGIN IF EXISTS(SELECT 1 FROM piloto_novos n LEFT JOIN auth.users u ON u.id=n.usuario_id AND u.email=n.email LEFT JOIN ew_financeiro_interna.piloto_empresas_sinteticas e ON e.empresa_id=n.empresa_id LEFT JOIN public.ew_niveis_acesso l ON l.empresa_id=n.empresa_id AND l.nivel=n.nivel_acesso WHERE u.id IS NULL OR e.empresa_id IS NULL OR l.nivel IS NULL) THEN RAISE EXCEPTION 'Vínculo sintético inválido';END IF;END $$;"+
 "INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,nivel_acesso,ativo,nome,login) SELECT usuario_id,empresa_id,perfil,nivel_acesso,true,'Piloto sintético nível '||nivel_acesso,split_part(email,'@',1) FROM piloto_novos;"+
 "INSERT INTO public.usuarios_empresas(usuario_id,empresa_id,perfil,nivel_acesso) SELECT usuario_id,empresa_id,perfil,nivel_acesso FROM piloto_novos; COMMIT;");
 const today=new Date().toISOString().slice(0,10),dates={p_inicio:today,p_fim:today};
 const rpc=(token,name,body)=>request('/rest/v1/rpc/'+name,{token,body});
 const login=async x=>ok(await request('/auth/v1/token?grant_type=password',{body:{email:x.email,password:x.password}}),'Login Auth');
 for(const x of accounts){
  const s=await login(x);
  assert.equal(s.user.id,x.id);
  const token=s.access_token;
  try{
   assert.equal(ok(await rpc(token,'ew_controlar_sessao_unica',{p_acao:'assumir'}),'Sessão única').autorizado,true);
   const own=ok(await rpc(token,'ew_meu_nivel',{p_empresa_id:x.empresa_id}),'Meu nível');
   assert.equal(own.nivel,x.nivel);
   const f=own.flags;const other=x.empresa_id===a?b:a;
   if(x.nivel>=9)assert.ok(Object.values(f).every(v=>v===false),'Reserva com flags ativas');
   deny(await rpc(token,'ew_meu_nivel',{p_empresa_id:other}),'Nível outra empresa');
   for(const [name,body,allowed] of [
    ['ew_rh_consultar',dates,f['rh.consultar']],
    ['ew_rh_funcoes_listar',{},f['rh.consultar']&&f['rh.funcionarios']],
    ['ew_ferramentas_consultar',{},f['ferramentas.consultar']],
    ['ew_fin_empresa_consultar_piloto',dates,f['financeiro.consultar']&&f['relatorios.financeiros']],
    ['ew_fiscal_cadastros',{},f['cadastros.consultar']&&f['financeiro.consultar']&&f['relatorios.financeiros']]
   ]){
    const z=await rpc(token,name,{...body,p_empresa_id:x.empresa_id});
    if(allowed)ok(z,name+' nível '+x.nivel);else deny(z,name+' nível '+x.nivel);
    deny(await rpc(token,name,{...body,p_empresa_id:other}),name+' outra empresa');
   }
   if(x.nivel===1){const matrix=ok(await rpc(token,'ew_listar_niveis',{p_empresa_id:x.empresa_id}),'Matriz');assert.equal(matrix.niveis.length,10);}
  }finally{await rpc(token,'ew_controlar_sessao_unica',{p_acao:'sair'});await request('/auth/v1/logout?scope=global',{token});}
 }
 deny(await rpc(key,'ew_fin_empresa_consultar_piloto',{p_empresa_id:a,...dates}),'Anônimo');
 console.log(existing.length?'PASS PARCIAL: nove contas novas, administradores preservados; arquivo combinado pronto para smoke integral de onze contas.':'PASS: 11 identidades sintéticas Auth, dez níveis e empresa cruzada, consultas autorizadas/negadas; credenciais somente no arquivo local protegido.');
}catch(e){
 // Do not destroy identities/history automatically; the account UUIDs are in the protected file.
 console.error('Ensaio interrompido. Revise as contas sintéticas e o arquivo protegido antes de repetir. '+e.message);
 process.exitCode=1;
}finally{await handle.close();}
