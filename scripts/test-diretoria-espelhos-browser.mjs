// EWGEST — Validação completa no Chromium (mobile 375px e desktop 1366px) do painel da diretoria,
// filtros por obra e galpões, permissões, troca de empresa e integridade XML/fórmulas dos espelhos XLSX.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {inflateRawSync} from 'node:zlib';
import {chromium} from 'playwright';

const read = (p) => readFileSync(new URL('../' + p, import.meta.url), 'utf8');

// Leitor ZIP leve para inspecionar as planilhas XML geradas pelo espelho.mjs (sem dependências externas).
function unzip(buf) {
  const files = {};
  let i = 0;
  while (i + 30 <= buf.length && buf.readUInt32LE(i) === 0x04034b50) {
    const method = buf.readUInt16LE(i + 8);
    const compLen = buf.readUInt32LE(i + 18);
    const nameLen = buf.readUInt16LE(i + 26);
    const extraLen = buf.readUInt16LE(i + 28);
    const name = buf.slice(i + 30, i + 30 + nameLen).toString('utf8');
    const dataStart = i + 30 + nameLen + extraLen;
    const raw = buf.slice(dataStart, dataStart + compLen);
    files[name] = (method === 8 ? inflateRawSync(raw) : raw).toString('utf8');
    i = dataStart + compLen;
  }
  return files;
}

function parseWorkbook(buf) {
  const files = unzip(buf);
  const wb = files['xl/workbook.xml'] || '';
  const sheets = {};
  let idx = 0;
  for (const m of wb.matchAll(/<sheet name="([^"]+)"/g)) {
    idx++;
    const xml = files[`xl/worksheets/sheet${idx}.xml`] || '';
    const cells = {};
    for (const c of xml.matchAll(/<c r="([A-Z]+\d+)"([^>]*)>(.*?)<\/c>/g)) {
      const [, ref, attrs, inner] = c;
      const f = inner.match(/<f>(.*?)<\/f>/);
      const v = inner.match(/<v>(.*?)<\/v>/);
      const t = inner.match(/<t[^>]*>(.*?)<\/t>/);
      if (f) cells[ref] = {type: 'f', value: f[1]};
      else if (attrs.includes('inlineStr')) cells[ref] = {type: 's', value: t ? t[1] : ''};
      else cells[ref] = {type: 'n', value: v ? Number(v[1]) : null};
    }
    sheets[m[1]] = cells;
  }
  return sheets;
}

// 1. Testes unitários de borda em assets/espelho.mjs (null, BRL negativo, summary vazio)
{
  const {espelho} = await import('../assets/espelho.mjs');
  const blob = espelho({
    tipo: 'faturamento',
    meta: [['Empresa', 'Teste']],
    headers: ['Data', 'Obra', 'Categoria', 'Documento', 'Status', 'Esquadria', 'Descrição', 'Qtd', 'Valor unitário', 'Valor item', 'Valor documento', 'Responsável', 'Observações'],
    rows: [['01/02/2024', 'Torre', 'Fabricação', 'NF-1', 'EMITIDO', 'EA1', 'Janela', '1', '-R$\u00a01.500,25', 'R$ 10,00', 'R$ 10,00', 'ADM', '=1+1']],
    summaryHeaders: [],
    summaryCsv: [],
  });
  const wb = parseWorkbook(Buffer.from(await blob.arrayBuffer()));
  assert.equal(wb.Dados.I2.type, 'n');
  assert.equal(wb.Dados.I2.value, -1500.25, 'BRL negativo com NBSP deve virar número');
  assert.equal(wb.Dados.M2.type, 's', 'Texto iniciado por = não pode virar fórmula');
  assert.equal(wb.Conferencia.B4.value, 0, 'Resumo vazio não deve falhar');
}

const app = read('app.html');
const html = app.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, '');
const core = app.slice(app.indexOf(' function releaseParts('), app.indexOf('function renderList()'));
const fixture = `
let session={access_token:'mock'},currentCompany={id:'a',nome:'Empresa A'},currentUser={id:'u1'},permit=true,permitFin=true;
const permissaoParaTela=()=>permit;
const temPermissao=(flag)=>{
  if(!permit)return false;
  if(!permitFin&&['financeiro.consultar','relatorios.financeiros','compras.consultar_valores'].includes(flag))return false;
  return true;
};
const podeVerRelatorios=()=>permit;
const todayLocal=()=>'2024-02-10';
const ensureSession=async()=>{};
const area=(x,q)=>x.largura_mm*x.altura_mm*q/1e6;
const works=[
  {id:'1',empresa_id:'a',nome:'Torre Sul',codigo:'OB-01'},
  {id:'3',empresa_id:'a',nome:'Galpão Manual',cadastro_manual:true},
  {id:'2',empresa_id:'b',nome:'Obra Oculta',codigo:'OB-99'}
];
const elements=[
  {id:'x1',empresa_id:'a',obra_id:'1',codigo:'EA5',largura_mm:1000,altura_mm:2000,quantidade:2},
  {id:'x2',empresa_id:'a',obra_id:'3',codigo:'EA9',largura_mm:1000,altura_mm:1000,quantidade:1}
];
let dispatchReady=true,dispatchConfig=[],shipmentHistory=[],releaseHistory=[{esquadria_id:'x1',quantidade:1}],expedicaoAtivaMap=new Map();
function setView(v){for(const id of ['dashboard','relatorios'])document.getElementById(id).classList.toggle('hidden',id!==v);}
let dates;
async function request(url,o){
  dates=o.body;
  return {
    fabrica:[
      {fabrica:'AFOGADOS',area_expedida_m2:2.5,areas_pendentes:0,material_centavos:125000,consumos:3,consumos_pendentes:0,faturamento_centavos:450000},
      {fabrica:'IMBIRIBEIRA',area_expedida_m2:1.25,areas_pendentes:1,material_centavos:0,consumos:2,consumos_pendentes:2,faturamento_centavos:100000}
    ],
    obras:[{nome:'Torre Sul',codigo:'OB-01',faturamento_centavos:550000,material_centavos:125000,consumos:5,consumos_pendentes:2}],itens:[],
    manuais:[{tipo:'PAGAR',categoria:'Energia',centro_custo:'Fábrica',valor_centavos:32000}],
    fabricacao_centavos:550000,instalacao_centavos:0,material_centavos:125000,consumos:5,consumos_pendentes:2,
    manuais_pagar_centavos:32000,manuais_receber_centavos:0,itens_total:0,material_sem_item_centavos:0
  };
}
async function apiGet(t){
  const f={id:'F',obra_id:'1',categoria:'fabricacao',data_faturamento:'2024-02-01',valor_total:30,status:'emitido',observacoes:'=1+1'};
  return ({
    ew_estoque_obras_movimentos:[10,-4].map((q,i)=>({obra_id:'1',id:String(i),quantidade_delta:q,unidade:'PC',criado_em:'2024-02-02',origem:'AJUSTE',local_estoque:'AFOGADOS'})),
    liberacoes_corte:[{id:'a',esquadria_id:'x1',quantidade:2,data_liberacao:'2024-02-02',fabrica:'AFOGADOS'}],
    romaneios:[{id:'d',obra_id:'1',data_saida:'2024-02-02',status:'emitido'}],
    romaneios_itens:[{id:'l',romaneio_id:'d',natureza:'esquadria',quantidade:1,area_m2:3.25}],
    obras:works.filter(w=>w.empresa_id==='a'),
    esquadrias:elements,
    ew_obra_faturamentos:[f,{...f,id:'C',status:'cancelado'}],
    ew_obra_faturamentos_itens:[10,20].map(valor_total=>({faturamento_id:'F',valor_total,quantidade:1}))
  })[t]||[];
}
setView('dashboard');
`;
const pageHtml = html.replace('</body>', `<script>${fixture}${core}</script><script src="/assets/painel-gerencial.js"></script><script src="/assets/relatorios-obras.js"></script></body>`);

const browser = await chromium.launch();
try {
  const page = await browser.newPage({viewport: {width: 375, height: 780}});
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  await page.route('**/*', (r) => {
    const path = r.request().url().split('?')[0].split('/').pop();
    if (path === 'demo') return r.fulfill({contentType: 'text/html', body: pageHtml});
    if (['painel-gerencial.js', 'relatorios-obras.js', 'espelho.mjs', 'compras-cotacao-xlsx.mjs'].includes(path)) {
      return r.fulfill({contentType: 'application/javascript', body: read('assets/' + path)});
    }
    return r.abort();
  });
  page.setDefaultTimeout(5000);
  await page.goto('http://localhost/demo');
  assert.deepEqual(errors, [], 'Sem erros iniciais na página');

  async function downloadWb(selector) {
    const [dl] = await Promise.all([page.waitForEvent('download'), page.click(selector)]);
    const stream = await dl.createReadStream();
    const chunks = [];
    for await (const ch of stream) chunks.push(ch);
    return parseWorkbook(Buffer.concat(chunks));
  }

  // 2. Painel da diretoria em celular (375px): obras, filtro, galpões, períodos e Excel
  await page.click('#diretoriaAbrir');
  const obraOptions = await page.innerText('#dirObra');
  assert.ok(!obraOptions.includes('Obra Oculta'), 'Outra empresa não pode aparecer no filtro de obras');
  assert.ok(!obraOptions.includes('undefined'), 'Obra sem código não pode exibir undefined');
  await page.waitForFunction(() => document.getElementById('dirGalpoes').textContent.includes('AFOGADOS'));
  const galpoesText = await page.innerText('#dirGalpoes');
  assert.ok(galpoesText.includes('AFOGADOS') && galpoesText.includes('IMBIRIBEIRA'), 'Deve listar ambos os galpões');
  assert.ok(galpoesText.includes('(parcial)') && galpoesText.includes('A apurar'), 'Deve sinalizar dados parciais/a apurar nos galpões');
  assert.equal(await page.evaluate(() => dates.p_fim), '2024-02-29', 'Ano bissexto calculado corretamente para mês');
  await page.click('[data-period="2"]');
  assert.equal(await page.evaluate(() => dates.p_inicio), '2024-01-01');
  await page.click('[data-period="0"]');
  assert.equal(await page.evaluate(() => dates.p_inicio === dates.p_fim), true);
  assert.equal(await page.evaluate(() => ewDiretoria.scrollWidth <= ewDiretoria.clientWidth), true, 'Sem overflow horizontal em 375px');

  // Filtro por obra específica (Torre Sul: 4 m², 2 m² liberados = 50%)
  await page.selectOption('#dirObra', '1');
  const resumoTorre = await page.innerText('#dirResumo');
  assert.ok(resumoTorre.includes('50%'), 'Filtro por obra deve recalcular percentual (50%)');
  await page.click('#dirResumo summary >> nth=0');
  assert.ok((await page.innerText('#dirResumo')).includes('EA5'));

  const wbObras = await downloadWb('#dirExcel');
  assert.equal(wbObras.Dados.C2.value, 4, 'Área total da Torre Sul no Excel = 4 m²');
  assert.equal(wbObras.Conferencia.B3.type, 'f', 'Conferência deve conter fórmula SUM');

  // Indisponibilidade de expedição
  await page.evaluate(() => { dispatchReady = false; dirObra.onchange(); });
  assert.ok((await page.innerText('#dirResumo')).includes('A apurar'));
  await page.click('#dirClose');

  // 3. Relatórios e Excel de conferência (faturamento, liberações, expedição, estoque)
  await page.evaluate(() => {
    document.querySelector('#navRelatorios').click();
    reportFullPeriod.checked = true;
    reportCancelled.checked = true;
    reportType.value = 'faturamento';
  });
  await page.click('#reportGenerate');
  const wbFat = await downloadWb('#reportExcel');
  assert.equal(wbFat.Dados.M2.type, 's', 'Observação =1+1 exportada como texto seguro');
  assert.equal(wbFat.Dados.J2.value, 10);
  assert.equal(wbFat.Conferencia.B4.value, 30);
  assert.ok(wbFat.Conferencia.B3.value.includes('CANCELADO'));

  // Desktop 1366px: demais tipos de relatório
  await page.setViewportSize({width: 1366, height: 768});
  for (const [tipo, col, val] of [['liberacoes', 'G2', 2], ['expedicao', 'L2', 3.25], ['estoque', 'I2', -4]]) {
    await page.selectOption('#reportType', tipo);
    assert.equal(await page.isDisabled('#reportExcel'), true, 'Alterar filtro deve invalidar snapshot até gerar novamente');
    await page.click('#reportGenerate');
    const wb = await downloadWb('#reportExcel');
    assert.equal(wb.Dados[col].value, val, `Valor incorreto em ${tipo}:${col}`);
    assert.equal(wb.Conferencia.B3.type, 'f', `Fórmula ausente em ${tipo}`);
    if (tipo === 'estoque') assert.equal(wb.Dados.K2.value, 6, 'Saldo após movimento no estoque = 6');
  }

  // Troca de empresa invalida exportação
  await page.evaluate(() => { currentCompany.id = 'b'; reportExcel.click(); });
  await page.waitForFunction(() => reportStatus.textContent.includes('novamente'));

  // Excel da tela ignora colunas ocultas
  await page.evaluate(() => {
    currentCompany.id = 'a';
    stock.classList.remove('hidden');
    stock.insertAdjacentHTML('beforeend', '<table><tr><td>Visível</td><td hidden>Privado</td></tr></table>');
  });
  const wbTela = await downloadWb('#stock button:text-is("Excel da tela")');
  const telaText = JSON.stringify(wbTela.Dados);
  assert.ok(telaText.includes('Visível') && !telaText.includes('Privado'), 'Excel da tela deve omitir células ocultas');

  // Permissões: perfil misto sem financeiro bloqueia painel da diretoria e Excel da tela
  await page.evaluate(() => { permitFin = false; setView('dashboard'); diretoriaAbrir.click(); });
  assert.equal(await page.evaluate(() => ewDiretoria.open), false, 'Perfil sem permissão financeira não pode abrir painel da diretoria');

  // Acesso negado total
  await page.evaluate(() => { permit = false; diretoriaAbrir.click(); });
  assert.equal(await page.evaluate(() => ewDiretoria.open), false);

  assert.deepEqual(errors, [], 'Nenhum pageerror durante todo o fluxo');
  console.log('PASS Chromium diretoria/espelhos: mobile 375px, desktop 1366px, obras, galpões, fórmulas XLSX, permissões e isolamento.');
} finally {
  await browser.close();
}
