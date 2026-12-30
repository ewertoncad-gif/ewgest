// EWGEST v46.30.18 — Testes direcionados para importação CEM com "Cadastrar depois",
// operação sem bloqueio sem orçamento, ausência de valores fictícios (R$ 0,00)
// e cadastro posterior pelo módulo Financeiro das obras.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const root = resolve(fileURLToPath(new URL('..', import.meta.url)));
const read = (rel) => readFileSync(resolve(root, rel), 'utf8');

const appHtml = read('app.html');
const orcamentoNiveisJs = read('assets/orcamento-niveis.js');
const precificacaoImpJs = read('assets/precificacao-importacao.js');
const recebimentoManualJs = read('assets/recebimento-manual.js');
const financeiroEmpJs = read('assets/financeiro-empresarial.js');
const sqlMigration = read('database/proposals/20261230_orcamento_posterior_v463018.sql');
const sqlRollback = read('database/proposals/20261230_orcamento_posterior_v463018_rollback.sql');

// 1. Sintaxe e versão v46.30.18
new Function(orcamentoNiveisJs);
new Function(precificacaoImpJs);
new Function(recebimentoManualJs);
new Function(financeiroEmpJs);
assert.ok(appHtml.includes('EWGEST <strong>· v46.30.18</strong>'), 'Versão no menu deve ser v46.30.18');
assert.ok(appHtml.includes('EWGEST • v46.30.18'), 'Versão no build deve ser v46.30.18');

// 2. Requisitos de interface: botão "Cadastrar depois" na mesma tela, sem telas adicionais
assert.ok(
  appHtml.includes('<button id="cemQuoteLater" class="btn secondary" type="button">Cadastrar depois</button>'),
  'Botão "Cadastrar depois" deve estar dentro da tela financeira atual (#cemQuoteOverlay)'
);
assert.ok(
  appHtml.includes("const semOrc=nova&&Boolean(r.orcamentoPendente&&!r.orcamentoDraft);") &&
  appHtml.includes("const rpcImport=nova?(semOrc?'ew_importar_obra_cem':") &&
  appHtml.includes("(semOrc?'<p>Financeiro: <strong>Orçamento não informado</strong>"),
  'Importação com "Cadastrar depois" deve usar ew_importar_obra_cem preservando esquadrias/composições e registrar recibo discreto sem R$ 0,00'
);
assert.ok(
  appHtml.includes("p_esquadrias:esquadriasEnvio") &&
  appHtml.includes("ew_importar_obra_cem_precificacao") &&
  appHtml.includes("ew_importar_obra_cem_financeiro"),
  'Importação com valores financeiros deve continuar preservada integralmente'
);

// 3. Módulo Financeiro e detalhe da obra: aviso discreto, sem R$ 0,00 enganoso, sem bloquear recebimento
const finLoadStart = appHtml.indexOf('async function finLoad(');
const finLoadEnd = appHtml.indexOf('function finRenderResumo(', finLoadStart);
const finLoadCode = appHtml.slice(finLoadStart, finLoadEnd);
assert.ok(
  finLoadCode.includes('const orcamentoAtual=b?.[0]||null;') &&
  !finLoadCode.includes("if(!b?.length){finState=null;"),
  'finLoad não deve abortar nem zerar finState quando a obra ainda não possui orçamento'
);
assert.ok(
  appHtml.includes("if(!finState.orcamento){\n  node('finBillingMessage').textContent='Orçamento não informado: cadastre o orçamento da obra antes de registrar faturamento.';"),
  'Faturamento deve continuar bloqueado de forma clara enquanto o orçamento não for cadastrado'
);
assert.ok(
  appHtml.includes("if(!finState.orcamento){\n  node('finInstalledLabel').classList.add('hidden');") &&
  !appHtml.includes("if(!finState?.orcamento){msg.textContent='Selecione uma obra com orçamento primeiro.';return;}"),
  'Despesas/recebimentos não devem ser bloqueados pela ausência de orçamento'
);
assert.ok(
  appHtml.includes("if(temPermissao('financeiro.consultar')){") &&
  appHtml.includes("globalThis.obrasComOrcamento=new Set((orcs||[]).map(x=>x.obra_id));") &&
  appHtml.includes("globalThis.obrasComOrcamento instanceof Set&&!globalThis.obrasComOrcamento.has(w.id)"),
  'Aviso discreto no detalhe da obra deve ser exibido apenas para quem possui financeiro.consultar'
);

// 4. Simulação real do fluxo "Cadastrar depois" e do cadastro posterior em assets/orcamento-niveis.js
function createFakeEl(id = '') {
  const classes = new Set();
  const listeners = new Map();
  return {
    id,
    value: '',
    textContent: '',
    innerHTML: '',
    disabled: false,
    dataset: {},
    classList: {
      add: (...cs) => cs.forEach((c) => classes.add(c)),
      remove: (...cs) => cs.forEach((c) => classes.delete(c)),
      toggle: (c, force) => (force === undefined ? (classes.has(c) ? classes.delete(c) : classes.add(c)) : (force ? classes.add(c) : classes.delete(c))),
      contains: (c) => classes.has(c),
    },
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, []);
      listeners.get(type).push(fn);
    },
    removeEventListener(type, fn) {
      const list = listeners.get(type);
      if (!list) return;
      const idx = list.indexOf(fn);
      if (idx >= 0) list.splice(idx, 1);
    },
    async trigger(type, event = {}) {
      const list = listeners.get(type) || [];
      for (const fn of [...list]) await fn({ target: this, preventDefault() {}, ...event });
    },
    querySelectorAll() { return []; },
    querySelector() { return null; },
    replaceChildren() { this.children = []; this.innerHTML = ''; },
    appendChild(child) { (this.children ||= []).push(child); return child; },
    reset() { this.value = ''; },
    focus() {},
    setSelectionRange() {},
    closest() { return null; },
  };
}

async function runOrcamentoNiveisScenario() {
  const ids = [
    'cemQuoteOverlay', 'cemQuoteTitle', 'cemQuoteWork', 'cemQuoteCatalogInfo', 'cemQuoteTotal',
    'cemQuoteRows', 'cemQuoteSum', 'cemQuoteError', 'cemQuoteSave', 'cemQuoteLater',
    'cemQuoteCancel', 'cemQuoteForm', 'cemQuoteAddRow', 'cemQuoteNewLevel', 'cemQuoteNewGroup',
    'cemQuoteSaveLevel', 'cemQuoteNewCompany', 'cemQuoteSaveCompany', 'cemCommit', 'cemImportResult',
    'finWork', 'finMessage',
  ];
  const nodes = new Map(ids.map((id) => [id, createFakeEl(id)]));
  nodes.get('cemQuoteOverlay').classList.add('hidden');
  nodes.get('finWork').value = 'obra-1';

  let confirmAnswer = true;
  const confirmCalls = [];
  const rpcCalls = [];
  let importExecCount = 0;
  let precificacaoCalls = 0;
  let finLoadCalls = 0;
  let adminFlag = true;
  let canImportFlag = true;

  const parsedWork = {
    codigo: 'OBRA-SEM-ORC',
    nomeObra: 'Edifício Sem Orçamento Inicial',
    clienteObra: 'Cliente Teste',
    obraExistente: null,
    jaImportado: false,
    count: 2,
    esquadriasPayload: [{ codigo: 'EA01', descricao: 'JANELA', referencia_tipologia: 'EA01', largura_mm: 1200, altura_mm: 1000, quantidade: 2 }],
  };

  const sandbox = {
    console,
    Math,
    Number,
    String,
    Array,
    Object,
    Set,
    Map,
    Boolean,
    Promise,
    Error,
    document: { createElement: (tag) => createFakeEl(tag), createTextNode: (t) => ({ textContent: t }) },
    crypto: { randomUUID: () => '11111111-1111-4111-8111-111111111111' },
    node: (id) => { if (!nodes.has(id)) nodes.set(id, createFakeEl(id)); return nodes.get(id); },
    escapeHTML: (v) => String(v ?? ''),
    currentCompany: { id: 'emp-001', nome: 'EW ESQUADRIAS' },
    session: { access_token: 'fake-token' },
    ensureSession: async () => {},
    isFullAdminUser: () => adminFlag,
    temPermissao: (k) => (k === 'obras.importar' ? canImportFlag : true),
    elements: [
      { id: 'esq-1', empresa_id: 'emp-001', obra_id: 'obra-1', codigo: 'EA01', descricao: 'JANELA', rotulo_tipologia_relatorio: 'EA01', largura_mm: 1200, altura_mm: 1000, quantidade: 2 },
    ],
    obrasComOrcamento: new Set(),
    apiGet: async (table) => {
      if (table === 'ew_niveis_orcamento_catalogo') {
        return [
          { nome: 'ALUMINIO', categoria_base: 'aluminio', ativo: true },
          { nome: 'FABRICACAO', categoria_base: 'fabricacao', ativo: true },
          { nome: 'INSTALACAO', categoria_base: 'instalacao', ativo: true },
        ];
      }
      if (table === 'ew_empresas_faturamento_catalogo') return [{ nome: 'EW ESQUADRIAS', ativo: true }];
      return [];
    },
    request: async (path, opts) => {
      rpcCalls.push({ path, body: opts?.body });
      return {
        ok: true,
        orcamento_gravado: true,
        valor_total: opts?.body?.p_orcamento?.valor_total,
        precificacao_gravada: Boolean(opts?.body?.p_precificacao),
        estoque_fisico_alterado: false,
      };
    },
    cemParsed: parsedWork,
    cemQuoteSomaAtualizar: () => {},
    cemQuoteValidar: () => {},
    cemQuoteFechar: () => {},
    cemQuoteAbrir: async () => {},
    cemQuoteConfirmar: async () => {},
    cemAtualizarBotao: () => { nodes.get('cemCommit').disabled = false; },
    cemImportarSelecionados: async () => { importExecCount += 1; },
    finLoad: async () => { finLoadCalls += 1; },
    globalThis: {},
  };
  sandbox.window = {
    confirm: (msg) => { confirmCalls.push(msg); return confirmAnswer; },
    ewPrecificacaoImportacao: {
      abrir: async (r, values, onConfirm) => {
        precificacaoCalls += 1;
        assert.equal(r?.modoCadastroPosterior, true, 'Cadastro posterior deve passar r.modoCadastroPosterior=true');
        assert.equal(r.esquadriasPayload[0].esquadria_id, 'esq-1', 'Esquadrias da obra devem levar esquadria_id para conciliação no servidor');
        await onConfirm({
          percentual_fabricacao_bp: 6000,
          fabricacao_centavos: 600000,
          instalacao_centavos: 400000,
          categorias: [{ id_local: 'c1', nome: 'PADRÃO', preco_base_m2_centavos: 100000, area_m2: 2.4, fabricacao_centavos: 600000, instalacao_centavos: 400000 }],
          itens: [{ esquadria_id: 'esq-1', codigo: 'EA01', descricao: 'JANELA', referencia_tipologia: 'EA01', largura_mm: 1200, altura_mm: 1000, quantidade: 2, area_m2: 2.4, categoria_id_local: 'c1', fabricacao_centavos: 600000, instalacao_centavos: 400000, definir_padrao_tipologia: false }],
        });
      },
    },
  };
  sandbox.globalThis = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(orcamentoNiveisJs, sandbox);

  // A) Clicar no botão inicial da obra nova abre o modal financeiro atual (com botão "Cadastrar depois" visível)
  await sandbox.cemImportarSelecionados();
  assert.equal(importExecCount, 0, 'Obra nova sem orçamento deve abrir modal financeiro antes de importar');
  assert.equal(nodes.get('cemQuoteOverlay').classList.contains('hidden'), false, 'Modal financeiro deve abrir');
  assert.equal(nodes.get('cemQuoteLater').classList.contains('hidden'), false, 'Botão "Cadastrar depois" deve estar visível na importação');

  // B) Cancelar confirmação de "Cadastrar depois" mantém o modal aberto e não marca orcamentoPendente
  confirmAnswer = false;
  await nodes.get('cemQuoteLater').trigger('click');
  assert.equal(parsedWork.orcamentoPendente, false, 'Cancelar confirmação não pode marcar orcamentoPendente');
  assert.equal(importExecCount, 0, 'Cancelar confirmação não deve importar a obra');

  // C) Confirmar "Cadastrar depois" marca orcamentoPendente=true, sem inventar valor, e executa a importação
  confirmAnswer = true;
  await nodes.get('cemQuoteLater').trigger('click');
  assert.equal(parsedWork.orcamentoPendente, true, 'Deve marcar orcamentoPendente=true');
  assert.equal(parsedWork.orcamentoDraft, null, 'Não deve criar orcamentoDraft fictício nem R$ 0,00');
  assert.equal(parsedWork.precificacaoDraft, null, 'Não deve criar precificacaoDraft fictícia');
  assert.equal(nodes.get('cemQuoteOverlay').classList.contains('hidden'), true, 'Modal financeiro deve fechar');
  assert.equal(importExecCount, 1, 'Importação operacional da obra deve prosseguir normalmente');

  // D) Cadastro posterior negado para usuário não ADM (não abre modal)
  adminFlag = false;
  await sandbox.window.ewOrcamentoPosterior.abrir({ id: 'obra-1', codigo: 'OBRA-SEM-ORC', nome: 'Obra Teste' });
  assert.equal(nodes.get('cemQuoteOverlay').classList.contains('hidden'), true, 'Não ADM não deve abrir cadastro posterior');
  adminFlag = true;

  // E) Cadastro posterior via módulo Financeiro reutiliza a mesma tela (#cemQuoteOverlay) e oculta "Cadastrar depois"
  await sandbox.window.ewOrcamentoPosterior.abrir({ id: 'obra-1', codigo: 'OBRA-SEM-ORC', nome: 'Obra Teste' });
  assert.equal(nodes.get('cemQuoteOverlay').classList.contains('hidden'), false, 'Cadastro posterior deve reutilizar #cemQuoteOverlay');
  assert.equal(nodes.get('cemQuoteLater').classList.contains('hidden'), true, 'Botão "Cadastrar depois" deve ficar oculto no cadastro posterior');

  // Simular preenchimento: R$ 10.000,00 total = R$ 6.000,00 fabricação + R$ 4.000,00 instalação
  nodes.get('cemQuoteTotal').value = '10.000,00';
  await nodes.get('cemQuoteTotal').trigger('input');
  await nodes.get('cemQuoteAddRow').trigger('click');
  const fakeRow = (idx, field, val) => ({
    target: {
      value: val,
      checked: true,
      dataset: { budgetField: field },
      setSelectionRange() {},
      closest: () => ({ dataset: { budgetIndex: String(idx) } }),
    },
  });
  await nodes.get('cemQuoteRows').trigger('change', fakeRow(0, 'nivel', 'FABRICACAO'));
  await nodes.get('cemQuoteRows').trigger('change', fakeRow(0, 'empresa', 'EW ESQUADRIAS'));
  await nodes.get('cemQuoteRows').trigger('change', fakeRow(0, 'faturar', 'on'));
  await nodes.get('cemQuoteRows').trigger('input', fakeRow(0, 'valor', '6.000,00'));
  await nodes.get('cemQuoteRows').trigger('change', fakeRow(1, 'nivel', 'INSTALACAO'));
  await nodes.get('cemQuoteRows').trigger('change', fakeRow(1, 'empresa', 'EW ESQUADRIAS'));
  await nodes.get('cemQuoteRows').trigger('change', fakeRow(1, 'faturar', 'on'));
  await nodes.get('cemQuoteRows').trigger('input', fakeRow(1, 'valor', '4.000,00'));

  await nodes.get('cemQuoteForm').trigger('submit');
  assert.equal(nodes.get('cemQuoteError').textContent, '', 'Não deve haver erro de validação ao enviar orçamento posterior');
  assert.equal(precificacaoCalls, 1, 'Com fabricação/instalação, cadastro posterior deve abrir a etapa de precificação');
  assert.equal(rpcCalls.length, 1, 'Deve invocar ew_cadastrar_orcamento_obra_posterior exatamente uma vez');
  assert.equal(rpcCalls[0].path, '/rest/v1/rpc/ew_cadastrar_orcamento_obra_posterior');
  assert.equal(rpcCalls[0].body.p_obra_id, 'obra-1');
  assert.equal(rpcCalls[0].body.p_orcamento.valor_total, 10000);
  assert.equal(rpcCalls[0].body.p_precificacao.itens[0].esquadria_id, 'esq-1');
  assert.equal(finLoadCalls, 1, 'finLoad deve recarregar o módulo Financeiro da obra após cadastro posterior');
  assert.equal(sandbox.obrasComOrcamento.has('obra-1'), true, 'Cache obrasComOrcamento deve ser atualizado após cadastro posterior');

  // F) Cadastro posterior somente com alumínio (sem fabricação/instalação): pula precificação e envia p_precificacao=null
  await sandbox.window.ewOrcamentoPosterior.abrir({ id: 'obra-2', codigo: 'OBRA-SO-ALU', nome: 'Obra Só Alumínio' });
  nodes.get('cemQuoteTotal').value = '5.000,00';
  await nodes.get('cemQuoteTotal').trigger('input');
  await nodes.get('cemQuoteRows').trigger('change', fakeRow(0, 'nivel', 'ALUMINIO'));
  await nodes.get('cemQuoteRows').trigger('change', fakeRow(0, 'empresa', 'EW ESQUADRIAS'));
  await nodes.get('cemQuoteRows').trigger('input', fakeRow(0, 'valor', '5.000,00'));
  await nodes.get('cemQuoteForm').trigger('submit');
  assert.equal(precificacaoCalls, 1, 'Sem fabricação/instalação, não deve exigir precificação por m²');
  assert.equal(rpcCalls.length, 2);
  assert.equal(rpcCalls[1].body.p_obra_id, 'obra-2');
  assert.equal(rpcCalls[1].body.p_precificacao, null);
}

await runOrcamentoNiveisScenario();

// 5. Simulação de indicadores financeiros sem orçamento: nenhum R$ 0,00 enganoso nem margem fictícia
{
  const calc = new Function(
    'const cents = Number;' +
    financeiroEmpJs.slice(financeiroEmpJs.indexOf('function resultadoObra('), financeiroEmpJs.indexOf('function renderRentabilidadeObra(')) +
    financeiroEmpJs.slice(financeiroEmpJs.indexOf('function conclusaoObra('), financeiroEmpJs.indexOf('function renderConclusaoObras(')) +
    '; return conclusaoObra;'
  )();
  const semOrc = calc({
    receita_fabricacao: 0,
    receita_instalacao: 0,
    material: 150000,
    industrial: 0,
    custo_instalacao: 0,
    despesas: 0,
    pendencias: 0,
    limite_fab: null,
    limite_inst: null,
    faturado_fab: 0,
    faturado_inst: 0,
    previsao: { data_base: '2026-12-30', conclusao: '2027-02-28', material: 0, industrial: 0, instalacao: 0, despesas: 0 },
  }, '2026-12-30');
  assert.equal(semOrc.limite, null, 'Limite contratual deve ser null (nunca 0) quando orçamento não foi informado');
  assert.equal(semOrc.saldo, null, 'Saldo a faturar deve ser null quando orçamento não foi informado');
  assert.equal(semOrc.resultado, null, 'Resultado projetado deve ser null para não gerar prejuízo/lucro enganoso');
  assert.equal(semOrc.margem, null, 'Margem projetada deve ser null quando orçamento não foi informado');
  assert.ok(
    financeiroEmpJs.includes("d.limite==null?'Orçamento não informado':fmt(d.limite)"),
    'Projeção até a conclusão deve rotular explicitamente "Orçamento não informado"'
  );
}

// 6. Simulação de finRenderResumo (base em app.html + override em recebimento-manual.js) com orcamento=null
{
  const baseStart = appHtml.indexOf('function finRenderResumo(){');
  const baseEnd = appHtml.indexOf('function finRenderClassificacaoFiscal(', baseStart);
  const baseFnCode = appHtml.slice(baseStart, baseEnd);
  assert.ok(
    baseFnCode.includes('temOrc=Boolean(o)') &&
    baseFnCode.includes("'Orçamento não informado'") &&
    baseFnCode.includes('finRegisterBudgetBtn') &&
    baseFnCode.includes('const avisoLimite=temOrc&&tipo===\'custo\'&&!custoPendente&&!pendente?avisoTetoDaObra(resto,total):\'\';'),
    'Resumo financeiro sem orçamento deve exibir "Orçamento não informado", jamais disparar "Teto ultrapassado" e oferecer cadastro posterior'
  );
  assert.ok(
    recebimentoManualJs.includes('if(!state.orcamento||!levels.length){'),
    'Override de recebimento-manual.js deve proteger-se contra state.orcamento === null'
  );
}

// 7. Contratos SQL da migração v46.30.18 e do rollback
for (const rpc of [
  'ew_receber_materiais_almox',
  'ew_insumos_receber',
  'ew_receber_despesa_com_itens_almox',
  'ew_submeter_nfe_almox',
  'ew_registrar_despesa_financeira',
  'ew_cadastrar_orcamento_obra_posterior',
]) {
  assert.ok(sqlMigration.includes(`CREATE OR REPLACE FUNCTION public.${rpc}(`), `Migração deve definir ${rpc}`);
}
assert.ok(
  sqlRollback.includes('DROP FUNCTION IF EXISTS public.ew_cadastrar_orcamento_obra_posterior(') &&
  sqlRollback.includes('CREATE OR REPLACE FUNCTION public.ew_receber_materiais_almox(') &&
  sqlRollback.includes('CREATE OR REPLACE FUNCTION public.ew_insumos_receber(') &&
  sqlRollback.includes('CREATE OR REPLACE FUNCTION public.ew_receber_despesa_com_itens_almox(') &&
  sqlRollback.includes('CREATE OR REPLACE FUNCTION public.ew_submeter_nfe_almox(') &&
  sqlRollback.includes('CREATE OR REPLACE FUNCTION public.ew_registrar_despesa_financeira('),
  'Rollback deve remover ew_cadastrar_orcamento_obra_posterior e restaurar as 5 RPCs anteriores sem apagar dados'
);
assert.ok(
  !sqlMigration.includes('TRUNCATE') && !sqlMigration.includes('DELETE FROM') && !sqlRollback.includes('DELETE FROM'),
  'Migração e rollback não devem apagar registros'
);

console.log('OK v46.30.18: "Cadastrar depois", cadastro posterior, recebimentos liberados, indicadores sem R$ 0,00 fictício e contratos SQL validados.');
