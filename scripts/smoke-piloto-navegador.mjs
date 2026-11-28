// Smoke test of the full isolated app against hosted Supabase Auth/PostgREST.
// No secrets in arguments, browser traces, screenshots or logs. Synthetic accounts only.
import assert from 'node:assert/strict';
import {readFile,lstat} from 'node:fs/promises';
import {createServer} from 'node:http';
import {resolve,dirname,extname,relative,isAbsolute} from 'node:path';
import {fileURLToPath} from 'node:url';
import {chromium} from 'playwright';
const root=resolve(dirname(fileURLToPath(import.meta.url)),'..');
const ref='evvoqgkldmpesmyyivzt',api='https://'+ref+'.supabase.co';
assert.equal(process.env.EWGEST_PILOT_PROJECT_REF,ref,'Somente homologação.');
const dist=resolve(root,'dist-piloto-isolado');
const html=await readFile(resolve(dist,'app.html'),'utf8');
assert.match(html,/const API_BASE = "https:\/\/evvoqgkldmpesmyyivzt\.supabase\.co";/);
assert.ok(html.includes('HOMOLOGAÇÃO ISOLADA')&&!html.includes('knsmefqcdvxacvdauezu'));
assert.ok(html.includes('data-endpoint-piloto="1"')&&!html.includes('data-instalacao-piloto="1"'));
const path=resolve(process.env.EWGEST_PILOT_CREDENTIALS_FILE||root),rel=relative(root,path);
assert.ok(rel.startsWith('..')||isAbsolute(rel),'Credenciais externas ao Git.');
const info=await lstat(path);assert.ok(info.isFile()&&!info.isSymbolicLink());
if(process.platform!=='win32')assert.equal(info.mode&0o077,0,'Permissões do arquivo de credenciais excessivas.');
const accounts=(await readFile(path,'utf8')).trim().split(/\r?\n/).map(JSON.parse);
const rawArgs=process.argv.slice(2);
const hosted=rawArgs.includes('--hosted');
assert.ok(new Set(rawArgs).size===rawArgs.length,'Argumento repetido.');
const args=rawArgs.filter(x=>x!=='--hosted');
const hostedOrigin='https://ewgest-piloto-gvg.pages.dev';
assert.ok(args.length===0||(args.length===1&&args[0]==='--admins-only'),'Modo de teste desconhecido.');
const adminsOnly=args.length===1;
assert.equal(accounts.length,adminsOnly?2:11);
const company=accounts[0].empresa_id;
assert.deepEqual(accounts.filter(x=>x.empresa_id===company).map(x=>x.nivel).sort((a,b)=>a-b),adminsOnly?[1]:[1,2,3,4,5,6,7,8,9,10]);
assert.equal(new Set(accounts.map(x=>x.empresa_id)).size,2);
const secondary=accounts.filter(x=>x.empresa_id!==company);
assert.equal(secondary.length,1);assert.equal(secondary[0].nivel,1);
assert.equal(new Set(accounts.map(x=>x.id)).size,accounts.length);
const mimes={'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.css':'text/css; charset=utf-8','.png':'image/png','.svg':'image/svg+xml','.webp':'image/webp'};
const server=createServer(async(req,res)=>{
 try{
  const pathname=new URL(req.url,'http://127.0.0.1').pathname;
  let relPath=pathname==='/'||pathname==='/app'||pathname==='/app/'?'app.html':pathname.slice(1);
  if(!/^(app\.html|assets\/[A-Za-z0-9_.\/-]+|icons\/[A-Za-z0-9_.\/-]+)$/.test(relPath)||relPath.includes('..')){res.writeHead(404);return res.end();}
  const full=resolve(dist,relPath);if(!(await lstat(full)).isFile())throw Error('not a file');
  const data=await readFile(full);
  res.writeHead(200,{'Content-Type':mimes[extname(full)]||'application/octet-stream','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'});res.end(data);
 }catch{res.writeHead(404);res.end();}
});
let browser;
try{
 if(!hosted)await new Promise(r=>server.listen(0,'127.0.0.1',r));
 const origin=hosted?hostedOrigin:'http://127.0.0.1:'+server.address().port;
 browser=await chromium.launch({headless:true});
 for(const x of accounts){
  const context=await browser.newContext({viewport:{width:1280,height:900},serviceWorkers:'block'});
  try{
   const page=await context.newPage();
   const verificationFailures=[];
   let hostedDocumentVerified=false;
   await page.route('**/*',async route=>{
    const req=route.request(),u=new URL(req.url());
    if(u.origin===api)return route.continue();
    if(u.origin!==origin)return route.abort();
    if(!hosted)return route.continue();
    try{
     assert.equal(req.method(),'GET','Origem estática não deve receber dados.');
     const relPath=(u.pathname==='/app/'||u.pathname==='/app')?'app.html':u.pathname.slice(1);
     assert.ok(/^(app\.html|assets\/[A-Za-z0-9_.\/-]+|icons\/[A-Za-z0-9_.\/-]+)$/.test(relPath)&&!relPath.includes('..'),'Arquivo não previsto.');
     const full=resolve(dist,relPath);
     assert.ok((await lstat(full)).isFile());
     const expected=await readFile(full);
     const response=await route.fetch({maxRedirects:0,timeout:15000});
     assert.equal(response.status(),200,'Resposta estática divergente.');
     const actual=await response.body();
     assert.ok(actual.equals(expected),'Arquivo hospedado diverge do pacote aprovado.');
     if(relPath==='app.html'){
      const csp=response.headers()['content-security-policy']||'';
      assert.ok(csp.includes(api)&&csp.includes("frame-ancestors 'none'")&&!csp.includes('knsmefqcdvxacvdauezu'),'CSP hospedada divergente.');
      hostedDocumentVerified=true;
     }
     // Deliver exactly the bytes verified above, not a second network response.
     await route.fulfill({response,body:actual});
    }catch{
     verificationFailures.push('Falha de integridade de arquivo hospedado.');
     await route.abort();
    }
   });
   await page.goto(origin+(hosted?'/app/':'/app'),{waitUntil:'networkidle'});
   if(hosted){
    assert.equal(new URL(page.url()).origin,hostedOrigin);
    assert.ok(hostedDocumentVerified,'Documento hospedado não verificado.');
    assert.equal(verificationFailures.length,0,'Integridade hospedada não confirmada.');
   }
   await page.locator('#email').fill(x.email);
   await page.locator('#password').fill(x.password);
   let requestsDuringLogin=0;
   const countRequest=req=>{if(new URL(req.url()).origin===api)requestsDuringLogin++;};
   page.on('request',countRequest);
   const loginStart=performance.now();
   await page.locator('#loginButton').click();
   await page.waitForFunction(()=>document.getElementById('logout')&&!document.getElementById('logout').classList.contains('hidden'),{},{timeout:45000});
   const companyLabel='EWGEST PILOTO SINTETICO '+(x.empresa_id===company?'A':'B');
   await page.waitForFunction(label=>document.getElementById('heading')?.textContent.includes(label),companyLabel);
   const loginMs=Math.round(performance.now()-loginStart);
   page.off('request',countRequest);
   console.log('Tempo até painel: '+loginMs+' ms; chamadas ao Supabase: '+requestsDuringLogin+'; nível interno '+x.nivel);
   assert.match(await page.locator('#topTag').textContent(),new RegExp('Nível '+String(({8:6,6:7,7:8})[x.nivel]??x.nivel).padStart(2,'0')));
   if(x.nivel===1){
    if(hosted){
     await page.locator('#navCadastros').click();
     await page.locator('#cadastroJumpObras').click();
     await page.locator('#manageWorksRefresh').click();
     await page.waitForFunction(()=>document.querySelector('#manageWorksFeedback')?.textContent.includes('Obras atualizadas.'));
     const own='TESTE PILOTO '+(x.empresa_id===company?'A':'B')+' - 001';
     const other='TESTE PILOTO '+(x.empresa_id===company?'B':'A')+' - 001';
     const listing=await page.locator('#manageWorksList').innerText();
     assert.ok(listing.includes(own),'Obra sintética própria ausente.');
     assert.ok(!listing.includes(other),'Obra sintética cruzada indevida.');
     console.log('PASS: obra persistida e separação entre empresas pela interface hospedada.');
     // Read-only navigation across the existing synthetic companies. Never submit forms.
     const assertWorkOptions=async(id,required=true)=>{
      const control=page.locator('#'+id);
      await control.waitFor({state:'visible'});
      const names=await control.locator('option').allTextContents();
      assert.ok(!names.some(name=>name.includes(other)),id+': obra cruzada indevida.');
      if(required)assert.ok(names.some(name=>name.includes(own)),id+': obra própria ausente.');
     };
     const expand=async id=>{
      const nav=page.locator('#'+id);
      if(await nav.getAttribute('aria-expanded')!=='true')await nav.click();
     };
     await expand('navStock');
     await page.locator('[data-stock-modo="consulta"]').click();
     await page.locator('#stock').waitFor({state:'visible'});
     await page.waitForFunction(()=>document.getElementById('stockMessage')?.textContent==='');
     await assertWorkOptions('stockWork');
     await expand('navCompras');
     await page.locator('#comprasTabSolicitacao').click();
     await page.locator('#comprasDestino').waitFor({state:'visible'});
     await page.waitForFunction(()=>document.getElementById('comprasMensagem')?.textContent==='');
     await assertWorkOptions('comprasDestino');
     for(const id of ['comprasTabCotacao','comprasTabAprovacao','comprasTabPedido']){
      await page.locator('#'+id).click();
      await page.waitForFunction(()=>document.getElementById('comprasMensagem')?.textContent===''&&document.getElementById('comprasConteudo')?.children.length>0);
      assert.ok(!(await page.locator('#comprasConteudo').innerText()).includes(other),'Compras: obra cruzada indevida.');
     }
     await expand('navRecebimento');
     await page.locator('[data-recebimento-modo="pedido"]').click();
     await page.locator('#recebimento').waitFor({state:'visible'});
     await assertWorkOptions('recebimentoWork');
     await page.locator('#navFinanceiro').click();
     await assertWorkOptions('finWork');
     await page.locator('#navRomaneios').click();
     await assertWorkOptions('hubWorkSelect',false); // Empty works have no dispatchable elements.
     console.log('PASS: navegação hospedada somente leitura, seletores próprios e nenhuma obra cruzada em estoque, compras, recebimento, financeiro e romaneios.');

    }
    await page.locator('#navAccessLevels').click();
    await page.waitForFunction(()=>document.querySelectorAll('#userLevelsTabs [data-level]').length===10);
    for(const n of [9,10]){
     await page.locator('#userLevelsTabs [data-level="'+n+'"]').click();
     assert.equal(await page.locator('#userLevelsGroups [data-flag]:checked').count(),0);
    }
   }
   if([1,2,8].includes(x.nivel)){
    assert.ok(await page.locator('#navRH').isEnabled());
    await page.locator('#navRH').click();
    await page.waitForFunction(()=>document.querySelector('#rhConteudo #rhFunc'));
    assert.equal(await page.locator('#rhFuncao').evaluate(el=>el.tagName),'SELECT');
   }
   if([1,2,4].includes(x.nivel)){
    assert.ok(await page.locator('#navFerramentas').isEnabled());
    await page.locator('#navFerramentas').click();
    await page.waitForFunction(()=>document.querySelector('#toolCadastroLista'));
    await page.locator('#toolModo').click();
    await page.waitForFunction(()=>document.querySelector('#toolTitulo')?.textContent==='Cadastro de máquinas e ferramentas');
   }
   if(x.nivel>=9){
    for(const id of ['navRH','navFerramentas','navFinanceiroEmpresa','navAccessLevels'])assert.ok(await page.locator('#'+id).isDisabled());
   }
   await page.locator('#logout').click();
   await page.waitForFunction(()=>!document.getElementById('login').classList.contains('hidden'));
   assert.equal(verificationFailures.length,0,'Falha de integridade durante navegação.');
   console.log('PASS navegador: empresa '+(x.empresa_id===company?'A':'B')+', nível interno '+x.nivel);
  }finally{await context.close();}
 }
 console.log(hosted?'Origem testada: Cloudflare piloto com bytes verificados.':'Origem testada: servidor local, Supabase hospedado.');
 console.log(adminsOnly?'PASS PARCIAL: navegador real, administradores A/B; demais níveis não homologados.':'PASS: navegador real + Auth/PostgREST do projeto de homologação; sem expedição ou emissão fiscal.');
}catch{console.error('Smoke test interrompido. Consulte o navegador em ambiente autorizado; não foram gravados tokens, senhas ou screenshots.');process.exitCode=1;}
finally{await browser?.close();if(server.listening)await new Promise(r=>server.close(r));}
