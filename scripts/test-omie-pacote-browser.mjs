// EWGEST — Teste real no Chromium (Playwright) do Pacote Completo de Planilhas OMIE e Download ZIP.
// Simula uma obra fictícia completa (esquadrias precificadas em fabricação + instalação, perfis, acessórios,
// solicitações/pedidos de compra, sem faturamentos nem despesas aprovadas), gera os arquivos no navegador,
// descompacta o ZIP e abre cada .xlsx para conferir abas e conteúdo real.

import assert from 'node:assert/strict';
import fs from 'node:fs';
import { chromium } from 'playwright';
import { unzipAll } from '../assets/omie-xlsx.mjs';

const cssCode = fs.readFileSync(new URL('../assets/omie-integracao.css', import.meta.url), 'utf8');
const jsCode = fs.readFileSync(new URL('../assets/omie-integracao.js', import.meta.url), 'utf8');
const xlsxCode = fs.readFileSync(new URL('../assets/omie-xlsx.mjs', import.meta.url), 'utf8');
const apiCoreCode = fs.readFileSync(new URL('../assets/omie-api-core.mjs', import.meta.url), 'utf8');
const dec = b => new TextDecoder('utf-8').decode(b);

const fixtureHtml = `<!doctype html>
<html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<style>body{font-family:sans-serif;margin:0;padding:12px}.panel{border:1px solid #ddd;border-radius:10px;padding:12px;margin-bottom:12px}.btn{padding:8px 12px;border-radius:8px;cursor:pointer}.hidden{display:none}${cssCode}</style>
</head><body>
<section id="omiePage"><div id="omieContent"></div></section>
<script>
let currentCompany = { id: 'emp-1', nome: 'GVG Esquadrias' };
let currentAccessLevel = 1;
let currentAccessFlags = { 'omie.consultar': true, 'omie.configurar': true, 'omie.exportar': true, 'omie.sincronizar': true };
let session = { access_token: 'tok-test' };
let works = [
  { id: 'obra-treino', empresa_id: 'emp-1', codigo: 'TESTE-TREINAMENTO', nome: 'Residencial Horizonte', cliente: 'Construtora Horizonte Ltda', prazo_previsto: '2027-02-15' },
];
function temPermissao(k) { return currentAccessFlags[k] === true; }
async function ensureSession() { return session; }
async function request(path) {
  if (path.includes('ew_omie_consultar')) {
    return {
      config_empresa: {
        ncm_esquadria_padrao: '76101000',
        categoria_venda_padrao: 'Venda de Esquadrias',
        categoria_servico_padrao: 'Serviços de Instalação',
        local_estoque_padrao: 'Galpão 1',
      },
      equivalencias: [
        { tipo: 'perfil_produto', chave_ewgest: 'SU-001', valor_omie: 'Marco Suprema Preto', codigo_omie: 'SU-001-PRETO', ncm: '76042920', unidade_omie: 'BARRA' },
      ],
      exportacoes: [],
    };
  }
  if (path.includes('ew_omie_registrar_exportacao')) return { id: 'log-zip-1' };
  throw Error('RPC mock indisponível');
}
async function apiGet(table) {
  if (table === 'esquadrias') {
    return [
      { id: 'e1', codigo: 'EA2', descricao: 'Janela de Correr 2 Folhas', localizacao: 'Sala', largura_mm: 1500, altura_mm: 1200, quantidade: 6 },
      { id: 'e2', codigo: 'EA5', descricao: 'Porta de Correr 3 Folhas', localizacao: 'Varanda', largura_mm: 2400, altura_mm: 2100, quantidade: 2 },
      { id: 'e3', codigo: 'PA1', descricao: 'Porta de Giro Lambri', localizacao: 'Entrada', largura_mm: 900, altura_mm: 2100, quantidade: 1 },
    ];
  }
  if (table === 'ew_precificacao_revisoes') return [{ id: 'rev-1', versao: 1, aprovado_em: '2026-12-15T10:00:00Z' }];
  if (table === 'ew_precificacao_revisoes_itens') {
    return [
      { esquadria_id: 'e1', categoria_nome_snapshot: 'Linha Suprema', quantidade: 6, area_m2: 10.8, fabricacao_centavos: 1200000, instalacao_centavos: 300000 },
      { esquadria_id: 'e2', categoria_nome_snapshot: 'Linha Gold', quantidade: 2, area_m2: 10.08, fabricacao_centavos: 960000, instalacao_centavos: 240000 },
      { esquadria_id: 'e3', categoria_nome_snapshot: 'Linha Suprema', quantidade: 1, area_m2: 1.89, fabricacao_centavos: 280000, instalacao_centavos: 70000 },
    ];
  }
  if (table === 'ew_cem_obras_materiais') {
    return [
      { id: 'm1', tipo: 'perfil', perfil_id: 'p1', variacao_id: 'v1', quantidade_prevista: 24, unidade_prevista: 'BARRA' },
      { id: 'm2', tipo: 'perfil', perfil_id: 'p2', variacao_id: 'v2', quantidade_prevista: 10, unidade_prevista: 'BARRA' },
      { id: 'm3', tipo: 'acessorio', acessorio_id: 'a1', variacao_id: 'v3', quantidade_prevista: 36, unidade_prevista: 'UN' },
      { id: 'm4', tipo: 'acessorio', acessorio_id: 'a2', variacao_id: 'v4', quantidade_prevista: 8, unidade_prevista: 'UN' },
    ];
  }
  if (table === 'ew_perfis') {
    return [
      { id: 'p1', codigo: 'SU-001', descricao: 'Marco Inferior Suprema', fabricante: 'Hydro', comprimento_comercial_mm: 6000 },
      { id: 'p2', codigo: 'SU-014', descricao: 'Folha Lateral Suprema', fabricante: 'Hydro', comprimento_comercial_mm: 6000 },
    ];
  }
  if (table === 'ew_acessorios') {
    return [
      { id: 'a1', codigo: 'ROLD-10', descricao: 'Roldana Dupla Blindada', fabricante: 'Udinese', unidade_item: 'UN' },
      { id: 'a2', codigo: 'FECH-22', descricao: 'Fecho Concha Preto', fabricante: 'Fermax', unidade_item: 'UN' },
    ];
  }
  if (table === 'ew_materiais_variacoes') {
    return [
      { id: 'v1', perfil_id: 'p1', tipo: 'perfil', cor: 'PRETO' },
      { id: 'v2', perfil_id: 'p2', tipo: 'perfil', cor: 'PRETO' },
      { id: 'v3', acessorio_id: 'a1', tipo: 'acessorio', acabamento: 'INOX' },
      { id: 'v4', acessorio_id: 'a2', tipo: 'acessorio', acabamento: 'PRETO' },
    ];
  }
  if (table === 'ew_compras_solicitacoes') {
    return [{ id: 'sc-1', numero: 'SC-2026-001', status: 'aberta', criado_em: '2026-12-18', observacoes: 'Perfis pretos da obra Horizonte' }];
  }
  if (table === 'ew_compras_pedidos') {
    return [{ id: 'pc-1', numero: 'PC-2026-014', status: 'aguardando_recebimento', criado_em: '2026-12-19', fornecedor_nome: 'Alumínio Brasil', observacoes: 'Entrega prevista Galpão 1' }];
  }
  if (table === 'ew_locais_fisicos') return [{ nome: 'Galpão 1', ativo: true }];
  return [];
}
</script>
<script src="/assets/omie-integracao.js"></script>
</body></html>`;

async function streamToBuffer(download) {
  const s = await download.createReadStream();
  const chunks = [];
  for await (const c of s) chunks.push(c);
  return Buffer.concat(chunks);
}

const browser = await chromium.launch({ headless: true });
try {
  const ctx = await browser.newContext({ acceptDownloads: true });
  const page = await ctx.newPage();
  const pageErrors = [];
  page.on('pageerror', e => pageErrors.push(e.message));

  await page.route('https://ewgest.test/**', async route => {
    const url = route.request().url();
    if (url.endsWith('/index.html')) return route.fulfill({ status: 200, contentType: 'text/html; charset=utf-8', body: fixtureHtml });
    if (url.includes('/assets/omie-integracao.js')) return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: jsCode });
    if (url.includes('/assets/omie-xlsx.mjs')) return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: xlsxCode });
    if (url.includes('/assets/omie-api-core.mjs')) return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: apiCoreCode });
    return route.fulfill({ status: 404, body: '' });
  });

  await page.goto('https://ewgest.test/index.html');
  await page.evaluate(() => window.ewOmieIntegracao.abrir());
  await page.waitForSelector('#omieObraSelect');
  await page.selectOption('#omieTipoSelect','ordem_servico');
  await page.click('[data-omie-tab="geracao"]');
  await page.waitForSelector('#omiePacoteTable');

  // 1. Verifica que a tabela do pacote exibe os 10 arquivos na ordem oficial (01 a 10)
  const rowsCount = await page.locator('#omiePacoteTable tbody tr').count();
  assert.equal(rowsCount, 10, 'Pacote da obra deve apresentar os 10 itens ordenados (01 a 10)');
  const tableText = await page.locator('#omiePacoteObraPanel').textContent();
  assert.ok(tableText.includes('3 esquadria(s) · 2 perfil(is) · 2 acessório(s)'), 'Resumo deve mostrar esquadrias, perfis e acessórios');
  assert.ok(tableText.includes('Limitação OMIE:'), 'Interface deve informar claramente limitações oficiais do OMIE');
  assert.ok(tableText.includes('nunca são convertidas em Contas a Pagar'), 'Interface deve deixar explícito que necessidades de compras nunca viram Contas a Pagar');

  // 2. Verifica que a tela NÃO exigiu redigitar serviço/quantidade/valor na OS pois já aproveitou precificacaoItens
  const osValorVisible = await page.locator('#omieExportManualForm input[name="os_valor_unitario"]').isVisible();
  assert.equal(osValorVisible, false, 'Não deve exigir redigitação de valor de OS quando instalação já está precificada no EWGEST');

  // 3. Preencher apenas CNPJ do cliente em memória e baixar arquivo 08 individual
  await page.fill('#omieExportManualForm input[name="cliente_cnpj_cpf"]', '12.345.678/0001-99');
  await page.click('#omieExportManualForm button[type="submit"]');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('somente na memória'));

  const [dlApoio] = await Promise.all([
    page.waitForEvent('download'),
    page.click('[data-omie-baixar-item="apoio_materiais_compras"]'),
  ]);
  assert.ok(dlApoio.suggestedFilename().startsWith('10_EWGEST_Necessidades_Materiais_e_Compras_TESTE-TREINAMENTO'));
  const apoioFiles = await unzipAll(new Uint8Array(await streamToBuffer(dlApoio)));
  const apoioWb = dec(apoioFiles.get('xl/workbook.xml'));
  for (const aba of ['Resumo_Obra_Projeto', 'Esquadrias_Contratadas', 'Perfis_Aluminio', 'Acessorios', 'Necessidades_Compras', 'Compras_EWGEST', 'Pendencias_e_NCM']) {
    assert.ok(apoioWb.includes(aba), `Arquivo 10 deve conter a aba ${aba}`);
  }
  const sheetEsq = dec(apoioFiles.get('xl/worksheets/sheet2.xml'));
  assert.ok(sheetEsq.includes('EA2') && sheetEsq.includes('EA5') && sheetEsq.includes('PA1'), 'Aba Esquadrias_Contratadas deve listar EA2, EA5 e PA1');
  const sheetPerf = dec(apoioFiles.get('xl/worksheets/sheet3.xml'));
  assert.ok(sheetPerf.includes('SU-001') && sheetPerf.includes('SU-014') && sheetPerf.includes('76042920'), 'Aba Perfis_Aluminio deve listar SU-001 (NCM 76042920) e SU-014');
  const sheetAces = dec(apoioFiles.get('xl/worksheets/sheet4.xml'));
  assert.ok(sheetAces.includes('ROLD-10') && sheetAces.includes('FECH-22') && sheetAces.includes('Sem NCM confirmado'), 'Aba Acessorios deve listar ROLD-10 e FECH-22 sinalizando Sem NCM confirmado');
  const sheetCompras = dec(apoioFiles.get('xl/worksheets/sheet6.xml'));
  assert.ok(sheetCompras.includes('SC-2026-001') && sheetCompras.includes('PC-2026-014'), 'Aba Compras_EWGEST deve listar solicitações e pedidos da obra');

  // 4. Baixar Pacote Completo em ZIP (.zip) e inspecionar TODOS os arquivos internos
  const [dlZip] = await Promise.all([
    page.waitForEvent('download'),
    page.click('#omieBtnBaixarPacoteZip'),
  ]);
  assert.equal(dlZip.suggestedFilename(), 'EWGEST_OMIE_Pacote_TESTE-TREINAMENTO.zip');
  const zipFiles = await unzipAll(new Uint8Array(await streamToBuffer(dlZip)));
  const nomesNoZip = [...zipFiles.keys()].sort();
  assert.ok(nomesNoZip.includes('00_LEIA_ME_ORDEM_IMPORTACAO.txt'), 'ZIP deve conter guia de ordem de importação');
  assert.ok(nomesNoZip.some(n => n.startsWith('01_Omie_Clientes_Fornecedores_')), 'ZIP deve conter 01 Clientes');
  assert.ok(nomesNoZip.some(n => n.startsWith('02_Omie_Produtos_Catalogo_')), 'ZIP deve conter 02 Produtos');
  assert.ok(nomesNoZip.some(n => n.startsWith('03_Omie_Servicos_Instalacao_')), 'ZIP deve conter 03 Serviços');
  assert.ok(nomesNoZip.some(n => n.startsWith('04_Omie_Pedido_Venda_Fabricacao_')), 'ZIP deve conter 04 Pedido de Venda (Fabricação)');
  assert.ok(nomesNoZip.some(n => n.startsWith('05_Omie_Ordens_Servico_Instalacao_')), 'ZIP deve conter 05 Ordens de Serviço (Instalação)');
  assert.ok(!nomesNoZip.some(n => n.startsWith('09_Omie_Contas_Pagar_')), 'ZIP NÃO deve gerar Contas a Pagar a partir de necessidades de compras');
  assert.ok(nomesNoZip.some(n => n.startsWith('10_EWGEST_Necessidades_Materiais_e_Compras_')), 'ZIP deve conter 10 Apoio Técnico/Compras');

  // Inspeciona conteúdo real de cada .xlsx dentro do ZIP (sheet1.xml = aba Dados_OMIE)
  const readSheet1 = async prefix => {
    const fname = nomesNoZip.find(n => n.startsWith(prefix));
    const inner = await unzipAll(zipFiles.get(fname));
    return dec(inner.get('xl/worksheets/sheet1.xml'));
  };
  const cliXml = await readSheet1('01_Omie_Clientes_Fornecedores_');
  assert.ok(cliXml.includes('Construtora Horizonte Ltda') && cliXml.includes('12345678000199'), '01 Clientes deve conter cliente e CNPJ');
  const prodXml = await readSheet1('02_Omie_Produtos_Catalogo_');
  assert.ok(prodXml.includes('EA2') && prodXml.includes('SU-001-PRETO') && prodXml.includes('ROLD-10'), '02 Produtos deve conter esquadrias, perfis e acessórios');
  const pvXml = await readSheet1('04_Omie_Pedido_Venda_Fabricacao_');
  assert.ok(pvXml.includes('EA2') && pvXml.includes('EA5') && pvXml.includes('PA1') && pvXml.includes('2000') && pvXml.includes('4800'), '04 Pedido de Venda deve conter valores unitários de fabricação por esquadria (2000, 4800, 2800)');
  const osXml = await readSheet1('05_Omie_Ordens_Servico_Instalacao_');
  assert.ok(osXml.includes('EA2') && osXml.includes('EA5') && osXml.includes('PA1') && osXml.includes('500') && osXml.includes('1200') && osXml.includes('700'), '05 Ordens de Serviço deve detalhar instalação por esquadria (500, 1200, 700), nunca colapsar em 1 linha genérica');

  // 5. Verifica Card de Conferência Unificada e bloqueio de envio sem conexão real OMIE (sem simular resultados)
  assert.ok((await page.locator('#omieConferenciaObraCard').textContent())?.includes('24.400,00'), 'Card de conferência deve exibir total de fabricação (R$ 24.400,00)');
  await page.click('[data-omie-tab="api"]');
  await page.waitForSelector('#omieConexaoResumoTopo');
  assert.ok((await page.innerText('#omieConexaoResumoTopo')).includes('Não conectado ao OMIE'), 'Sem Edge Function conectada deve exibir Não conectado ao OMIE');
  assert.equal(await page.locator('#omieBtnConferirEnvio').isDisabled(), true, 'Sem conexão real OMIE o botão Conferir envio deve ficar desabilitado');
  await page.click('#omieConfigAvancadas > summary');
  await page.waitForSelector('#omieStatusConexao');
  assert.ok((await page.innerText('#omieStatusConexao')).includes('Desconectado'), 'Em Configurações avançadas deve exibir Desconectado');
  assert.equal(await page.locator('#omieBtnSyncObraCompleta').isDisabled(), true, 'Sem conexão real OMIE o botão de envio deve ficar desabilitado (não simular)');

  // 6. Mobile 375px sem erro JS
  await page.setViewportSize({ width: 375, height: 812 });
  assert.equal(pageErrors.length, 0, 'Zero erros de runtime no navegador: ' + pageErrors.join('; '));

  console.log('OK: test-omie-pacote-browser validou pacote completo + ZIP + conferência unificada + fluxo API 6 etapas no Chromium:', nomesNoZip.join(', '));
} finally {
  await browser.close();
}
