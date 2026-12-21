// EWGEST — Teste end-to-end em Chromium (Playwright) do módulo Integração OMIE (PR #238).
// Valida:
// 1. ZERO persistência de dados sensíveis (localStorage, sessionStorage, IndexedDB e payload Supabase)
// 2. Preenchimento manual na exportação em memória
// 3. Download e reimportação em memória da Planilha Complementar Simplificada (.xlsx)
// 4. Carregamento e preenchimento de Omie_Ordens_Servico_v1_3_2.xlsx preservando proteção/abas ocultas
// 5. Limpeza da memória, mobile 375px e bloqueio de permissão negada (nível 08)

import assert from 'node:assert/strict';
import fs from 'node:fs';
import { chromium } from 'playwright';
import { gerarPlanilhaComplementarSimplificada, unzipAll, zipEntries } from '../assets/omie-xlsx.mjs';

const cssCode = fs.readFileSync(new URL('../assets/omie-integracao.css', import.meta.url), 'utf8');
const jsCode = fs.readFileSync(new URL('../assets/omie-integracao.js', import.meta.url), 'utf8');
const xlsxCode = fs.readFileSync(new URL('../assets/omie-xlsx.mjs', import.meta.url), 'utf8');
const apiCoreCode = fs.readFileSync(new URL('../assets/omie-api-core.mjs', import.meta.url), 'utf8');

// Verificação estática: assets/omie-integracao.js não pode chamar localStorage, sessionStorage nem indexedDB
assert.ok(!/\blocalStorage\s*\./.test(jsCode) && !/\blocalStorage\s*\[/.test(jsCode), 'omie-integracao.js não deve acessar localStorage');
assert.ok(!/\bsessionStorage\s*\./.test(jsCode) && !/\bsessionStorage\s*\[/.test(jsCode), 'omie-integracao.js não deve acessar sessionStorage');
assert.ok(!/\bindexedDB\s*\./.test(jsCode) && !/\bindexedDB\s*\[/.test(jsCode), 'omie-integracao.js não deve acessar indexedDB');
assert.ok(!jsCode.includes('ew_omie_obras_dados') && !jsCode.includes('ew_omie_fornecedores_dados'), 'omie-integracao.js não deve persistir dados sensíveis de clientes/fornecedores no Supabase');

async function buildProtectedOmieOSTemplateBuffer() {
  const NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  const REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  const PKG = 'http://schemas.openxmlformats.org/package/2006/relationships';
  const headers = [
    'Código de Integração',
    'Cliente (Razão Social, Nome Fantasia, CNPJ ou CPF)',
    'Previsão de Faturamento',
    'Número de Parcelas',
    'Categoria',
    'Conta Corrente',
    'Tributação do Serviço',
    'Código do Serviço Municipal',
    'Código do Serviço LC116',
    'Quantidade',
    'Valor Unitário',
    'Descrição do Serviço',
    'Projeto',
    'Etapa',
  ];
  const col = i => String.fromCharCode(65 + i);
  const ss = `<sst xmlns="${NS}" count="${headers.length}" uniqueCount="${headers.length}">${headers.map(h => `<si><t>${h}</t></si>`).join('')}</sst>`;
  const hdr = `<row r="5">${headers.map((_, i) => `<c r="${col(i)}5" s="1" t="s"><v>${i}</v></c>`).join('')}</row>`;
  const blank = `<row r="6">${headers.map((_, i) => `<c r="${col(i)}6" s="2"/>`).join('')}</row>`;
  const s1 = `<worksheet xmlns="${NS}"><dimension ref="A1:${col(headers.length - 1)}6"/><sheetData>${hdr}${blank}</sheetData><sheetProtection sheet="1" password="BEEF"/></worksheet>`;
  const s2 = `<worksheet xmlns="${NS}"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>OMIE_OS_V1_3_2_META_OK</t></is></c></row></sheetData></worksheet>`;
  const styles = `<styleSheet xmlns="${NS}"><cellXfs count="3"><xf/><xf><protection locked="1"/></xf><xf applyProtection="1"><protection locked="0"/></xf></cellXfs></styleSheet>`;
  const files = new Map([
    ['_rels/.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>`],
    ['[Content_Types].xml', `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>`],
    ['xl/workbook.xml', `<workbook xmlns="${NS}" xmlns:r="${REL}"><sheets><sheet name="Omie_Ordens_Servico" sheetId="1" r:id="rId1"/><sheet name="_OMIE_META" sheetId="2" state="veryHidden" r:id="rId2"/></sheets></workbook>`],
    ['xl/_rels/workbook.xml.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="${REL}/worksheet" Target="worksheets/sheet2.xml"/><Relationship Id="rId3" Type="${REL}/sharedStrings" Target="sharedStrings.xml"/><Relationship Id="rId4" Type="${REL}/styles" Target="styles.xml"/></Relationships>`],
    ['xl/worksheets/sheet1.xml', s1],
    ['xl/worksheets/sheet2.xml', s2],
    ['xl/sharedStrings.xml', ss],
    ['xl/styles.xml', styles],
  ]);
  const blob = zipEntries(files);
  return Buffer.from(await blob.arrayBuffer());
}

const fixtureHtml = `<!doctype html>
<html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<style>body{font-family:sans-serif;margin:0;padding:12px}.panel{border:1px solid #ddd;border-radius:10px;padding:12px;margin-bottom:12px}.btn{padding:8px 12px;border-radius:8px;cursor:pointer}.hidden{display:none}.feedback.ok{color:#065f46}.feedback.err{color:#991b1b}${cssCode}</style>
</head><body>
<section id="omiePage"><div id="omieContent"></div></section>
<script>
window.__supabasePayloads = [];
let currentCompany = { id: 'emp-1', nome: 'GVG Esquadrias' };
let currentAccessFlags = { 'omie.consultar': true, 'omie.configurar': true, 'omie.exportar': true };
let session = { access_token: 'tok-test' };
let works = [
  { id: 'obra-1', empresa_id: 'emp-1', codigo: 'OB-01', nome: 'Residencial Essence', cliente: 'Construtora Alpha' },
  { id: 'obra-outra', empresa_id: 'emp-2', codigo: 'OB-99', nome: 'Obra Outra Empresa', cliente: 'Outro' },
];
function temPermissao(k) { return currentAccessFlags[k] === true; }
async function ensureSession() { return session; }
async function request(path, opts) {
  window.__supabasePayloads.push({ path, body: opts?.body || null });
  if (path.includes('ew_omie_consultar')) return { config_empresa: {}, equivalencias: [], exportacoes: [] };
  if (path.includes('ew_omie_salvar_config_empresa')) return opts.body.p_config;
  if (path.includes('ew_omie_salvar_equivalencias')) return { equivalencias: opts.body.p_equivalencias };
  if (path.includes('ew_omie_registrar_exportacao')) return { id: 'log-1' };
  throw Error('RPC mock indisponível');
}
async function apiGet(table) {
  if (table === 'esquadrias') return [{ id: 'e1', codigo: 'EA2', descricao: 'Janela', quantidade: 10, largura_mm: 1200, altura_mm: 1400 }];
  if (table === 'ew_obra_faturamentos') return [{ id: 'f1', categoria: 'instalacao', status: 'emitido', valor_total: 12000, data_faturamento: '2026-12-10', numero_documento: 'OS-01' }];
  if (table === 'ew_obra_faturamentos_itens') return [{ faturamento_id: 'f1', esquadria_id: 'e1', quantidade: 10, valor_total: 12000 }];
  if (table === 'ew_obra_despesas') return [{ id: 'd1', categoria: 'aluminio', status: 'aprovada', fornecedor: 'Alumínio Brasil', valor: 4000, data_documento: '2026-12-05', numero_documento: 'NF-100' }];
  if (table === 'ew_fornecedores') return [{ id: 'forn-1', nome: 'Alumínio Brasil', ativo: true }];
  if (table === 'ew_locais_fisicos') return [{ nome: 'Galpão 1', ativo: true }];
  return [];
}
</script>
<script src="/assets/omie-integracao.js"></script>
</body></html>`;

const browser = await chromium.launch({ headless: true });
try {
  const ctx = await browser.newContext({ acceptDownloads: true });
  const page = await ctx.newPage();
  const pageErrors = [];
  page.on('pageerror', e => pageErrors.push(e.message));

  await page.route('https://ewgest.test/**', async route => {
    const url = route.request().url();
    if (url.endsWith('/index.html')) {
      return route.fulfill({ status: 200, contentType: 'text/html; charset=utf-8', body: fixtureHtml });
    }
    if (url.includes('/assets/omie-integracao.js')) {
      return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: jsCode });
    }
    if (url.includes('/assets/omie-xlsx.mjs')) {
      return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: xlsxCode });
    }
    if (url.includes('/assets/omie-api-core.mjs')) {
      return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: apiCoreCode });
    }
    return route.fulfill({ status: 404, body: '' });
  });

  await page.goto('https://ewgest.test/index.html');
  await page.evaluate(() => window.ewOmieIntegracao.abrir());
  await page.waitForSelector('#omieObraSelect');

  // 1. Isolamento por empresa: obra de emp-2 não aparece no select
  const opts = await page.locator('#omieObraSelect option').allTextContents();
  assert.ok(opts.some(t => t.includes('Residencial Essence')));
  assert.ok(!opts.some(t => t.includes('Obra Outra Empresa')), 'Isolamento por empresa obrigatório');

  // 2. Modelo padrão selecionado inclui Omie_Ordens_Servico_v1_3_2.xlsx
  assert.equal(await page.locator('#omieTipoSelect').inputValue(), 'ordem_servico');

  assert.equal(await page.locator('.omieMainTabs button').count(), 2);
  // Entrada neutra: nenhuma operação ou formulário aberto automaticamente.
  assert.equal(await page.locator('#omieExportManualForm, #omieTemplateInput, #omieBtnConsultaReal').count(), 0);
  assert.equal(await page.locator('.omieMainTabs [aria-pressed="true"]').count(), 0);
  await page.click('[data-omie-tab="geracao"]');
  await page.waitForSelector('#omieExportManualForm');
  assert.equal(await page.locator('[data-omie-tab="geracao"]').getAttribute('aria-pressed'), 'true');
  // Trocar o modelo retorna à entrada; os dados só aparecem após nova escolha.
  await page.selectOption('#omieTipoSelect', 'pedido_venda');
  assert.equal(await page.locator('#omieExportManualForm').count(), 0);
  await page.selectOption('#omieTipoSelect', 'ordem_servico');
  assert.equal(await page.locator('#omieExportManualForm').count(), 0);
  await page.click('[data-omie-tab="geracao"]');
  await page.waitForSelector('#omieExportManualForm');

  assert.equal(await page.locator('#omieBtnBaixarComplementar').isVisible(), false);
  await page.click('#omiePlanilhaComplementar > summary');

  // 3. Baixar e reimportar Planilha Complementar Simplificada (.xlsx) em memória
  const [dlComp] = await Promise.all([
    page.waitForEvent('download'),
    page.click('#omieBtnBaixarComplementar'),
  ]);
  const compStream = await dlComp.createReadStream();
  const compChunks = [];
  for await (const c of compStream) compChunks.push(c);
  const compBuf = Buffer.concat(compChunks);
  assert.ok(compBuf.length > 500, 'Planilha complementar simplificada deve ser gerada');

  await page.setInputFiles('#omieComplementarInput', {
    name: 'EWGEST_OMIE_Complementar_OB-01.xlsx',
    mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    buffer: compBuf,
  });
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('Planilha complementar carregada somente em memória'));

  // 4. Preenchimento manual na exportação (somente em memória) + stepper 5 etapas + formatação BR
  assert.equal(await page.locator('.omieStepper li').count(), 5, 'Stepper deve exibir as 5 etapas do fluxo');
  assert.equal((await page.locator('#omieExportManualForm button[type="submit"]').textContent())?.trim(), 'Conferir e seguir para próxima etapa');
  await page.fill('#omieExportManualForm input[name="cliente_cnpj_cpf"]', '12345678000199');
  await page.locator('#omieExportManualForm input[name="cliente_cnpj_cpf"]').blur();
  assert.equal(await page.locator('#omieExportManualForm input[name="cliente_cnpj_cpf"]').inputValue(), '12.345.678/0001-99', 'CNPJ deve ser padronizado no formato BR ao sair do campo');
  await page.fill('#omieExportManualForm input[name="omie_conta_corrente"]', 'Caixinha');
  await page.fill('#omieExportManualForm input[name="omie_categoria_servico"]', 'Clientes - Serviços Prestados');
  // A tributação já preenchida pela planilha complementar fica recolhida.
  const tributacao = page.locator('#omieExportManualForm input[name="os_tributacao_servico"]');
  if (await tributacao.isVisible()) await tributacao.fill('Exigível');
  else assert.equal(await tributacao.inputValue(), 'Exigível');
  await page.fill('#omieExportManualForm input[name="os_codigo_servico_municipal"]', '0702');
  await page.fill('#omieExportManualForm input[name="os_codigo_servico_lc116"]', '07.02');
  await page.click('#omieExportManualForm button[type="submit"]');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('somente na memória'));

  // 5. Carregar modelo oficial Omie_Ordens_Servico_v1_3_2.xlsx e gerar planilha preservando estrutura original
  const osTplBuf = await buildProtectedOmieOSTemplateBuffer();
  await page.setInputFiles('#omieTemplateInput', {
    name: 'Omie_Ordens_Servico_v1_3_2.xlsx',
    mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    buffer: osTplBuf,
  });
  await page.waitForFunction(() => !document.getElementById('omieBtnGerarOficial')?.disabled);

  const [dlOs] = await Promise.all([
    page.waitForEvent('download'),
    page.click('#omieBtnGerarOficial'),
  ]);
  assert.ok(dlOs.suggestedFilename().startsWith('Omie_Ordens_Servico_v1_3_2_'));
  await page.waitForFunction(() => document.getElementById('omieConfirmBox')?.textContent?.includes('Exportação confirmada'));
  const osStream = await dlOs.createReadStream();
  const osChunks = [];
  for await (const c of osStream) osChunks.push(c);
  const osOutFiles = await unzipAll(new Uint8Array(Buffer.concat(osChunks)));
  const dec = b => new TextDecoder('utf-8').decode(b);
  const s1 = dec(osOutFiles.get('xl/worksheets/sheet1.xml'));
  assert.ok(s1.includes('<sheetProtection sheet="1" password="BEEF"/>'), 'Proteção original de Omie_Ordens_Servico_v1_3_2.xlsx preservada');
  assert.ok(s1.includes('12345678000199'), 'CNPJ injetado no arquivo gerado');
  assert.ok(s1.includes('07.02'), 'LC116 injetado no arquivo gerado');
  assert.ok(dec(osOutFiles.get('xl/worksheets/sheet2.xml')).includes('OMIE_OS_V1_3_2_META_OK'), 'Aba oculta original preservada');

  // 6. Garantir ZERO persistência em localStorage, sessionStorage, IndexedDB e zero envio sensível/financeiro ao Supabase
  const storageAudit = await page.evaluate(async () => {
    const dbs = typeof indexedDB.databases === 'function' ? await indexedDB.databases() : [];
    return {
      lsLen: localStorage.length,
      ssLen: sessionStorage.length,
      idbNames: dbs.map(d => d.name),
      supabasePayloads: JSON.stringify(window.__supabasePayloads),
      cnpjPosExport: document.querySelector('#omieExportManualForm input[name="cliente_cnpj_cpf"]')?.value || '',
      contaPosExport: document.querySelector('#omieExportManualForm input[name="omie_conta_corrente"]')?.value || '',
    };
  });
  assert.equal(storageAudit.lsLen, 0, 'localStorage deve permanecer vazio');
  assert.equal(storageAudit.ssLen, 0, 'sessionStorage deve permanecer vazio');
  assert.equal(storageAudit.idbNames.length, 0, 'IndexedDB não deve ser criado pelo módulo OMIE');
  assert.ok(!storageAudit.supabasePayloads.includes('12345678000199') && !storageAudit.supabasePayloads.includes('12.345.678'), 'CNPJ/CPF jamais pode ser enviado ao Supabase');
  assert.ok(!storageAudit.supabasePayloads.includes('Caixinha'), 'Conta corrente jamais pode ser enviada ao Supabase');
  assert.ok(!storageAudit.supabasePayloads.includes('valor_total_centavos'), 'Valor financeiro jamais pode ser enviado no log de exportação');

  // 7. Descarte automático pós-exportação já deve ter zerado CNPJ e Conta Corrente da memória/DOM
  assert.equal(storageAudit.cnpjPosExport, '', 'CNPJ deve ser descartado automaticamente após exportação');
  assert.equal(storageAudit.contaPosExport, '', 'Conta corrente deve ser descartada automaticamente após exportação');

  // 7b. Preencher novamente e validar descarte automático ao encerrar a sessão
  await page.fill('#omieExportManualForm input[name="cliente_cnpj_cpf"]', '11.222.333/0001-44');
  await page.click('#omieExportManualForm button[type="submit"]');
  await page.evaluate(() => {
    window.ewOmieIntegracao.encerrarSessao();
    window.ewOmieIntegracao.abrir();
  });
  await page.waitForSelector('#omieObraSelect');
  assert.equal(await page.locator('#omieExportManualForm').count(), 0);
  await page.click('[data-omie-tab="geracao"]');
  await page.waitForSelector('#omieExportManualForm');
  const cnpjPosLogout = await page.locator('#omieExportManualForm input[name="cliente_cnpj_cpf"]').inputValue();
  assert.equal(cnpjPosLogout, '', 'Dados sensíveis devem ser descartados automaticamente ao encerrar a sessão');

  // 8. Responsividade mobile 375px
  await page.setViewportSize({ width: 375, height: 812 });
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
  assert.ok(overflow <= 2, `Sem estouro horizontal no celular (overflow=${overflow}px)`);

  // Trocar a obra ou fechar o fluxo escolhido retorna à entrada neutra.
  await page.selectOption('#omieObraSelect', '');
  assert.equal(await page.locator('#omieExportManualForm').count(), 0);
  await page.selectOption('#omieObraSelect', 'obra-1');
  assert.equal(await page.locator('#omieExportManualForm').count(), 0);
  await page.click('[data-omie-tab="geracao"]');
  await page.waitForSelector('#omieExportManualForm');
  await page.click('[data-omie-tab="geracao"]');
  assert.equal(await page.locator('#omieExportManualForm').count(), 0);

  // 9. Bloqueio de permissão negada (nível 08)
  await page.evaluate(() => {
    currentAccessFlags = { 'omie.consultar': false, 'omie.configurar': false, 'omie.exportar': false, 'financeiro.consultar': false };
    window.ewOmieIntegracao.abrir();
  });
  await page.waitForFunction(() => document.getElementById('omieContent')?.textContent?.includes('não possui permissão'));

  assert.equal(pageErrors.length, 0, 'Zero erros de console/página esperados: ' + pageErrors.join('; '));
  console.log('OK: test-omie-integracao-browser validou zero persistência, descarte automático pós-exportação/sessão, ausência de valor financeiro no log, Planilha Complementar, Omie_Ordens_Servico_v1_3_2.xlsx, mobile 375px e permissões.');
} finally {
  await browser.close();
}
