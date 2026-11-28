import { chromium } from 'playwright';
import assert from 'node:assert/strict';
import fs from 'node:fs';
const browser=await chromium.launch({headless:true});
try {
 for (const viewport of [{width:1440,height:900},{width:390,height:844}]) {
  const page=await browser.newPage({viewport});
  const errors=[]; page.on('pageerror',e=>errors.push(e.message));
  await page.route('**/*',route=>route.abort());
  await page.setContent('<main id="financeiroEmpresa" data-endpoint-piloto="1"><button id="corpRefresh">Atualizar</button><input id="corpInicio" type="date"><input id="corpFim" type="date"><div id="corpStatus"></div><div id="corpConteudo"></div></main>');
  await page.evaluate(()=>{
   globalThis.currentCompany={id:'empresa-fixture'};
   globalThis.currentUser={id:'usuario-fixture'};
   globalThis.session={access_token:'fixture'};
   globalThis.temPermissao=()=>true;
   globalThis.todayLocal=()=> '2026-11-28';
   globalThis.ensureSession=async()=>{};
   globalThis.calls=[];
   globalThis.request=async(url,{body})=>{
    calls.push({url,body});
    if(url.endsWith('ew_fin_empresa_consultar_piloto')) return {titulos:[],documentos:[],centros:[],caixa_centros:[],escopo_completo:true,a_pagar_centavos:0,a_receber_centavos:0,vencido_pagar_centavos:0,vencido_receber_centavos:0,entradas_centavos:0,saidas_centavos:0,origens_pendentes:0,documentos_sem_programacao:0,titulos_total:0,manutencao_paginada_versao:1};
    if(url.endsWith('ew_manutencao_conciliar_pagina')){
     const offset=body.p_offset,limite=body.p_limite;
     return {paginacao:{offset,limite,total_ocorrencias:105,historico_da_pagina:true},ocorrencias:Array.from({length:Math.min(limite,105-offset)},(_,i)=>({id:String(offset+i),codigo:'F',nome:'Fixture',custo_centavos:100,situacao:'PENDENTE'})),titulos:[],historico:[],total_centavos:10500,conciliado_centavos:0,pendente_centavos:10500};
    }
    throw Error('RPC inesperada '+url);
   };
  });
  await page.addScriptTag({content:fs.readFileSync('assets/financeiro-empresarial.js','utf8')});
  assert.deepEqual(errors,[], 'Falha na inicialização do JS');
  await page.evaluate(()=>window.ewFinanceiroEmpresa.abrir());
  assert.equal(await page.locator('#corpStatus').textContent(),'Consulta concluída.');
  assert.equal(await page.evaluate(()=>calls[0].url),'/rest/v1/rpc/ew_fin_empresa_consultar_piloto');
  await page.locator('[data-corp-aba="industrial"]').click();
  await page.locator('#corpManutMes').evaluate(form=>{for(let p=form.parentElement;p;p=p.parentElement){if(p.tagName==='DETAILS')p.open=true;p.classList.remove('hidden');}});
  await page.locator('#corpManutMes button[type=submit]').click();
  await page.locator('#manutProxima').waitFor();
  assert.match(await page.locator('#manutResultado').innerText(),/1–50 de 105/);
  await page.locator('#manutProxima').click();
  await page.waitForFunction(()=>document.querySelector('#manutResultado').innerText.includes('51–100 de 105'));
  await page.locator('#manutProxima').click();
  await page.waitForFunction(()=>document.querySelector('#manutResultado').innerText.includes('101–105 de 105'));
  assert.equal(await page.locator('#manutProxima').isDisabled(),true);
  await page.locator('#manutAnterior').click();
  await page.waitForFunction(()=>document.querySelector('#manutResultado').innerText.includes('51–100 de 105'));
  assert.deepEqual(await page.evaluate(()=>calls.filter(c=>c.url.endsWith('ew_manutencao_conciliar_pagina')).map(c=>c.body.p_offset)),[0,50,100,50]);
  assert.deepEqual(errors,[], 'Erros de navegador');
  await page.close();
 }
} finally {await browser.close();}
console.log('PASS navegador Chromium: desktop e mobile, navegação com RPC simulada');
