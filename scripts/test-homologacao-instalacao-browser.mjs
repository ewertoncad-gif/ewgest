// Exclusive disposable PostgreSQL + Chromium harness. Never use production.
import { chromium } from 'playwright';
import pg from 'pg';
import http from 'node:http';
import assert from 'node:assert/strict';
const pool=new pg.Pool({host:'127.0.0.1',port:5432,database:'ewgest_instalacao_ci',user:'postgres',password:'fixture_only'});
const e='00000000-0000-0000-0000-000000000001',u='00000000-0000-0000-0000-000000000099';
const routes={
 rentabilidade:['SELECT public.ew_rentabilidade_obra_piloto($1,$2,$3,$4) AS result',['empresa','obra','inicio','fim']],
 consulta:['SELECT public.ew_instalacao_consultar($1,$2,$3,$4) AS result',['empresa','obra','inicio','fim']],
 ratear:['SELECT public.ew_instalacao_ratear($1,$2,$3,$4::jsonb,$5) AS result',['empresa','titulo','op','linhas','motivo']],
 estornar:['SELECT public.ew_instalacao_estornar_lote($1,$2,$3,$4) AS result',['empresa','lote','op','motivo']]
};
const html='<!doctype html><meta charset="utf-8"><main><h1>Homologação: instalação e rentabilidade</h1><button id="consultar">Consultar rentabilidade</button><button id="ratear">Ratear instalação</button><button id="estornar">Estornar rateio</button><pre id="resultado"></pre></main>';
const server=http.createServer(async(req,res)=>{
 const reply=(status,data)=>{res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(data));};
 if(req.method==='GET'&&req.url==='/'){res.writeHead(200,{'Content-Type':'text/html'});return res.end(html);}
 const name=req.url?.slice(5),route=Object.hasOwn(routes,name)?routes[name]:null;
 if(req.method!=='POST'||!req.url.startsWith('/rpc/')||!route)return reply(404,{error:'RPC não permitido'});
 const token=req.headers.authorization?.match(/^Bearer fixture-([1-8])$/);
 if(!token)return reply(401,{error:'Sessão inválida'});
 let client;
 try{
 let raw='';for await(const chunk of req){raw+=chunk;if(raw.length>65536)return reply(413,{error:'Limite'});}
 const body=JSON.parse(raw);if(!body||Array.isArray(body)||Object.keys(body).length!==route[1].length||route[1].some(k=>!Object.hasOwn(body,k)))return reply(400,{error:'Dados inválidos'});
 client=await pool.connect();await client.query('BEGIN');await client.query('SET LOCAL ROLE authenticated');
 await client.query("SET LOCAL statement_timeout='15s'");
 await client.query("SELECT set_config('test.uid',$1,true),set_config('test.nivel',$2,true)",[u,token[1]]);
 const q=await client.query(route[0],route[1].map(k=>k==='linhas'?JSON.stringify(body[k]):body[k]));
 await client.query('COMMIT');reply(200,q.rows[0].result);
 }catch(err){if(client)await client.query('ROLLBACK').catch(()=>{});reply(err.code==='42501'||/^Sem (acesso|permissão)/.test(err.message)?403:err.message==='Título já apropriado'?409:500,{error:err.message,code:err.code});}finally{client?.release();}
});
let browser;
try{
 const seed=(await pool.query("SELECT * FROM public.test_instalacao_browser_seed")).rows[0];
 assert.ok(seed);
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 const origin='http://127.0.0.1:'+server.address().port;
 browser=await chromium.launch({headless:true});
 const consulta={empresa:e,obra:seed.obra_a,inicio:seed.dia,fim:seed.dia};
 for(let level=1;level<=8;level++){
 const page=await browser.newPage();
 await page.route('**/*',r=>r.request().url().startsWith(origin+'/')?r.continue():r.abort());
 await page.goto(origin);
 const result=await page.evaluate(async({level,consulta})=>{
 const call=async(body,token)=>{const r=await fetch('/rpc/rentabilidade',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)});return {status:r.status,data:await r.json()};};
 return {normal:await call(consulta,'fixture-'+level),cross:await call({...consulta,empresa:'00000000-0000-0000-0000-000000000002'},'fixture-'+level),anon:await call(consulta,'invalid')};
 },{level,consulta});
 assert.equal(result.normal.status,[1,2,5].includes(level)?200:403,JSON.stringify(result));
 assert.equal(result.cross.status,403);assert.equal(result.anon.status,401);
 await page.close();
 }
 const post=async(name,body,level=1)=>{const q=await fetch(origin+'/rpc/'+name,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer fixture-'+level},body:JSON.stringify(body)});return {status:q.status,data:await q.json()};};
 const base={empresa:e,titulo:seed.titulo,linhas:[{obra_id:seed.obra_a,centavos:5001},{obra_id:seed.obra_b,centavos:2999}],motivo:'Rateio concorrente piloto'};
 const op1=crypto.randomUUID(),op2=crypto.randomUUID();
 const results=await Promise.all([post('ratear',{...base,op:op1}),post('ratear',{...base,op:op2})]);
 assert.deepEqual(results.map(x=>x.status).sort(),[200,409],JSON.stringify(results));
 const winner=results.find(x=>x.status===200).data.id;
 const page=await browser.newPage();await page.goto(origin);
 await page.evaluate(({consulta})=>{document.querySelector('#consultar').onclick=async()=>{const r=await fetch('/rpc/rentabilidade',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer fixture-1'},body:JSON.stringify(consulta)});document.querySelector('#resultado').textContent=JSON.stringify(await r.json());};},{consulta});
 await page.click('#consultar');await page.waitForFunction(()=>document.querySelector('#resultado').textContent.includes('servicos_instalacao_centavos'));
 const report=JSON.parse(await page.locator('#resultado').textContent());assert.equal(Number(report.servicos_instalacao_centavos),5001);
 assert.equal((await post('estornar',{empresa:e,lote:winner,op:crypto.randomUUID(),motivo:'Estorno de lote concorrente'})).status,200);
 assert.equal(Number((await post('consulta',consulta)).data.centavos),0);
 console.log('PASS: Chromium + PostgreSQL, oito níveis sintéticos, corrida e estorno');
}finally{await browser?.close();await new Promise(resolve=>server.close(resolve));await pool.end();}
