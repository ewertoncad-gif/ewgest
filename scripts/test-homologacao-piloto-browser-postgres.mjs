// Harness de teste local: nenhuma URL ou credencial de produção.
import { chromium } from 'playwright';
import pg from 'pg';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
const {Pool}=pg;
const pool=new Pool({host:'127.0.0.1',port:5432,database:'ewgest_fixture',user:'postgres',password:'fixture_only'});
const company='00000000-0000-0000-0000-000000000001';
const actor='00000000-0000-0000-0000-000000000099';
const routes={
 ew_fin_empresa_consultar_piloto:{sql:'SELECT public.ew_fin_empresa_consultar_piloto($1,$2,$3) AS result',keys:['p_empresa_id','p_inicio','p_fim']},
 ew_manutencao_conciliar_pagina:{sql:'SELECT public.ew_manutencao_conciliar_pagina($1,$2,$3,$4) AS result',keys:['p_empresa_id','p_competencia','p_limite','p_offset']},
 ew_fin_empresa_criar_titulo_documental:{sql:'SELECT public.ew_fin_empresa_criar_titulo_documental($1,$2,$3::jsonb) AS result',keys:['p_empresa_id','p_operacao_id','p_dados']}
};
const script=fs.readFileSync('assets/financeiro-empresarial.js','utf8');
const server=http.createServer(async(req,res)=>{
 const reply=(status,data)=>{res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(data));};
 if(req.method==='GET'&&req.url==='/'){res.writeHead(200,{'Content-Type':'text/html'});return res.end('<main id="financeiroEmpresa" data-endpoint-piloto="1"><button id="corpRefresh">Atualizar</button><input id="corpInicio" type="date"><input id="corpFim" type="date"><div id="corpStatus"></div><div id="corpConteudo"></div></main>');}
 const match=req.url?.match(/^\/rest\/v1\/rpc\/([a-z_]+)$/);
 const route=match&&Object.hasOwn(routes,match[1])?routes[match[1]]:null;
 if(req.method!=='POST'||!route)return reply(404,{error:'RPC fora do ensaio'});
 const token=req.headers.authorization?.match(/^Bearer fixture-([1-8])$/);
 if(!token)return reply(401,{error:'Sessão inválida'});
 let client;
 try{
  let raw='';for await(const chunk of req){raw+=chunk;if(raw.length>65536)return reply(413,{error:'Limite'});}
  const body=JSON.parse(raw);
  if(!body||typeof body!=='object'||Array.isArray(body)||Object.keys(body).length!==route.keys.length||route.keys.some(k=>!Object.hasOwn(body,k)))return reply(400,{error:'Dados incompletos'});
  client=await pool.connect();
  await client.query('BEGIN');
  await client.query('SET LOCAL ROLE authenticated');
  await client.query("SET LOCAL statement_timeout = '15s'");
  await client.query("SELECT set_config('test.uid',$1,true),set_config('test.nivel',$2,true),set_config('test.revogar','',true)",[actor,token[1]]);
  const result=await client.query(route.sql,route.keys.map(k=>body[k]));
  // Cada chamada é descartada, inclusive gravações de teste.
  await client.query('ROLLBACK');
  reply(200,result.rows[0].result);
 }catch(e){if(client)await client.query('ROLLBACK').catch(()=>{});const denied=e.code==='42501'||(e.code==='P0001'&&['Sem acesso à identificação documental','Sessão inválida'].includes(e.message));
 reply(denied?403:500,{error:e.message,code:e.code});}
 finally{client?.release();}
});
let browser;
try{
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 const origin='http://127.0.0.1:'+server.address().port;
 browser=await chromium.launch({headless:true});
 const month=(await pool.query("SELECT to_char(now() AT TIME ZONE 'America/Recife','YYYY-MM') AS m")).rows[0].m;
 for(const level of [1,2,3,4,5,6,7,8]){
  const page=await browser.newPage({viewport:{width:level===2?390:1440,height:900}});
  await page.route('**/*',route=>route.request().url().startsWith(origin+'/')?route.continue():route.abort());
  await page.goto(origin);
  const results=await page.evaluate(async({company,month,level})=>{
   const post=async(name,body,token='fixture-'+level)=>{const r=await fetch('/rest/v1/rpc/'+name,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)});return {status:r.status,data:await r.json()};};
   const dates={p_empresa_id:company,p_inicio:month+'-01',p_fim:month+'-01'};
   const q=await post('ew_fin_empresa_consultar_piloto',dates);
   const p=await post('ew_manutencao_conciliar_pagina',{p_empresa_id:company,p_competencia:month+'-01',p_limite:50,p_offset:0});
   const cross=await post('ew_fin_empresa_consultar_piloto',{...dates,p_empresa_id:'00000000-0000-0000-0000-000000000002'});
   const anon=await post('ew_fin_empresa_consultar_piloto',dates,'invalid');
   const d=await post('ew_fin_empresa_criar_titulo_documental',{p_empresa_id:company,p_operacao_id:'90000000-0000-0000-0000-000000000001',p_dados:{tipo:'PAGAR',origem_tipo:'MANUAL',descricao:'Documento navegador',contraparte:'Fornecedor A',categoria:'Manutenção',numero_documento:'BROWSER-1',competencia:month+'-01',vencimento:month+'-01',valor_centavos:5000,identidade_documental:{fornecedor_id:'70000000-0000-0000-0000-000000000001',tipo:'NF',serie:'1',parcela:1,chave_nfe:'4'.repeat(44)}}});
   return {q,p,cross,anon,d};
  },{company,month,level});
  assert.equal(results.q.status,[1,2,5,6].includes(level)?200:403,JSON.stringify(results.q));
  assert.equal(results.p.status,[1,2].includes(level)?200:403,JSON.stringify(results.p));
  assert.equal(results.d.status,[1,2,5].includes(level)?200:403,JSON.stringify(results.d));
  if(results.d.status===200)assert.equal(results.d.data.identidade_confirmada,true);
  assert.equal(results.cross.status,403,JSON.stringify(results.cross));assert.equal(results.anon.status,401);
  if(results.p.status===200){assert.equal(results.p.data.ocorrencias.length,50);assert.equal(results.p.data.paginacao.total_ocorrencias,10000);}
  if(results.q.status===200){assert.equal(Boolean(results.q.data.identidade_documental),[1,2,5].includes(level));assert.equal(results.q.data.manutencao_paginada_versao===1,[1,2].includes(level));}
  if([1,2].includes(level)){
   await page.evaluate(({company,month,level})=>{
    globalThis.currentCompany={id:company};globalThis.currentUser={id:'fixture'};
    globalThis.session={access_token:'fixture-'+level};globalThis.temPermissao=()=>true;globalThis.todayLocal=()=>month+'-01';globalThis.ensureSession=async()=>{};
    globalThis.request=async(url,{body,token})=>{const r=await fetch(url,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)});const data=await r.json();if(!r.ok)throw Error(data.error);return data;};
   },{company,month,level});
   await page.addScriptTag({content:script});
   await page.evaluate(()=>window.ewFinanceiroEmpresa.abrir());
   assert.equal(await page.locator('#corpStatus').textContent(),'Consulta concluída.');
   await page.locator('[data-corp-aba="industrial"]').click();
   await page.locator('#corpManutMes').evaluate(form=>form.closest('details').open=true);
   await page.locator('#corpManutMes button[type=submit]').click();
   await page.waitForFunction(()=>document.querySelector('#manutResultado')?.innerText.includes('1–50 de 10000'));
   await page.locator('#manutProxima').click();
   await page.waitForFunction(()=>document.querySelector('#manutResultado')?.innerText.includes('51–100 de 10000'));
   await page.locator('#manutAnterior').click();
   await page.waitForFunction(()=>document.querySelector('#manutResultado')?.innerText.includes('1–50 de 10000'));
  }
  await page.close();
 }
 console.log('PASS Chromium + HTTP local + PostgreSQL: oito níveis, documento, isolamento e paginação');
}finally{await browser?.close();await new Promise(resolve=>server.close(resolve));await pool.end();}
