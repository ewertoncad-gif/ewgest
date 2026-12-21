/* EWGEST — Integração OMIE por obra via planilhas oficiais (.xlsx).
   Zero credenciais OMIE; preserva estrutura original do modelo baixado do OMIE. */
(() => {
  'use strict';

  const el = id => document.getElementById(id);
  const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const money = v => Number(v || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

  let corePromise = null;
  const loadCore = () => {
    if (!corePromise) corePromise = import('/assets/omie-xlsx.mjs?v=20261221a');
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

  // Armazenamento IndexedDB dos modelos .xlsx originais baixados do OMIE (por empresa e tipo)
  const IDB_NAME = 'ewgest_omie_modelos_v1';
  const IDB_STORE = 'modelos';
  const memTemplates = new Map();

  function openTemplateDb() {
    return new Promise((resolve, reject) => {
      if (typeof indexedDB === 'undefined') return resolve(null);
      const req = indexedDB.open(IDB_NAME, 1);
      req.onupgradeneeded = () => {
        const db = req.result;
        if (!db.objectStoreNames.contains(IDB_STORE)) db.createObjectStore(IDB_STORE);
      };
      req.onsuccess = () => resolve(req.result);
      req.onerror = () => reject(req.error);
    });
  }

  async function saveTemplate(companyId, tipoId, record) {
    const key = `${companyId}:${tipoId}`;
    memTemplates.set(key, record);
    try {
      const db = await openTemplateDb();
      if (!db) return;
      await new Promise((resolve, reject) => {
        const tx = db.transaction(IDB_STORE, 'readwrite');
        tx.objectStore(IDB_STORE).put(record, key);
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
      });
    } catch {
      // Fallback silencioso em memória se IndexedDB estiver bloqueado
    }
  }

  async function loadTemplate(companyId, tipoId) {
    const key = `${companyId}:${tipoId}`;
    if (memTemplates.has(key)) return memTemplates.get(key);
    try {
      const db = await openTemplateDb();
      if (!db) return null;
      const rec = await new Promise((resolve, reject) => {
        const tx = db.transaction(IDB_STORE, 'readonly');
        const req = tx.objectStore(IDB_STORE).get(key);
        req.onsuccess = () => resolve(req.result || null);
        req.onerror = () => reject(req.error);
      });
      if (rec) memTemplates.set(key, rec);
      return rec;
    } catch {
      return null;
    }
  }

  async function deleteTemplate(companyId, tipoId) {
    const key = `${companyId}:${tipoId}`;
    memTemplates.delete(key);
    try {
      const db = await openTemplateDb();
      if (!db) return;
      await new Promise((resolve, reject) => {
        const tx = db.transaction(IDB_STORE, 'readwrite');
        tx.objectStore(IDB_STORE).delete(key);
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
      });
    } catch {
      // Ignora erro de limpeza local
    }
  }

  // Fallback local seguro de mapeamentos quando a proposta SQL ainda não foi aplicada no servidor
  const lsKey = companyId => `ewgest_omie_cfg_v1_${companyId}`;
  function readLocalStore(companyId) {
    try {
      const raw = localStorage.getItem(lsKey(companyId));
      return raw ? JSON.parse(raw) : { config_empresa: {}, obras: {}, fornecedores: {}, equivalencias: [], exportacoes: {} };
    } catch {
      return { config_empresa: {}, obras: {}, fornecedores: {}, equivalencias: [], exportacoes: {} };
    }
  }
  function writeLocalStore(companyId, data) {
    try { localStorage.setItem(lsKey(companyId), JSON.stringify(data)); } catch { /* quota */ }
  }

  const state = {
    companyId: null,
    obraId: '',
    tipoId: 'pedido_venda',
    tab: 'geracao',
    backendDisponivel: false,
    carregando: false,
    core: null,
    configEmpresa: {},
    obraDados: {},
    fornecedoresDados: [],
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

  async function carregarMapeamentos(companyId, obraId) {
    try {
      await ensureSession();
      const res = await request('/rest/v1/rpc/ew_omie_consultar', {
        method: 'POST',
        token: session.access_token,
        body: { p_empresa_id: companyId, p_obra_id: obraId || null },
      });
      state.backendDisponivel = true;
      state.configEmpresa = res?.config_empresa || {};
      state.obraDados = res?.obra_dados || {};
      state.fornecedoresDados = Array.isArray(res?.fornecedores_dados) ? res.fornecedores_dados : [];
      state.equivalencias = Array.isArray(res?.equivalencias) ? res.equivalencias : [];
      state.exportacoes = Array.isArray(res?.exportacoes) ? res.exportacoes : [];
    } catch {
      state.backendDisponivel = false;
      const loc = readLocalStore(companyId);
      state.configEmpresa = loc.config_empresa || {};
      state.obraDados = (obraId && loc.obras?.[obraId]) || {};
      state.fornecedoresDados = Object.values(loc.fornecedores || {});
      state.equivalencias = Array.isArray(loc.equivalencias) ? loc.equivalencias : [];
      state.exportacoes = (obraId && loc.exportacoes?.[obraId]) || [];
    }
  }

  async function carregarDadosObra(companyId, obraId) {
    const obra = obrasDisponiveis().find(w => w.id === obraId);
    if (!obra) return null;
    await ensureSession();
    const eqEmp = 'eq.' + companyId;
    const eqObra = 'eq.' + obraId;

    const safeGet = async (table, params) => {
      try { const r = await apiGet(table, params); return Array.isArray(r) ? r : []; } catch { return []; }
    };

    const [esquadrias, faturamentos, despesas, romaneios, fornecedores, locais, revisoes] = await Promise.all([
      safeGet('esquadrias', { select: 'id,codigo,descricao,localizacao,largura_mm,altura_mm,quantidade,qtd_liberada,qtd_fabricada', empresa_id: eqEmp, obra_id: eqObra, limit: '2000' }),
      safeGet('ew_obra_faturamentos', { select: '*', empresa_id: eqEmp, obra_id: eqObra, order: 'criado_em.desc', limit: '1000' }),
      safeGet('ew_obra_despesas', { select: '*', empresa_id: eqEmp, obra_id: eqObra, order: 'criado_em.desc', limit: '1000' }),
      safeGet('romaneios', { select: 'id,obra_id,numero,data_saida,motorista,placa,observacoes,criado_em,status', empresa_id: eqEmp, obra_id: eqObra, order: 'criado_em.desc', limit: '500' }),
      safeGet('ew_fornecedores', { select: 'id,nome,ativo', empresa_id: eqEmp, limit: '1000' }),
      safeGet('ew_locais_fisicos', { select: 'nome,ativo', empresa_id: eqEmp, limit: '200' }),
      safeGet('ew_precificacao_revisoes', { select: 'id,versao,aprovado_em', empresa_id: eqEmp, obra_id: eqObra, order: 'versao.desc', limit: '1' }),
    ]);

    const fatIds = faturamentos.map(f => f.id).filter(Boolean);
    const romIds = romaneios.map(r => r.id).filter(Boolean);
    const revId = revisoes[0]?.id || null;

    const [faturamentoItens, romaneioItens, precificacaoItens] = await Promise.all([
      fatIds.length ? safeGet('ew_obra_faturamentos_itens', { select: 'faturamento_id,esquadria_id,quantidade,valor_total,area_m2', empresa_id: eqEmp, faturamento_id: `in.(${fatIds.join(',')})`, limit: '5000' }) : [],
      romIds.length ? safeGet('romaneios_itens', { select: 'id,romaneio_id,esquadria_id,codigo,localizacao,descricao,quantidade,unidade,area_m2,fabrica', romaneio_id: `in.(${romIds.join(',')})`, limit: '5000' }) : [],
      revId ? safeGet('ew_precificacao_revisoes_itens', { select: 'esquadria_id,categoria_nome_snapshot,quantidade,area_m2,fabricacao_centavos,instalacao_centavos', empresa_id: eqEmp, revisao_id: 'eq.' + revId, limit: '5000' }) : [],
    ]);

    return {
      obra,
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

  function recomputarAnalise() {
    if (!state.core || !state.obraData) {
      state.diagnostico = null;
      state.linhasPrevias = [];
      return;
    }
    const ctx = {
      ...state.obraData,
      configEmpresa: state.configEmpresa,
      obraDados: state.obraDados,
      fornecedoresDados: state.fornecedoresDados,
      equivalencias: state.equivalencias,
    };
    state.diagnostico = state.core.analisarProntidaoObra(ctx);
    state.linhasPrevias = state.core.montarLinhasOmie(state.tipoId, ctx);
  }

  function setFeedback(msg, isErr = false) {
    const box = el('omieFeedback');
    if (!box) return;
    box.textContent = msg || '';
    box.style.color = isErr ? '#c9413b' : '#1b6d47';
  }

  function render() {
    const root = el('omieContent');
    if (!root) return;
    if (!podeConsultar()) {
      root.innerHTML = '<div class="omieCard"><p>Seu nível de acesso não possui permissão para consultar a Integração OMIE.</p></div>';
      return;
    }
    const obras = obrasDisponiveis();
    const tipos = state.core ? Object.values(state.core.OMIE_TIPOS) : [];
    const tipoDef = state.core?.OMIE_TIPOS?.[state.tipoId];
    const diag = state.diagnostico;
    const resumo = diag?.resumo || {};
    const prontoTipo = diag?.prontoPorTipo?.[state.tipoId];
    const canEdit = podeConfigurar();
    const canExp = podeExportar();

    const persistBadge = state.backendDisponivel
      ? '<span class="omieBadge ok">Persistência: Supabase</span>'
      : '<span class="omieBadge info">Persistência local por navegador (proposta SQL ainda não aplicada no banco)</span>';

    let html = `<div class="omieWrap">
      <div class="omieCard">
        <div class="omieBar">
          <label><span>Obra</span>
            <select id="omieObraSelect">
              <option value="">Selecione uma obra…</option>
              ${obras.map(w => `<option value="${esc(w.id)}" ${w.id === state.obraId ? 'selected' : ''}>${esc((w.codigo ? w.codigo + ' — ' : '') + w.nome)}${w.cliente ? ' (' + esc(w.cliente) + ')' : ''}</option>`).join('')}
            </select>
          </label>
          <label><span>Planilha OMIE</span>
            <select id="omieTipoSelect">
              ${tipos.map(t => `<option value="${esc(t.id)}" ${t.id === state.tipoId ? 'selected' : ''}>${esc(t.titulo)}</option>`).join('')}
            </select>
          </label>
          <div>${persistBadge}</div>
        </div>
        <div class="omieTabs" role="tablist">
          <button type="button" class="omieTab ${state.tab === 'geracao' ? 'active' : ''}" data-omie-tab="geracao">1. Geração da planilha</button>
          <button type="button" class="omieTab ${state.tab === 'obra' ? 'active' : ''}" data-omie-tab="obra">2. Cliente da obra e fornecedores</button>
          <button type="button" class="omieTab ${state.tab === 'empresa' ? 'active' : ''}" data-omie-tab="empresa">3. Parâmetros e equivalências</button>
        </div>
        <div id="omieFeedback" class="omieStatusLine" role="status" aria-live="polite"></div>
      </div>`;

    if (state.carregando) {
      html += '<div class="omieCard"><p class="muted">Carregando dados da obra e equivalências OMIE…</p></div></div>';
      root.innerHTML = html;
      bindBasicEvents();
      return;
    }

    if (!state.obraId || !state.obraData) {
      html += '<div class="omieCard"><p class="muted">Selecione uma obra acima para diagnosticar pendências, configurar equivalências e gerar a planilha OMIE.</p></div></div>';
      root.innerHTML = html;
      bindBasicEvents();
      return;
    }

    if (state.tab === 'geracao') {
      const pendsTipo = (diag?.pendencias || []).filter(p => !p.tipos.length || p.tipos.includes(state.tipoId));
      const tpl = state.templateAtual;
      const camposVisiveis = (tipoDef?.campos || []).slice(0, 10);
      html += `
      <div class="omieKpis">
        <div class="omieKpi"><small>Esquadrias na obra</small><strong>${resumo.esquadrias || 0}</strong></div>
        <div class="omieKpi"><small>Faturamentos ativos</small><strong>${resumo.faturamentosAtivos || 0}</strong></div>
        <div class="omieKpi"><small>Despesas / notas ativas</small><strong>${resumo.despesasAtivas || 0}</strong></div>
        <div class="omieKpi"><small>Romaneios ativos</small><strong>${resumo.romaneiosAtivos || 0}</strong></div>
        <div class="omieKpi"><small>Linhas p/ esta planilha</small><strong>${state.linhasPrevias.length}</strong></div>
        <div class="omieKpi"><small>Status p/ OMIE</small><strong>${prontoTipo?.pronto ? '<span class="omieBadge ok">Pronto</span>' : `<span class="omieBadge err">${prontoTipo?.bloqueios || 0} pendência(s)</span>`}</strong></div>
      </div>

      <div class="omieCard">
        <h3>Diagnóstico de pendências para ${esc(tipoDef?.titulo || state.tipoId)}</h3>
        ${pendsTipo.length ? `<div class="omiePendList">${pendsTipo.map(p => `<div class="omiePendItem ${esc(p.severidade)}"><strong>[${esc(p.severidade)}] ${esc(p.origem)} — ${esc(p.campo)}</strong><br><span>${esc(p.acao)}</span></div>`).join('')}</div>` : '<p><span class="omieBadge ok">Nenhuma pendência crítica detectada para esta planilha.</span></p>'}
      </div>

      <div class="omieCard">
        <h3>Modelo oficial baixado do OMIE (.xlsx) — preenchimento automático sem editar no Excel</h3>
        <div class="omieTemplateBox">
          <p class="hint" style="margin:0">O OMIE exige o arquivo <strong>.xlsx modelo oficial</strong> baixado da sua conta (protegido por senha). Carregue-o <strong>uma única vez</strong> aqui; o EWGEST preserva integralmente abas ocultas, proteção, estilos e cabeçalhos originais e injeta apenas os dados desta obra.</p>
          <div class="omieActions">
            <input id="omieTemplateInput" type="file" accept=".xlsx" ${canExp ? '' : 'disabled'}>
            ${tpl ? `<button id="omieTemplateClear" type="button" class="btn secondary" ${canExp ? '' : 'disabled'}>Remover modelo salvo</button>` : ''}
          </div>
          ${tpl ? `<div>
            <span class="omieBadge ${tpl.info.obrigatoriosFaltandoNoModelo.length ? 'warn' : 'ok'}">Modelo salvo: ${esc(tpl.fileName)}</span>
            <small class="muted"> Aba: <strong>${esc(tpl.info.aba)}</strong> · Cabeçalho na linha ${tpl.info.linhaCabecalho} · Obrigatórias reconhecidas: ${tpl.info.obrigatoriosMapeados}/${tpl.info.obrigatoriosTotal} · Proteção preservada: ${tpl.info.temProtecao ? 'Sim' : 'Não'} · Abas ocultas: ${tpl.info.temAbasOcultas ? 'Sim' : 'Não'}</small>
            ${tpl.info.obrigatoriosFaltandoNoModelo.length ? `<p style="color:#8e1f1c;margin:6px 0 0"><strong>Atenção:</strong> colunas obrigatórias não reconhecidas neste arquivo: ${esc(tpl.info.obrigatoriosFaltandoNoModelo.join(', '))}</p>` : ''}
          </div>` : '<small class="muted">Nenhum modelo oficial carregado para este tipo ainda.</small>'}
        </div>
        <div class="omieActions">
          <button id="omieGerarOficial" type="button" class="btn primary" ${!canExp || !tpl || !state.linhasPrevias.length || !prontoTipo?.pronto ? 'disabled' : ''}>Gerar planilha no modelo oficial OMIE (.xlsx)</button>
          <button id="omieGerarConferencia" type="button" class="btn secondary" ${!canExp || !state.linhasPrevias.length ? 'disabled' : ''}>Baixar planilha de conferência (.xlsx)</button>
        </div>
      </div>

      <div class="omieCard">
        <h3>Prévia dos dados da obra (${state.linhasPrevias.length} linha(s))</h3>
        ${state.linhasPrevias.length ? `<div class="omieTableWrap"><table class="omieTable"><thead><tr>${camposVisiveis.map(c => `<th>${esc(c.label)}${c.obrigatorio ? ' *' : ''}</th>`).join('')}</tr></thead><tbody>${state.linhasPrevias.slice(0, 25).map(r => `<tr>${camposVisiveis.map(c => `<td>${esc(r[c.key] ?? '')}</td>`).join('')}</tr>`).join('')}</tbody></table></div>${state.linhasPrevias.length > 25 ? `<small class="muted">Exibindo 25 de ${state.linhasPrevias.length} linhas; todas serão incluídas no arquivo .xlsx.</small>` : ''}` : '<p class="muted">Ainda não há registros operacionais desta categoria nesta obra para exportar.</p>'}
      </div>

      <div class="omieCard">
        <h3>Histórico de exportações OMIE desta obra</h3>
        ${state.exportacoes.length ? `<div class="omieTableWrap"><table class="omieTable"><thead><tr><th>Data</th><th>Planilha</th><th>Modo</th><th>Linhas</th><th>Valor</th><th>Arquivo</th></tr></thead><tbody>${state.exportacoes.map(l => `<tr><td>${esc(new Date(l.exportado_em).toLocaleString('pt-BR'))}</td><td>${esc(l.tipo_planilha)}</td><td>${esc(l.modo_geracao)}</td><td>${Number(l.linhas_geradas || 0)}</td><td>${esc(money(Number(l.valor_total_centavos || 0) / 100))}</td><td>${esc(l.arquivo_nome)}</td></tr>`).join('')}</tbody></table></div>` : '<p class="muted">Nenhuma planilha OMIE gerada para esta obra ainda.</p>'}
      </div>`;
    } else if (state.tab === 'obra') {
      const od = state.obraDados || {};
      const obra = state.obraData.obra;
      const fornUsadosNomes = [...new Set(state.obraData.despesas.map(d => String(d.fornecedor || '').trim()).filter(Boolean))];
      const fornLista = state.obraData.fornecedores.filter(f => fornUsadosNomes.some(n => state.core.normalizarTexto(n) === state.core.normalizarTexto(f.nome)));
      const fornExibir = fornLista.length ? fornLista : state.obraData.fornecedores.slice(0, 25);
      html += `
      <form id="omieObraForm" class="omieCard">
        <h3>Dados fiscais e cadastrais do cliente da obra (${esc(obra.nome)})</h3>
        <p class="hint" style="margin:0">No EWGEST a obra guarda apenas o nome textual do cliente (${esc(obra.cliente || 'não informado')}). Preencha abaixo os dados fiscais para vinculação exata no OMIE.</p>
        <div class="omieGrid">
          <label>CNPJ / CPF *<input name="cliente_cnpj_cpf" value="${esc(od.cliente_cnpj_cpf || '')}" placeholder="00.000.000/0001-00" ${canEdit ? '' : 'disabled'}></label>
          <label>Razão Social *<input name="cliente_razao_social" value="${esc(od.cliente_razao_social || obra.cliente || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>Nome Fantasia<input name="cliente_nome_fantasia" value="${esc(od.cliente_nome_fantasia || obra.cliente || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>Inscrição Estadual<input name="cliente_ie" value="${esc(od.cliente_ie || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>E-mail fiscal<input name="cliente_email" value="${esc(od.cliente_email || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>Telefone<input name="cliente_telefone" value="${esc(od.cliente_telefone || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>CEP<input name="cliente_cep" value="${esc(od.cliente_cep || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>Endereço<input name="cliente_endereco" value="${esc(od.cliente_endereco || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>Número<input name="cliente_numero" value="${esc(od.cliente_numero || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>Bairro<input name="cliente_bairro" value="${esc(od.cliente_bairro || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>Cidade<input name="cliente_cidade" value="${esc(od.cliente_cidade || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>UF<input name="cliente_uf" maxlength="2" value="${esc(od.cliente_uf || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>Projeto OMIE<input name="omie_projeto_nome" value="${esc(od.omie_projeto_nome || ((obra.codigo ? obra.codigo + ' - ' : '') + obra.nome))}" ${canEdit ? '' : 'disabled'}></label>
          <label>Departamento OMIE<input name="omie_departamento" value="${esc(od.omie_departamento || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>Categoria de Venda OMIE (override)<input name="omie_categoria_venda" value="${esc(od.omie_categoria_venda || '')}" placeholder="Usa padrão da empresa se vazio" ${canEdit ? '' : 'disabled'}></label>
          <label>Conta Corrente OMIE (override)<input name="omie_conta_corrente" value="${esc(od.omie_conta_corrente || '')}" placeholder="Usa padrão da empresa se vazio" ${canEdit ? '' : 'disabled'}></label>
          <label>Vendedor OMIE<input name="omie_vendedor" value="${esc(od.omie_vendedor || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>Parcelas padrão da obra<input name="omie_parcelas" type="number" min="1" max="60" value="${esc(od.omie_parcelas || '')}" placeholder="${esc(state.configEmpresa.parcelas_padrao || 1)}" ${canEdit ? '' : 'disabled'}></label>
        </div>
        <h3>Fornecedores da obra — complemento fiscal (CNPJ / Razão Social)</h3>
        ${fornExibir.length ? `<div class="omieTableWrap"><table class="omieTable"><thead><tr><th>Fornecedor no EWGEST</th><th>CNPJ / CPF</th><th>Razão Social no OMIE</th><th>Categoria OMIE (opcional)</th></tr></thead><tbody>${fornExibir.map(f => {
          const fd = state.fornecedoresDados.find(x => x.fornecedor_id === f.id) || {};
          return `<tr data-omie-forn-id="${esc(f.id)}"><td><strong>${esc(f.nome)}</strong></td><td><input data-f="cnpj_cpf" value="${esc(fd.cnpj_cpf || '')}" placeholder="CNPJ/CPF" ${canEdit ? '' : 'disabled'}></td><td><input data-f="razao_social" value="${esc(fd.razao_social || f.nome)}" ${canEdit ? '' : 'disabled'}></td><td><input data-f="omie_categoria_padrao" value="${esc(fd.omie_categoria_padrao || '')}" placeholder="Usa equivalência" ${canEdit ? '' : 'disabled'}></td></tr>`;
        }).join('')}</tbody></table></div>` : '<p class="muted">Nenhum fornecedor cadastrado para exibir.</p>'}
        <div class="omieActions">
          <button type="submit" class="btn primary" ${canEdit ? '' : 'disabled'}>Salvar dados da obra e fornecedores</button>
        </div>
      </form>`;
    } else if (state.tab === 'empresa') {
      const cfg = state.configEmpresa || {};
      const catsDespesa = [...new Set([...state.obraData.despesas.map(d => d.categoria).filter(Boolean), 'aluminio', 'vidro', 'acessorio', 'frete', 'servicos', 'outros'])];
      const catsFat = [...new Set([...state.obraData.faturamentos.map(f => f.categoria).filter(Boolean), 'fabricacao', 'instalacao'])];
      const findEq = (tipo, chave) => state.equivalencias.find(e => e.tipo === tipo && state.core.normalizarTexto(e.chave_ewgest) === state.core.normalizarTexto(chave)) || {};

      html += `
      <form id="omieEmpresaForm" class="omieCard">
        <h3>Parâmetros padrão do OMIE para ${esc(currentCompany?.nome || 'a empresa')}</h3>
        <div class="omieGrid">
          <label>Conta Corrente padrão OMIE *<input name="conta_corrente_padrao" value="${esc(cfg.conta_corrente_padrao || '')}" placeholder="Ex.: Banco Itaú" ${canEdit ? '' : 'disabled'}></label>
          <label>Local de Estoque padrão OMIE *<input name="local_estoque_padrao" value="${esc(cfg.local_estoque_padrao || '')}" placeholder="Ex.: PADRAO" ${canEdit ? '' : 'disabled'}></label>
          <label>Categoria de Venda / Receita OMIE *<input name="categoria_venda_padrao" value="${esc(cfg.categoria_venda_padrao || '')}" placeholder="Ex.: Venda de Mercadoria" ${canEdit ? '' : 'disabled'}></label>
          <label>Categoria de Remessa OMIE<input name="categoria_remessa_padrao" value="${esc(cfg.categoria_remessa_padrao || '')}" placeholder="Ex.: Remessa para Obra" ${canEdit ? '' : 'disabled'}></label>
          <label>Categoria de Despesa padrão OMIE<input name="categoria_despesa_padrao" value="${esc(cfg.categoria_despesa_padrao || '')}" placeholder="Ex.: Compra de Matéria-Prima" ${canEdit ? '' : 'disabled'}></label>
          <label>Código Produto padrão (Fabricação)<input name="codigo_produto_fabricacao" value="${esc(cfg.codigo_produto_fabricacao || '')}" placeholder="Opcional (se vazio usa código da esquadria)" ${canEdit ? '' : 'disabled'}></label>
          <label>Código Produto padrão (Instalação)<input name="codigo_produto_instalacao" value="${esc(cfg.codigo_produto_instalacao || '')}" ${canEdit ? '' : 'disabled'}></label>
          <label>NCM padrão de esquadrias<input name="ncm_esquadria_padrao" value="${esc(cfg.ncm_esquadria_padrao || '76101000')}" ${canEdit ? '' : 'disabled'}></label>
          <label>Origem da Mercadoria<input name="origem_mercadoria_padrao" value="${esc(cfg.origem_mercadoria_padrao || '0 - Nacional')}" ${canEdit ? '' : 'disabled'}></label>
          <label>CFOP venda interna<input name="cfop_venda_interna" value="${esc(cfg.cfop_venda_interna || '')}" placeholder="Ex.: 5.101" ${canEdit ? '' : 'disabled'}></label>
          <label>CFOP remessa<input name="cfop_remessa" value="${esc(cfg.cfop_remessa || '')}" placeholder="Ex.: 5.949" ${canEdit ? '' : 'disabled'}></label>
          <label>Unidade padrão<input name="unidade_padrao" value="${esc(cfg.unidade_padrao || 'UN')}" ${canEdit ? '' : 'disabled'}></label>
          <label>Parcelas padrão<input name="parcelas_padrao" type="number" min="1" max="60" value="${esc(cfg.parcelas_padrao || 1)}" ${canEdit ? '' : 'disabled'}></label>
          <label>Prazo de vencimento (dias)<input name="prazo_vencimento_dias" type="number" min="0" max="365" value="${esc(cfg.prazo_vencimento_dias ?? 30)}" ${canEdit ? '' : 'disabled'}></label>
        </div>

        <h3>Equivalências de Categorias (EWGEST → OMIE)</h3>
        <div class="omieTableWrap"><table class="omieTable"><thead><tr><th>Grupo</th><th>Chave no EWGEST</th><th>Descrição exata da Categoria no OMIE</th></tr></thead><tbody>
          ${catsFat.map(c => `<tr data-eq-tipo="categoria_faturamento" data-eq-chave="${esc(c)}"><td>Faturamento</td><td><code>${esc(c)}</code></td><td><input data-eq-val value="${esc(findEq('categoria_faturamento', c).valor_omie || '')}" placeholder="Ex.: Venda de Esquadrias" ${canEdit ? '' : 'disabled'}></td></tr>`).join('')}
          ${catsDespesa.map(c => `<tr data-eq-tipo="categoria_despesa" data-eq-chave="${esc(c)}"><td>Despesa</td><td><code>${esc(c)}</code></td><td><input data-eq-val value="${esc(findEq('categoria_despesa', c).valor_omie || '')}" placeholder="Ex.: Fornecedores de Alumínio" ${canEdit ? '' : 'disabled'}></td></tr>`).join('')}
        </tbody></table></div>

        <div class="omieActions">
          <button type="submit" class="btn primary" ${canEdit ? '' : 'disabled'}>Salvar parâmetros e equivalências da empresa</button>
        </div>
      </form>`;
    }

    html += '</div>';
    root.innerHTML = html;
    bindBasicEvents();
    bindTabEvents();
  }

  function bindBasicEvents() {
    el('omieObraSelect')?.addEventListener('change', e => {
      state.obraId = e.target.value;
      void carregarTela();
    });
    el('omieTipoSelect')?.addEventListener('change', async e => {
      state.tipoId = e.target.value;
      state.templateAtual = state.companyId ? await loadTemplate(state.companyId, state.tipoId) : null;
      recomputarAnalise();
      render();
    });
    document.querySelectorAll('[data-omie-tab]').forEach(btn => {
      btn.addEventListener('click', () => {
        state.tab = btn.dataset.omieTab;
        render();
      });
    });
  }

  function baixarBlob(blob, fileName) {
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = fileName;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 30000);
  }

  async function registrarExportacao(modo, fileName, rows, report = {}) {
    const totalReais = rows.reduce((s, r) => s + Number(r.valor_conta ?? (Number(r.quantidade || 0) * Number(r.preco_unitario || 0)) ?? 0), 0);
    const totalCentavos = Math.round(totalReais * 100);
    const hash = await state.core.calcularHashLote(state.tipoId, state.obraId, rows);
    const opId = (crypto.randomUUID ? crypto.randomUUID() : `${Date.now()}-${Math.random()}`);
    const entry = {
      operacao_id: opId,
      obra_id: state.obraId,
      tipo_planilha: state.tipoId,
      modo_geracao: modo,
      arquivo_nome: fileName,
      linhas_geradas: rows.length,
      valor_total_centavos: totalCentavos,
      hash_lote: hash,
      exportado_em: new Date().toISOString(),
    };
    if (state.backendDisponivel) {
      try {
        await request('/rest/v1/rpc/ew_omie_registrar_exportacao', {
          method: 'POST',
          token: session.access_token,
          body: {
            p_empresa_id: state.companyId,
            p_obra_id: state.obraId,
            p_operacao_id: opId,
            p_tipo_planilha: state.tipoId,
            p_modo_geracao: modo,
            p_arquivo_nome: fileName,
            p_linhas_geradas: rows.length,
            p_valor_total_centavos: totalCentavos,
            p_hash_lote: hash,
            p_resumo: report,
          },
        });
      } catch {
        // Não bloqueia download já concluído
      }
    } else {
      const loc = readLocalStore(state.companyId);
      loc.exportacoes[state.obraId] = [entry, ...(loc.exportacoes[state.obraId] || [])].slice(0, 30);
      writeLocalStore(state.companyId, loc);
    }
    state.exportacoes = [entry, ...state.exportacoes].slice(0, 30);
  }

  function bindTabEvents() {
    el('omieTemplateInput')?.addEventListener('change', async e => {
      const file = e.target.files?.[0];
      if (!file || !state.core) return;
      try {
        const bytes = new Uint8Array(await file.arrayBuffer());
        const info = await state.core.inspecionarModeloOmie(bytes, state.tipoId);
        const rec = { fileName: file.name, bytes, info, salvoEm: new Date().toISOString() };
        await saveTemplate(state.companyId, state.tipoId, rec);
        state.templateAtual = rec;
        render();
        setFeedback(`Modelo "${file.name}" validado (aba ${info.aba}, linha de cabeçalho ${info.linhaCabecalho}, ${info.obrigatoriosMapeados}/${info.obrigatoriosTotal} colunas obrigatórias).`);
      } catch (err) {
        setFeedback('Erro ao validar modelo OMIE: ' + (err.message || err), true);
      }
    });

    el('omieTemplateClear')?.addEventListener('click', async () => {
      await deleteTemplate(state.companyId, state.tipoId);
      state.templateAtual = null;
      render();
      setFeedback('Modelo removido deste navegador.');
    });

    el('omieGerarOficial')?.addEventListener('click', async () => {
      if (!podeExportar() || !state.templateAtual || !state.linhasPrevias.length) return;
      try {
        const { blob, report } = await state.core.injetarNoModeloOmie(
          state.templateAtual.bytes,
          state.tipoId,
          state.linhasPrevias
        );
        const slugObra = String(state.obraData.obra.codigo || state.obraData.obra.nome || 'obra').replace(/[^a-zA-Z0-9_-]+/g, '_').slice(0, 36);
        const fileName = `OMIE_${state.tipoId}_${slugObra}_${new Date().toISOString().slice(0, 10)}.xlsx`;
        baixarBlob(blob, fileName);
        await registrarExportacao('modelo_oficial', fileName, state.linhasPrevias, { aba: report.aba, dimensao: report.dimensao });
        render();
        setFeedback(`Planilha oficial OMIE gerada (${report.linhasInjetadas} linha(s) na aba "${report.aba}", estrutura original preservada).`);
      } catch (err) {
        setFeedback('Não foi possível gerar a planilha oficial: ' + (err.message || err), true);
      }
    });

    el('omieGerarConferencia')?.addEventListener('click', async () => {
      if (!podeExportar() || !state.linhasPrevias.length) return;
      try {
        const blob = state.core.gerarPlanilhaConferenciaOmie(
          state.tipoId,
          { empresa: currentCompany?.nome || '', obra: `${state.obraData.obra.codigo || ''} ${state.obraData.obra.nome || ''}`.trim() },
          state.linhasPrevias,
          state.diagnostico?.pendencias || [],
          state.equivalencias || []
        );
        const slugObra = String(state.obraData.obra.codigo || state.obraData.obra.nome || 'obra').replace(/[^a-zA-Z0-9_-]+/g, '_').slice(0, 36);
        const fileName = `EWGEST_OMIE_Conferencia_${state.tipoId}_${slugObra}_${new Date().toISOString().slice(0, 10)}.xlsx`;
        baixarBlob(blob, fileName);
        await registrarExportacao('conferencia', fileName, state.linhasPrevias);
        render();
        setFeedback(`Planilha de conferência gerada (${state.linhasPrevias.length} linha(s)). Para importar direto no OMIE, anexe o .xlsx modelo oficial acima.`);
      } catch (err) {
        setFeedback('Erro ao gerar conferência: ' + (err.message || err), true);
      }
    });

    el('omieObraForm')?.addEventListener('submit', async e => {
      e.preventDefault();
      if (!podeConfigurar()) return;
      const fd = new FormData(e.target);
      const obraDados = Object.fromEntries([...fd.entries()].map(([k, v]) => [k, String(v).trim()]));
      const fornecedoresPayload = [];
      e.target.querySelectorAll('[data-omie-forn-id]').forEach(tr => {
        fornecedoresPayload.push({
          fornecedor_id: tr.dataset.omieFornId,
          cnpj_cpf: tr.querySelector('[data-f="cnpj_cpf"]')?.value.trim() || '',
          razao_social: tr.querySelector('[data-f="razao_social"]')?.value.trim() || '',
          omie_categoria_padrao: tr.querySelector('[data-f="omie_categoria_padrao"]')?.value.trim() || '',
        });
      });

      try {
        if (state.backendDisponivel) {
          const res = await request('/rest/v1/rpc/ew_omie_salvar_mapeamento_obra', {
            method: 'POST',
            token: session.access_token,
            body: {
              p_empresa_id: state.companyId,
              p_obra_id: state.obraId,
              p_obra_dados: obraDados,
              p_fornecedores: fornecedoresPayload,
              p_equivalencias: [],
            },
          });
          state.obraDados = res?.obra_dados || obraDados;
          state.fornecedoresDados = res?.fornecedores_dados || fornecedoresPayload;
        } else {
          const loc = readLocalStore(state.companyId);
          loc.obras[state.obraId] = obraDados;
          for (const f of fornecedoresPayload) loc.fornecedores[f.fornecedor_id] = f;
          writeLocalStore(state.companyId, loc);
          state.obraDados = obraDados;
          state.fornecedoresDados = Object.values(loc.fornecedores);
        }
        recomputarAnalise();
        render();
        setFeedback('Dados fiscais da obra e fornecedores salvos com sucesso.');
      } catch (err) {
        setFeedback('Erro ao salvar dados da obra: ' + (err.message || err), true);
      }
    });

    el('omieEmpresaForm')?.addEventListener('submit', async e => {
      e.preventDefault();
      if (!podeConfigurar()) return;
      const fd = new FormData(e.target);
      const cfg = Object.fromEntries([...fd.entries()].map(([k, v]) => [k, String(v).trim()]));
      const eqs = [];
      e.target.querySelectorAll('[data-eq-tipo]').forEach(tr => {
        const valor = tr.querySelector('[data-eq-val]')?.value.trim() || '';
        if (valor) {
          eqs.push({
            tipo: tr.dataset.eqTipo,
            chave_ewgest: tr.dataset.eqChave,
            valor_omie: valor,
            codigo_omie: '',
            ncm: '',
            unidade_omie: '',
            observacao: '',
          });
        }
      });

      try {
        if (state.backendDisponivel) {
          await request('/rest/v1/rpc/ew_omie_salvar_config_empresa', {
            method: 'POST',
            token: session.access_token,
            body: { p_empresa_id: state.companyId, p_dados: cfg },
          });
          if (state.obraId && eqs.length) {
            await request('/rest/v1/rpc/ew_omie_salvar_mapeamento_obra', {
              method: 'POST',
              token: session.access_token,
              body: {
                p_empresa_id: state.companyId,
                p_obra_id: state.obraId,
                p_obra_dados: {},
                p_fornecedores: [],
                p_equivalencias: eqs,
              },
            });
          }
          await carregarMapeamentos(state.companyId, state.obraId);
        } else {
          const loc = readLocalStore(state.companyId);
          loc.config_empresa = cfg;
          const keep = (loc.equivalencias || []).filter(x => !eqs.some(n => n.tipo === x.tipo && n.chave_ewgest === x.chave_ewgest));
          loc.equivalencias = [...keep, ...eqs];
          writeLocalStore(state.companyId, loc);
          state.configEmpresa = cfg;
          state.equivalencias = loc.equivalencias;
        }
        recomputarAnalise();
        render();
        setFeedback('Parâmetros e equivalências da empresa salvos com sucesso.');
      } catch (err) {
        setFeedback('Erro ao salvar parâmetros OMIE: ' + (err.message || err), true);
      }
    });
  }

  async function carregarTela() {
    const seq = ++state.seq;
    const compId = currentCompany?.id || null;
    if (!compId || !podeConsultar()) {
      render();
      return;
    }
    state.companyId = compId;
    state.carregando = true;
    render();
    try {
      state.core = await loadCore();
      const obras = obrasDisponiveis();
      if (!state.obraId || !obras.some(w => w.id === state.obraId)) {
        state.obraId = selectedWork?.id && obras.some(w => w.id === selectedWork.id)
          ? selectedWork.id
          : (obras[0]?.id || '');
      }
      await carregarMapeamentos(compId, state.obraId);
      state.obraData = state.obraId ? await carregarDadosObra(compId, state.obraId) : null;
      state.templateAtual = await loadTemplate(compId, state.tipoId);
      if (seq !== state.seq || currentCompany?.id !== compId) return;
      recomputarAnalise();
    } catch (err) {
      if (seq !== state.seq) return;
      setFeedback('Erro ao carregar integração OMIE: ' + (err.message || err), true);
    } finally {
      if (seq === state.seq) {
        state.carregando = false;
        render();
      }
    }
  }

  window.ewOmieIntegracao = {
    abrir: () => void carregarTela(),
    limpar: () => {
      state.seq++;
      state.carregando = false;
    },
    podeConsultar,
    podeConfigurar,
    podeExportar,
  };
})();
