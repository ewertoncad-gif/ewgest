// EWGEST — Teste focado da transmissão otimizada de produtos ao OMIE (v46.30.11):
// valida classificação de erros (425/429/503/500), indexação paginada local,
// interrupção após 10 produtos na TESTE-TREINAMENTO, preservação sem duplicidade,
// agrupamento por categoria, pendências automáticas ao fechar, ignorar/recuperar e retomada.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { chromium } from 'playwright';
import {
  classificarErroOmie,
  gerarUuidDeterministico,
  indexarCatalogoProdutosOmie,
} from '../supabase/functions/ewgest-omie/guards.mjs';
import {
  conciliarEstadoProdutosObra,
  construirRelatorioEnvioProdutos,
  normalizarCategoriaProdutoOmie,
} from '../assets/omie-api-core.mjs';

const read = p => readFileSync(new URL('../' + p, import.meta.url), 'utf8');

// 1. Classificação de erros OMIE (bloqueio temporário vs limite de consumo vs timeout vs cadastral)
{
  const e425 = classificarErroOmie({ httpStatus: 425, faultstring: 'A mesma chamada repetida demais' });
  assert.equal(e425.categoria, 'bloqueio_temporario');
  assert.equal(e425.interromperLote, true);
  assert.equal(e425.confirmacaoIncerta, false);

  const e429 = classificarErroOmie({ httpStatus: 429, faultcode: 'SOAP-ENV:Client-8020', faultstring: 'Limite de 60 requisições por minuto atingido' });
  assert.equal(e429.categoria, 'limite_consumo');
  assert.equal(e429.interromperLote, true);
  assert.equal(e429.confirmacaoIncerta, false);

  const e503 = classificarErroOmie({ httpStatus: 503, faultstring: 'Omie ocupado no momento' });
  assert.equal(e503.categoria, 'indisponivel_timeout');
  assert.equal(e503.interromperLote, true);
  assert.equal(e503.confirmacaoIncerta, true);

  const e500 = classificarErroOmie({ httpStatus: 500, faultstring: 'ERROR: NCM 00000000 inválido no cadastro' });
  assert.equal(e500.categoria, 'erro_cadastral');
  assert.equal(e500.interromperLote, false);
  assert.equal(e500.confirmacaoIncerta, false);
}

// 2. Indexação paginada local + UUID determinístico
{
  const idx = indexarCatalogoProdutosOmie([
    { codigo_produto: 1001, codigo: 'TT-E1', codigo_produto_integracao: 'EWGEST-PROD-TT-E1', descricao: 'Janela 1' },
    { codigo_produto: 1002, codigo: 'PRF-01', codigo_produto_integracao: '', descricao: 'Perfil sem codInt' },
  ]);
  assert.equal(idx.porCodInt.get('EWGEST-PROD-TT-E1')?.omie_id, 1001);
  assert.equal(idx.porCodigo.get('PRF-01')?.omie_id, 1002);
  const u1 = gerarUuidDeterministico('emp-1:obra-1:pendencias_produtos_estado');
  const u2 = gerarUuidDeterministico('emp-1:obra-1:pendencias_produtos_estado');
  assert.equal(u1, u2);
  assert.match(u1, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-8[0-9a-f]{3}-[0-9a-f]{12}$/);
}

// 3. Agrupamento por categorias e preservação dos 10 já sincronizados na conciliação
{
  assert.equal(normalizarCategoriaProdutoOmie('Esquadria', 'Janela'), 'Esquadrias');
  assert.equal(normalizarCategoriaProdutoOmie('Perfil de Alumínio', 'Marco'), 'Perfis');
  assert.equal(normalizarCategoriaProdutoOmie('Acessório', 'Roldana'), 'Acessórios');
  assert.equal(normalizarCategoriaProdutoOmie('Acessório', 'Vidro Temperado 8mm'), 'Vidros');

  const esquadrias = Array.from({ length: 12 }, (_, i) => ({
    id: `e-${i + 1}`,
    codigo: `ESQ-${String(i + 1).padStart(2, '0')}`,
    descricao: `Janela alumínio ${i + 1}`,
    quantidade: 1,
    ncm: '76101000',
  }));
  const ctx = { obra: { id: 'obra-tt', codigo: 'TESTE-TREINAMENTO' }, esquadrias, materiaisObra: [] };
  const vinculos10 = Array.from({ length: 10 }, (_, i) => ({
    entidade: 'produto',
    ewgest_id: `TESTE-TREINAMENT-ESQ-${String(i + 1).padStart(2, '0')}`,
    codigo_integracao: `EWGEST-PROD-TESTE-TREINAMENT-ESQ-${String(i + 1).padStart(2, '0')}`,
    omie_id: 9000 + i + 1,
    status: 'sincronizado',
  }));
  const est = conciliarEstadoProdutosObra(ctx, vinculos10, [
    { codigo: 'TESTE-TREINAMENT-ESQ-11', grupo: 'Esquadrias', decisao: 'pendente', motivo: 'Limite de consumo', confirmacao_incerta: true },
    { codigo: 'TESTE-TREINAMENT-ESQ-12', grupo: 'Esquadrias', decisao: 'ignorado', motivo: 'Não enviar agora' },
  ]);
  assert.equal(est.confirmados.length, 10, 'Deve preservar os 10 produtos já sincronizados');
  assert.equal(est.pendentes.length, 1);
  assert.equal(est.pendentes[0].confirmacao_incerta, true);
  assert.equal(est.ignorados.length, 1);
  assert.equal(est.integracaoProdutosConcluida, false, 'Não pode considerar concluída enquanto existir pendência');

  const rel = construirRelatorioEnvioProdutos({
    previstos: [{ codigo: 'A1', grupo: 'Esquadria', descricao: 'Porta' }, { codigo: 'P1', grupo: 'Perfil de Alumínio', descricao: 'Marco' }],
    resultados: [{ codigo: 'A1', grupo: 'Esquadria', omie_id: 501, call: 'IncluirProduto' }],
    restantes: [{ codigo: 'P1', grupo: 'Perfil de Alumínio', descricao: 'Marco', motivo: 'Limite atingido' }],
    interrompido: true,
    motivoInterrupcao: 'Limite atingido',
  });
  assert.equal(rel.totalPrevisto, 2);
  assert.equal(rel.enviados.length, 1);
  assert.equal(rel.totalRestantes, 1);
  assert.equal(rel.concluidoIntegralmente, false);
  assert.equal(rel.grupos.length, 2);
}

// 4. Auditoria estática da Edge Function (listagem paginada, sem IncluirProdutosPorLote inexistente, persistência de pendências)
{
  const edgeCode = read('supabase/functions/ewgest-omie/index.ts');
  assert.ok(edgeCode.includes('ListarProdutosResumido'), 'Edge Function deve usar listagem paginada ListarProdutosResumido');
  assert.ok(!/['"]IncluirProdutosPorLote['"]/.test(edgeCode), 'Não deve chamar método inexistente na documentação oficial do OMIE');
  assert.ok(edgeCode.includes("acao === 'salvar_decisoes_produtos'"), 'Edge Function deve expor salvar_decisoes_produtos');
  assert.ok(edgeCode.includes('carregarVinculosProdutosEmpresa'), 'Edge Function deve aproveitar todos os vínculos existentes no Supabase');
  assert.ok(edgeCode.includes('incertosSolicitados.has(codKey)'), 'Edge Function deve reconciliar itens com confirmação incerta antes de reenviar');
}
console.log('OK: testes unitários de classificação OMIE, catálogo paginado, conciliação e relatório aprovados.');

// 5. Teste E2E em Chromium — cenário TESTE-TREINAMENTO:
// 18 produtos (Esquadrias, Perfis, Acessórios, Vidros), interrupção após 10 confirmados + 1 rejeitado cadastral,
// fechamento/reabertura preservando pendências, ignorar grupo/item, recuperar ignorado e retomada sem duplicidade!
const appHtml = read('app.html').replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, '');
const omieCss = read('assets/omie-integracao.css');
const omieJs = read('assets/omie-integracao.js');
const omieXlsxMjs = read('assets/omie-xlsx.mjs');
const omieApiCoreMjs = read('assets/omie-api-core.mjs');

const esqList = Array.from({ length: 6 }, (_, i) => ({
  id: `e-${i + 1}`, codigo: `EA${i + 1}`, descricao: `Janela alumínio ${i + 1}`, largura_mm: 1200, altura_mm: 1200, quantidade: 2, ncm: '76101000',
}));
const matList = [
  ...Array.from({ length: 5 }, (_, i) => ({ id: `p-${i + 1}`, tipo: 'perfil', codigo: `PRF-0${i + 1}`, descricao: `Perfil liga 6063 oco ${i + 1}`, quantidade_prevista: 10, unidade_prevista: 'BARRA', ncm: '76042100' })),
  ...Array.from({ length: 4 }, (_, i) => ({ id: `a-${i + 1}`, tipo: 'acessorio', codigo: `ACS-0${i + 1}`, descricao: `Roldana alumínio ${i + 1}`, quantidade_prevista: 20, unidade_prevista: 'UN', ncm: '83024100' })),
  ...Array.from({ length: 3 }, (_, i) => ({ id: `v-${i + 1}`, tipo: 'acessorio', codigo: `VID-0${i + 1}`, descricao: `Vidro temperado 8mm ${i + 1}`, quantidade_prevista: 5, unidade_prevista: 'M2', ncm: '70071900' })),
];

const fixtureScript = `
  const API_BASE = 'https://ewgest.local';
  const PUBLIC_KEY = 'mock-anon';
  let session = { access_token: 'mock-token' };
  let currentCompany = { id: 'emp-1', nome: 'GVG ESQUADRIAS' };
  let currentUser = { id: 'usr-1' };
  let currentAccessLevel = 1;
  let selectedWork = null;
  let currentAccessFlags = {
    'financeiro.consultar': true, 'cadastros.consultar': true,
    'omie.consultar': true, 'omie.configurar': true, 'omie.exportar': true,
    'omie.sincronizar': true, 'omie.configurar_credenciais': true,
  };
  let accessReady = true;
  const temPermissao = k => accessReady && currentAccessFlags[k] === true;
  const ensureSession = async () => {};
  const works = [{ id: 'obra-tt', empresa_id: 'emp-1', codigo: 'TESTE-TREINAMENTO', nome: 'Obra Teste Treinamento', cliente: 'Cliente Teste' }];
  async function apiGet(table) {
    if (table === 'esquadrias') return ${JSON.stringify(esqList)};
    if (table === 'ew_cem_obras_materiais') return ${JSON.stringify(matList)};
    if (table === 'ew_locais_fisicos') return [{ nome: 'AFOGADOS', ativo: true }];
    return [];
  }
  async function request(path) {
    if (path.endsWith('/ew_omie_consultar')) return { equivalencias: [] };
    throw Error('offline');
  }
`;

const browser = await chromium.launch({ headless: true });
try {
  const context = await browser.newContext({ viewport: { width: 1366, height: 900 } });
  const page = await context.newPage();
  const pageErrors = [];
  page.on('pageerror', e => pageErrors.push(String(e)));

  // Estado persistente simulado do servidor Supabase (ew_omie_vinculos + decisoes por empresa/obra/item)
  const vinculosServidor = new Map(); // COD_UPPER -> { ewgest_id, codigo_integracao, omie_id, status }
  const decisoesServidor = new Map(); // COD_UPPER -> { codigo, grupo, descricao, decisao, motivo, categoria_erro, confirmacao_incerta }
  const enviosRecebidos = []; // histórico de códigos enviados em cada chamada cadastrar_produtos_obra
  let rodadaEnvio = 0;
  let seqOmieId = 7000;

  await page.route('https://ewgest.local/**', async route => {
    const url = new URL(route.request().url());
    if (url.pathname === '/app.html') return route.fulfill({ status: 200, contentType: 'text/html; charset=utf-8', body: appHtml });
    if (url.pathname === '/assets/omie-integracao.css') return route.fulfill({ status: 200, contentType: 'text/css; charset=utf-8', body: omieCss });
    if (url.pathname === '/assets/omie-xlsx.mjs') return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: omieXlsxMjs });
    if (url.pathname === '/assets/omie-api-core.mjs') return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: omieApiCoreMjs });
    if (url.pathname === '/functions/v1/ewgest-omie') {
      const body = route.request().postDataJSON() || {};
      if (body.acao === 'status') {
        return route.fulfill({
          json: {
            ok: true,
            conexao: { modo_operacao: 'homologacao', auth_tipo: 'supabase_secret', secret_ref: 'GVG_HOMOLOG', app_key_mascarada: 'SECRET:GVG_HOMOLOG', permitir_escrita_omie: true, ativo: true, ultimo_teste_ok: true, ultimo_teste_mensagem: 'Conectado ao OMIE (110 ms)' },
            vinculos: [],
            produtos_vinculados: [...vinculosServidor.values()],
            produtos_pendencias: [...decisoesServidor.values()].filter(d => !vinculosServidor.has(d.codigo.toUpperCase())),
            pedidos_compra: [], ordens_servico: [], historico: [],
          },
        });
      }
      if (body.acao === 'salvar_decisoes_produtos') {
        for (const d of (body.decisoes || [])) {
          const k = String(d.codigo || '').trim().toUpperCase();
          if (!k) continue;
          if (d.decisao === 'remover' || vinculosServidor.has(k)) decisoesServidor.delete(k);
          else decisoesServidor.set(k, { ...d, decisao: d.decisao === 'ignorado' ? 'ignorado' : 'pendente' });
        }
        return route.fulfill({ json: { ok: true, produtos_pendencias: [...decisoesServidor.values()] } });
      }
      if (body.acao === 'cadastrar_produtos_obra') {
        rodadaEnvio++;
        const itens = body.itens || [];
        enviosRecebidos.push({ rodada: rodadaEnvio, codigos: itens.map(x => x.codigo), incertos: body.codigos_incertos || [] });
        const resultados = [];
        const rejeitados = [];
        const incertos = [];
        const restantes = [];
        let interrompido = false;
        let motivoInterrupcao = '';

        if (rodadaEnvio === 1) {
          // Simula interrupção real da TESTE-TREINAMENTO: 10 enviados OK, 1 erro cadastral (11º), 12º dispara limite 429 (interrompe!)
          for (let idx = 0; idx < itens.length; idx++) {
            const it = itens[idx];
            const k = it.codigo.toUpperCase();
            if (idx < 10) {
              const id = ++seqOmieId;
              vinculosServidor.set(k, { entidade: 'produto', ewgest_id: it.codigo, codigo_integracao: it.codigo_produto_integracao, omie_id: id, status: 'sincronizado' });
              decisoesServidor.delete(k);
              resultados.push({ codigo: it.codigo, grupo: it._grupo, omie_id: id, call: 'IncluirProduto' });
            } else if (idx === 10) {
              rejeitados.push({ codigo: it.codigo, grupo: it._grupo, descricao: it.descricao, motivo: 'Unidade comercial rejeitada no cadastro OMIE.', categoria_erro: 'erro_cadastral' });
            } else if (idx === 11) {
              interrompido = true;
              motivoInterrupcao = 'O limite de uso da API do OMIE foi atingido temporariamente. Os produtos já confirmados foram preservados; aguarde alguns instantes e clique em "Enviar pendências".';
              incertos.push({ codigo: it.codigo, grupo: it._grupo, descricao: it.descricao, motivo: 'Confirmação pendente por timeout/limite no 12º item.', categoria_erro: 'indisponivel_timeout', confirmacao_incerta: true });
            } else {
              restantes.push({ codigo: it.codigo, grupo: it._grupo, descricao: it.descricao, motivo: motivoInterrupcao, categoria_erro: 'limite_consumo' });
            }
          }
          // Servidor persiste automaticamente os não concluídos como pendentes
          for (const r of [...rejeitados, ...incertos, ...restantes]) {
            decisoesServidor.set(r.codigo.toUpperCase(), { codigo: r.codigo, grupo: r.grupo, descricao: r.descricao, decisao: 'pendente', motivo: r.motivo, categoria_erro: r.categoria_erro, confirmacao_incerta: Boolean(r.confirmacao_incerta) });
          }
          return route.fulfill({
            json: {
              ok: true, parcial: true, interrompido, motivo_interrupcao: motivoInterrupcao, categoria_interrupcao: 'limite_consumo',
              catalogo_conciliado: true, criados: 10, atualizados: 0, reconciliados: 0,
              resultados, rejeitados, incertos, restantes, vinculados: 0,
              produtos_pendencias: [...decisoesServidor.values()],
            },
          });
        }

        // Rodada 2 (retomada via Enviar pendências): nenhum dos 10 já confirmados pode ter sido reenviado!
        for (const it of itens) {
          const k = it.codigo.toUpperCase();
          assert.equal(vinculosServidor.has(k), false, `Produto já confirmado ${it.codigo} NÃO deve ser retransmitido na retomada!`);
          const id = ++seqOmieId;
          vinculosServidor.set(k, { entidade: 'produto', ewgest_id: it.codigo, codigo_integracao: it.codigo_produto_integracao, omie_id: id, status: 'sincronizado' });
          decisoesServidor.delete(k);
          resultados.push({ codigo: it.codigo, grupo: it._grupo, omie_id: id, call: 'IncluirProduto' });
        }
        return route.fulfill({
          json: {
            ok: true, parcial: false, interrompido: false, catalogo_conciliado: true,
            criados: resultados.length, atualizados: 0, reconciliados: 0,
            resultados, rejeitados: [], incertos: [], restantes: [], vinculados: 0,
            produtos_pendencias: [...decisoesServidor.values()],
          },
        });
      }
      return route.fulfill({ json: { ok: true } });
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
  await page.click('[data-omie-tab="api"]');
  await page.waitForSelector('#omieBtnCadProdutos');

  // 5.1 Dispara 1º envio (18 produtos): interrompe após 10 confirmados + 1 rejeitado + 7 restantes (incl. 1 incerto)
  await page.click('#omieBtnCadProdutos');
  await page.waitForSelector('#omieProdutosResultadoPanel');
  assert.equal(await page.innerText('#omieMetPrevisto'), '18');
  assert.equal(await page.innerText('#omieMetEnviados'), '10');
  assert.equal(await page.innerText('#omieMetExistentes'), '0');
  assert.equal(await page.innerText('#omieMetRejeitados'), '1');
  assert.equal(await page.innerText('#omieMetRestantes'), '7');
  assert.ok((await page.innerText('#omieMotivoInterrupcao')).includes('limite de uso da API do OMIE'), 'Deve informar motivo simples da interrupção');

  // Grupos expansíveis presentes por categoria
  const gruposTxt = await page.innerText('#omieProdutosGruposWrap');
  assert.ok(gruposTxt.includes('Esquadrias') && gruposTxt.includes('Perfis') && gruposTxt.includes('Acessórios') && gruposTxt.includes('Vidros'), 'Deve agrupar por Esquadrias, Perfis, Acessórios e Vidros');

  // "Criar pendência" selecionado por padrão
  const decPadrao = await page.evaluate(() => [...document.querySelectorAll('[data-omie-item-decisao]')].every(s => s.value === 'pendente'));
  assert.equal(decPadrao, true, 'Criar pendência deve vir selecionado por padrão');

  // 5.2 Simular fechamento da tela antes de decidir e reabertura: pendências já foram registradas automaticamente!
  await page.click('#omieBtnFecharPainelProdutos');
  await page.evaluate(() => window.ewOmieIntegracao.abrir());
  await page.waitForSelector('#omieObraSelect');
  await page.click('[data-omie-tab="api"]');
  await page.waitForSelector('#omieProdutosPendenciasBar');
  assert.ok((await page.innerText('#omieProdutosPendenciasBar')).includes('8 produto(s) pendente(s)'), 'Ao reabrir, deve informar 8 pendências persistidas');
  assert.ok(await page.locator('#omieBtnEnviarPendencias').isVisible());
  assert.ok(await page.locator('#omieBtnConsultarPendencias').isVisible());

  // 5.3 Consultar pendências, pesquisar, ignorar o grupo Vidros (3 itens) e salvar permanentemente
  await page.click('#omieBtnConsultarPendencias');
  await page.waitForSelector('#omieBuscaPendencias');
  await page.fill('#omieBuscaPendencias', 'VID-01');
  assert.equal(await page.locator('.omiePendItemRow').count(), 1, 'Pesquisa deve filtrar itens pendentes');
  await page.fill('#omieBuscaPendencias', '');
  await page.click('[data-omie-grupo-acao="ignorado"][data-omie-grupo-nome="Vidros"]');
  await page.click('#omieBtnSalvarDecisoesProdutos');
  await page.waitForFunction(() => document.getElementById('omieProdutosPendenciasBar')?.textContent?.includes('Ver ignorados (3)'));
  assert.ok((await page.innerText('#omieProdutosPendenciasBar')).includes('5 produto(s) pendente(s)'), 'Após ignorar 3 vidros, devem restar 5 pendentes');

  // 5.4 Abrir "Ver ignorados" e recuperar 1 item ignorado (VID-01)
  await page.click('#omieBtnVerIgnorados');
  await page.waitForSelector('[data-omie-recuperar-item="VID-01"]');
  await page.click('[data-omie-recuperar-item="VID-01"]');
  await page.waitForFunction(() => document.getElementById('omieProdutosPendenciasBar')?.textContent?.includes('6 produto(s) pendente(s)'));
  assert.ok((await page.innerText('#omieProdutosPendenciasBar')).includes('Ver ignorados (2)'), 'Após recuperar VID-01, devem restar 2 ignorados');

  // 5.5 Reenviar pendências (6 pendentes): NÃO pode retransmitir os 10 já confirmados nem os 2 ignorados!
  await page.click('#omieBtnEnviarPendencias');
  await page.waitForFunction(() => document.getElementById('omieMetEnviados')?.textContent === '6');
  assert.equal(enviosRecebidos.length, 2);
  assert.equal(enviosRecebidos[1].codigos.length, 6, 'Retomada deve enviar exatamente os 6 pendentes, sem reenviar os 10 confirmados nem os 2 ignorados');
  assert.equal(enviosRecebidos[1].incertos.length, 1, 'Retomada deve sinalizar o 1 item com confirmação incerta para reconciliação prévia');
  assert.equal(vinculosServidor.size, 16, '10 iniciais + 6 retomados = 16 produtos sincronizados sem duplicidade');
  assert.equal(decisoesServidor.size, 2, 'Os 2 itens ignorados permanecem preservados em Ver ignorados');

  // 5.6 Layout mobile 375px sem estouro horizontal
  await page.setViewportSize({ width: 375, height: 812 });
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
  assert.ok(overflow <= 2, `Sem estouro horizontal no celular (overflow=${overflow}px)`);
  assert.equal(pageErrors.length, 0, 'Zero pageerrors esperados: ' + pageErrors.join('; '));
  console.log('OK: test-omie-lote-pendencias validou cenário TESTE-TREINAMENTO (interrupção após 10 produtos, preservação, agrupamento, pendências automáticas, ignorar/recuperar, retomada sem duplicidade e mobile 375px).');
} finally {
  await browser.close();
}
