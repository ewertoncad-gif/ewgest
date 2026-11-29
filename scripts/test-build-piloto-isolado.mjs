import assert from 'node:assert/strict';
import {mkdtemp,readFile,rm,readdir,cp} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {resolve} from 'node:path';
import {spawnSync} from 'node:child_process';
const root=process.cwd(),path=resolve(root,'scripts/build-piloto-isolado.mjs'),out=resolve(root,'dist-piloto-isolado');
const key=ref=>'eyJ0eXAiOiJKV1QifQ.'+Buffer.from(JSON.stringify({role:'anon',ref})).toString('base64url')+'.fixture';
const approved='evvoqgkldmpesmyyivzt',production='knsmefqcdvxacvdauezu';
const run=(ref,k)=>spawnSync(process.execPath,[path,out],{encoding:'utf8',env:{...process.env,EWGEST_PILOT_PROJECT_REF:ref,EWGEST_PILOT_PUBLIC_KEY:k}});
assert.notEqual(run(production,key(production)).status,0);
assert.notEqual(run(approved,key(production)).status,0);
assert.notEqual(run(approved,'sb_secret_fixture_not_a_real_key').status,0);
const result=run(approved,key(approved));assert.equal(result.status,0,result.stderr);
try{
 const app=await readFile(resolve(out,'app.html'),'utf8'),headers=await readFile(resolve(out,'_headers'),'utf8');
 assert.ok(app.includes('https://'+approved+'.supabase.co'));
 assert.ok(!app.includes(production)&&!app.includes('ewgest_session_v3'));
 assert.ok(app.includes('ewgest_piloto_session_v1')&&app.includes('HOMOLOGAÇÃO ISOLADA'));
 assert.ok(app.includes('data-endpoint-piloto="1"')&&!app.includes('data-instalacao-piloto="1"'));
 assert.ok(!app.includes('/pwa-install.js')&&!app.includes('rel="manifest"'));
 assert.ok(headers.includes("connect-src 'self' https://"+approved+'.supabase.co'));
 assert.ok(!headers.includes(production)&&headers.includes('no-store'));
 assert.deepEqual((await readdir(out)).sort(),['_headers','app','app.html','assets','icons','index.html']);
 assert.equal(await readFile(resolve(out,'app/index.html'),'utf8'),app);
 assert.notEqual(run(approved,key(approved)).status,0,'Não sobrescrever um piloto existente');

 // Exercise the exact parallel-read block from the compiled app, without real data or network.
 const start=app.indexOf('  // Consultas independentes: mantêm');
 const end=app.indexOf("\n  active();\n  node('heading').textContent=currentCompany.nome;",start);
 assert.ok(start>=0&&end>start,'Bloco de leitura paralelo ausente.');
 const block=app.slice(start,end);
 const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor;
 const exercise=new AsyncFunction('panelGet','panelRequest','temPermissao','session','currentCompany',
  "let releaseHistory,expedicaoAtivaMap,dispatchConfig,shipmentHistory,dispatchReady,dispatchLoadError,romaneios,romaneioItens,romaneioLoadError,romaneioMotoristas,romaneioVeiculos,romaneioTransportError;\n"+
  block+"\nreturn {releaseHistory,dispatchReady,dispatchLoadError,romaneios,romaneioMotoristas,romaneioTransportError};");
 function fixture(allow=true){
  const pending=new Map();
  const get=name=>new Promise((resolve,reject)=>{assert.ok(!pending.has(name));pending.set(name,{resolve,reject});});
  const promise=exercise(get,()=>get('composicoes'),()=>allow,{access_token:'fixture'},{id:'fixture-company'});
  return {pending,promise};
 }
 const first=fixture();
 assert.deepEqual([...first.pending.keys()].sort(),['liberacoes_corte','esquadrias_saida_config','saidas_producao','composicoes','romaneios','romaneios_itens','romaneios_motoristas','romaneios_veiculos'].sort(),'Todas as leituras devem iniciar sem aguardar a anterior.');
 for(const [name,op] of first.pending)op.resolve(name==='composicoes'?[{esquadria_id:'fixture'}]:[{id:name}]);
 const good=await first.promise;
 assert.equal(good.dispatchReady,true);assert.equal(good.releaseHistory[0].id,'liberacoes_corte');assert.equal(good.romaneios[0].id,'romaneios');
 const restricted=fixture(false);
 assert.ok(!restricted.pending.has('composicoes'),'Flag negada não deve chamar o RPC.');
 for(const [name,op] of restricted.pending){if(name==='romaneios_motoristas')op.reject(Error('transporte indisponível'));else op.resolve([]);}
 const partial=await restricted.promise;assert.equal(partial.dispatchReady,true);assert.equal(partial.romaneioTransportError,'transporte indisponível');assert.deepEqual(partial.romaneioMotoristas,[]);
 const failure=fixture();let finished=false;
 const outcome=failure.promise.then(()=>{finished=true;return null;},error=>{finished=true;return error;});
 failure.pending.get('liberacoes_corte').reject(Error('liberação indisponível'));
 await new Promise(resolve=>setImmediate(resolve));assert.equal(finished,false,'Não finalizar enquanto grupos ainda estão pendentes.');
 for(const [name,op] of failure.pending)if(name!=='liberacoes_corte')op.resolve([]);
 assert.equal((await outcome).message,'liberação indisponível');
 // Exercise the real session queue and guarded request before the UI code runs.
 const queueStart=app.indexOf('let panelLoadQueue=Promise.resolve();');
 const queueEnd=app.indexOf('  currentUser = session.user',queueStart);
 assert.ok(queueStart>=0&&queueEnd>queueStart,'Guarda de sessão do painel ausente.');
 const queueSource=app.slice(queueStart,queueEnd);
 const testQueue=new AsyncFunction('request','ensureSession','session',
  "let panelSessionEpoch=0;\n"+queueSource+
  "const result=await panelRequest('/rest/v1/obras'); active(); return result; }\n"+
  "return {loadPanel,close:()=>{panelSessionEpoch++;session=null;},open:()=>{session={access_token:'fixture-b'};}};");
 const requests=[];
 const controlled=await testQueue((path,opts)=>new Promise(resolve=>requests.push({path,token:opts.token,resolve})),async()=>{}, {access_token:'fixture-a'});
 const old=controlled.loadPanel();
 const oldResult=old.then(()=>null,e=>e);
 await new Promise(resolve=>setImmediate(resolve));
 assert.equal(requests.length,1);assert.equal(requests[0].token,'fixture-a');
 controlled.close();controlled.open();
 const next=controlled.loadPanel();
 await new Promise(resolve=>setImmediate(resolve));assert.equal(requests.length,1,'Nova carga não deve ultrapassar anterior.');
 requests[0].resolve(['empresa A']);
 assert.match((await oldResult).message,/Sessão alterada/);
 await new Promise(resolve=>setImmediate(resolve));assert.equal(requests.length,2);
 assert.equal(requests[1].token,'fixture-b');requests[1].resolve(['empresa B']);
 assert.deepEqual(await next,['empresa B']);
 // A late negative validation from session A must not evict the active session B.
 const validationStart=app.indexOf('async function sessaoUnicaValidar(force=false){');
 const validationEnd=app.indexOf('function sessaoUnicaMonitorar(){',validationStart);
 assert.ok(validationStart>=0&&validationEnd>validationStart);
 const validationSource=app.slice(validationStart,validationEnd);
 const validator=new AsyncFunction('sessaoUnicaRPC',
  "let session={id:'a'},panelSessionEpoch=0,sessaoUnicaChecando=null,sessaoUnicaUltima=0,expulsions=0;\n"+
  "const sessaoUnicaExpulsar=()=>{expulsions++;session=null;panelSessionEpoch++;};\n"+
  validationSource+
  "return {validate:()=>sessaoUnicaValidar(true),switchSession:()=>{session={id:'b'};panelSessionEpoch++;sessaoUnicaChecando=null;sessaoUnicaUltima=0;},state:()=>({expulsions,checking:!!sessaoUnicaChecando,session:session?.id})};");
 const validations=[];
 const validation=await validator(()=>new Promise(resolve=>validations.push(resolve)));
 const checkA=validation.validate();
 await new Promise(resolve=>setImmediate(resolve));assert.equal(validations.length,1);
 validation.switchSession();
 const checkB=validation.validate();
 await new Promise(resolve=>setImmediate(resolve));assert.equal(validations.length,2);
 validations[0]({autorizado:false});assert.equal(await checkA,false);
 assert.deepEqual(validation.state(),{expulsions:0,checking:true,session:'b'});
 validations[1]({autorizado:true});assert.equal(await checkB,true);
 assert.deepEqual(validation.state(),{expulsions:0,checking:false,session:'b'});
 const checkCurrent=validation.validate();
 await new Promise(resolve=>setImmediate(resolve));validations[2]({autorizado:false});
 assert.equal(await checkCurrent,false);assert.equal(validation.state().expulsions,1);
 console.log('PASS: validação antiga não encerra a sessão atual nem apaga a verificação em andamento.');
 console.log('PASS: atualização antiga interrompida, nova sessão não recebe resposta anterior e token fixado por carregamento.');
 console.log('PASS: carregamento paralelo, flag negada, falha opcional e barreira de conclusão em erro obrigatório.');
 console.log('PASS: destino isolado, bloqueio de produção e chave secreta, namespace de sessão, CSP e nenhuma publicação.');
}finally{await rm(out,{recursive:true,force:true});}
