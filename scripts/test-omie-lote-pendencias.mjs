// EWGEST — Teste focado da transmissão otimizada de produtos ao OMIE (v46.30.11):
// valida classificação de erros (425/429/503/500), indexação paginada local,
// interrupção após 10 produtos na TESTE-TREINAMENTO, preservação sem duplicidade,
// agrupamento por categoria, pendências automáticas ao fechar, ignorar/recuperar e retomada.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { chromium } from 'playwright';
import {
  classificarErroOmie,
  coletarCatalogoProdutosOmiePaginado,
  conciliarCodigosObraNoCatalogo,
  filtrarDecisoesProdutosAtivas,
  gerarUuidDeterministico,
  indexarCatalogoProdutosOmie,
  mesclarDecisoesComFallback,
  reconciliacaoCatalogoCobreLote,
  REGISTROS_POR_PAGINA_OMIE,
} from '../supabase/functions/ewgest-omie/guards.mjs';
import {
  conciliarEstadoProdutosObra,
  construirRelatorioEnvioProdutos,
  normalizarCategoriaProdutoOmie,
  resumirContagensProdutosSemDuplicar,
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

// 2. Catálogo paginado oficial (100/página), múltiplas páginas, falha parcial e truncamento em 20 páginas
{
  assert.equal(REGISTROS_POR_PAGINA_OMIE, 100, 'Limite oficial OMIE deve ser 100 registros por página');

  // 2a. Múltiplas páginas (3 páginas = 230 produtos) — todas lidas com registros_por_pagina=100
  const chamadasMulti = [];
  const catMulti = await coletarCatalogoProdutosOmiePaginado(async (metodo, param) => {
    chamadasMulti.push({ metodo, ...param });
    const p = param.pagina;
    assert.equal(param.registros_por_pagina, 100, 'Cada página deve requisitar no máximo 100 registros');
    const qtd = p < 3 ? 100 : 30;
    const base = (p - 1) * 100;
    return {
      data: {
        total_de_paginas: 3,
        produto_servico_resumido: Array.from({ length: qtd }, (_, i) => ({
          codigo_produto: 50000 + base + i + 1,
          codigo: `ITEM-${String(base + i + 1).padStart(3, '0')}`,
          codigo_produto_integracao: `EWGEST-PROD-ITEM-${String(base + i + 1).padStart(3, '0')}`,
          descricao: `Produto ${base + i + 1}`,
        })),
      },
    };
  });
  assert.equal(chamadasMulti.length, 3);
  assert.equal(catMulti.completo, true, 'Catálogo com 3/3 páginas lidas deve ser marcado completo');
  assert.equal(catMulti.truncado, false);
  assert.equal(catMulti.total, 230);
  assert.equal(catMulti.porCodigo.get('ITEM-225')?.omie_id, 50225);

  // 2b. Truncamento pelo limite de 20 páginas (catálogo com 25 páginas): NÃO pode ser marcado completo!
  const catTrunc = await coletarCatalogoProdutosOmiePaginado(async (_metodo, param) => ({
    data: {
      total_de_paginas: 25,
      produto_servico_resumido: [{
        codigo_produto: 60000 + param.pagina,
        codigo: `PG-${param.pagina}`,
        codigo_produto_integracao: `EWGEST-PROD-PG-${param.pagina}`,
        descricao: `Produto pag ${param.pagina}`,
      }],
    },
  }));
  assert.equal(catTrunc.paginasLidas, 20);
  assert.equal(catTrunc.truncado, true);
  assert.equal(catTrunc.completo, false, 'Catálogo truncado no limite de 20 páginas NÃO pode ser considerado completo');

  // 2c. Falha na página 2 de 3: NÃO pode ser marcado completo, mas preserva itens já lidos da página 1!
  const catFalha = await coletarCatalogoProdutosOmiePaginado(async (_metodo, param) => {
    if (param.pagina === 2) {
      const err = new Error('Limite temporário 429');
      err.httpStatus = 429;
      throw err;
    }
    return {
      data: {
        total_de_paginas: 3,
        produto_servico_resumido: [{
          codigo_produto: 70001,
          codigo: 'JA-EXISTE-01',
          codigo_produto_integracao: 'EWGEST-PROD-JA-EXISTE-01',
          descricao: 'Produto página 1',
        }],
      },
    };
  });
  assert.equal(catFalha.completo, false, 'Catálogo com falha na página 2 NÃO pode ser considerado completo');
  assert.equal(catFalha.falhou, true);
  assert.ok(catFalha.erroInterrupcao, 'Erro 429 deve sinalizar interrupção de lote');
  assert.equal(catFalha.porCodigo.get('JA-EXISTE-01')?.omie_id, 70001, 'Itens da página 1 devem continuar aproveitáveis');

  // 2d. Conciliação de toda a obra no servidor (inclusive itens #22 e #25 após o 1º lote de 20) + marca no servidor
  const todos25 = Array.from({ length: 25 }, (_, i) => ({
    codigo: `ITEM-${String(i + 1).padStart(3, '0')}`,
    codigo_integracao: `EWGEST-PROD-ITEM-${String(i + 1).padStart(3, '0')}`,
    descricao: `Produto ${i + 1}`,
  }));
  const catCom22e25 = indexarCatalogoProdutosOmie([
    { codigo_produto: 90022, codigo: 'ITEM-022', codigo_produto_integracao: 'EWGEST-PROD-ITEM-022', descricao: 'Existente 22' },
    { codigo_produto: 90025, codigo: 'ITEM-025', codigo_produto_integracao: 'EWGEST-PROD-ITEM-025', descricao: 'Existente 25' },
  ]);
  const conciliados = conciliarCodigosObraNoCatalogo(catCom22e25, todos25);
  assert.deepEqual(conciliados.map(x => [x.codigo, x.omie_id]), [['ITEM-022', 90022], ['ITEM-025', 90025]]);

  const agora = Date.now();
  const marcaCompleta = {
    catalogo_completo: true,
    conciliado_em: new Date(agora - 30_000).toISOString(),
    codigos_conciliados: todos25.map(x => x.codigo),
    codigos_integracao_conciliados: todos25.map(x => x.codigo_integracao),
  };
  assert.equal(reconciliacaoCatalogoCobreLote(marcaCompleta, todos25.slice(20)), true, 'Lote 2 coberto por marca completa recente do servidor');
  assert.equal(reconciliacaoCatalogoCobreLote({ ...marcaCompleta, catalogo_completo: false }, todos25.slice(20)), false, 'Marca incompleta NÃO pode dispensar leitura do catálogo');
  assert.equal(reconciliacaoCatalogoCobreLote(marcaCompleta, [{ codigo: 'NOVO-999', codigo_produto_integracao: 'EWGEST-PROD-NOVO-999' }]), false, 'Item fora da lista conciliada deve exigir nova conferência');

  const u1 = gerarUuidDeterministico('emp-1:obra-1:pendencias_produtos_estado');
  const u2 = gerarUuidDeterministico('emp-1:obra-1:pendencias_produtos_estado');
  assert.equal(u1, u2);
  assert.match(u1, /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-8[0-9a-f]{3}-[0-9a-f]{12}$/);
}

// 3. Preservação independente de vínculo Produto × Fornecedor + mesclagem do fallback na futura tabela dedicada
{
  // 3a. Produto já sincronizado com vínculo Produto × Fornecedor pendente NÃO é descartado
  const sincSet = new Set(['PRF-01', 'PRF-02']);
  const ativas = filtrarDecisoesProdutosAtivas([
    { codigo: 'PRF-01', decisao: 'pendente', vinculo_fornecedor_pendente: false },
    { codigo: 'PRF-02', decisao: 'pendente', vinculo_fornecedor_pendente: true, motivo: 'Fornecedor não sincronizado' },
  ], sincSet);
  assert.equal(ativas.length, 1);
  assert.equal(ativas[0].codigo, 'PRF-02');
  assert.equal(ativas[0].vinculo_fornecedor_pendente, true);

  // 3b. Mesclagem entre ew_omie_produtos_pendencias e fallback ew_omie_sync_historico
  const fallbackAntigo = {
    versao: 1,
    migrado_tabela: false,
    itens: {
      'VID-01': { codigo: 'VID-01', grupo: 'Vidros', decisao: 'ignorado', motivo: 'Decisão prévia no fallback' },
      'PRF-02': { codigo: 'PRF-02', grupo: 'Perfis', decisao: 'pendente', vinculo_fornecedor_pendente: true, motivo: 'Vínculo pendente no fallback' },
    },
  };
  const tabelaNova = [
    { codigo: 'VID-01', grupo: 'Vidros', decisao: 'pendente', motivo: 'Recuperado na tabela dedicada' },
  ];
  const mescladas = mesclarDecisoesComFallback(tabelaNova, fallbackAntigo);
  assert.equal(mescladas.length, 2, 'Deve preservar itens do fallback ainda não migrados');
  assert.equal(mescladas.find(x => x.codigo === 'VID-01')?.decisao, 'pendente', 'Tabela dedicada deve ter precedência');
  assert.equal(mescladas.find(x => x.codigo === 'PRF-02')?.vinculo_fornecedor_pendente, true, 'Decisão do fallback deve ser reaproveitada integralmente');

  const aposMigrado = mesclarDecisoesComFallback(tabelaNova, { ...fallbackAntigo, migrado_tabela: true });
  assert.equal(aposMigrado.length, 1, 'Após migrado_tabela=true, itens já migrados/removidos não devem ressuscitar');

  // 3c. conciliarEstadoProdutosObra + construirRelatorioEnvioProdutos com vínculo Produto × Fornecedor pendente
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
    { codigo: 'TESTE-TREINAMENT-ESQ-10', grupo: 'Esquadrias', decisao: 'pendente', motivo: 'Vínculo fornecedor pendente', vinculo_fornecedor_pendente: true },
    { codigo: 'TESTE-TREINAMENT-ESQ-11', grupo: 'Esquadrias', decisao: 'pendente', motivo: 'Limite de consumo', confirmacao_incerta: true },
    { codigo: 'TESTE-TREINAMENT-ESQ-12', grupo: 'Esquadrias', decisao: 'ignorado', motivo: 'Não enviar agora' },
  ]);
  assert.equal(est.confirmados.length, 10, 'Deve preservar os 10 produtos já sincronizados');
  assert.equal(est.pendentes.length, 2, 'Deve manter ESQ-10 (vínculo fornecedor) e ESQ-11 (produto) como pendentes');
  assert.equal(est.pendentes.some(p => p.codigo === 'TESTE-TREINAMENT-ESQ-10' && p.vinculo_fornecedor_pendente === true && p.produtoJaSincronizado === true), true);
  assert.equal(est.ignorados.length, 1);
  assert.equal(est.totalObra, 12, 'Não deve contar em duplicidade produto confirmado com vínculo pendente');
  assert.equal(est.integracaoProdutosConcluida, false, 'Não pode considerar concluída enquanto existir pendência de produto ou vínculo');

  const rel = construirRelatorioEnvioProdutos({
    previstos: [{ codigo: 'A1', grupo: 'Esquadria', descricao: 'Porta' }, { codigo: 'P1', grupo: 'Perfil de Alumínio', descricao: 'Marco' }],
    resultados: [{ codigo: 'A1', grupo: 'Esquadria', omie_id: 501, call: 'IncluirProduto' }],
    restantes: [{ codigo: 'P1', grupo: 'Perfil de Alumínio', descricao: 'Marco', motivo: 'Limite atingido' }],
    vinculosPendentes: [{ codigo: 'A1', grupo: 'Esquadria', descricao: 'Porta', motivo: 'Vínculo fornecedor interrompido', vinculo_fornecedor_pendente: true }],
    interrompido: true,
    motivoInterrupcao: 'Limite atingido',
  });
  assert.equal(rel.totalPrevisto, 2);
  assert.equal(rel.enviados.length, 1);
  assert.equal(rel.vinculosPendentes.length, 1);
  assert.equal(rel.naoConcluidos.some(x => x.codigo === 'A1' && x.vinculo_fornecedor_pendente === true), true);
  assert.equal(rel.concluidoIntegralmente, false);

  const resumoSemDupl = resumirContagensProdutosSemDuplicar(est);
  assert.deepEqual(resumoSemDupl, {
    total: 12,
    confirmados: 9,
    aindaNaoEnviados: 0,
    pendentes: 2,
    ignorados: 1,
    pendentesVinculoFornecedor: 1,
  }, 'Resumo da interface nunca deve duplicar contagem entre confirmados e pendentes');
}

// 4. Verificações estruturais da Edge Function e da proposta SQL
{
  const edgeCode = read('supabase/functions/ewgest-omie/index.ts');
  const sqlCode = read('database/proposals/20261228_omie_produtos_pendencias.sql');
  assert.ok(edgeCode.includes('coletarCatalogoProdutosOmiePaginado'), 'Edge Function deve usar coletarCatalogoProdutosOmiePaginado (100/página)');
  assert.ok(!edgeCode.includes('registros_por_pagina: 500'), 'Não deve usar registros_por_pagina: 500 acima do limite oficial de 100');
  assert.ok(!edgeCode.includes('body.catalogo_ja_conciliado'), 'Não deve confiar em flag catalogo_ja_conciliado enviada pelo navegador');
  assert.ok(edgeCode.includes('reconciliacaoCatalogoCobreLote'), 'Edge Function deve validar conciliação do catálogo no servidor');
  assert.ok(edgeCode.includes('mesclarDecisoesComFallback'), 'Edge Function deve preservar decisões do fallback ao ler tabela dedicada');
  assert.ok(edgeCode.includes('vinculo_fornecedor_pendente'), 'Edge Function deve rastrear pendência de vínculo Produto × Fornecedor');
  assert.ok(sqlCode.includes('INSERT INTO public.ew_omie_produtos_pendencias') && sqlCode.includes('ew_omie_sync_historico'), 'Proposta SQL deve migrar decisões já salvas no fallback ew_omie_sync_historico');
  assert.ok(sqlCode.includes('vinculo_fornecedor_pendente'), 'Proposta SQL deve incluir coluna vinculo_fornecedor_pendente');
}
console.log('OK: testes unitários das 5 correções (100/pág, completude, conciliação multi-lote, vínculo fornecedor independente e migração de fallback) aprovados.');

// 5. Teste E2E em Chromium — cenário completo:
// 25 produtos (2 lotes: 20 + 5) com:
// - 2 produtos existentes no OMIE APÓS o 1º lote de 20 (#22 e #25), conciliados já na leitura paginada do 1º lote sem reler catálogo no lote 2;
// - 1 produto criado (#1) cujo vínculo Produto × Fornecedor é interrompido antes de vincular, preservado como pendente independente e retomado sem recadastrar o produto;
// - interrupção após 10 enviados, pendências automáticas ao fechar, ignorar/recuperar e retomada sem duplicidade!
const appHtml = read('app.html').replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, '');
const omieCss = read('assets/omie-integracao.css');
const omieJs = read('assets/omie-integracao.js');
const omieXlsxMjs = read('assets/omie-xlsx.mjs');
const omieApiCoreMjs = read('assets/omie-api-core.mjs');

const esqList = Array.from({ length: 10 }, (_, i) => ({
  id: `e-${i + 1}`, codigo: `EA${String(i + 1).padStart(2, '0')}`, descricao: `Janela alumínio ${i + 1}`, largura_mm: 1200, altura_mm: 1200, quantidade: 2, ncm: '76101000',
}));
const matList = [
  ...Array.from({ length: 8 }, (_, i) => ({ id: `p-${i + 1}`, tipo: 'perfil', codigo: `PRF-${String(i + 1).padStart(2, '0')}`, descricao: `Perfil liga 6063 oco ${i + 1}`, quantidade_prevista: 10, unidade_prevista: 'BARRA', ncm: '76042100' })),
  ...Array.from({ length: 4 }, (_, i) => ({ id: `a-${i + 1}`, tipo: 'acessorio', codigo: `ACS-${String(i + 1).padStart(2, '0')}`, descricao: `Roldana alumínio ${i + 1}`, quantidade_prevista: 20, unidade_prevista: 'UN', ncm: '83024100' })),
  ...Array.from({ length: 3 }, (_, i) => ({ id: `v-${i + 1}`, tipo: 'acessorio', codigo: `VID-${String(i + 1).padStart(2, '0')}`, descricao: `Vidro temperado 8mm ${i + 1}`, quantidade_prevista: 5, unidade_prevista: 'M2', ncm: '70071900' })),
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

  // Simula banco Supabase + catálogo OMIE remoto (2 páginas a 100/pág) contendo 2 produtos após o 1º lote de 20: ACS-04 (#22) e VID-03 (#25)
  const vinculosServidor = new Map();
  const decisoesServidor = new Map();
  const fornecedoresVinculados = new Set();
  const catalogoOmieRemoto = indexarCatalogoProdutosOmie([
    { codigo_produto: 88022, codigo: 'ACS-04', codigo_produto_integracao: 'EWGEST-PROD-ACS-04', descricao: 'Roldana já existente no OMIE' },
    { codigo_produto: 88025, codigo: 'VID-03', codigo_produto_integracao: 'EWGEST-PROD-VID-03', descricao: 'Vidro já existente no OMIE' },
  ]);
  let leiturasCatalogoServidor = 0;
  let marcaCatalogoServidor = null;
  const chamadasIncluirProduto = [];
  const chamadasIncluirFornecedor = [];
  let seqOmieId = 7000;
  let rodadaEnvio = 0;

  await page.route('https://ewgest.local/**', async route => {
    const url = new URL(route.request().url());
    if (url.pathname === '/app.html') return route.fulfill({ status: 200, contentType: 'text/html; charset=utf-8', body: appHtml });
    if (url.pathname === '/assets/omie-integracao.css') return route.fulfill({ status: 200, contentType: 'text/css; charset=utf-8', body: omieCss });
    if (url.pathname === '/assets/omie-xlsx.mjs') return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: omieXlsxMjs });
    if (url.pathname === '/assets/omie-api-core.mjs') return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: omieApiCoreMjs });
    if (url.pathname === '/functions/v1/ewgest-omie') {
      const body = route.request().postDataJSON() || {};
      if (body.acao === 'status') {
        const sincSet = new Set([...vinculosServidor.keys()]);
        return route.fulfill({
          json: {
            ok: true,
            conexao: { modo_operacao: 'homologacao', auth_tipo: 'supabase_secret', secret_ref: 'GVG_HOMOLOG', app_key_mascarada: 'SECRET:GVG_HOMOLOG', permitir_escrita_omie: true, ativo: true, ultimo_teste_ok: true, ultimo_teste_mensagem: 'Conectado ao OMIE (110 ms)' },
            vinculos: [],
            produtos_vinculados: [...vinculosServidor.values()],
            produtos_pendencias: filtrarDecisoesProdutosAtivas([...decisoesServidor.values()], sincSet),
            pedidos_compra: [], ordens_servico: [], historico: [],
          },
        });
      }
      if (body.acao === 'salvar_decisoes_produtos') {
        const sincSet = new Set([...vinculosServidor.keys()]);
        for (const d of (body.decisoes || [])) {
          const k = String(d.codigo || '').trim().toUpperCase();
          if (!k) continue;
          const vincPend = d.vinculo_fornecedor_pendente === true;
          if (d.decisao === 'remover' || (sincSet.has(k) && !vincPend)) decisoesServidor.delete(k);
          else decisoesServidor.set(k, { ...d, decisao: d.decisao === 'ignorado' ? 'ignorado' : 'pendente', vinculo_fornecedor_pendente: vincPend });
        }
        return route.fulfill({ json: { ok: true, produtos_pendencias: filtrarDecisoesProdutosAtivas([...decisoesServidor.values()], sincSet) } });
      }
      if (body.acao === 'cadastrar_produtos_obra') {
        rodadaEnvio++;
        const itens = body.itens || [];
        assert.equal('catalogo_ja_conciliado' in body, false, 'Frontend não deve depender de flag catalogo_ja_conciliado');

        // Conciliação no servidor igual à Edge Function real
        const naoVincLote = itens.filter(it => !vinculosServidor.has(it.codigo.toUpperCase()));
        if (naoVincLote.length > 0 && !reconciliacaoCatalogoCobreLote(marcaCatalogoServidor, naoVincLote)) {
          leiturasCatalogoServidor++;
          const todosObra = [
            ...itens.map(x => ({ codigo: x.codigo, codigo_integracao: x.codigo_produto_integracao, descricao: x.descricao })),
            ...(Array.isArray(body.todos_codigos_obra) ? body.todos_codigos_obra : []),
          ];
          for (const enc of conciliarCodigosObraNoCatalogo(catalogoOmieRemoto, todosObra)) {
            vinculosServidor.set(enc.codigo.toUpperCase(), {
              entidade: 'produto', ewgest_id: enc.codigo, codigo_integracao: enc.codigo_integracao, omie_id: enc.omie_id, status: 'sincronizado',
            });
          }
          marcaCatalogoServidor = {
            catalogo_completo: true,
            conciliado_em: new Date().toISOString(),
            codigos_conciliados: todosObra.map(x => x.codigo.toUpperCase()),
            codigos_integracao_conciliados: todosObra.map(x => String(x.codigo_integracao || '').toUpperCase()),
          };
        }

        const resultados = [];
        const rejeitados = [];
        const incertos = [];
        const restantes = [];
        const vinculosPendentes = [];
        let vinculados = 0;
        let interrompido = false;
        let motivoInterrupcao = '';

        for (let idx = 0; idx < itens.length; idx++) {
          const it = itens[idx];
          const k = it.codigo.toUpperCase();
          if (interrompido) {
            restantes.push({ codigo: it.codigo, grupo: it._grupo, descricao: it.descricao, motivo: motivoInterrupcao, categoria_erro: 'limite_consumo' });
            continue;
          }
          const jaVinc = vinculosServidor.get(k);
          if (jaVinc) {
            resultados.push({ codigo: it.codigo, grupo: it._grupo, omie_id: jaVinc.omie_id, call: 'Preservado', origem_reconciliacao: 'supabase' });
          } else if (rodadaEnvio === 1 && idx === 10) {
            // Interrompe no 11º item da 1ª chamada (após 10 criados)
            interrompido = true;
            motivoInterrupcao = 'O limite de uso da API do OMIE foi atingido temporariamente.';
            restantes.push({ codigo: it.codigo, grupo: it._grupo, descricao: it.descricao, motivo: motivoInterrupcao, categoria_erro: 'limite_consumo' });
            continue;
          } else {
            const id = ++seqOmieId;
            chamadasIncluirProduto.push(it.codigo);
            vinculosServidor.set(k, { entidade: 'produto', ewgest_id: it.codigo, codigo_integracao: it.codigo_produto_integracao, omie_id: id, status: 'sincronizado' });
            resultados.push({ codigo: it.codigo, grupo: it._grupo, omie_id: id, call: 'IncluirProduto' });
          }

          // Simula interrupção ANTES do vínculo Produto × Fornecedor para o 1º perfil (PRF-01) na 1ª vez que entra
          if (k === 'PRF-01' && !fornecedoresVinculados.has(k)) {
            if (rodadaEnvio <= 2) {
              vinculosPendentes.push({
                codigo: it.codigo, grupo: it._grupo, descricao: it.descricao,
                motivo: 'Produto confirmado no OMIE. Sincronize os fornecedores no OMIE e clique em "Enviar pendências" para concluir apenas o vínculo Produto × Fornecedor de PRF-01.',
                categoria_erro: 'vinculo_fornecedor', vinculo_fornecedor_pendente: true,
              });
            } else {
              chamadasIncluirFornecedor.push(it.codigo);
              fornecedoresVinculados.add(k);
              vinculados++;
            }
          }
        }

        const vincPendSet = new Set(vinculosPendentes.map(x => x.codigo.toUpperCase()));
        for (const r of resultados) {
          if (!vincPendSet.has(r.codigo.toUpperCase())) decisoesServidor.delete(r.codigo.toUpperCase());
        }
        for (const vp of vinculosPendentes) {
          decisoesServidor.set(vp.codigo.toUpperCase(), { ...vp, decisao: 'pendente' });
        }
        for (const r of [...rejeitados, ...incertos, ...restantes]) {
          decisoesServidor.set(r.codigo.toUpperCase(), { codigo: r.codigo, grupo: r.grupo, descricao: r.descricao, decisao: 'pendente', motivo: r.motivo, categoria_erro: r.categoria_erro, confirmacao_incerta: Boolean(r.confirmacao_incerta), vinculo_fornecedor_pendente: false });
        }

        return route.fulfill({
          json: {
            ok: true,
            parcial: interrompido || rejeitados.length > 0 || incertos.length > 0 || restantes.length > 0 || vinculosPendentes.length > 0,
            interrompido, motivo_interrupcao: motivoInterrupcao, categoria_interrupcao: interrompido ? 'limite_consumo' : '',
            catalogo_conciliado: true, catalogo_completo: true,
            criados: resultados.filter(r => r.call === 'IncluirProduto').length,
            atualizados: 0,
            reconciliados: resultados.filter(r => r.call === 'Preservado').length,
            resultados, rejeitados, incertos, restantes, vinculados,
            vinculos_pendentes: vinculosPendentes,
            produtos_pendencias: filtrarDecisoesProdutosAtivas([...decisoesServidor.values()], new Set([...vinculosServidor.keys()])),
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
  await page.waitForSelector('#omieBtnConferirEnvio');

  // 5.1 1º envio (25 produtos -> lote 1 de 20 + lote 2 de 5):
  // - Catálogo OMIE é lido UMA vez no lote 1 e já reconcilia ACS-04 (#22) e VID-03 (#25) em ew_omie_vinculos!
  // - Lote 1 interrompe após 10 enviados (EA01..EA10); restantes (15 itens no lote 1+2, menos ACS-04 e VID-03 já conciliados) ficam pendentes!
  await page.click('#omieBtnConferirEnvio');
  await page.waitForSelector('#omieBtnConfirmarEnvio');
  await page.click('#omieBtnConfirmarEnvio');
  await page.waitForSelector('#omieProdutosResultadoPanel');
  assert.equal(leiturasCatalogoServidor, 1, 'Catálogo OMIE deve ser lido apenas 1 vez no servidor');
  assert.equal(vinculosServidor.get('ACS-04')?.omie_id, 88022, 'Produto existente #22 (após 1º lote de 20) deve ter sido reconciliado');
  assert.equal(vinculosServidor.get('VID-03')?.omie_id, 88025, 'Produto existente #25 (após 1º lote de 20) deve ter sido reconciliado');
  assert.equal(await page.innerText('#omieMetEnviados'), '10');

  // 5.2 Retomar pendências:
  // - Envia os restantes (13 novos: PRF-01..PRF-08, ACS-01..ACS-03, VID-01..VID-02).
  // - NÃO re-lê catálogo (marca completa no servidor!) e NÃO recadastra EA01..EA10 nem ACS-04/VID-03!
  // - PRF-01 é criado no OMIE, mas o vínculo Produto × Fornecedor falha -> fica como pendência independente!
  await page.click('#omieBtnEnviarPendencias');
  await page.waitForFunction(() => document.getElementById('omieProdutosPendenciasBar')?.textContent?.includes('1 produto(s) pendente(s)'));
  assert.equal(leiturasCatalogoServidor, 1, 'Lotes seguintes NÃO devem repetir a leitura integral do catálogo quando marca completa do servidor cobre os itens');
  assert.equal(chamadasIncluirProduto.includes('ACS-04'), false, 'Produto existente #22 JAMAIS pode chamar IncluirProduto');
  assert.equal(chamadasIncluirProduto.includes('VID-03'), false, 'Produto existente #25 JAMAIS pode chamar IncluirProduto');
  assert.equal(vinculosServidor.has('PRF-01'), true, 'Produto PRF-01 deve estar confirmado em ew_omie_vinculos');
  assert.equal(decisoesServidor.get('PRF-01')?.vinculo_fornecedor_pendente, true, 'Pendência de vínculo Produto × Fornecedor de PRF-01 deve permanecer independente');

  // Consultar pendências e conferir badge "Vínculo fornecedor"
  await page.click('#omieBtnConsultarPendencias');
  await page.waitForSelector('#omieProdutosResultadoPanel');
  assert.ok((await page.innerText('#omieProdutosResultadoPanel')).includes('Vínculo fornecedor'), 'Painel deve identificar pendência exclusiva de Vínculo fornecedor');

  // 5.3 Retomar somente a pendência de vínculo Produto × Fornecedor de PRF-01:
  // - DEVE chamar IncluirProdutoFornecedor para PRF-01 e NÃO chamar IncluirProduto novamente!
  const incluirAntes = chamadasIncluirProduto.length;
  await page.click('#omieBtnEnviarPendencias');
  await page.waitForFunction(() => document.getElementById('omieProdutosPendenciasBar')?.textContent?.includes('25 produto(s) confirmado(s)'));
  assert.equal(chamadasIncluirProduto.length, incluirAntes, 'Retomada do vínculo Produto × Fornecedor NÃO pode recadastrar o produto PRF-01');
  assert.deepEqual(chamadasIncluirFornecedor, ['PRF-01'], 'Retomada deve executar apenas IncluirProdutoFornecedor para PRF-01');
  assert.equal(decisoesServidor.size, 0, 'Pendência de vínculo deve ser removida após confirmação do fornecedor');

  // 5.4 Layout mobile 375px sem estouro horizontal
  await page.setViewportSize({ width: 375, height: 812 });
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
  assert.ok(overflow <= 2, `Sem estouro horizontal no celular (overflow=${overflow}px)`);
  assert.equal(pageErrors.length, 0, 'Zero pageerrors esperados: ' + pageErrors.join('; '));
  console.log('OK: test-omie-lote-pendencias validou E2E de 25 produtos (existentes #22/#25 após lote de 20, 1 leitura de catálogo, interrupção/retomada exclusiva do vínculo Produto × Fornecedor e mobile 375px).');
} finally {
  await browser.close();
}

