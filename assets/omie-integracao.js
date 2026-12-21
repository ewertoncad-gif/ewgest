/* EWGEST — Integração OMIE por obra via planilhas oficiais (.xlsx).
   POLÍTICA ESTRITA DE PRIVACIDADE (PR #238):
   - Zero credenciais OMIE no frontend.
   - Zero persistência de dados sensíveis (CNPJ/CPF, endereço, telefone, e-mail, conta corrente,
     modelos XLSX ou cadastros de clientes/fornecedores) no Supabase, localStorage, sessionStorage ou IndexedDB.
   - Todos os dados sensíveis e modelos oficiais (incluindo Omie_Ordens_Servico_v1_3_2.xlsx) ficam
     exclusivamente em memória volátil da sessão atual, via preenchimento manual na exportação ou
     importação da Planilha Complementar Simplificada (.xlsx). */
(() => {
  'use strict';

  const el = id => document.getElementById(id);
  const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const money = v => Number(v || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

  let corePromise = null;
  const loadCore = () => {
    if (!corePromise) corePromise = import('/assets/omie-xlsx.mjs?v=20261221d');
    return corePromise;
  };

  function temFlagOmie(chave, fallbackFn) {
    if (typeof currentAccessFlags === 'object' && currentAccessFlags && Object.prototype.hasOwnProperty.call(currentAccessFlags, chave)) {
      return temPermissao(chave);
    }
    return fallbackFn();
  }

  const podeConsultar = () => temFlagOmie('omie.consultar', () => temPermissao('financeiro.consultar'));
  const podeConfigurar = () => temFlagOmie('omie.configurar', () => temPermissao('financeiro.consultar') && (temPermissao('cadastros.editar') || temPermissao('financeiro.faturar')));
  const podeExportar = () => temFlagOmie('omie.exportar', () => temPermissao('financeiro.consultar') && (temPermissao('financeiro.faturar') || temPermissao('relatorios.financeiros')));

  // Armazenamento EXCLUSIVAMENTE em memória volátil da sessão atual (descartado ao recarregar/sair).
  // NUNCA utiliza localStorage, sessionStorage ou IndexedDB.
  const memTemplates = new Map();
  const memSessaoEmpresa = new Map(); // companyId -> { obras: { [obraId]: {...} }, fornecedores: { [key]: {...} }, itensOsManuais: { [obraId]: [] } }

  function getMemEmpresa(companyId) {
    if (!memSessaoEmpresa.has(companyId)) {
      memSessaoEmpresa.set(companyId, { obras: {}, fornecedores: {}, itensOsManuais: {} });
    }
    return memSessaoEmpresa.get(companyId);
  }

  function saveTemplateMem(companyId, tipoId, record) {
    memTemplates.set(`${companyId}:${tipoId}`, record);
  }
  function loadTemplateMem(companyId, tipoId) {
    return memTemplates.get(`${companyId}:${tipoId}`) || null;
  }
  function deleteTemplateMem(companyId, tipoId) {
    memTemplates.delete(`${companyId}:${tipoId}`);
  }

  const state = {
    companyId: null,
    obraId: '',
    tipoId: 'ordem_servico',
    tab: 'geracao',
    backendDisponivel: false,
    carregando: false,
    core: null,
    configEmpresa: {},
    obraDados: {},
    fornecedoresDados: [],
    itensOsManuais: [],
    equivalencias: [],
    exportacoes: [],
    obraData: null,
    templateAtual: null,
    diagnostico: null,
    linhasPrevias: [],
    seq: 0,
  };

  function obrasDisponiveis() {
    const compId = currentCompany?.id;
    return (Array.isArray(works) ? works : [])
      .filter(w => (!compId || !w.empresa_id || w.empresa_id === compId) && !w.cadastro_manual)
      .sort((a, b) => String(a.nome || '').localeCompare(String(b.nome || ''), 'pt-BR'));
  }

  async function carregarConfigTecnica(companyId, obraId) {
    // Carrega apenas parâmetros técnicos NÃO sensíveis e equivalências do Supabase (se RPC existir).
    try {
      await ensureSession();
      const res = await request('/rest/v1/rpc/ew_omie_consultar', {
        method: 'POST',
        token: session.access_token,
        body: { p_empresa_id: companyId, p_obra_id: obraId || null },
      });
      state.backendDisponivel = true;
      const cfg = { ...(res?.config_empresa || {}) };
      delete cfg.conta_corrente_padrao; // Garantia defensiva: nunca persistida
      state.configEmpresa = cfg;
      state.equivalencias = Array.isArray(res?.equivalencias) ? res.equivalencias : [];
      state.exportacoes = Array.isArray(res?.exportacoes) ? res.exportacoes : [];
    } catch {
      state.backendDisponivel = false;
      state.exportacoes = [];
    }

    // Dados sensíveis da sessão vêm exclusivamente da memória volátil (ou vazios ao iniciar)
    const mem = getMemEmpresa(companyId);
    state.obraDados = obraId ? { ...(mem.obras[obraId] || {}) } : {};
    state.itensOsManuais = obraId ? [...(mem.itensOsManuais[obraId] || [])] : [];
    state.fornecedoresDados = Object.values(mem.fornecedores || {});
  }

  async function carregarDadosObra(companyId, obraId) {
    const eqEmp = `eq.${companyId}`;
    const eqObra = `eq.${obraId}`;
    const safeGet = async (table, params) => {
      try {
        const res = await apiGet(table, params);
        return Array.isArray(res) ? res : [];
      } catch {
        return [];
      }
    };

    const [esquadrias, faturamentos, despesas, romaneios, fornecedores, locais, revisoes] = await Promise.all([
      safeGet('esquadrias', { select: 'id,codigo,descricao,localizacao,largura_mm,altura_mm,quantidade,qtd_liberada,qtd_fabricada', empresa_id: eqEmp, obra_id: eqObra, limit: '2000' }),
      safeGet('ew_obra_faturamentos', { select: '*', empresa_id: eqEmp, obra_id: eqObra, order: 'criado_em.desc', limit: '1000' }),
      safeGet('ew_obra_despesas', { select: '*', empresa_id: eqEmp, obra_id: eqObra, order: 'criado_em.desc', limit: '1000' }),
      safeGet('romaneios', { select: 'id,obra_id,numero,data_saida,motorista,placa,observacoes,criado_em,status', empresa_id: eqEmp, obra_id: eqObra, order: 'criado_em.desc', limit: '500' }),
      safeGet('ew_fornecedores', { select: 'id,nome,ativo', empresa_id: eqEmp, order: 'nome.asc', limit: '1000' }),
      safeGet('ew_locais_fisicos', { select: 'nome,ativo', empresa_id: eqEmp, order: 'nome.asc', limit: '300' }),
      safeGet('ew_precificacao_revisoes', { select: 'id,versao,aprovado_em', empresa_id: eqEmp, obra_id: eqObra, order: 'versao.desc', limit: '1' }),
    ]);

    const fatIds = faturamentos.map(f => f.id).filter(Boolean);
    const romIds = romaneios.map(r => r.id).filter(Boolean);
    const revId = revisoes[0]?.id || null;

    const [faturamentoItens, romaneioItens, precificacaoItens] = await Promise.all([
      fatIds.length ? safeGet('ew_obra_faturamentos_itens', { select: 'faturamento_id,esquadria_id,quantidade,valor_total,area_m2', empresa_id: eqEmp, faturamento_id: `in.(${fatIds.join(',')})`, limit: '5000' }) : [],
      romIds.length ? safeGet('romaneios_itens', { select: 'romaneio_id,esquadria_id,codigo,descricao,localizacao,fabrica,unidade,quantidade', romaneio_id: `in.(${romIds.join(',')})`, limit: '5000' }) : [],
      revId ? safeGet('ew_precificacao_revisoes_itens', { select: 'esquadria_id,categoria_nome_snapshot,quantidade,area_m2,fabricacao_centavos,instalacao_centavos', empresa_id: eqEmp, obra_id: eqObra, revisao_id: `eq.${revId}`, limit: '3000' }) : [],
    ]);

    return {
      esquadrias,
      faturamentos,
      faturamentoItens,
      despesas,
      romaneios,
      romaneioItens,
      fornecedores,
      locais,
      precificacaoItens,
    };
  }

  function contextoAtual() {
    const obra = obrasDisponiveis().find(w => w.id === state.obraId) || {};
    const d = state.obraData || {};
    // Reconcilia fornecedores em memória por id ou nome normalizado
    const core = state.core;
    const fornComMem = (d.fornecedores || []).map(f => {
      const fd = (state.fornecedoresDados || []).find(
        x => (x.fornecedor_id && x.fornecedor_id === f.id)
          || (core && x.fornecedor_nome && core.normalizarTexto(x.fornecedor_nome) === core.normalizarTexto(f.nome))
      );
      return fd ? { ...fd, fornecedor_id: f.id } : null;
    }).filter(Boolean);
    return {
      obra,
      configEmpresa: state.configEmpresa || {},
      obraDados: state.obraDados || {},
      fornecedoresDados: fornComMem,
      itensOsManuais: state.itensOsManuais || [],
      equivalencias: state.equivalencias || [],
      esquadrias: d.esquadrias || [],
      precificacaoItens: d.precificacaoItens || [],
      faturamentos: d.faturamentos || [],
      faturamentoItens: d.faturamentoItens || [],
      despesas: d.despesas || [],
      romaneios: d.romaneios || [],
      romaneioItens: d.romaneioItens || [],
      fornecedores: d.fornecedores || [],
    };
  }

  function recalcularAnalise() {
    if (!state.core || !state.obraId || !state.obraData) {
      state.diagnostico = null;
      state.linhasPrevias = [];
      return;
    }
    const ctx = contextoAtual();
    state.diagnostico = state.core.analisarProntidaoObra(ctx);
    state.linhasPrevias = state.core.montarLinhasOmie(state.tipoId, ctx);
  }

  function setFeedback(msg, isError = false) {
    const box = el('omieFeedback');
    if (!box) return;
    box.textContent = msg || '';
    box.className = 'feedback ' + (msg ? (isError ? 'err' : 'ok') : '');
  }

  function baixarBlob(blob, nomeArquivo) {
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = nomeArquivo;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1500);
  }

  function atualizarDadosSessaoEmMemoria(patchObraDados) {
    if (!state.companyId || !state.obraId) return;
    const mem = getMemEmpresa(state.companyId);
    const merged = { ...(mem.obras[state.obraId] || {}), ...patchObraDados };
    mem.obras[state.obraId] = merged;
    state.obraDados = { ...merged };
    recalcularAnalise();
  }

  function descartarDadosSensiveisMemoria({ limparTodasEmpresas = false } = {}) {
    if (limparTodasEmpresas) {
      memSessaoEmpresa.clear();
      memTemplates.clear();
    } else if (state.companyId) {
      memSessaoEmpresa.delete(state.companyId);
      for (const key of [...memTemplates.keys()]) {
        if (key.startsWith(`${state.companyId}:`)) memTemplates.delete(key);
      }
    }
    state.obraDados = {};
    state.fornecedoresDados = [];
    state.itensOsManuais = [];
    state.templateAtual = null;
    recalcularAnalise();
  }

  function limparDadosSensiveisMemoria() {
    descartarDadosSensiveisMemoria();
    render();
    setFeedback('Todos os dados sensíveis e modelos carregados foram apagados da memória desta sessão.');
  }

  function render() {
    const root = el('omieContent');
    if (!root) return;

    if (!currentCompany?.id) {
      root.innerHTML = '<div class="panel"><p class="muted">Selecione uma empresa para acessar a Integração OMIE.</p></div>';
      return;
    }
    if (!podeConsultar()) {
      root.innerHTML = '<div class="panel"><p class="feedback err">Seu nível de acesso não possui permissão para consultar o módulo Integração OMIE.</p></div>';
      return;
    }

    const obras = obrasDisponiveis();
    const obraAtual = obras.find(w => w.id === state.obraId) || null;
    const tipos = state.core ? Object.values(state.core.OMIE_TIPOS) : [];
    const tipoDef = state.core?.OMIE_TIPOS?.[state.tipoId] || null;
    const diag = state.diagnostico;
    const resumo = diag?.resumo || {};
    const prontoTipo = diag?.prontoPorTipo?.[state.tipoId] || { pronto: false, bloqueios: 0 };

    const kpisHtml = obraAtual && diag ? `
      <div class="omieKpis">
        <div class="omieKpi">
          <span>Linhas prontas (${esc(tipoDef?.titulo?.split('(')[0]?.trim() || state.tipoId)})</span>
          <strong>${state.linhasPrevias.length}</strong>
        </div>
        <div class="omieKpi ${prontoTipo.bloqueios ? 'warn' : 'ok'}">
          <span>Pendências críticas p/ este modelo</span>
          <strong>${prontoTipo.bloqueios}</strong>
        </div>
        <div class="omieKpi">
          <span>Faturamentos / Despesas / Romaneios</span>
          <strong>${resumo.faturamentosAtivos || 0} / ${resumo.despesasAtivas || 0} / ${resumo.romaneiosAtivos || 0}</strong>
        </div>
        <div class="omieKpi">
          <span>Privacidade dos dados sensíveis</span>
          <strong>Somente memória</strong>
        </div>
      </div>
    ` : '';

    let tabBody = '';
    if (!obraAtual) {
      tabBody = '<div class="panel"><p class="muted">Selecione uma obra ativa acima para gerar planilhas oficiais OMIE (incluindo Omie_Ordens_Servico_v1_3_2.xlsx) e preencher ou importar os dados complementares em memória.</p></div>';
    } else if (state.carregando) {
      tabBody = '<div class="panel"><p class="muted">Carregando dados técnicos da obra selecionada…</p></div>';
    } else if (state.tab === 'geracao') {
      tabBody = renderTabGeracao(obraAtual, tipoDef, prontoTipo);
    } else if (state.tab === 'cadastros') {
      tabBody = renderTabCadastros(obraAtual);
    } else if (state.tab === 'equivalencias') {
      tabBody = renderTabEquivalencias();
    } else {
      tabBody = renderTabDiagnostico(diag);
    }

    root.innerHTML = `
      <div class="panel">
        <div class="omiePrivacyBanner">
          <strong>Proteção de dados sensíveis:</strong> CNPJ/CPF, razão social, endereço, e-mail, telefone, conta corrente e modelos .xlsx
          <strong>nunca são salvos</strong> no Supabase, localStorage, sessionStorage ou IndexedDB. Preencha manualmente na exportação ou importe a Planilha Complementar Simplificada apenas na memória desta sessão.
        </div>
        <div class="omieHeaderBar">
          <div>
            <label for="omieObraSelect">Obra (filtrada na empresa ${esc(currentCompany.nome || '')})</label>
            <select id="omieObraSelect">
              <option value="">— Selecione uma obra —</option>
              ${obras.map(w => `<option value="${esc(w.id)}" ${w.id === state.obraId ? 'selected' : ''}>${esc(w.codigo ? `${w.codigo} · ${w.nome}` : w.nome)}${w.cliente ? ` (${esc(w.cliente)})` : ''}</option>`).join('')}
            </select>
          </div>
          <div>
            <label for="omieTipoSelect">Modelo oficial OMIE</label>
            <select id="omieTipoSelect">
              ${tipos.map(t => `<option value="${esc(t.id)}" ${t.id === state.tipoId ? 'selected' : ''}>${esc(t.titulo)}</option>`).join('')}
            </select>
          </div>
        </div>
        ${kpisHtml}
        <div class="omieTabs" role="tablist">
          <button type="button" class="${state.tab === 'geracao' ? 'active' : ''}" data-omie-tab="geracao">1. Exportação e planilha complementar</button>
          <button type="button" class="${state.tab === 'cadastros' ? 'active' : ''}" data-omie-tab="cadastros">2. Dados da sessão (somente memória)</button>
          <button type="button" class="${state.tab === 'equivalencias' ? 'active' : ''}" data-omie-tab="equivalencias">3. Equivalências técnicas</button>
          <button type="button" class="${state.tab === 'diagnostico' ? 'active' : ''}" data-omie-tab="diagnostico">4. Diagnóstico (${diag?.pendencias?.length || 0})</button>
        </div>
        <p id="omieFeedback" class="feedback" role="status" aria-live="polite"></p>
      </div>
      ${tabBody}
    `;

    el('omieObraSelect')?.addEventListener('change', e => {
      state.obraId = e.target.value;
      void carregarObraSelecionada();
    });
    el('omieTipoSelect')?.addEventListener('change', e => {
      state.tipoId = e.target.value;
      state.templateAtual = state.companyId ? loadTemplateMem(state.companyId, state.tipoId) : null;
      recalcularAnalise();
      render();
    });
    root.querySelectorAll('[data-omie-tab]').forEach(btn => {
      btn.addEventListener('click', () => {
        state.tab = btn.getAttribute('data-omie-tab');
        render();
      });
    });

    bindTabEvents();
  }

  function renderTabGeracao(obraAtual, tipoDef, prontoTipo) {
    const tpl = state.templateAtual;
    const podeExp = podeExportar();
    const isOs = state.tipoId === 'ordem_servico';
    const modeloNomeEsperado = tipoDef?.modeloOficial || 'planilha modelo oficial baixada do OMIE (.xlsx)';
    const od = state.obraDados || {};
    const cfg = state.configEmpresa || {};
    const colunasPreview = (tipoDef?.campos || []).slice(0, 7);

    const previewHtml = state.linhasPrevias.length
      ? `
        <div class="omiePreviewWrap">
          <table class="omieTable">
            <thead>
              <tr>${colunasPreview.map(c => `<th>${esc(c.label)}</th>`).join('')}</tr>
            </thead>
            <tbody>
              ${state.linhasPrevias.slice(0, 15).map(r => `<tr>${colunasPreview.map(c => `<td>${esc(r[c.key] ?? '')}</td>`).join('')}</tr>`).join('')}
            </tbody>
          </table>
        </div>
        ${state.linhasPrevias.length > 15 ? `<p class="hint">Exibindo 15 de ${state.linhasPrevias.length} linha(s) que serão gravadas no arquivo.</p>` : ''}
      `
      : '<p class="muted">Nenhuma linha pronta para este modelo. Preencha os dados manuais abaixo ou importe a Planilha Complementar Simplificada (.xlsx).</p>';

    const camposOsExtras = isOs ? `
      <div>
        <label>Tributação do Serviço *</label>
        <input name="os_tributacao_servico" value="${esc(od.os_tributacao_servico || cfg.tributacao_servico_padrao || 'Exigível')}" placeholder="Exigível">
      </div>
      <div>
        <label>Código Serviço Municipal *</label>
        <input name="os_codigo_servico_municipal" value="${esc(od.os_codigo_servico_municipal || cfg.codigo_servico_municipal_padrao || '')}" placeholder="Validar com contador">
      </div>
      <div>
        <label>Código Serviço LC116 *</label>
        <input name="os_codigo_servico_lc116" value="${esc(od.os_codigo_servico_lc116 || cfg.codigo_servico_lc116_padrao || '')}" placeholder="Ex.: 07.02">
      </div>
      <div>
        <label>Condição de pagamento (OS)</label>
        <input name="omie_parcelas_descricao" value="${esc(od.omie_parcelas_descricao || 'À Vista')}" placeholder="À Vista ou 2 Parcelas">
      </div>
      <div>
        <label>Etapa da OS (Coluna BF)</label>
        <input name="os_etapa" value="${esc(od.os_etapa || '10')}" placeholder="10 (inicial — sem faturar)">
      </div>
      <div>
        <label>Descrição do Serviço (manual opcional)</label>
        <input name="os_descricao_servico" value="${esc(od.os_descricao_servico || '')}" placeholder="Instalação de esquadrias de alumínio">
      </div>
      <div>
        <label>Qtd. serviço (se sem faturamento)</label>
        <input type="number" step="0.01" min="0" name="os_quantidade" value="${esc(od.os_quantidade || '')}" placeholder="1">
      </div>
      <div>
        <label>Valor unitário R$ (se sem faturamento)</label>
        <input type="number" step="0.01" min="0" name="os_valor_unitario" value="${esc(od.os_valor_unitario || '')}" placeholder="0.00">
      </div>
    ` : '';

    return `
      <div class="panel">
        <h3>1. Dados complementares para exportação (somente em memória)</h3>
        <p class="hint">
          Preencha os campos sensíveis diretamente abaixo <strong>ou</strong> baixe a <strong>Planilha Complementar Simplificada (.xlsx)</strong>,
          preencha no seu computador e reimporte aqui em memória. Nada é gravado no banco nem no navegador.
        </p>
        <div class="omieActions">
          <button type="button" class="btn secondary" id="omieBtnBaixarComplementar">Baixar planilha complementar simplificada (.xlsx)</button>
          <label class="btn secondary" style="cursor:pointer;display:inline-flex;align-items:center;gap:6px">
            Importar planilha complementar (.xlsx)
            <input type="file" id="omieComplementarInput" accept=".xlsx" style="display:none">
          </label>
          <button type="button" class="btn secondary" id="omieBtnLimparMemoria">Limpar dados sensíveis da memória</button>
        </div>
        <form id="omieExportManualForm" style="margin-top:12px">
          <div class="omieGrid2">
            <div>
              <label>CNPJ / CPF do Cliente (somente memória) *</label>
              <input name="cliente_cnpj_cpf" value="${esc(od.cliente_cnpj_cpf || '')}" placeholder="00.000.000/0001-00">
            </div>
            <div>
              <label>Razão Social / Nome do Cliente</label>
              <input name="cliente_razao_social" value="${esc(od.cliente_razao_social || obraAtual.cliente || '')}">
            </div>
            <div>
              <label>Conta Corrente OMIE (somente memória) *</label>
              <input name="omie_conta_corrente" value="${esc(od.omie_conta_corrente || '')}" placeholder="Ex.: Caixinha ou Banco Itaú">
            </div>
            <div>
              <label>${isOs ? 'Categoria de Serviço OMIE *' : 'Categoria OMIE *'}</label>
              <input name="${isOs ? 'omie_categoria_servico' : 'omie_categoria_venda'}" value="${esc(isOs ? (od.omie_categoria_servico || cfg.categoria_servico_padrao || '') : (od.omie_categoria_venda || cfg.categoria_venda_padrao || ''))}" placeholder="${isOs ? 'Clientes - Serviços Prestados' : 'Venda de Esquadrias'}">
            </div>
            <div>
              <label>Projeto OMIE</label>
              <input name="omie_projeto_nome" value="${esc(od.omie_projeto_nome || `${obraAtual.codigo ? obraAtual.codigo + ' - ' : ''}${obraAtual.nome || ''}`)}" maxlength="80">
            </div>
            <div>
              <label>Departamento / Vendedor</label>
              <input name="omie_departamento" value="${esc(od.omie_departamento || '')}" placeholder="Opcional">
            </div>
            ${camposOsExtras}
          </div>
          <div class="omieActions">
            <button type="submit" class="btn secondary">Aplicar preenchimento manual na sessão (em memória)</button>
          </div>
        </form>
      </div>

      <div class="panel">
        <h3>2. Modelo oficial do OMIE (.xlsx) — ${esc(tipoDef?.titulo || '')}</h3>
        <p class="hint">
          Carregue o arquivo original <strong>${esc(modeloNomeEsperado)}</strong> baixado do OMIE (protegido por senha).
          O EWGEST injeta os dados preservando 100% da estrutura original (abas ocultas, proteção, estilos e ordem das colunas)
          e mantém o modelo apenas na memória desta sessão.
        </p>
        <div class="omieUploadBox">
          ${tpl ? `
            <div>
              <span class="omieBadge ok">Modelo oficial em memória</span>
              <strong>${esc(tpl.fileName)}</strong>
              <p class="hint">Aba: <code>${esc(tpl.info.aba)}</code> · Cabeçalho linha ${tpl.info.linhaCabecalho} · ${Object.keys(tpl.info.mapaCampos || {}).length} coluna(s) reconhecida(s) · Proteção preservada: ${tpl.info.temProtecao ? 'Sim' : 'Não'} · Abas ocultas preservadas: ${tpl.info.temAbasOcultas ? 'Sim' : 'Não'}</p>
            </div>
          ` : `
            <div>
              <span class="omieBadge warn">Nenhum modelo oficial carregado nesta sessão</span>
              <p class="hint">Envie o arquivo original <strong>${esc(modeloNomeEsperado)}</strong> baixado no OMIE. Arquivos com macros (.xlsm/VBA) são bloqueados.</p>
            </div>
          `}
          <div class="omieActions" style="margin-top:8px">
            <input type="file" id="omieTemplateInput" accept=".xlsx">
            ${tpl ? '<button type="button" class="btn secondary" id="omieRemoveTemplateBtn">Remover modelo da memória</button>' : ''}
          </div>
        </div>

        <div class="omieActions">
          <button type="button" class="btn primary" id="omieBtnGerarOficial" ${(!podeExp || !tpl || !state.linhasPrevias.length) ? 'disabled' : ''}>
            Gerar planilha pronta para importar no OMIE
          </button>
          <button type="button" class="btn secondary" id="omieBtnGerarConferencia" ${!podeExp ? 'disabled' : ''}>
            Baixar planilha de conferência (.xlsx)
          </button>
        </div>
        ${prontoTipo.bloqueios ? `<p class="hint">Há ${prontoTipo.bloqueios} pendência(s) crítica(s) para este modelo. Preencha acima ou importe a Planilha Complementar Simplificada para evitar recusa no OMIE.</p>` : ''}
      </div>

      <div class="panel">
        <h3>3. Prévia das linhas (${state.linhasPrevias.length}) — Obra ${esc(obraAtual.nome || '')}</h3>
        ${previewHtml}
      </div>
    `;
  }

  function renderTabCadastros(obraAtual) {
    const od = state.obraDados || {};
    const forns = state.obraData?.fornecedores || [];
    const despesasAtivas = (state.obraData?.despesas || []).filter(d => !['cancelada', 'estornada'].includes(String(d.status || '').toLowerCase()));
    const usados = new Set(despesasAtivas.map(d => state.core.normalizarTexto(d.fornecedor)));
    const fornsFiltrados = forns.filter(f => usados.has(state.core.normalizarTexto(f.nome)));
    const listaForns = fornsFiltrados.length ? fornsFiltrados : forns.slice(0, 20);

    return `
      <div class="panel">
        <h3>Dados do cliente da obra (somente memória da sessão)</h3>
        <p class="hint">Estes campos ficam apenas na memória volátil do navegador durante esta sessão e <strong>não são gravados</strong> no Supabase, localStorage, sessionStorage ou IndexedDB.</p>
        <form id="omieObraDadosForm">
          <div class="omieGrid2">
            <div><label>CNPJ / CPF *</label><input name="cliente_cnpj_cpf" value="${esc(od.cliente_cnpj_cpf || '')}" placeholder="00.000.000/0001-00"></div>
            <div><label>Razão Social / Nome Completo *</label><input name="cliente_razao_social" value="${esc(od.cliente_razao_social || obraAtual.cliente || '')}"></div>
            <div><label>Nome Fantasia</label><input name="cliente_nome_fantasia" value="${esc(od.cliente_nome_fantasia || '')}"></div>
            <div><label>Inscrição Estadual</label><input name="cliente_ie" value="${esc(od.cliente_ie || '')}"></div>
            <div><label>E-mail</label><input type="email" name="cliente_email" value="${esc(od.cliente_email || '')}"></div>
            <div><label>Telefone</label><input name="cliente_telefone" value="${esc(od.cliente_telefone || '')}"></div>
            <div><label>CEP</label><input name="cliente_cep" value="${esc(od.cliente_cep || '')}"></div>
            <div><label>Endereço</label><input name="cliente_endereco" value="${esc(od.cliente_endereco || '')}"></div>
            <div><label>Número</label><input name="cliente_numero" value="${esc(od.cliente_numero || '')}"></div>
            <div><label>Bairro</label><input name="cliente_bairro" value="${esc(od.cliente_bairro || '')}"></div>
            <div><label>Cidade</label><input name="cliente_cidade" value="${esc(od.cliente_cidade || '')}"></div>
            <div><label>UF</label><input name="cliente_uf" maxlength="2" value="${esc(od.cliente_uf || '')}"></div>
            <div><label>Conta Corrente OMIE</label><input name="omie_conta_corrente" value="${esc(od.omie_conta_corrente || '')}"></div>
            <div><label>Vendedor OMIE</label><input name="omie_vendedor" value="${esc(od.omie_vendedor || '')}"></div>
          </div>
          <div class="omieActions">
            <button type="submit" class="btn primary">Aplicar na sessão atual (somente memória)</button>
          </div>
        </form>
      </div>

      <div class="panel">
        <h3>Fornecedores da obra (somente memória da sessão)</h3>
        <p class="hint">Você também pode preencher em lote baixando e reimportando a Planilha Complementar Simplificada (.xlsx) na aba 1.</p>
        ${listaForns.length ? `
          <form id="omieFornecedoresForm">
            <div class="omiePreviewWrap">
              <table class="omieTable">
                <thead>
                  <tr><th>Fornecedor EWGEST</th><th>CNPJ / CPF</th><th>Razão Social OMIE</th><th>Categoria despesa OMIE</th></tr>
                </thead>
                <tbody>
                  ${listaForns.map(f => {
                    const fd = (state.fornecedoresDados || []).find(
                      x => x.fornecedor_id === f.id
                        || (x.fornecedor_nome && state.core.normalizarTexto(x.fornecedor_nome) === state.core.normalizarTexto(f.nome))
                    ) || {};
                    return `<tr data-forn-id="${esc(f.id)}" data-forn-nome="${esc(f.nome)}">
                      <td><strong>${esc(f.nome)}</strong></td>
                      <td><input data-field="cnpj_cpf" value="${esc(fd.cnpj_cpf || '')}" placeholder="00.000.000/0001-00"></td>
                      <td><input data-field="razao_social" value="${esc(fd.razao_social || f.nome)}"></td>
                      <td><input data-field="omie_categoria_padrao" value="${esc(fd.omie_categoria_padrao || '')}" placeholder="Ex.: Compra de Alumínio"></td>
                    </tr>`;
                  }).join('')}
                </tbody>
              </table>
            </div>
            <div class="omieActions">
              <button type="submit" class="btn primary">Aplicar fornecedores na sessão (somente memória)</button>
            </div>
          </form>
        ` : '<p class="muted">Nenhum fornecedor encontrado para esta obra.</p>'}
      </div>
    `;
  }

  function renderTabEquivalencias() {
    const cfg = state.configEmpresa || {};
    const podeCfg = podeConfigurar();
    const categoriasDesp = [...new Set((state.obraData?.despesas || []).map(d => d.categoria).filter(Boolean))];
    const locais = (state.obraData?.locais || []).map(l => l.nome).filter(Boolean);
    const tipologias = [...new Set((state.obraData?.esquadrias || []).map(e => e.codigo).filter(Boolean))].slice(0, 30);

    const sugestoes = [
      ...['fabricacao', 'instalacao'].map(ch => ({ tipo: 'categoria_faturamento', chave: ch })),
      ...categoriasDesp.map(ch => ({ tipo: 'categoria_despesa', chave: ch })),
      ...locais.map(ch => ({ tipo: 'local_estoque', chave: ch })),
      ...tipologias.map(ch => ({ tipo: 'tipologia_produto', chave: ch })),
    ];

    const findEq = (tipo, chave) => (state.equivalencias || []).find(
      e => e.tipo === tipo && state.core.normalizarTexto(e.chave_ewgest) === state.core.normalizarTexto(chave)
    ) || {};

    return `
      <div class="panel">
        <h3>Parâmetros técnicos padrão (não sensíveis) — Empresa ${esc(currentCompany.nome || '')}</h3>
        <p class="hint">Armazena apenas códigos técnicos (NCM, CFOP, local de estoque, categorias e códigos de serviço). Conta corrente e CNPJ/CPF ficam fora deste cadastro.</p>
        <form id="omieConfigEmpresaForm">
          <div class="omieGrid2">
            <div><label>Local de Estoque padrão OMIE *</label><input name="local_estoque_padrao" value="${esc(cfg.local_estoque_padrao || '')}" placeholder="Ex.: PADRAO"></div>
            <div><label>Categoria de Venda / Receita OMIE *</label><input name="categoria_venda_padrao" value="${esc(cfg.categoria_venda_padrao || '')}" placeholder="Ex.: Venda de Esquadrias"></div>
            <div><label>Categoria de Serviço OMIE (OS v1.3.2)</label><input name="categoria_servico_padrao" value="${esc(cfg.categoria_servico_padrao || '')}" placeholder="Clientes - Serviços Prestados"></div>
            <div><label>Categoria de Remessa OMIE</label><input name="categoria_remessa_padrao" value="${esc(cfg.categoria_remessa_padrao || '')}" placeholder="Ex.: Remessa para Obra"></div>
            <div><label>Categoria de Despesa padrão OMIE</label><input name="categoria_despesa_padrao" value="${esc(cfg.categoria_despesa_padrao || '')}" placeholder="Ex.: Materiais de Obra"></div>
            <div><label>Tributação padrão do Serviço (OS)</label><input name="tributacao_servico_padrao" value="${esc(cfg.tributacao_servico_padrao || 'Exigível')}"></div>
            <div><label>Código Serviço LC116 padrão (OS)</label><input name="codigo_servico_lc116_padrao" value="${esc(cfg.codigo_servico_lc116_padrao || '')}" placeholder="Ex.: 07.02"></div>
            <div><label>Código Serviço Municipal padrão (OS)</label><input name="codigo_servico_municipal_padrao" value="${esc(cfg.codigo_servico_municipal_padrao || '')}"></div>
            <div><label>NCM padrão de esquadrias (8 dígitos)</label><input name="ncm_esquadria_padrao" value="${esc(cfg.ncm_esquadria_padrao || '76101000')}"></div>
            <div><label>CFOP venda interna</label><input name="cfop_venda_interna" value="${esc(cfg.cfop_venda_interna || '')}" placeholder="Ex.: 5101"></div>
            <div><label>CFOP remessa</label><input name="cfop_remessa" value="${esc(cfg.cfop_remessa || '')}" placeholder="Ex.: 5949"></div>
            <div><label>Unidade padrão</label><input name="unidade_padrao" value="${esc(cfg.unidade_padrao || 'UN')}"></div>
            <div><label>Parcelas padrão</label><input type="number" min="1" max="60" name="parcelas_padrao" value="${esc(cfg.parcelas_padrao || 1)}"></div>
            <div><label>Prazo de vencimento (dias)</label><input type="number" min="0" max="365" name="prazo_vencimento_dias" value="${esc(cfg.prazo_vencimento_dias ?? 30)}"></div>
          </div>
          <div class="omieActions">
            <button type="submit" class="btn primary" ${!podeCfg ? 'disabled' : ''}>Aplicar parâmetros técnicos${state.backendDisponivel ? ' (e salvar no Supabase)' : ' (em memória)'}</button>
          </div>
        </form>
      </div>

      <div class="panel">
        <h3>Equivalências técnicas EWGEST ↔ OMIE</h3>
        <form id="omieEquivForm">
          <div class="omiePreviewWrap">
            <table class="omieTable">
              <thead>
                <tr><th>Tipo</th><th>Chave EWGEST</th><th>Descrição / Categoria OMIE</th><th>Código OMIE</th><th>NCM</th></tr>
              </thead>
              <tbody>
                ${sugestoes.map(s => {
                  const eq = findEq(s.tipo, s.chave);
                  return `<tr data-eq-tipo="${esc(s.tipo)}" data-eq-chave="${esc(s.chave)}">
                    <td><code>${esc(s.tipo)}</code></td>
                    <td><strong>${esc(s.chave)}</strong></td>
                    <td><input data-field="valor_omie" value="${esc(eq.valor_omie || '')}" placeholder="Descrição exata no OMIE"></td>
                    <td><input data-field="codigo_omie" value="${esc(eq.codigo_omie || '')}" placeholder="Código OMIE"></td>
                    <td><input data-field="ncm" value="${esc(eq.ncm || '')}" placeholder="76101000"></td>
                  </tr>`;
                }).join('')}
              </tbody>
            </table>
          </div>
          <div class="omieActions">
            <button type="submit" class="btn primary" ${!podeCfg ? 'disabled' : ''}>Salvar equivalências técnicas</button>
          </div>
        </form>
      </div>
    `;
  }

  function renderTabDiagnostico(diag) {
    const pends = diag?.pendencias || [];
    const logs = state.exportacoes || [];
    return `
      <div class="panel">
        <h3>Diagnóstico de pendências para importação no OMIE</h3>
        ${pends.length ? `
          <div class="omiePreviewWrap">
            <table class="omieTable">
              <thead><tr><th>Severidade</th><th>Origem</th><th>Campo</th><th>Ação recomendada</th></tr></thead>
              <tbody>
                ${pends.map(p => `<tr>
                  <td><span class="omieBadge ${p.severidade === 'CRITICA' ? 'err' : 'warn'}">${esc(p.severidade)}</span></td>
                  <td>${esc(p.origem)}</td>
                  <td><strong>${esc(p.campo)}</strong></td>
                  <td>${esc(p.acao)}</td>
                </tr>`).join('')}
              </tbody>
            </table>
          </div>
        ` : '<p class="feedback ok">Nenhuma pendência encontrada para os modelos configurados.</p>'}
      </div>
      <div class="panel">
        <h3>Histórico técnico de exportações</h3>
        ${logs.length ? `
          <div class="omiePreviewWrap">
            <table class="omieTable">
              <thead><tr><th>Data</th><th>Modelo</th><th>Modo</th><th>Arquivo</th><th>Linhas</th><th>Hash</th></tr></thead>
              <tbody>
                ${logs.map(l => `<tr>
                  <td>${esc(new Date(l.exportado_em).toLocaleString('pt-BR'))}</td>
                  <td>${esc(l.tipo_planilha)}</td>
                  <td>${esc(l.modo_geracao)}</td>
                  <td>${esc(l.arquivo_nome)}</td>
                  <td>${esc(l.linhas_geradas)}</td>
                  <td><code>${esc(String(l.hash_lote || '').slice(0, 12))}</code></td>
                </tr>`).join('')}
              </tbody>
            </table>
          </div>
        ` : '<p class="muted">Nenhuma exportação registrada no servidor para esta obra.</p>'}
      </div>
    `;
  }

  async function registrarLogExportacao(modoGeracao, nomeArquivo, rows) {
    if (!state.backendDisponivel || !state.companyId || !state.obraId) return;
    try {
      const hash = await state.core.calcularHashLote(state.tipoId, state.obraId, rows);
      const opId = globalThis.crypto?.randomUUID ? globalThis.crypto.randomUUID() : '00000000-0000-4000-8000-' + String(Date.now()).padStart(12, '0').slice(-12);
      await ensureSession();
      await request('/rest/v1/rpc/ew_omie_registrar_exportacao', {
        method: 'POST',
        token: session.access_token,
        body: {
          p_empresa_id: state.companyId,
          p_obra_id: state.obraId,
          p_operacao_id: opId,
          p_tipo_planilha: state.tipoId,
          p_modo_geracao: modoGeracao,
          p_arquivo_nome: nomeArquivo,
          p_linhas_geradas: rows.length,
          p_hash_lote: hash,
          p_resumo: { linhas: rows.length },
        },
      });
    } catch {
      // Não bloqueia o download se o log técnico falhar
    }
  }

  function bindTabEvents() {
    el('omieBtnBaixarComplementar')?.addEventListener('click', () => {
      try {
        const obra = obrasDisponiveis().find(w => w.id === state.obraId) || {};
        const forns = (state.obraData?.fornecedores || []).map(f => f.nome);
        const blob = state.core.gerarPlanilhaComplementarSimplificada({
          empresa: currentCompany?.nome || '',
          obra,
          fornecedores: forns,
        });
        const slug = String(obra.codigo || obra.nome || 'obra').replace(/[^A-Za-z0-9_-]+/g, '_').slice(0, 32);
        baixarBlob(blob, `EWGEST_OMIE_Complementar_${slug}.xlsx`);
        setFeedback('Planilha Complementar Simplificada (.xlsx) gerada. Preencha no seu computador e importe aqui em memória.');
      } catch (err) {
        setFeedback(err.message || String(err), true);
      }
    });

    el('omieComplementarInput')?.addEventListener('change', async e => {
      const file = e.target.files?.[0];
      if (!file) return;
      try {
        const bytes = new Uint8Array(await file.arrayBuffer());
        const lido = await state.core.lerPlanilhaComplementarSimplificada(bytes);
        const mem = getMemEmpresa(state.companyId);
        mem.obras[state.obraId] = { ...(mem.obras[state.obraId] || {}), ...lido.obraDados };
        for (const f of lido.fornecedoresDados) {
          mem.fornecedores[state.core.normalizarTexto(f.fornecedor_nome)] = f;
        }
        mem.itensOsManuais[state.obraId] = lido.itensOsManuais || [];
        state.obraDados = { ...mem.obras[state.obraId] };
        state.fornecedoresDados = Object.values(mem.fornecedores);
        state.itensOsManuais = [...mem.itensOsManuais[state.obraId]];
        recalcularAnalise();
        render();
        setFeedback(`Planilha complementar carregada somente em memória (${lido.resumo.camposClientePreenchidos} campo(s) de cliente/parâmetros, ${lido.resumo.fornecedoresPreenchidos} fornecedor(es), ${lido.resumo.itensOsManuais} item(ns) de OS).`);
      } catch (err) {
        setFeedback(err.message || String(err), true);
      } finally {
        e.target.value = '';
      }
    });

    el('omieBtnLimparMemoria')?.addEventListener('click', limparDadosSensiveisMemoria);

    el('omieExportManualForm')?.addEventListener('submit', e => {
      e.preventDefault();
      const fd = new FormData(e.target);
      const patch = {};
      for (const [k, v] of fd.entries()) patch[k] = String(v || '').trim();
      atualizarDadosSessaoEmMemoria(patch);
      render();
      setFeedback('Preenchimento manual aplicado somente na memória desta sessão (não salvo em banco nem no navegador).');
    });

    el('omieTemplateInput')?.addEventListener('change', async e => {
      const file = e.target.files?.[0];
      if (!file) return;
      try {
        const bytes = new Uint8Array(await file.arrayBuffer());
        const info = await state.core.inspecionarModeloOmie(bytes, state.tipoId);
        const rec = { fileName: file.name, bytes, info, loadedAt: new Date().toISOString() };
        saveTemplateMem(state.companyId, state.tipoId, rec);
        state.templateAtual = rec;
        render();
        setFeedback(`Modelo oficial "${file.name}" carregado em memória (${Object.keys(info.mapaCampos || {}).length} colunas mapeadas, estrutura original preservada).`);
      } catch (err) {
        setFeedback(err.message || String(err), true);
      } finally {
        e.target.value = '';
      }
    });

    el('omieRemoveTemplateBtn')?.addEventListener('click', () => {
      deleteTemplateMem(state.companyId, state.tipoId);
      state.templateAtual = null;
      render();
      setFeedback('Modelo removido da memória.');
    });

    el('omieBtnGerarOficial')?.addEventListener('click', async () => {
      try {
        if (!podeExportar()) throw Error('Sem permissão para exportar planilhas OMIE.');
        if (!state.templateAtual?.bytes) throw Error('Carregue primeiro a planilha modelo oficial baixada do OMIE.');
        const obra = obrasDisponiveis().find(w => w.id === state.obraId) || {};
        const linhasSnapshot = [...state.linhasPrevias];
        const out = await state.core.injetarNoModeloOmie(state.templateAtual.bytes, state.tipoId, linhasSnapshot);
        const baseName = state.tipoId === 'ordem_servico'
          ? `Omie_Ordens_Servico_v1_3_2_${String(obra.codigo || obra.nome || 'obra').replace(/[^A-Za-z0-9_-]+/g, '_').slice(0, 32)}.xlsx`
          : `OMIE_${state.tipoId}_${String(obra.codigo || obra.nome || 'obra').replace(/[^A-Za-z0-9_-]+/g, '_').slice(0, 32)}.xlsx`;
        baixarBlob(out.blob, baseName);
        await registrarLogExportacao('modelo_oficial', baseName, linhasSnapshot);
        descartarDadosSensiveisMemoria();
        render();
        setFeedback(`Planilha "${baseName}" gerada com ${out.report.linhasInjetadas} linha(s) preservando 100% da estrutura original do OMIE. Dados sensíveis descartados automaticamente da memória.`);
      } catch (err) {
        setFeedback(err.message || String(err), true);
      }
    });

    el('omieBtnGerarConferencia')?.addEventListener('click', async () => {
      try {
        if (!podeExportar()) throw Error('Sem permissão para exportar planilhas OMIE.');
        const obra = obrasDisponiveis().find(w => w.id === state.obraId) || {};
        const linhasSnapshot = [...state.linhasPrevias];
        const blob = state.core.gerarPlanilhaConferenciaOmie(
          state.tipoId,
          { empresa: currentCompany?.nome || '', obra: obra.nome || '' },
          linhasSnapshot,
          state.diagnostico?.pendencias || [],
          state.equivalencias || []
        );
        const nome = `EWGEST_OMIE_Conferencia_${state.tipoId}_${String(obra.codigo || obra.nome || 'obra').replace(/[^A-Za-z0-9_-]+/g, '_').slice(0, 32)}.xlsx`;
        baixarBlob(blob, nome);
        await registrarLogExportacao('conferencia', nome, linhasSnapshot);
        descartarDadosSensiveisMemoria();
        render();
        setFeedback(`Planilha de conferência "${nome}" gerada. Dados sensíveis descartados automaticamente da memória.`);
      } catch (err) {
        setFeedback(err.message || String(err), true);
      }
    });

    el('omieObraDadosForm')?.addEventListener('submit', e => {
      e.preventDefault();
      const fd = new FormData(e.target);
      const patch = {};
      for (const [k, v] of fd.entries()) patch[k] = String(v || '').trim();
      atualizarDadosSessaoEmMemoria(patch);
      render();
      setFeedback('Dados do cliente aplicados somente na memória desta sessão (zero persistência).');
    });

    el('omieFornecedoresForm')?.addEventListener('submit', e => {
      e.preventDefault();
      const mem = getMemEmpresa(state.companyId);
      e.target.querySelectorAll('tbody tr').forEach(tr => {
        const fid = tr.getAttribute('data-forn-id');
        const fname = tr.getAttribute('data-forn-nome') || '';
        const rec = {
          fornecedor_id: fid,
          fornecedor_nome: fname,
          cnpj_cpf: tr.querySelector('[data-field="cnpj_cpf"]')?.value.trim() || '',
          razao_social: tr.querySelector('[data-field="razao_social"]')?.value.trim() || '',
          omie_categoria_padrao: tr.querySelector('[data-field="omie_categoria_padrao"]')?.value.trim() || '',
        };
        mem.fornecedores[state.core.normalizarTexto(fname)] = rec;
      });
      state.fornecedoresDados = Object.values(mem.fornecedores);
      recalcularAnalise();
      render();
      setFeedback('Dados dos fornecedores aplicados somente na memória desta sessão (zero persistência).');
    });

    el('omieConfigEmpresaForm')?.addEventListener('submit', async e => {
      e.preventDefault();
      if (!podeConfigurar()) return;
      const fd = new FormData(e.target);
      const cfg = {};
      for (const [k, v] of fd.entries()) cfg[k] = String(v || '').trim();
      delete cfg.conta_corrente_padrao;
      state.configEmpresa = { ...state.configEmpresa, ...cfg };
      try {
        if (state.backendDisponivel) {
          await ensureSession();
          const saved = await request('/rest/v1/rpc/ew_omie_salvar_config_empresa', {
            method: 'POST',
            token: session.access_token,
            body: { p_empresa_id: state.companyId, p_config: cfg },
          });
          if (saved) state.configEmpresa = saved;
        }
        recalcularAnalise();
        render();
        setFeedback(state.backendDisponivel ? 'Parâmetros técnicos não sensíveis salvos no servidor.' : 'Parâmetros técnicos aplicados em memória nesta sessão.');
      } catch (err) {
        setFeedback(err.message || String(err), true);
      }
    });

    el('omieEquivForm')?.addEventListener('submit', async e => {
      e.preventDefault();
      if (!podeConfigurar()) return;
      const eqs = [];
      e.target.querySelectorAll('tbody tr').forEach(tr => {
        const tipo = tr.getAttribute('data-eq-tipo');
        const chave = tr.getAttribute('data-eq-chave');
        const valor_omie = tr.querySelector('[data-field="valor_omie"]')?.value.trim() || '';
        const codigo_omie = tr.querySelector('[data-field="codigo_omie"]')?.value.trim() || '';
        const ncm = tr.querySelector('[data-field="ncm"]')?.value.trim() || '';
        if (valor_omie || codigo_omie || ncm) {
          eqs.push({ tipo, chave_ewgest: chave, valor_omie, codigo_omie, ncm });
        }
      });
      state.equivalencias = eqs;
      try {
        if (state.backendDisponivel) {
          await ensureSession();
          const res = await request('/rest/v1/rpc/ew_omie_salvar_equivalencias', {
            method: 'POST',
            token: session.access_token,
            body: { p_empresa_id: state.companyId, p_equivalencias: eqs },
          });
          if (Array.isArray(res?.equivalencias)) state.equivalencias = res.equivalencias;
        }
        recalcularAnalise();
        render();
        setFeedback(state.backendDisponivel ? 'Equivalências técnicas salvas no servidor.' : 'Equivalências técnicas aplicadas em memória.');
      } catch (err) {
        setFeedback(err.message || String(err), true);
      }
    });
  }

  async function carregarObraSelecionada() {
    const seq = ++state.seq;
    if (!state.companyId || !state.obraId) {
      state.obraData = null;
      state.diagnostico = null;
      state.linhasPrevias = [];
      render();
      return;
    }
    state.carregando = true;
    render();
    try {
      await carregarConfigTecnica(state.companyId, state.obraId);
      const data = await carregarDadosObra(state.companyId, state.obraId);
      if (seq !== state.seq) return;
      state.obraData = data;
      state.templateAtual = loadTemplateMem(state.companyId, state.tipoId);
      recalcularAnalise();
    } catch (err) {
      setFeedback(err.message || String(err), true);
    } finally {
      if (seq === state.seq) {
        state.carregando = false;
        render();
      }
    }
  }

  async function loadOmieView() {
    if (!state.core) state.core = await loadCore();
    const compId = currentCompany?.id || null;
    if (state.companyId !== compId) {
      state.companyId = compId;
      state.obraId = '';
      state.obraData = null;
      state.templateAtual = null;
      state.configEmpresa = {};
      state.obraDados = {};
      state.fornecedoresDados = [];
      state.itensOsManuais = [];
      state.equivalencias = [];
      state.exportacoes = [];
    }
    const obras = obrasDisponiveis();
    if (!state.obraId && obras.length) state.obraId = obras[0].id;
    render();
    if (state.companyId && state.obraId) await carregarObraSelecionada();
  }

  function encerrarSessaoOmie() {
    descartarDadosSensiveisMemoria({ limparTodasEmpresas: true });
    state.companyId = null;
    state.obraId = '';
    state.obraData = null;
    const root = el('omieContent');
    if (root) root.innerHTML = '';
  }

  function limparOmieView() {
    descartarDadosSensiveisMemoria();
    const root = el('omieContent');
    if (root) root.innerHTML = '';
  }

  if (typeof window !== 'undefined') {
    window.addEventListener('pagehide', () => descartarDadosSensiveisMemoria({ limparTodasEmpresas: true }));
    window.addEventListener('beforeunload', () => descartarDadosSensiveisMemoria({ limparTodasEmpresas: true }));
  }

  window.loadOmieView = loadOmieView;
  window.ewOmieIntegracao = {
    abrir: loadOmieView,
    limpar: limparOmieView,
    encerrarSessao: encerrarSessaoOmie,
  };
})();
