// EWGEST — Teste direcionado (PR #272): obra com 138 itens, interrupção no item 30,
// fechamento abrupto do navegador sem chamada final do frontend e produto existente no item 85
// conciliado antecipadamente no catálogo com vínculo Produto × Fornecedor pendente.
// Valida reabertura em nova página e retomada sem recadastrar o item 85 nem perder pendências.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { chromium } from 'playwright';
import {
  conciliarCodigosObraNoCatalogo,
  filtrarDecisoesProdutosAtivas,
  indexarCatalogoProdutosOmie,
  montarPendenciasLotesFuturosObra,
  reconciliacaoCatalogoCobreLote,
} from '../supabase/functions/ewgest-omie/guards.mjs';

const read = p => readFileSync(new URL('../' + p, import.meta.url), 'utf8');

const appHtml = read('app.html').replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, '');
const omieCss = read('assets/omie-integracao.css');
const omieJs = read('assets/omie-integracao.js');
const omieXlsxMjs = read('assets/omie-xlsx.mjs');
const omieApiCoreMjs = read('assets/omie-api-core.mjs');

// Obra com exatamente 138 materiais/produtos (7 lotes de 20: 20×6 + 18)
// Item #85 (MAT-085) já existe no catálogo OMIE (ID 99085) e possui regra fiscal ativa com fornecedor (CFOP entrada 1101)
const matList138 = Array.from({ length: 138 }, (_, i) => {
  const num = String(i + 1).padStart(3, '0');
  return {
    id: `m-${num}`,
    tipo: i < 50 ? 'perfil' : 'acessorio',
    codigo: `MAT-${num}`,
    descricao: `Material técnico ${num}`,
    quantidade_prevista: 5,
    unidade_prevista: 'UN',
    ncm: i < 50 ? '76042100' : '83024100',
  };
});

const equivalenciasFiscais = [
  {
    tipo: 'tipologia_produto',
    chave_ewgest: '@FISCAL1:P:MAT-085',
    ncm: '83024100',
    observacao: JSON.stringify({ ativo: true, forn: 'forn-1', cfop: '1101', ref: 'REF-FORN-085' }),
  },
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
  const works = [{ id: 'obra-138', empresa_id: 'emp-1', codigo: 'TESTE-TREINAMENTO', nome: 'Obra 138 Itens', cliente: 'Cliente Teste' }];
  async function apiGet(table) {
    if (table === 'esquadrias') return [];
    if (table === 'ew_cem_obras_materiais') return ${JSON.stringify(matList138)};
    if (table === 'ew_locais_fisicos') return [{ nome: 'AFOGADOS', ativo: true }];
    if (table === 'ew_fornecedores') return [{ id: 'forn-1', nome: 'Fornecedor Alpha', ativo: true }];
    return [];
  }
  async function request(path) {
    if (path.endsWith('/ew_omie_consultar')) return { equivalencias: ${JSON.stringify(equivalenciasFiscais)} };
    throw Error('offline');
  }
`;

// Estado persistente no servidor (Supabase simulado) usando as mesmas funções puras da Edge Function
const vinculosServidor = new Map(); // COD_UPPER -> { entidade, ewgest_id, codigo_integracao, omie_id, status }
const decisoesServidor = new Map(); // COD_UPPER -> DecisaoProdutoPersistida
const requerFornecedorObraSet = new Set(['MAT-085']);
const fornecedoresVinculados = new Set();
const catalogoOmieRemoto = indexarCatalogoProdutosOmie([
  { codigo_produto: 99085, codigo: 'MAT-085', codigo_produto_integracao: 'EWGEST-PROD-MAT-085', descricao: 'Material técnico 085 (já existente no OMIE)' },
]);

let marcaCatalogoServidor = null;
let leiturasCatalogoServidor = 0;
let seqOmieId = 50000;
let loteChamada = 0;
let faseFechamentoAbrupto = true;
let chamadasSalvarDecisoesAposInterrupcao = 0;

const chamadasIncluirProduto = [];
const chamadasIncluirFornecedor = [];

function aplicarAtualizacoesDecisoesServidor(atualizacoes, codigosSincronizados) {
  for (const u of atualizacoes) {
    const cod = String(u.codigo || '').trim();
    const key = cod.toUpperCase();
    if (!key) continue;
    const prev = decisoesServidor.get(key);
    const jaSinc = Boolean(codigosSincronizados && codigosSincronizados.has(key));
    const vincFornPend = u.decisao === 'remover'
      ? false
      : (u.vinculo_fornecedor_pendente === true
        ? true
        : (jaSinc && prev?.vinculo_fornecedor_pendente === true
          ? true
          : (u.vinculo_fornecedor_pendente === false ? false : Boolean(prev?.vinculo_fornecedor_pendente))));
    const removerPorSinc = Boolean(jaSinc && !vincFornPend);
    if (u.decisao === 'remover' || removerPorSinc) {
      decisoesServidor.delete(key);
      continue;
    }
    decisoesServidor.set(key, {
      codigo: cod,
      grupo: String(u.grupo ?? prev?.grupo ?? 'Outros'),
      descricao: String(u.descricao ?? prev?.descricao ?? cod),
      decisao: u.decisao === 'ignorado' ? 'ignorado' : 'pendente',
      motivo: String(u.motivo ?? prev?.motivo ?? ''),
      categoria_erro: String(u.categoria_erro ?? prev?.categoria_erro ?? ''),
      confirmacao_incerta: u.confirmacao_incerta === true ? true : Boolean(prev?.confirmacao_incerta),
      vinculo_fornecedor_pendente: vincFornPend,
    });
  }
}

async function montarRotas(page, onLote2Interrompido) {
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
            conexao: { modo_operacao: 'homologacao', auth_tipo: 'supabase_secret', secret_ref: 'GVG_HOMOLOG', app_key_mascarada: 'SECRET:GVG_HOMOLOG', permitir_escrita_omie: true, ativo: true, ultimo_teste_ok: true, ultimo_teste_mensagem: 'Conectado ao OMIE (95 ms)' },
            vinculos: [],
            produtos_vinculados: [...vinculosServidor.values()],
            produtos_pendencias: filtrarDecisoesProdutosAtivas([...decisoesServidor.values()], sincSet),
            pedidos_compra: [], ordens_servico: [], historico: [],
          },
        });
      }
      if (body.acao === 'salvar_decisoes_produtos') {
        if (faseFechamentoAbrupto) {
          // Simula navegador fechado ANTES da chamada final do frontend chegar ao servidor
          chamadasSalvarDecisoesAposInterrupcao++;
          return route.abort('aborted');
        }
        const sincSet = new Set([...vinculosServidor.keys()]);
        aplicarAtualizacoesDecisoesServidor(body.decisoes || [], sincSet);
        return route.fulfill({
          json: { ok: true, produtos_pendencias: filtrarDecisoesProdutosAtivas([...decisoesServidor.values()], sincSet) },
        });
      }
      if (body.acao === 'cadastrar_produtos_obra') {
        loteChamada++;
        const itens = body.itens || [];
        const temTodos = Array.isArray(body.todos_codigos_obra) && body.todos_codigos_obra.length > 0;
        const todosCodigosObra = temTodos
          ? body.todos_codigos_obra
          : itens.map(x => ({ codigo: x.codigo, codigo_integracao: x.codigo_produto_integracao, grupo: x._grupo, descricao: x.descricao }));

        const vinculosPorCodigo = new Map([...vinculosServidor.entries()].map(([k, v]) => [k, v.omie_id]));
        const vinculosPorCodInt = new Map([...vinculosServidor.values()].map(v => [v.codigo_integracao.toUpperCase(), v.omie_id]));
        const naoVincLote = itens.filter(it => !vinculosPorCodigo.has(it.codigo.toUpperCase()));

        if (naoVincLote.length > 0 && !reconciliacaoCatalogoCobreLote(marcaCatalogoServidor, naoVincLote)) {
          leiturasCatalogoServidor++;
          for (const enc of conciliarCodigosObraNoCatalogo(catalogoOmieRemoto, todosCodigosObra)) {
            const k = enc.codigo.toUpperCase();
            vinculosServidor.set(k, {
              entidade: 'produto',
              ewgest_id: enc.codigo,
              codigo_integracao: enc.codigo_integracao,
              omie_id: enc.omie_id,
              status: 'sincronizado',
            });
            vinculosPorCodigo.set(k, enc.omie_id);
            vinculosPorCodInt.set(enc.codigo_integracao.toUpperCase(), enc.omie_id);
          }
          marcaCatalogoServidor = {
            catalogo_completo: true,
            conciliado_em: new Date().toISOString(),
            codigos_conciliados: todosCodigosObra.map(x => String(x.codigo || '').toUpperCase()),
            codigos_integracao_conciliados: todosCodigosObra.map(x => String(x.codigo_integracao || x.codigo_produto_integracao || '').toUpperCase()),
          };
        }

        const resultados = [];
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
          } else if (faseFechamentoAbrupto && k === 'MAT-030') {
            // Interrupção exatamente no item #30 (no 2º lote: itens 21..40)
            interrompido = true;
            motivoInterrupcao = 'Limite de consumo da API OMIE atingido no item 30.';
            restantes.push({ codigo: it.codigo, grupo: it._grupo, descricao: it.descricao, motivo: motivoInterrupcao, categoria_erro: 'limite_consumo' });
            continue;
          } else {
            const id = ++seqOmieId;
            chamadasIncluirProduto.push(it.codigo);
            vinculosServidor.set(k, {
              entidade: 'produto',
              ewgest_id: it.codigo,
              codigo_integracao: it.codigo_produto_integracao,
              omie_id: id,
              status: 'sincronizado',
            });
            vinculosPorCodigo.set(k, id);
            vinculosPorCodInt.set(it.codigo_produto_integracao.toUpperCase(), id);
            resultados.push({ codigo: it.codigo, grupo: it._grupo, omie_id: id, call: 'IncluirProduto' });
          }

          // Etapa 3: vínculo Produto × Fornecedor para MAT-085 quando o lote alcança MAT-085
          if (requerFornecedorObraSet.has(k) && !fornecedoresVinculados.has(k)) {
            chamadasIncluirFornecedor.push(it.codigo);
            fornecedoresVinculados.add(k);
            vinculados++;
          }
        }

        // Etapa 4 no servidor: persiste imediatamente lote atual + lotes futuros (sem depender do frontend!)
        const atualizacoes = [];
        const codigosConfirmadosCompletosSet = new Set();
        const vincPendSet = new Set(vinculosPendentes.map(x => x.codigo.toUpperCase()));
        for (const r of resultados) {
          const k = r.codigo.toUpperCase();
          if (!vincPendSet.has(k)) {
            codigosConfirmadosCompletosSet.add(k);
            atualizacoes.push({ codigo: r.codigo, decisao: 'remover' });
          }
        }
        for (const r of restantes) {
          atualizacoes.push({ codigo: r.codigo, grupo: r.grupo, descricao: r.descricao, decisao: 'pendente', motivo: r.motivo, categoria_erro: r.categoria_erro, vinculo_fornecedor_pendente: false });
        }
        let reconciliadosFuturos = [];
        if (temTodos) {
          const futuros = montarPendenciasLotesFuturosObra({
            itensLote: itens,
            todosCodigosObra,
            vinculosPorCodigo,
            vinculosPorCodInt,
            requerFornecedorSet: requerFornecedorObraSet,
          });
          reconciliadosFuturos = futuros.reconciliadosFuturos;
          for (const af of futuros.atualizacoes) {
            atualizacoes.push(af);
            if (af.decisao === 'remover') codigosConfirmadosCompletosSet.add(af.codigo.toUpperCase());
          }
        }
        aplicarAtualizacoesDecisoesServidor(atualizacoes, codigosConfirmadosCompletosSet);

        const payloadResp = {
          ok: true,
          parcial: interrompido || restantes.length > 0 || vinculosPendentes.length > 0,
          interrompido,
          motivo_interrupcao: motivoInterrupcao,
          categoria_interrupcao: interrompido ? 'limite_consumo' : '',
          catalogo_conciliado: true,
          catalogo_completo: true,
          criados: resultados.filter(r => r.call === 'IncluirProduto').length,
          atualizados: 0,
          reconciliados: resultados.filter(r => r.call === 'Preservado').length,
          resultados,
          rejeitados: [],
          incertos: [],
          restantes,
          vinculados,
          vinculos_reconciliados: 0,
          vinculos_pendentes: vinculosPendentes,
          reconciliados_futuros: reconciliadosFuturos,
          produtos_pendencias: filtrarDecisoesProdutosAtivas([...decisoesServidor.values()], new Set([...vinculosServidor.keys()])),
        };

        if (interrompido && typeof onLote2Interrompido === 'function') {
          // Simula fechamento imediato do navegador no instante em que o lote 2 interrompe (antes de o frontend completar)
          onLote2Interrompido();
          return route.abort('aborted');
        }
        return route.fulfill({ json: payloadResp });
      }
      return route.fulfill({ json: { ok: true } });
    }
    if (url.pathname.endsWith('.css')) return route.fulfill({ status: 200, contentType: 'text/css', body: '' });
    return route.fulfill({ status: 200, contentType: 'application/javascript', body: '' });
  });
}

const browser = await chromium.launch({ headless: true });
try {
  // === SESSÃO 1: 138 itens, interrompe no item #30 e navegador fecha abruptamente ===
  const ctx1 = await browser.newContext({ viewport: { width: 1366, height: 900 } });
  const page1 = await ctx1.newPage();
  let resolveInterrupcao;
  const interrompidoNo30 = new Promise(r => { resolveInterrupcao = r; });

  await montarRotas(page1, () => resolveInterrupcao());
  await page1.goto('https://ewgest.local/app.html', { waitUntil: 'domcontentloaded' });
  await page1.addScriptTag({ content: fixtureScript });
  await page1.addScriptTag({ content: omieJs });
  await page1.evaluate(() => {
    document.getElementById('startup').classList.add('hidden');
    document.getElementById('omiePage').classList.remove('hidden');
    window.ewOmieIntegracao.abrir();
  });
  await page1.waitForSelector('#omieObraSelect');
  await page1.click('[data-omie-tab="api"]');
  await page1.waitForSelector('#omieBtnConferirEnvio');

  await page1.click('#omieBtnConferirEnvio');
  await page1.waitForSelector('#omieBtnConfirmarEnvio');
  await page1.click('#omieBtnConfirmarEnvio');
  await interrompidoNo30;
  // Fecha imediatamente a aba/contexto (nenhuma chamada final do frontend é concluída!)
  await ctx1.close();

  // Conferir estado persistido EXCLUSIVAMENTE no servidor após o fechamento abrupto
  assert.equal(leiturasCatalogoServidor, 1, 'Catálogo deve ter sido lido apenas 1 vez no servidor');
  assert.equal(vinculosServidor.size, 30, 'Servidor deve ter 29 criados (MAT-001..MAT-029) + 1 conciliado antecipadamente (MAT-085)');
  assert.equal(vinculosServidor.get('MAT-085')?.omie_id, 99085, 'MAT-085 deve estar registrado como produto sincronizado');
  assert.equal(decisoesServidor.size, 109, 'Servidor deve preservar todas as 109 pendências (MAT-030..MAT-138, incluindo MAT-085 com vínculo pendente)');
  assert.equal(decisoesServidor.get('MAT-085')?.vinculo_fornecedor_pendente, true, 'MAT-085 conciliado antecipadamente deve manter vinculo_fornecedor_pendente=true');
  assert.equal(decisoesServidor.has('MAT-041'), true, 'Lotes futuros (ex.: MAT-041) devem estar persistidos no servidor mesmo com navegador fechado');
  assert.equal(decisoesServidor.has('MAT-138'), true, 'Último item (MAT-138) deve estar persistido no servidor mesmo com navegador fechado');
  assert.equal(chamadasIncluirFornecedor.length, 0, 'Fornecedor de MAT-085 ainda não foi vinculado');

  // === SESSÃO 2: Reabrir em navegador limpo e retomar pendências ===
  faseFechamentoAbrupto = false;
  const ctx2 = await browser.newContext({ viewport: { width: 1366, height: 900 } });
  const page2 = await ctx2.newPage();
  const pageErrors = [];
  page2.on('pageerror', e => pageErrors.push(String(e)));

  await montarRotas(page2, null);
  await page2.goto('https://ewgest.local/app.html', { waitUntil: 'domcontentloaded' });
  await page2.addScriptTag({ content: fixtureScript });
  await page2.addScriptTag({ content: omieJs });
  await page2.evaluate(() => {
    document.getElementById('startup').classList.add('hidden');
    document.getElementById('omiePage').classList.remove('hidden');
    window.ewOmieIntegracao.abrir();
  });
  await page2.waitForSelector('#omieObraSelect');
  await page2.click('[data-omie-tab="api"]');
  await page2.waitForSelector('#omieProdutosPendenciasBar');

  // Contagens sem duplicação: 29 confirmados sem pendência + 0 ainda não enviados + 109 pendentes (incl. MAT-085 com vínculo) + 0 ignorados = 138!
  assert.equal(await page2.innerText('#omieResumoConfirmados'), '29', 'Confirmados sem pendência deve ser 29 (MAT-085 conta apenas em Pendentes)');
  assert.equal(await page2.innerText('#omieResumoNaoEnviados'), '0');
  assert.equal(await page2.innerText('#omieResumoPendentes'), '109');
  assert.equal(await page2.innerText('#omieResumoIgnorados'), '0');
  const barraTxt = await page2.innerText('#omieProdutosPendenciasBar');
  assert.ok(barraTxt.includes('109 produto(s) pendente(s)'), `Esperado 109 pendências ao reabrir, obtido: ${barraTxt}`);
  assert.ok(barraTxt.includes('Confirmados: 29'), `Esperado Confirmados: 29 (sem duplicar MAT-085) ao reabrir, obtido: ${barraTxt}`);

  // Retomar pendências
  await page2.click('#omieBtnEnviarPendencias');
  await page2.waitForFunction(() => document.getElementById('omieProdutosPendenciasBar')?.textContent?.includes('138 produto(s) confirmado(s)'), { timeout: 15000 });

  assert.equal(vinculosServidor.size, 138, 'Todos os 138 produtos devem terminar sincronizados');
  assert.equal(decisoesServidor.size, 0, 'Nenhuma pendência deve restar após conclusão');
  assert.equal(chamadasIncluirProduto.includes('MAT-085'), false, 'MAT-085 existente NÃO pode ser recadastrado via IncluirProduto');
  assert.equal(chamadasIncluirProduto.length, 137, 'Apenas os 137 produtos inéditos devem chamar IncluirProduto (29 + 108)');
  assert.equal(new Set(chamadasIncluirProduto).size, 137, 'Nenhum produto pode ser recadastrado em duplicidade na retomada');
  assert.deepEqual(chamadasIncluirFornecedor, ['MAT-085'], 'Retomada deve executar IncluirProdutoFornecedor para o MAT-085 existente');
  assert.equal(leiturasCatalogoServidor, 1, 'Marca de conciliação no servidor deve evitar reler o catálogo integral na retomada');
  assert.equal(pageErrors.length, 0, 'Zero pageerrors esperados: ' + pageErrors.join('; '));

  console.log('OK: obra de 138 itens validada (interrupção no #30, fechamento abrupto sem chamada final do frontend, MAT-085 existente com fornecedor pendente preservado e retomada completa sem duplicidade).');
  await ctx2.close();
} finally {
  await browser.close();
}
