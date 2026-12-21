// EWGEST — Teste E2E em Chromium (desktop 1366px e mobile 375px) da tela Integração OMIE:
// controle de permissão (permitido vs negado), diagnóstico de pendências por obra,
// salvamento de equivalências, upload de modelo oficial .xlsx do OMIE e validação binária do download.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {chromium} from 'playwright';
import {unzipAll, zipEntries} from '../assets/omie-xlsx.mjs';

const read = p => readFileSync(new URL('../' + p, import.meta.url), 'utf8');
const NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const PKG = 'http://schemas.openxmlformats.org/package/2006/relationships';

async function buildProtectedOmieTemplateBuffer() {
  const headers = [
    'Cliente (Razão Social, Nome Fantasia, CNPJ ou CPF)',
    'Previsão de Faturamento',
    'Categoria',
    'Número de Parcelas',
    'Produto (Código ou Descrição)',
    'Local de Estoque (Código ou Descrição)',
    'Quantidade',
    'Preço Unitário de Venda',
    'Valor do Desconto',
    'Categoria do Item',
    'Projeto',
    'Observações',
  ];
  const col = i => String.fromCharCode(65 + i);
  const hRow = `<row r="4">${headers.map((h, i) => `<c r="${col(i)}4" s="1" t="inlineStr"><is><t>${h}</t></is></c>`).join('')}</row>`;
  const bRow = `<row r="5">${headers.map((_, i) => `<c r="${col(i)}5" s="2"/>`).join('')}</row>`;
  const sheet1 = `<worksheet xmlns="${NS}"><dimension ref="A1:L5"/><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>MODELO OFICIAL OMIE</t></is></c></row>${hRow}${bRow}</sheetData><sheetProtection sheet="1" password="BEEF"/></worksheet>`;
  const hidden = `<worksheet xmlns="${NS}"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>OMIE_META_OK</t></is></c></row></sheetData></worksheet>`;
  const blob = zipEntries(new Map([
    ['_rels/.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>`],
    ['[Content_Types].xml', `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>`],
    ['xl/workbook.xml', `<workbook xmlns="${NS}" xmlns:r="${REL}"><sheets><sheet name="Omie_Pedido_Venda" sheetId="1" r:id="rId1"/><sheet name="_META" sheetId="2" state="veryHidden" r:id="rId2"/></sheets></workbook>`],
    ['xl/_rels/workbook.xml.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="${REL}/worksheet" Target="worksheets/sheet2.xml"/></Relationships>`],
    ['xl/worksheets/sheet1.xml', sheet1],
    ['xl/worksheets/sheet2.xml', hidden],
  ]));
  return Buffer.from(await blob.arrayBuffer());
}

const appHtml = read('app.html');
const htmlSemScripts = appHtml.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, '');
const omieCss = read('assets/omie-integracao.css');
const omieJs = read('assets/omie-integracao.js');
const omieXlsxMjs = read('assets/omie-xlsx.mjs');
const omieApiCoreMjs = read('assets/omie-api-core.mjs');

const fixtureScript = `
  let session = { access_token: 'mock-token' };
  let currentCompany = { id: 'emp-1', nome: 'GVG ESQUADRIAS' };
  let currentUser = { id: 'usr-1' };
  let selectedWork = null;
  let currentAccessFlags = {
    'financeiro.consultar': true,
    'financeiro.faturar': true,
    'cadastros.editar': true,
    'omie.consultar': true,
    'omie.configurar': true,
    'omie.exportar': true
  };
  let accessReady = true;
  const temPermissao = k => accessReady && currentAccessFlags[k] === true;
  const ensureSession = async () => {};
  const works = [
    { id: 'obra-1', empresa_id: 'emp-1', codigo: 'OB-2026', nome: 'Residencial Essence', cliente: 'Construtora Alpha' },
    { id: 'obra-outra', empresa_id: 'emp-2', codigo: 'OB-999', nome: 'Obra Outra Empresa', cliente: 'Sigilo' }
  ];
  window.__dbOmie = { config_empresa: {}, obra_dados: {}, fornecedores_dados: [], equivalencias: [], exportacoes: [] };
  async function apiGet(table) {
    if (table === 'esquadrias') return [{ id: 'e1', codigo: 'EA2', descricao: 'Janela 2F', largura_mm: 1500, altura_mm: 1200, quantidade: 4 }];
    if (table === 'ew_obra_faturamentos') return [{ id: 'f1', categoria: 'fabricacao', data_faturamento: '2026-12-15', numero_documento: 'NF-101', valor_total: 4000, status: 'emitido', observacoes: 'Etapa 1' }];
    if (table === 'ew_obra_faturamentos_itens') return [{ faturamento_id: 'f1', esquadria_id: 'e1', quantidade: 4, valor_total: 4000, area_m2: 7.2 }];
    if (table === 'ew_obra_despesas') return [{ id: 'd1', categoria: 'aluminio', fornecedor: 'PerfilSul', numero_documento: '554', data_documento: '2026-12-10', valor: 1850, status: 'aprovada' }];
    if (table === 'romaneios') return [{ id: 'r1', numero: 12, data_saida: '2026-12-18', motorista: 'Carlos', placa: 'ABC1D23', status: 'emitido' }];
    if (table === 'romaneios_itens') return [{ id: 'ri1', romaneio_id: 'r1', esquadria_id: 'e1', codigo: 'EA2', localizacao: '101', quantidade: 2, unidade: 'UN', fabrica: 'AFOGADOS' }];
    if (table === 'ew_fornecedores') return [{ id: 'forn-1', nome: 'PerfilSul', ativo: true }];
    if (table === 'ew_locais_fisicos') return [{ nome: 'AFOGADOS', ativo: true }];
    if (table === 'ew_precificacao_revisoes') return [{ id: 'rev-1', versao: 1 }];
    if (table === 'ew_precificacao_revisoes_itens') return [{ esquadria_id: 'e1', fabricacao_centavos: 400000, instalacao_centavos: 100000 }];
    return [];
  }
  async function request(path, opts) {
    const body = opts?.body || {};
    if (path === '/rest/v1/rpc/ew_omie_consultar') return structuredClone(window.__dbOmie);
    if (path === '/rest/v1/rpc/ew_omie_salvar_config_empresa') {
      window.__dbOmie.config_empresa = body.p_dados || {};
      return window.__dbOmie.config_empresa;
    }
    if (path === '/rest/v1/rpc/ew_omie_salvar_mapeamento_obra') {
      if (body.p_obra_dados && Object.keys(body.p_obra_dados).length) window.__dbOmie.obra_dados = body.p_obra_dados;
      if (Array.isArray(body.p_fornecedores) && body.p_fornecedores.length) window.__dbOmie.fornecedores_dados = body.p_fornecedores;
      if (Array.isArray(body.p_equivalencias) && body.p_equivalencias.length) window.__dbOmie.equivalencias = body.p_equivalencias;
      return structuredClone(window.__dbOmie);
    }
    if (path === '/rest/v1/rpc/ew_omie_registrar_exportacao') {
      window.__dbOmie.exportacoes.unshift({
        operacao_id: body.p_operacao_id,
        tipo_planilha: body.p_tipo_planilha,
        modo_geracao: body.p_modo_geracao,
        arquivo_nome: body.p_arquivo_nome,
        linhas_geradas: body.p_linhas_geradas,
        valor_total_centavos: body.p_valor_total_centavos,
        exportado_em: new Date().toISOString()
      });
      return { id: 'log-1', repetido: false };
    }
    return {};
  }
`;

const browser = await chromium.launch({ headless: true });
try {
  const context = await browser.newContext({ viewport: { width: 1366, height: 900 }, acceptDownloads: true });
  const page = await context.newPage();
  const pageErrors = [];
  page.on('pageerror', e => pageErrors.push(String(e)));

  await page.route('https://ewgest.local/**', async route => {
    const url = new URL(route.request().url());
    if (url.pathname === '/app.html') {
      return route.fulfill({ status: 200, contentType: 'text/html; charset=utf-8', body: htmlSemScripts });
    }
    if (url.pathname === '/assets/omie-integracao.css') {
      return route.fulfill({ status: 200, contentType: 'text/css; charset=utf-8', body: omieCss });
    }
    if (url.pathname === '/assets/omie-xlsx.mjs') {
      return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: omieXlsxMjs });
    }
    if (url.pathname === '/assets/omie-api-core.mjs') {
      return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: omieApiCoreMjs });
    }
    if (url.pathname.endsWith('.css')) return route.fulfill({ status: 200, contentType: 'text/css', body: '' });
    return route.fulfill({ status: 200, contentType: 'application/javascript', body: '' });
  });

  await page.goto('https://ewgest.local/app.html', { waitUntil: 'domcontentloaded' });
  await page.addScriptTag({ content: fixtureScript });
  await page.addScriptTag({ content: omieJs });

  // 1. Exibir tela omiePage e validar isolamento por empresa (obra-outra não pode aparecer)
  await page.evaluate(() => {
    document.getElementById('startup').classList.add('hidden');
    document.getElementById('omiePage').classList.remove('hidden');
    window.ewOmieIntegracao.abrir();
  });

  await page.waitForSelector('#omieObraSelect');
  const optionsText = await page.locator('#omieObraSelect option').allTextContents();
  assert.ok(optionsText.some(t => t.includes('Residencial Essence')), 'Obra da empresa atual deve aparecer');
  assert.ok(!optionsText.some(t => t.includes('Obra Outra Empresa')), 'Obra de outra empresa jamais pode aparecer');

  // 2. Com cadastros vazios, botão oficial deve estar bloqueado e pendências listadas
  await page.waitForSelector('.omiePendItem');
  assert.equal(await page.locator('#omieGerarOficial').isDisabled(), true, 'Botão oficial deve permanecer desabilitado enquanto houver pendências críticas');

  // 3. Preencher Parâmetros da Empresa (Aba 3)
  await page.click('[data-omie-tab="empresa"]');
  await page.fill('input[name="conta_corrente_padrao"]', 'Banco Itaú');
  await page.fill('input[name="local_estoque_padrao"]', 'PADRAO');
  await page.fill('input[name="categoria_venda_padrao"]', 'Venda de Esquadrias');
  await page.fill('input[name="categoria_remessa_padrao"]', 'Remessa para Obra');
  await page.fill('input[name="categoria_despesa_padrao"]', 'Compra de Matéria-Prima');
  await page.click('#omieEmpresaForm button[type="submit"]');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('Parâmetros e equivalências'));

  // 4. Preencher Dados Fiscais da Obra e Fornecedor (Aba 2)
  await page.click('[data-omie-tab="obra"]');
  await page.fill('input[name="cliente_cnpj_cpf"]', '12.345.678/0001-99');
  await page.fill('input[name="cliente_razao_social"]', 'Construtora Alpha Ltda');
  await page.fill('[data-omie-forn-id="forn-1"] input[data-f="cnpj_cpf"]', '98.765.432/0001-10');
  await page.click('#omieObraForm button[type="submit"]');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('Dados fiscais da obra'));

  // 5. Voltar à Aba 1, anexar modelo oficial protegido do OMIE e gerar planilha oficial
  await page.click('[data-omie-tab="geracao"]');
  await page.waitForFunction(() => document.body.innerText.includes('Nenhuma pendência crítica detectada'));

  const templateBuf = await buildProtectedOmieTemplateBuffer();
  await page.setInputFiles('#omieTemplateInput', {
    name: 'Omie_Pedido_Venda_Oficial.xlsx',
    mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    buffer: templateBuf,
  });
  await page.waitForFunction(() => !document.getElementById('omieGerarOficial')?.disabled);

  const [download] = await Promise.all([
    page.waitForEvent('download'),
    page.click('#omieGerarOficial'),
  ]);
  const dlStream = await download.createReadStream();
  const chunks = [];
  for await (const c of dlStream) chunks.push(c);
  const downloadedBuf = Buffer.concat(chunks);

  const outFiles = await unzipAll(new Uint8Array(downloadedBuf));
  const dec = b => new TextDecoder('utf-8').decode(b);
  const sheet1 = dec(outFiles.get('xl/worksheets/sheet1.xml'));
  assert.ok(sheet1.includes('<sheetProtection sheet="1" password="BEEF"/>'), 'Proteção original do OMIE deve permanecer intacta no arquivo baixado');
  assert.ok(sheet1.includes('12345678000199'), 'CNPJ do cliente deve estar injetado no arquivo baixado');
  assert.ok(dec(outFiles.get('xl/worksheets/sheet2.xml')).includes('OMIE_META_OK'), 'Aba oculta original deve permanecer intacta');

  // 6. Verificar responsividade mobile 375px
  await page.setViewportSize({ width: 375, height: 812 });
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
  assert.ok(overflow <= 2, `Sem estouro horizontal no celular (overflow=${overflow}px)`);

  // 7. Verificar bloqueio de permissão negada (nível 08 / sem omie.consultar)
  await page.evaluate(() => {
    currentAccessFlags = { 'omie.consultar': false, 'omie.configurar': false, 'omie.exportar': false, 'financeiro.consultar': false };
    window.ewOmieIntegracao.abrir();
  });
  await page.waitForFunction(() => document.getElementById('omieContent')?.textContent?.includes('não possui permissão'));

  assert.equal(pageErrors.length, 0, 'Zero erros de console/página esperados: ' + pageErrors.join('; '));
  console.log('OK: test-omie-integracao-browser validou permissões, isolamento por empresa, pendências, equivalências, injeção em modelo protegido OMIE, download binário e mobile 375px.');
} finally {
  await browser.close();
}
