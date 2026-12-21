"""Executar na raiz com Playwright, Chromium e openpyxl. Nenhum acesso externo."""
from pathlib import Path
from tempfile import TemporaryDirectory
import re,os
from playwright.sync_api import sync_playwright
from openpyxl import load_workbook
app=Path('app.html').read_text()
html=re.sub(r'<script\b[^>]*>.*?</script>', '',app,flags=re.S|re.I)
core=app[app.index(' function releaseParts('):app.index('function renderList()')]
fixture="""
let session={},currentCompany={id:'a',nome:'A'},currentUser={id:'u'},permit=true;
const permissaoParaTela=()=>permit,temPermissao=()=>permit,podeVerRelatorios=()=>permit,todayLocal=()=>'2024-02-10',ensureSession=async()=>{};
const area=(x,q)=>x.largura_mm*x.altura_mm*q/1e6;
const works=[{id:'1',empresa_id:'a',nome:'Torre'},{id:'2',empresa_id:'b',nome:'Oculta'}];
const elements=[{id:'x',empresa_id:'a',obra_id:'1',codigo:'EA5',largura_mm:1000,altura_mm:2000,quantidade:2}];
let dispatchReady=true,dispatchConfig=[],shipmentHistory=[],releaseHistory=[{esquadria_id:'x',quantidade:1}],expedicaoAtivaMap=new Map();
function setView(v){for(const id of ['dashboard','relatorios'])document.getElementById(id).classList.toggle('hidden',id!==v)}
let dates;
async function request(url,o){
 dates=o.body;
 return {fabrica:[{fabrica:'Galpão A',area_expedida_m2:2,areas_pendentes:0,material_centavos:0,consumos:0,consumos_pendentes:0,faturamento_centavos:0}],obras:[],itens:[],manuais:[],fabricacao_centavos:0,instalacao_centavos:0,material_centavos:0,consumos:0,consumos_pendentes:0,manuais_pagar_centavos:0,manuais_receber_centavos:0,itens_total:0,material_sem_item_centavos:0};
}
async function apiGet(t){
 const f={id:'F',obra_id:'1',categoria:'fabricacao',data_faturamento:'2024-02-01',valor_total:30,status:'emitido',observacoes:'=1+1'};
 return ({
 ew_estoque_obras_movimentos:[10,-4].map((q,i)=>({obra_id:'1',id:String(i),quantidade_delta:q,unidade:'PC',criado_em:'2024-02-02',origem:'AJUSTE'})),
 liberacoes_corte:[{id:'a',esquadria_id:'x',quantidade:2,data_liberacao:'2024-02-02'}],
 romaneios:[{id:'d',obra_id:'1',data_saida:'2024-02-02',status:'emitido'}],
 romaneios_itens:[{id:'l',romaneio_id:'d',natureza:'esquadria',quantidade:1,area_m2:3.25}],
 obras:works.slice(0,1),esquadrias:elements,ew_obra_faturamentos:[f,{...f,id:'C',status:'cancelado'}],ew_obra_faturamentos_itens:[10,20].map(valor_total=>({faturamento_id:'F',valor_total,quantidade:1}))})[t]||[];
}
setView('dashboard');
"""
html=html.replace('</body>','<script>'+fixture+core+'</script><script src="/assets/painel-gerencial.js"></script><script src="/assets/relatorios-obras.js"></script></body>')
with sync_playwright() as pw, TemporaryDirectory() as tmp:
 browser=pw.chromium.launch(executable_path=os.getenv('CHROMIUM'))
 p=browser.new_page(viewport={'width':375,'height':780})
 errors=[]
 p.on('pageerror',lambda e:errors.append(str(e)))
 def route(r):
  path=r.request.url.split('?')[0].split('/')[-1]
  if path=='demo':r.fulfill(content_type='text/html',body=html)
  elif path in ['painel-gerencial.js','relatorios-obras.js','espelho.mjs','compras-cotacao-xlsx.mjs']:r.fulfill(content_type='application/javascript',body=Path('assets',path).read_text())
  else:r.abort()
 p.route('**/*',route)
 p.set_default_timeout(3500)
 p.goto('http://localhost/demo')
 assert not errors,errors
 p.click('#diretoriaAbrir')
 assert '50%' in p.inner_text('#dirResumo') and 'Oculta' not in p.inner_text('#dirObra')
 assert p.evaluate('dates.p_fim')=='2024-02-29'
 p.click('[data-period="2"]')
 assert p.evaluate('dates.p_inicio')=='2024-01-01'
 p.click('[data-period="0"]')
 assert p.evaluate('dates.p_inicio===dates.p_fim')
 assert p.evaluate('ewDiretoria.scrollWidth<=ewDiretoria.clientWidth')
 p.click('#dirResumo summary >> nth=0')
 assert 'EA5' in p.inner_text('#dirResumo')
 def download(button):
  with p.expect_download() as d:p.click(button)
  file=Path(tmp,'test.xlsx')
  d.value.save_as(file)
  return load_workbook(file)
 assert download('#dirExcel')['Dados']['C2'].value==4
 p.evaluate("dispatchReady=false;dirObra.onchange()")
 assert 'A apurar' in p.inner_text('#dirResumo')
 p.click('#dirClose')
 p.evaluate("document.querySelector('#navRelatorios').click();reportFullPeriod.checked=true;reportCancelled.checked=true;reportType.value='faturamento'")
 p.click('#reportGenerate')
 print(p.inner_text('#reportStatus'),errors)
 w=download('#reportExcel')
 assert w['Dados']['M2'].data_type=='s' and w['Dados']['J2'].value==10
 assert w['Conferencia']['B4'].value==30 and 'CANCELADO' in w['Conferencia']['B3'].value
 p.set_viewport_size({'width':1366,'height':768})
 for tipo,col,val in [('liberacoes','G2',2),('expedicao','L2',3.25),('estoque','I2',-4)]:
  p.select_option('#reportType',tipo)
  assert p.is_disabled('#reportExcel')
  p.click('#reportGenerate')
  w=download('#reportExcel')
  assert w['Dados'][col].value==val and w['Conferencia']['B3'].data_type=='f'
 assert w['Dados']['K2'].value==6
 p.evaluate("currentCompany.id='b';reportExcel.click()")
 p.wait_for_function("reportStatus.textContent.includes('novamente')")
 p.evaluate("""currentCompany.id='a';stock.classList.remove('hidden');stock.insertAdjacentHTML('beforeend','<table><tr><td>Visível</td><td hidden>Privado</td></tr></table>')""")
 w=download('#stock button:text-is("Excel da tela")')
 assert 'Visível' in str(list(w['Dados'].values)) and 'Privado' not in str(list(w['Dados'].values))
 p.evaluate("permit=false;setView('dashboard');diretoriaAbrir.click()")
 assert not p.evaluate('ewDiretoria.open')
 assert not errors,errors
 print('OK')
 browser.close()
