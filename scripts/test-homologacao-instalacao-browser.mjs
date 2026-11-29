// Exclusive disposable PostgreSQL + Chromium harness. Never use production.
import { chromium } from 'playwright';
import pg from 'pg';
import http from 'node:http';
import fs from 'node:fs';
import assert from 'node:assert/strict';
const pool=new pg.Pool({host:'127.0.0.1',port:5432,database:'ewgest_instalacao_ci',user:'postgres',password:'fixture_only'});
const e='00000000-0000-0000-0000-000000000001',u='00000000-0000-0000-0000-000000000099';
const routes={
 ew_rateio_industrial_criar:['SELECT public.ew_rateio_industrial_criar($1,$2,$3,$4,$5,$6,$7) AS result',['p_empresa_id','p_titulo_id','p_liberacao_id','p_versao','p_operacao_id','p_valor_centavos','p_motivo']],
 ew_rateio_industrial_estornar:['SELECT public.ew_rateio_industrial_estornar($1,$2,$3,$4) AS result',['p_empresa_id','p_id','p_operacao_id','p_motivo']],
 ew_folha_vincular_piloto:['SELECT public.ew_folha_vincular_piloto($1,$2,$3,$4,$5) AS result',['e','op','origem','titulo','motivo']],
 ew_folha_estornar_piloto:['SELECT public.ew_folha_estornar_piloto($1,$2,$3,$4) AS result',['e','op','vinculo','motivo']],
 ew_manutencao_conciliar:['SELECT public.ew_manutencao_conciliar($1,$2,$3,$4,$5) AS result',['p_empresa_id','p_operacao_id','p_ocorrencia_id','p_titulo_id','p_motivo']],
 ew_manutencao_estornar_conciliacao:['SELECT public.ew_manutencao_estornar_conciliacao($1,$2,$3,$4) AS result',['p_empresa_id','p_operacao_id','p_conciliacao_id','p_motivo']],
 ew_manutencao_conciliar_pagina:['SELECT public.ew_manutencao_conciliar_pagina($1,$2,$3,$4) AS result',['p_empresa_id','p_competencia','p_limite','p_offset']],
 ew_fin_empresa_consultar_piloto:['SELECT public.ew_fin_empresa_consultar_piloto($1,$2,$3) AS result',['p_empresa_id','p_inicio','p_fim']],
 ew_instalacao_catalogo_piloto:['SELECT public.ew_instalacao_catalogo_piloto($1) AS result',['p_empresa']],
 ew_rentabilidade_obra_piloto:['SELECT public.ew_rentabilidade_obra_piloto($1,$2,$3,$4) AS result',['p_empresa','p_obra','p_inicio','p_fim']],
 ew_instalacao_apropriar:['SELECT public.ew_instalacao_apropriar($1,$2,$3,$4,$5) AS result',['p_empresa','p_titulo','p_obra','p_op','p_motivo']],
 ew_instalacao_estornar:['SELECT public.ew_instalacao_estornar($1,$2,$3,$4) AS result',['p_empresa','p_id','p_op','p_motivo']],
 ew_instalacao_previa_area:['SELECT public.ew_instalacao_previa_area($1,$2,$3::uuid[],$4,$5) AS result',['p_empresa','p_titulo','p_obras','p_inicio','p_fim']],
 ew_instalacao_ratear_area:['SELECT public.ew_instalacao_ratear_area($1,$2,$3,$4::uuid[],$5,$6,$7::jsonb,$8) AS result',['p_empresa','p_titulo','p_op','p_obras','p_inicio','p_fim','p_previa','p_motivo']],
 ew_instalacao_estornar_lote:['SELECT public.ew_instalacao_estornar_lote($1,$2,$3,$4) AS result',['p_empresa','p_id','p_op','p_motivo']],
 rentabilidade:['SELECT public.ew_rentabilidade_obra_piloto($1,$2,$3,$4) AS result',['empresa','obra','inicio','fim']],
 consulta:['SELECT public.ew_instalacao_consultar($1,$2,$3,$4) AS result',['empresa','obra','inicio','fim']],
 ratear:['SELECT public.ew_instalacao_ratear($1,$2,$3,$4::jsonb,$5) AS result',['empresa','titulo','op','linhas','motivo']],
 estornar:['SELECT public.ew_instalacao_estornar_lote($1,$2,$3,$4) AS result',['empresa','lote','op','motivo']]
};
const html='<!doctype html><meta charset="utf-8"><main><h1>Homologação: instalação e rentabilidade</h1><button id="consultar">Consultar rentabilidade</button><button id="ratear">Ratear instalação</button><button id="estornar">Estornar rateio</button><pre id="resultado"></pre></main>';
const server=http.createServer(async(req,res)=>{
 const reply=(status,data)=>{res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(data));};
 if(req.method==='GET'&&req.url==='/'){res.writeHead(200,{'Content-Type':'text/html'});return res.end(html);}
 const prefix=req.url?.startsWith('/rest/v1/rpc/')?'/rest/v1/rpc/':'/rpc/';
 const name=req.url?.slice(prefix.length),route=Object.hasOwn(routes,name)?routes[name]:null;
 if(req.method!=='POST'||!req.url.startsWith(prefix)||!route)return reply(404,{error:'RPC não permitido'});
 const token=req.headers.authorization?.match(/^Bearer fixture-([1-8])$/);
 if(!token)return reply(401,{error:'Sessão inválida'});
 let client;
 try{
 let raw='';for await(const chunk of req){raw+=chunk;if(raw.length>65536)return reply(413,{error:'Limite'});}
 const body=JSON.parse(raw);if(!body||Array.isArray(body)||Object.keys(body).length!==route[1].length||route[1].some(k=>!Object.hasOwn(body,k)))return reply(400,{error:'Dados inválidos'});
 client=await pool.connect();await client.query('BEGIN');await client.query('SET LOCAL ROLE authenticated');
 await client.query("SET LOCAL statement_timeout='15s'");
 await client.query("SELECT set_config('test.uid',$1,true),set_config('test.nivel',$2,true)",[u,token[1]]);
 const q=await client.query(route[0],route[1].map(k=>['linhas','p_previa'].includes(k)?JSON.stringify(body[k]):body[k]));
 await client.query('COMMIT');reply(200,q.rows[0].result);
 }catch(err){if(client)await client.query('ROLLBACK').catch(()=>{});reply(err.code==='42501'||/^Sem (acesso|permissão)/.test(err.message)?403:err.message==='Título já apropriado'?409:500,{error:err.message,code:err.code});}finally{client?.release();}
});
let browser;
try{
 const seed=(await pool.query("SELECT obra_a,obra_b,titulo,dia::text AS dia FROM public.test_instalacao_browser_seed")).rows[0];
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
 // Run actual EWGEST module. Dashboard and installation RPCs use PostgreSQL, with synthetic fixture data.
 const actual=await browser.newPage();
 await actual.route('**/*',r=>r.request().url().startsWith(origin+'/')?r.continue():r.abort());
 await actual.goto(origin);
 await actual.evaluate(({e,day})=>{
 document.body.innerHTML='<main id="financeiroEmpresa" data-endpoint-piloto="1" data-instalacao-piloto="1"><button id="corpRefresh">Atualizar</button><input id="corpInicio" type="date"><input id="corpFim" type="date"><div id="corpStatus"></div><div id="corpConteudo"></div></main>';
 document.querySelector('#corpInicio').value=day;document.querySelector('#corpFim').value=day;
 globalThis.currentCompany={id:e};globalThis.currentUser={id:'fixture'};globalThis.session={access_token:'fixture-1'};globalThis.temPermissao=()=>true;globalThis.todayLocal=()=>day;globalThis.ensureSession=async()=>{};
 globalThis.request=async(url,{body,token})=>{
 const q=await fetch(url,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+token},body:JSON.stringify(body)});const d=await q.json();if(!q.ok)throw Error(d.error);return d;
 };
 },{e,day:String(seed.dia).slice(0,10)});
 await actual.addScriptTag({content:fs.readFileSync('assets/financeiro-empresarial.js','utf8')});
 await actual.evaluate(()=>window.ewFinanceiroEmpresa.abrir());
 assert.equal(await actual.locator('#corpStatus').textContent(),'Consulta concluída.');
 assert.ok((await actual.locator('#corpConteudo').textContent()).includes('Serviço sintético navegador'),'Título do banco não apareceu na abertura');
 const painel=await post('ew_fin_empresa_consultar_piloto',{p_empresa_id:e,p_inicio:seed.dia,p_fim:seed.dia});
 assert.equal(painel.status,200);assert.ok(painel.data.titulos.some(t=>t.id===seed.titulo));assert.ok(Number(painel.data.a_pagar_centavos)>=7000);
 const tituloPainel=painel.data.titulos.find(t=>t.id===seed.titulo);
 assert.equal(Number(tituloPainel.baixado_centavos),1000);assert.equal(Number(tituloPainel.saldo_centavos),7000);assert.equal(tituloPainel.situacao,'PARCIAL');
 assert.ok(Number(painel.data.saidas_centavos)>=1000);
 for(let level=1;level<=8;level++){
 const q=await post('ew_fin_empresa_consultar_piloto',{p_empresa_id:e,p_inicio:seed.dia,p_fim:seed.dia},level);
 assert.equal(q.status,[1,2,5,6].includes(level)?200:403,JSON.stringify(q));
 if(q.status===200)assert.equal(Boolean(q.data.identidade_documental),[1,2,5].includes(level));
 }
 const start=performance.now();
 const carga=await Promise.all(Array.from({length:24},()=>post('ew_fin_empresa_consultar_piloto',{p_empresa_id:e,p_inicio:seed.dia,p_fim:seed.dia})));
 assert.ok(carga.every(q=>q.status===200&&q.data.titulos.some(t=>t.id===seed.titulo)));
 console.log('24 consultas concorrentes do painel em '+Math.round(performance.now()-start)+' ms (fixture pequena, não benchmark de produção)');
 await actual.locator('[data-corp-aba="obras"]').click();
 await actual.locator('#corpInstConsulta').evaluate(f=>f.closest('details').open=true);
 await actual.click('#corpInstCarregar');
 await actual.waitForSelector('#instTitulo');
 await actual.selectOption('#corpInstObra',seed.obra_a);
 await actual.locator('#corpInstConsulta button[type=submit]').click();
 await actual.waitForFunction(()=>document.querySelector('#corpInstResultado')?.textContent.includes('Resultado parcial'));
 await actual.selectOption('#instTitulo',seed.titulo);await actual.selectOption('#instObras',[seed.obra_a,seed.obra_b]);
 await actual.fill('#instMotivo','Rateio pela interface piloto');
 await actual.click('#instPrevia');
 await actual.waitForFunction(()=>document.querySelector('#instPreviaOut')?.querySelector('table'));
 actual.on('dialog',d=>d.accept());
 await actual.click('#instConfirmar');
 await actual.waitForFunction(()=>document.querySelector('#corpInstResultado')?.textContent.includes('Operação confirmada'));
 assert.equal(Number((await post('consulta',consulta)).data.centavos),2667);
 const lote=(await pool.query("SELECT id FROM ew_financeiro_interna.instalacao_lotes WHERE titulo_id=$1 AND estornado_em IS NULL",[seed.titulo])).rows[0].id;
 await actual.selectOption('#instEstorno','lote:'+lote);await actual.fill('#instMotivo','Estorno pela interface piloto');
 const respostaEstorno=actual.waitForResponse(r=>r.url().endsWith('/ew_instalacao_estornar_lote')&&r.request().method()==='POST');
 await actual.click('#instEstornar');
 assert.equal((await respostaEstorno).status(),200);
 await actual.waitForFunction(()=>document.querySelector('#corpInstResultado')?.textContent.includes('Operação confirmada'));
 assert.equal(Number((await post('consulta',consulta)).data.centavos),0);
 await actual.locator('[data-corp-aba="industrial"]').click();
 await actual.locator('#corpManutMes').evaluate(f=>f.closest('details').open=true);
 await actual.locator('#corpManutMes button[type=submit]').click();
 await actual.waitForFunction(()=>document.querySelector('#manutResultado')?.textContent.includes('1–50 de 10000'));
 await actual.click('#manutProxima');
 await actual.waitForFunction(()=>document.querySelector('#manutResultado')?.textContent.includes('51–100 de 10000'));
 await actual.click('#manutAnterior');
 await actual.waitForFunction(()=>document.querySelector('#manutResultado')?.textContent.includes('1–50 de 10000'));
 const mes=seed.dia.slice(0,7)+'-01';
 const args={p_empresa_id:e,p_competencia:mes,p_limite:50,p_offset:0};
 const antes=await post('ew_manutencao_conciliar_pagina',args);
 assert.equal(antes.status,200);assert.equal(antes.data.paginacao.total_ocorrencias,10000);
 const ocorrencia=antes.data.ocorrencias[0].id;
 const manut={p_empresa_id:e,p_ocorrencia_id:ocorrencia,p_titulo_id:'80000000-0000-0000-0000-000000000003',p_motivo:'Conciliação concorrente'};
 const ops=[crypto.randomUUID(),crypto.randomUUID()];
 const concorrentes=await Promise.all(ops.map(p_operacao_id=>post('ew_manutencao_conciliar',{...manut,p_operacao_id})));
 assert.equal(concorrentes.filter(q=>q.status===200).length,1,JSON.stringify(concorrentes));
 assert.ok(concorrentes.some(q=>q.data.error==='Ocorrência já vinculada.'));
 const vinculo=ops[concorrentes.findIndex(q=>q.status===200)];
 const depois=await post('ew_manutencao_conciliar_pagina',args);
 assert.equal(Number(depois.data.conciliado_centavos),1);assert.equal(Number(depois.data.pendente_centavos),9999);
 const estorno={p_empresa_id:e,p_operacao_id:crypto.randomUUID(),p_conciliacao_id:vinculo,p_motivo:'Estorno manutenção piloto'};
 // Reverse dependency order: maintenance cannot be reversed while its service is allocated.
 const aprop=await post('ew_instalacao_apropriar',{p_empresa:e,p_titulo:manut.p_titulo_id,p_obra:seed.obra_a,p_op:crypto.randomUUID(),p_motivo:'Apropriação de manutenção piloto'});
 assert.equal(aprop.status,200,JSON.stringify(aprop));
 const bloqueio=await post('ew_manutencao_estornar_conciliacao',estorno);
 assert.notEqual(bloqueio.status,200);assert.equal(bloqueio.data.error,'Estorne primeiro os rateios e apropriações de manutenção');
 assert.equal((await post('ew_instalacao_estornar',{p_empresa:e,p_id:aprop.data.id,p_op:crypto.randomUUID(),p_motivo:'Estorno prévio da apropriação'})).status,200);
 assert.equal((await post('ew_manutencao_estornar_conciliacao',estorno)).status,200);
 assert.equal((await post('ew_manutencao_estornar_conciliacao',estorno)).data.repetido,true);
 const final=await post('ew_manutencao_conciliar_pagina',args);
 assert.equal(Number(final.data.conciliado_centavos),0);assert.equal(Number(final.data.pendente_centavos),10000);
 assert.ok(final.data.historico.some(h=>h.id===vinculo&&h.estornado_em));
 const desvinculado=await post('ew_instalacao_apropriar',{p_empresa:e,p_titulo:manut.p_titulo_id,p_obra:seed.obra_a,p_op:crypto.randomUUID(),p_motivo:'Tentativa sem reconciliação'});
 assert.notEqual(desvinculado.status,200);assert.equal(desvinculado.data.error,'Título de manutenção desvinculado; reconcilie antes de ratear');
 // Payroll authority: concurrent distinct operations for the same source, permission and idempotent reversal.
 const folha={e,origem:'80000000-0000-0000-0000-000000000004',titulo:'80000000-0000-0000-0000-000000000005',motivo:'Vínculo de folha piloto'};
 const fops=[crypto.randomUUID(),crypto.randomUUID()];
 assert.equal((await post('ew_folha_vincular_piloto',{...folha,op:crypto.randomUUID()},5)).status,403);
 const fr=await Promise.all(fops.map(op=>post('ew_folha_vincular_piloto',{...folha,op})));
 assert.equal(fr.filter(q=>q.status===200).length,1,JSON.stringify(fr));
 const fv=fops[fr.findIndex(q=>q.status===200)];
 assert.equal((await post('ew_folha_vincular_piloto',{...folha,op:fv})).data.estado,'REPETIDO');
 const liberacao='80000000-0000-0000-0000-000000000006';
 const rateio=(titulo,valor)=>post('ew_rateio_industrial_criar',{p_empresa_id:e,p_titulo_id:titulo,p_liberacao_id:liberacao,p_versao:1,p_operacao_id:crypto.randomUUID(),p_valor_centavos:valor,p_motivo:'Rateio industrial cruzado'});
 const reverterRateio=id=>post('ew_rateio_industrial_estornar',{p_empresa_id:e,p_id:id,p_operacao_id:crypto.randomUUID(),p_motivo:'Estorno industrial cruzado'});
 const rf=await rateio(folha.titulo,10000);assert.equal(rf.status,200,JSON.stringify(rf));
 const fe={e,op:crypto.randomUUID(),vinculo:fv,motivo:'Estorno de folha piloto'};
 const bf=await post('ew_folha_estornar_piloto',fe);assert.notEqual(bf.status,200);assert.equal(bf.data.error,'Estorne primeiro os rateios e apropriações ativos');
 assert.equal((await reverterRateio(rf.data.id)).status,200);
 assert.equal((await post('ew_folha_estornar_piloto',fe)).data.estado,'ESTORNADO');
 assert.equal((await post('ew_folha_estornar_piloto',fe)).data.estado,'REPETIDO');
 // Same operation crosses automatic and manual routes: both must finish, only one inserts.
 const areaBase={p_empresa:e,p_titulo:seed.titulo,p_obras:[seed.obra_a,seed.obra_b],p_inicio:seed.dia,p_fim:seed.dia};
 const preview=await post('ew_instalacao_previa_area',areaBase);assert.equal(preview.status,200,JSON.stringify(preview));
 const areaOp=crypto.randomUUID(),areaMotivo='Rateio automático concorrente';
 const auto={...areaBase,p_op:areaOp,p_previa:preview.data,p_motivo:areaMotivo};
 const manual={empresa:e,titulo:seed.titulo,op:areaOp,linhas:preview.data.linhas,motivo:areaMotivo};
 const race=await Promise.all([post('ew_instalacao_ratear_area',auto),post('ratear',manual),post('ew_instalacao_ratear_area',auto)]);
 assert.ok(race.every(q=>q.status===200),JSON.stringify(race));
 assert.equal(race.filter(q=>q.data.repetido===false).length,1);
 assert.equal(race.filter(q=>q.data.repetido===true).length,2);
 assert.ok(race.every(q=>q.data.id===areaOp));
 const totalArea=(await pool.query("SELECT count(*) AS n,sum(valor_centavos) AS total FROM ew_financeiro_interna.instalacao_apropriacoes WHERE empresa_id=$1 AND lote_id=$2 AND estornado_em IS NULL",[e,areaOp])).rows[0];
 assert.equal(Number(totalArea.n),2);assert.equal(Number(totalArea.total),8000);
 const ea={empresa:e,lote:areaOp,op:crypto.randomUUID(),motivo:'Estorno do rateio concorrente'};
 const reversoes=await Promise.all([post('estornar',ea),post('estornar',ea)]);
 assert.ok(reversoes.every(q=>q.status===200),JSON.stringify(reversoes));
 assert.equal(reversoes.filter(q=>q.data.repetido===false).length,1);
 assert.equal(Number((await post('consulta',consulta)).data.centavos),0);
 // Race between two actual destinations for the same classified service title.
 const crossTitle=seed.titulo;
 const cross=await Promise.all([rateio(crossTitle,8000),post('ew_instalacao_apropriar',{p_empresa:e,p_titulo:crossTitle,p_obra:seed.obra_a,p_op:crypto.randomUUID(),p_motivo:'Apropriação concorrente cruzada'})]);
 assert.equal(cross.filter(q=>q.status===200).length,1,JSON.stringify(cross));
 assert.ok(cross.some(q=>['Título já rateado na fabricação','Título já apropriado na instalação'].includes(q.data.error)),JSON.stringify(cross));
 const totals=(await pool.query("SELECT (SELECT coalesce(sum(valor_centavos),0) FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=$1 AND titulo_id=$2 AND estornado_em IS NULL)+(SELECT coalesce(sum(valor_centavos),0) FROM ew_financeiro_interna.instalacao_apropriacoes WHERE empresa_id=$1 AND titulo_id=$2 AND estornado_em IS NULL) AS total",[e,crossTitle])).rows[0];
 assert.equal(Number(totals.total),8000);
 if(cross[0].status===200)assert.equal((await reverterRateio(cross[0].data.id)).status,200);
 else assert.equal((await post('ew_instalacao_estornar',{p_empresa:e,p_id:cross[1].data.id,p_op:crypto.randomUUID(),p_motivo:'Estorno da corrida cruzada'})).status,200);
 await actual.close();
 console.log('PASS: Chromium + PostgreSQL, oito níveis sintéticos, corrida e estorno');
}finally{await browser?.close();await new Promise(resolve=>server.close(resolve));await pool.end();}
