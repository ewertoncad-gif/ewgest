import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {chromium} from 'playwright';
const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
const h=read('app.html');
assert.match(h,/id="cemQuoteSave"[^>]*>Próxima etapa</);
const slice=(a,b)=>h.slice(h.indexOf(a),h.indexOf(b,h.indexOf(a)));
const browser=await chromium.launch();
try{
 const p=await browser.newPage();
 p.setDefaultTimeout(6000);
 const errors=[];p.on('pageerror',e=>errors.push(e.message));
 await p.route('**/*',r=>r.fulfill({contentType:'text/html',body:'<style>.hidden{display:none!important}</style>'+slice('<section id="cemImport"','</section>')+'</section>'}));
 await p.goto('https://cem.test/');
 await p.evaluate(()=>{
  document.getElementById('cemImport').classList.remove('hidden');
  Object.assign(window,{node:id=>document.getElementById(id),escapeHTML:x=>String(x),session:{access_token:'mock'},currentCompany:{id:'A',nome:'Teste'},
   canAdministrate:()=>true,temPermissao:()=>true,ensureSession:async()=>{},loadPanel:async()=>{},cemRenderPreview:()=>{},
   cemAnaliseGeracao:0,cemParsed:null,cemOperacaoId:null,confirm:()=>true,calls:[],
   apiGet:async t=>t==='ew_acessorios'?[{id:'1',codigo:'A1',descricao:'Fecho',fabricante:'F'}]:[],
   request:async(url,{body})=>{window.calls.push({url,body});return {operacao_id:body.p_operacao_id,tipologias:1,perfis:1,acessorios:0,existentes:0,variacoes:1};}
  });
 });
 await p.addScriptTag({content:slice('function cemSqlValues(value){','function cemEncontrarConciliacoes(')+slice('async function matVerificarZip(){','async function cemImportarSelecionados(){')});
 await p.addScriptTag({content:read('assets/cem-catalogo.js')});
 const xml=`<ExportObras><Obra Codigo="TESTE"/>
 <SQL Table="OBESQD" Flds1="ITEMOBRA" Flds2="1"/>
 <SQL Table="OBITENS" Flds1="ITEMOBRA,TIPO,CODESQD,DESCRICAO" Flds2="1,'EA1','JCR01','Janela de correr'"/>
 <SQL Table="OBITENS" Flds1="ITEMOBRA,TIPO,CODESQD,DESCRICAO" Flds2="2,'EA2','XX','Fora do cálculo'"/>
 <SQL Table="OBCALCP" Flds1="ITEMOBRA,CODPERF,CODTRAT" Flds2="1,'P1','NATURAL'"/>
 <SQL Table="PERF" Flds1="CODPERF,REF,DESCRICAO,PESO" Flds2="'P1','F','Perfil teste',1.25"/>
 <SQL Table="OBCALCA" Flds1="ITEMOBRA,CODACES" Flds2="1,'A1'"/>
 <SQL Table="ACES" Flds1="CODACES,REF,DESCRICAO,UNID" Flds2="'A1','F','Fecho','PC'"/></ExportObras>`;
 await p.evaluate(text=>{
  window.cemExtrairXML=async()=>text;
  node('matCemConferir').addEventListener('click',matVerificarZip);
 },xml);
 await p.click('#cemModoCatalogo');
 await p.setInputFiles('#matCemArquivo',{name:'teste.zip',mimeType:'application/zip',buffer:Buffer.from('teste')});
 await p.click('#matCemConferir');
 await p.waitForSelector('#cemCatRows article');
 assert.equal(await p.locator('#cemCatRows article').count(),3);
 assert.equal(await p.locator('article[data-state=existing]').count(),1);
 await p.click('#cemCat-perfil');
 await p.click('#cemCatAll');
 assert.match(await p.innerText('#cemCatSave'),/\(1\)/);
 await p.click('#cemCat-perfil');
 const row=p.locator('article').nth(1);
 await row.locator('summary').click();
 await row.locator('[data-campo=descricao]').fill('Perfil revisado');
 await row.locator('[data-ajustar]').click();
 await p.click('#cemCatAll');
 await p.click('#cemCatSave');
 await p.waitForFunction(()=>document.querySelector('#cemCatResult').textContent.includes('Concluído'));
 const calls=await p.evaluate(()=>window.calls);
 assert.equal(calls.length,1);assert.equal(calls[0].url,'/rest/v1/rpc/ew_cem_cadastrar_catalogo');
 const itens=calls[0].body.p_itens;
 assert.deepEqual(itens.map(x=>x.codigo),['JCR01','P1']);
 assert.equal(itens[1].descricao,'Perfil revisado');
 assert.ok(!JSON.stringify(itens).includes('quantidade_prevista'));
 await p.click('#cemModoObra');
 assert.ok(await p.isVisible('#cemObraChoices'));assert.ok(!await p.isVisible('#cemCatalogPanel'));
 assert.deepEqual(errors,[]);
}finally{await browser.close();}
