// EWGEST — Teste E2E em Chromium (desktop 1366px e mobile 375px) da aba API Direta OMIE:
// testa status da conexão, teste de conexão, sincronização de clientes/fornecedores,
// cadastro de cliente/projeto, importação anti-duplicidade de pedidos de compra, envio seguro de OS,
// bloqueio de credenciais no localStorage, permissões negadas e preservação das planilhas.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {chromium} from 'playwright';

const read = p => readFileSync(new URL('../' + p, import.meta.url), 'utf8');
const appHtml = read('app.html');
const htmlSemScripts = appHtml.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, '');
const omieCss = read('assets/omie-integracao.css');
const omieJs = read('assets/omie-integracao.js');
const omieXlsxMjs = read('assets/omie-xlsx.mjs');
const omieApiCoreMjs = read('assets/omie-api-core.mjs');

const fixtureScript = `
  const API_BASE = 'https://ewgest.local';
  const PUBLIC_KEY = 'mock-anon';
  let session = { access_token: 'mock-token' };
  let currentCompany = { id: 'emp-1', nome: 'GVG ESQUADRIAS' };
  let currentUser = { id: 'usr-1' };
  let currentAccessLevel = 1;
  let selectedWork = null;
  let currentAccessFlags = {
    'financeiro.consultar': true,
    'financeiro.faturar': true,
    'cadastros.editar': true,
    'omie.consultar': true,
    'omie.configurar': true,
    'omie.exportar': true,
    'omie.sincronizar': true,
    'omie.configurar_credenciais': true
  };
  let accessReady = true;
  const temPermissao = k => accessReady && currentAccessFlags[k] === true;
  const ensureSession = async () => {};
  const works = [
    { id: 'obra-1', empresa_id: 'emp-1', codigo: 'OB-2026', nome: 'Residencial Essence', cliente: 'Construtora Alpha', prazo_previsto: '2026-12-30' }
  ];
  async function apiGet(table) {
    if (table === 'esquadrias') return [{ id: 'e1', codigo: 'EA2', descricao: 'Janela 2F', largura_mm: 1500, altura_mm: 1200, quantidade: 4 }];
    if (table === 'ew_obra_faturamentos') return [{ id: 'f1', categoria: 'fabricacao', data_faturamento: '2026-12-15', numero_documento: 'NF-101', valor_total: 4000, status: 'emitido' }];
    if (table === 'ew_obra_faturamentos_itens') return [{ faturamento_id: 'f1', esquadria_id: 'e1', quantidade: 4, valor_total: 4000, area_m2: 7.2 }];
    if (table === 'ew_obra_despesas') return [{ id: 'd1', categoria: 'aluminio', fornecedor: 'PerfilSul', numero_documento: '554', data_documento: '2026-12-10', valor: 1850, status: 'aprovada' }];
    if (table === 'romaneios') return [];
    if (table === 'ew_fornecedores') return [{ id: 'forn-1', nome: 'PerfilSul', ativo: true }];
    if (table === 'ew_locais_fisicos') return [{ nome: 'AFOGADOS', ativo: true }];
    if (table === 'ew_precificacao_revisoes') return [{ id: 'rev-1', versao: 1 }];
    if (table === 'ew_precificacao_revisoes_itens') return [{ esquadria_id: 'e1', fabricacao_centavos: 400000, instalacao_centavos: 250000 }];
    return [];
  }
  async function request() { throw Error('backend offline simulado'); }
`;

const browser = await chromium.launch({ headless: true });
try {
  const context = await browser.newContext({ viewport: { width: 1366, height: 900 } });
  const page = await context.newPage();
  const pageErrors = [];
  let chamadasEdge = 0;
  let chamadasConsulta = 0;
  page.on('pageerror', e => pageErrors.push(String(e)));

  await page.route('https://ewgest.local/**', async route => {
    const url = new URL(route.request().url());
    if (url.pathname === '/app.html') return route.fulfill({ status: 200, contentType: 'text/html; charset=utf-8', body: htmlSemScripts });
    if (url.pathname === '/assets/omie-integracao.css') return route.fulfill({ status: 200, contentType: 'text/css; charset=utf-8', body: omieCss });
    if (url.pathname === '/assets/omie-xlsx.mjs') return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: omieXlsxMjs });
    if (url.pathname === '/assets/omie-api-core.mjs') return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: omieApiCoreMjs });
    if (url.pathname === '/functions/v1/ewgest-omie-consulta') {
      chamadasConsulta++;
      assert.deepEqual(route.request().postDataJSON(), {empresa_id:'emp-1'});
      return route.fulfill({status: 200, contentType: 'application/json', body: JSON.stringify({ok:true, consulta_real:true, modo:'somente_leitura', total_registros:9, registros_retornados:9, latencia_ms:100})});
    }
    if (url.pathname === '/functions/v1/ewgest-omie') {
      chamadasEdge++;
      return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ conexao: { modo_operacao: 'producao', permitir_escrita_omie: true } }) });
    }
    if (url.pathname.endsWith('.css')) return route.fulfill({ status: 200, contentType: 'text/css', body: '' });
    return route.fulfill({ status: 200, contentType: 'application/javascript', body: '' });
  });

  await page.goto('https://ewgest.local/app.html', { waitUntil: 'domcontentloaded' });
  await page.addScriptTag({ content: fixtureScript });
  await page.addScriptTag({ content: omieJs });

  await page.evaluate(() => {
    document.getElementById('startup').classList.add('hidden');
    document.getElementById('omiePage').classList.remove('hidden');
    window.ewOmieIntegracao.abrir();
  });

  await page.waitForSelector('#omieObraSelect');

  // 1. Preencher CNPJ do cliente na Aba 2 (somente memória da sessão — compartilhado entre Planilhas e API)
  assert.equal(await page.locator('.omieMainTabs button').count(), 2);
  assert.equal(await page.locator('#omieExportManualForm, #omieBtnConsultaReal, #omieBtnEnviarOS').count(), 0);
  assert.equal(await page.locator('.omieMainTabs [aria-pressed="true"]').count(), 0);
  assert.equal(chamadasConsulta, 0);
  assert.equal(chamadasEdge, 0);

  await page.click('#omieGeneralAdvanced > summary');
  await page.click('[data-omie-tab="cadastros"]');
  await page.fill('#omieObraDadosForm input[name="cliente_cnpj_cpf"]', '12.345.678/0001-99');
  await page.fill('#omieObraDadosForm input[name="cliente_razao_social"]', 'Construtora Alpha Ltda');
  await page.click('#omieObraDadosForm button[type="submit"]');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('somente na memória'));

  // 2. Abrir aba API Direta OMIE e executar todo o roteiro de demonstração
  await page.click('[data-omie-tab="api"]');
  assert.equal(await page.locator('#omieBtnTestarConexao').isVisible(), true);
  assert.equal(await page.locator('#omieBtnCadCliente').isVisible(), false);
  await page.click('#omieApiAdvanced > summary');
  await page.waitForSelector('#omieBtnCadCliente');

  await page.click('#omieBtnTestarConexao');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('Conexão simulada validada'));

  await page.click('#omieBtnCadCliente');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('UpsertClienteCpfCnpj'));

  await page.click('#omieBtnCadProjeto');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('IncluirProjeto'));

  await page.click('#omieBtnSyncClientes');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('ListarClientes'));

  // Importação de pedidos de compra (2x para provar controle anti-duplicidade na UI)
  await page.click('#omieBtnImportarPC');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('1 pedido(s) importado(s)'));
  await page.click('#omieBtnImportarPC');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('1 duplicado(s) ignorado(s)'));

  // Envio seguro de Ordem de Serviço (etapa inicial 10, sem faturamento/NFS-e)
  await page.click('#omieBtnEnviarOS');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('sem faturar nem emitir NFS-e'));
  assert.ok((await page.innerText('#omieContent')).includes('PC-2026-0041'), 'Pedido de compra importado deve aparecer na tela');
  assert.ok((await page.innerText('#omieContent')).includes('EWGEST-OS-'), 'OS enviada deve aparecer na tabela');

  // 3. ADM pode configurar tanto Aplicativo Teste (homologacao) quanto Produção (producao); simulado não chama Edge.
  assert.equal(await page.locator('#omieConexaoForm select[name="modo_operacao"]').isDisabled(), false);
  assert.equal(await page.locator('#omieConexaoForm select[name="modo_operacao"] option[value="homologacao"]').isDisabled(), false);
  assert.equal(await page.locator('#omieConexaoForm select[name="modo_operacao"] option[value="producao"]').isDisabled(), false);
  assert.equal(await page.locator('#omieConexaoForm button[type="submit"]').isDisabled(), false);
  assert.equal(chamadasEdge, 0, 'Operações simuladas não devem chamar a Edge Function OMIE completa');
  assert.equal(chamadasConsulta, 0, 'A consulta real não pode ser automática');
  if (!(await page.locator('#omieBtnConsultaReal').isVisible())) {
    await page.locator('details.omieDisclosure:has(#omieBtnConsultaReal) > summary').click();
  }
  await page.click('#omieBtnConsultaReal');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('Consulta REAL ao OMIE de demonstração: 9'));
  assert.equal(chamadasConsulta, 1);
  assert.equal(chamadasEdge, 0);
  assert.ok(await page.locator('#omieFeedback').evaluate(el => el.classList.contains('ok')));
  const storageCheck = await page.evaluate(async () => ({
    lsLen: localStorage.length,
    ssLen: sessionStorage.length,
    idbLen: typeof indexedDB.databases === 'function' ? (await indexedDB.databases()).length : 0,
  }));
  assert.equal(storageCheck.lsLen, 0, 'localStorage deve permanecer 100% vazio');
  assert.equal(storageCheck.ssLen, 0, 'sessionStorage deve permanecer 100% vazio');
  assert.equal(storageCheck.idbLen, 0, 'IndexedDB não deve armazenar dados OMIE');

  // 4. Verificar que aba de Planilhas (incluindo Omie_Ordens_Servico_v1_3_2.xlsx e Planilha Complementar) permanece 100% íntegra
  await page.click('[data-omie-tab="geracao"]');
  await page.waitForSelector('#omieTemplateInput');
  assert.ok(await page.locator('#omieBtnGerarConferencia').isVisible());
  assert.equal(await page.locator('#omieBtnBaixarComplementar').isVisible(), false);
  await page.click('#omiePlanilhaComplementar > summary');
  assert.ok(await page.locator('#omieBtnBaixarComplementar').isVisible());

  // 5. Verificar mobile 375px na aba API Direta
  await page.click('[data-omie-tab="api"]');
  await page.setViewportSize({ width: 375, height: 812 });
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
  assert.ok(overflow <= 2, `Sem estouro horizontal no celular (overflow=${overflow}px)`);

  // 6. Verificar usuário sem permissão de sincronização / credenciais
  await page.evaluate(() => {
    currentAccessLevel = 5;
    currentAccessFlags = { 'omie.consultar': true, 'omie.sincronizar': false, 'omie.configurar_credenciais': false };
    window.ewOmieIntegracao.abrir();
  });
  await page.waitForSelector('#omieObraSelect');
  assert.equal(await page.locator('#omieBtnEnviarOS').count(), 0);
  await page.click('[data-omie-tab="api"]');
  await page.waitForFunction(() => document.getElementById('omieBtnTestarConexao')?.disabled === true);
  assert.equal(await page.locator('#omieConexaoForm button[type="submit"]').isDisabled(), true, 'Usuário sem omie.configurar_credenciais não pode salvar conexão');
  assert.equal(await page.locator('#omieBtnConsultaReal').count(), 0, 'Usuário sem nível 01 não pode acionar consulta real');
  assert.equal(chamadasConsulta, 1);

  assert.equal(pageErrors.length, 0, 'Zero pageerrors esperados: ' + pageErrors.join('; '));
  console.log('OK: test-omie-api-browser validou toda a aba API Direta OMIE, anti-duplicidade, proteção de segredos, permissões, preservação das planilhas e mobile 375px.');
} finally {
  await browser.close();
}
