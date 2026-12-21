import assert from 'node:assert/strict';
import {createHandler, authorizeTrialCaller} from '../supabase/functions/ewgest-omie-consulta/consulta.mjs';
const empresa='11111111-1111-4111-8111-111111111111';
const env={OMIE_DEMO_EMPRESA_ID:empresa,OMIE_APP_KEY_GVG_HOMOLOG:'dummy-key',OMIE_APP_SECRET_GVG_HOMOLOG:'dummy-secret'};
let calls=0;
let auth=true;
let resp={pagina:1,registros:1,total_de_registros:9,clientes_cadastro:[{nome_fantasia:'never-return-client-data'}]};
let status=200;
const handler=createHandler({getEnv:k=>env[k],authorize:async(h,e)=>auth && e===empresa && h==='Bearer valid-test-token',fetchImpl:async(url,options)=>{
  calls++;
  assert.equal(url,'https://app.omie.com.br/api/v1/geral/clientes/');
  assert.equal(options.method,'POST');
  assert.equal(options.redirect,'error');
  const body=JSON.parse(options.body);
  assert.equal(body.call,'ListarClientes');
  assert.deepEqual(body.param,[{pagina:1,registros_por_pagina:50,apenas_importado_api:'N'}]);
  return new Response(JSON.stringify(resp),{status});
}});
const req=(body={empresa_id:empresa},extra={})=>handler(new Request('https://example.invalid/consulta',{method:'POST',headers:{origin:'https://ewgest.com.br',authorization:'Bearer valid-test-token','Content-Type':'application/json',...extra},body:JSON.stringify(body)}));
const ok=await req(); assert.equal(ok.status,200);assert.equal(ok.headers.get('cache-control'),'no-store, private');
const data=await ok.json();assert.deepEqual(Object.keys(data).sort(),['consulta_real','latencia_ms','modo','ok','registros_retornados','total_registros'].sort());assert.equal(data.total_registros,9);assert.equal(data.consulta_real,true);assert.equal(calls,1);
for (const [body,headers,expected] of [
  [{empresa_id:empresa,call:'IncluirCliente'},{},400],
  [{empresa_id:empresa,payload:{}},{},400],
  [{empresa_id:'22222222-2222-4222-8222-222222222222'},{},403],
  [{empresa_id:empresa},{authorization:''},401],
  [{empresa_id:empresa},{origin:'https://evil.invalid'},403],
  [{empresa_id:empresa},{authorization:'Bearer invalid-token'},403],
]) assert.equal((await req(body,headers)).status,expected);
auth=false;assert.equal((await req()).status,403);auth=true;assert.equal(calls,1);
delete env.OMIE_APP_SECRET_GVG_HOMOLOG;assert.equal((await req()).status,503);env.OMIE_APP_SECRET_GVG_HOMOLOG='dummy-secret';assert.equal(calls,1);
resp={faultcode:'error',faultstring:'dummy-secret'};const err=await req();assert.equal(err.status,502);assert.ok(!(await err.text()).includes('dummy-secret'));
resp={total_de_registros:7,registros:1,clientes_cadastro:[]};assert.equal((await req()).status,502);
resp={total_de_registros:0,registros:0,clientes_cadastro:[]};assert.equal((await req()).status,200);
status=401;assert.equal((await req()).status,502);status=200;
const preflight=await handler(new Request('https://example.invalid/consulta',{method:'OPTIONS',headers:{origin:'https://ewgest.com.br'}}));assert.equal(preflight.status,204);
assert.equal((await handler(new Request('https://example.invalid/consulta'))).status,405);
console.log('OK: consulta fixa em somente leitura; validação de autorização, empresa, CORS, falhas, ausência de segredo e resposta reduzida.');

const hdr='Bearer valid-test-token';
const fake=(grants,error=null,user={id:'dummy-user'},authError=null)=>({
  auth:{getUser:async token=>{assert.equal(token,'valid-test-token');return {data:{user},error:authError};}},
  rpc:async(name,args)=>{assert.equal(name,'ew_meu_nivel');assert.deepEqual(args,{p_empresa_id:empresa});return {data:grants,error};}
});
assert.equal(await authorizeTrialCaller(fake({nivel:1,flags:{'niveis.gerenciar':true}}),hdr,empresa),true);
assert.equal(await authorizeTrialCaller(fake({nivel:1,flags:{'niveis.gerenciar':true,'omie.configurar_credenciais':false}}),hdr,empresa),false);
assert.equal(await authorizeTrialCaller(fake({nivel:1,flags:{'omie.configurar_credenciais':true}}),hdr,empresa),true);
assert.equal(await authorizeTrialCaller(fake({nivel:2,flags:{'niveis.gerenciar':true}}),hdr,empresa),false);
assert.equal(await authorizeTrialCaller(fake(null,{message:'sessao invalida'}),hdr,empresa),false);
assert.equal(await authorizeTrialCaller(fake(null,null,null,{message:'jwt invalido'}),hdr,empresa),false);
console.log('OK: autenticação e autorização via RPC existente, nível 01 e flags.');

// Teste específico: aplicativo OMIE de demonstração vazio (0 clientes) retorna HTTP 500 + Client-5113
{
  const hVazio = createHandler({
    getEnv: k => ({ OMIE_DEMO_EMPRESA_ID: '11111111-1111-4111-8111-111111111111', OMIE_APP_KEY_GVG_HOMOLOG: 'k', OMIE_APP_SECRET_GVG_HOMOLOG: 's' })[k],
    authorize: async () => true,
    fetchImpl: async () => new Response(JSON.stringify({ faultcode: 'SOAP-ENV:Client-5113', faultstring: 'ERROR: Não existem registros para a página [1]!' }), { status: 500 }),
  });
  const res = await hVazio(new Request('https://x.supabase.co/functions/v1/ewgest-omie-consulta', {
    method: 'POST',
    headers: { origin: 'https://ewgest.com.br', authorization: 'Bearer tok-valido-123456', 'content-type': 'application/json' },
    body: JSON.stringify({ empresa_id: '11111111-1111-4111-8111-111111111111' }),
  }));
  const body = await res.json();
  assert.equal(res.status, 200, 'Client-5113 de página vazia deve retornar 200 com 0 registros');
  assert.equal(body.ok, true);
  assert.equal(body.total_registros, 0);
  console.log('OK: Client-5113 (aplicativo OMIE vazio) tratado como 0 registros com sucesso.');
}
