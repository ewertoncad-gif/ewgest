/* EWGEST — Integração OMIE por obra:
   - Planilhas oficiais (.xlsx preservando formato original OMIE)
   - API oficial direta e bidirecional via Supabase Edge Function (ewgest-omie)
   Zero credenciais OMIE no frontend ou localStorage; trava permanente contra faturamento/NFS-e automáticos. */
(() => {
  'use strict';

  const el = id => document.getElementById(id);
  const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const money = v => Number(v || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

  let corePromise = null;
  let apiCorePromise = null;
  const loadCore = () => {
    if (!corePromise) corePromise = import('/assets/omie-xlsx.mjs?v=20261221a');
    return corePromise;
  };
  const loadApiCore = () => {
    if (!apiCorePromise) apiCorePromise = import('/assets/omie-api-core.mjs?v=20261221a');
    return apiCorePromise;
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
  const podeSincronizar = () => temFlagOmie('omie.sincronizar', () => podeConfigurar());
  const podeConfigurarCredenciais = () => temFlagOmie('omie.configurar_credenciais', () => typeof currentAccessLevel !== 'undefined' && Number(currentAccessLevel) === 1);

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
      // Fallback em memória se IndexedDB estiver indisponível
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
      // Ignora erro local
    }
  }

  // Fallback local seguro apenas para mapeamentos não sensíveis e estado simulado (NUNCA credenciais!)
  const lsKey = companyId => `ewgest_omie_cfg_v1_${companyId}`;
  const lsSimKey = companyId => `ewgest_omie_sim_api_v1_${companyId}`;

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

  function defaultApiEstado() {
    return {
      conexao: {
        configurada: false,
        modo_operacao: 'simulado',
        auth_tipo: 'app_key_secret',
        app_key_mascarada: '',
        secret_ref: '',
        ativo: true,
        permitir_escrita_omie: false,
        bloquear_faturamento_fiscal: true,
        ultimo_teste_em: null,
        ultimo_teste_ok: null,
        ultimo_teste_mensagem: '',
        ultimo_teste_latencia_ms: null,
        omie_empresa_nome: '',
        omie_empresa_cnpj: '',
        ultima_sincronizacao_em: null,
      },
      vinculos: [],
      pedidos_compra: [],
      ordens_servico: [],
      historico: [],
    };
  }

  function readSimState(companyId) {
    try {
      const raw = localStorage.getItem(lsSimKey(companyId));
      return raw ? { ...defaultApiEstado(), ...JSON.parse(raw) } : defaultApiEstado();
    } catch {
      return defaultApiEstado();
    }
  }
  function writeSimState(companyId, st) {
    try { localStorage.setItem(lsSimKey(companyId), JSON.stringify(st)); } catch { /* quota */ }
  }

  async function omieEdgeCall(payload) {
    await ensureSession();
    if (typeof request === 'function' && typeof API_BASE === 'undefined') {
      return request('/functions/v1/ewgest-omie', { method: 'POST', token: session.access_token, body: payload, timeoutMs: 30000 });
    }
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 30000);
    try {
      const resp = await fetch(API_BASE + '/functions/v1/ewgest-omie', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Accept: 'application/json',
          apikey: PUBLIC_KEY,
          Authorization: 'Bearer ' + session.access_token,
        },
        body: JSON.stringify(payload),
        signal: controller.signal,
        cache: 'no-store',
      });
      const txt = await resp.text();
      let data = {};
      try { data = txt ? JSON.parse(txt) : {}; } catch { throw Error('Resposta inválida da Edge Function OMIE (HTTP ' + resp.status + ').'); }
      if (!resp.ok) throw Error(data.error || data.message || 'Erro HTTP ' + resp.status);
      return data;
    } finally {
      clearTimeout(timer);
    }
  }

  const state = {
    companyId: null,
    obraId: '',
    tipoId: 'pedido_venda',
    tab: 'geracao',
    backendDisponivel: false,
    edgeDisponivel: false,
    carregando: false,
    syncBusy: false,
    core: null,
    apiCore: null,
    configEmpresa: {},
    obraDados: {},
    fornecedoresDados: [],
    equivalencias: [],
    exportacoes: [],
    apiEstado: defaultApiEstado(),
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

  async function carregarStatusApi(companyId, obraId) {
    try {
      const res = await omieEdgeCall({ acao: 'status', empresa_id: companyId, obra_id: obraId || null });
      if (res && res.conexao) {
        state.edgeDisponivel = true;
        state.apiEstado = {
          conexao: { ...defaultApiEstado().conexao, ...res.conexao },
          vinculos: Array.isArray(res.vinculos) ? res.vinculos : [],
          pedidos_compra: Array.isArray(res.pedidos_compra) ? res.pedidos_compra : [],
          ordens_servico: Array.isArray(res.ordens_servico) ? res.ordens_servico : [],
          historico: Array.isArray(res.historico) ? res.historico : [],
        };
        return;
      }
    } catch {
      // Edge Function ainda não publicada no ambiente atual → ativa modo demonstração segura
    }
    state.edgeDisponivel = false;
    state.apiEstado = readSimState(companyId);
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

  function renderStatusBadgeConexao(conn) {
    if (conn.modo_operacao === 'simulado' || !state.edgeDisponivel) {
      return conn.ultimo_teste_ok
        ? '<span class="omieBadge info">Simulação validada (Demo Diretoria)</span>'
        : '<span class="omieBadge info">Modo Simulado (Demo Diretoria)</span>';
    }
    if (conn.ultimo_teste_ok === true) return `<span class="omieBadge ok">Conectado (${esc(conn.modo_operacao)})</span>`;
    if (conn.ultimo_teste_ok === false) return '<span class="omieBadge err">Falha na conexão</span>';
    return conn.configurada
      ? `<span class="omieBadge warn">Configurada — testar conexão (${esc(conn.modo_operacao)})</span>`
      : '<span class="omieBadge warn">Não configurada</span>';
  }

  function renderTabApi(canSync, canCred) {
    const api = state.apiEstado || defaultApiEstado();
    const conn = api.conexao || defaultApiEstado().conexao;
    const obra = state.obraData.obra;
    const vinculosObra = api.vinculos.filter(v => !v.ewgest_id || v.ewgest_id === obra.id || v.entidade === 'fornecedor');
    const cliVinc = api.vinculos.find(v => v.entidade === 'cliente' && v.ewgest_id === obra.id);
    const projVinc = api.vinculos.find(v => v.entidade === 'projeto' && v.ewgest_id === obra.id);
    const pedidosObra = api.pedidos_compra.filter(p => !p.obra_id || p.obra_id === obra.id);
    const osObra = api.ordens_servico.filter(o => o.obra_id === obra.id);
    const valorSugeridoOs = state.obraData.precificacaoItens.reduce((s, x) => s + Number(x.instalacao_centavos || 0), 0) / 100 || 2500;

    return `
      <div class="omieCard">
        <h3>Status da Conexão API OMIE</h3>
        <div class="omieKpis">
          <div class="omieKpi"><small>Status da conexão</small><strong>${renderStatusBadgeConexao(conn)}</strong></div>
          <div class="omieKpi"><small>Empresa OMIE</small><strong>${esc(conn.omie_empresa_nome || 'Aguardando teste')}</strong></div>
          <div class="omieKpi"><small>Última sincronização</small><strong>${conn.ultima_sincronizacao_em ? esc(new Date(conn.ultima_sincronizacao_em).toLocaleString('pt-BR')) : 'Nunca'}</strong></div>
          <div class="omieKpi"><small>Cliente da obra no OMIE</small><strong>${cliVinc?.omie_id ? `<span class="omieBadge ok">ID ${cliVinc.omie_id}</span>` : '<span class="omieBadge warn">Não vinculado</span>'}</strong></div>
          <div class="omieKpi"><small>Projeto (Obra) no OMIE</small><strong>${projVinc?.omie_id ? `<span class="omieBadge ok">ID ${projVinc.omie_id}</span>` : '<span class="omieBadge warn">Não vinculado</span>'}</strong></div>
          <div class="omieKpi"><small>Faturamento / NFS-e automático</small><strong><span class="omieBadge ok">Bloqueado</span></strong></div>
        </div>
        <div class="omieSafetyNote">
          <strong>Proteção ativa:</strong> credenciais OMIE ficam protegidas exclusivamente no backend (<code>Supabase Edge Function ewgest-omie</code> + Secrets / AES-256-GCM). Nenhum lançamento financeiro, baixa ou emissão de NF-e/NFS-e é executado pela integração.
          ${!state.edgeDisponivel ? ' <strong>Ambiente atual em Modo Demonstração Segura</strong> (Edge Function ainda não publicada neste banco; ideal para apresentação à diretoria da GVG).' : ''}
        </div>
        <div class="omieActions">
          <button id="omieBtnTestarConexao" type="button" class="btn primary" ${!canSync || state.syncBusy ? 'disabled' : ''}>Testar conexão OMIE</button>
          <button id="omieBtnSyncClientes" type="button" class="btn secondary" ${!canSync || state.syncBusy ? 'disabled' : ''}>Sincronizar clientes e fornecedores</button>
        </div>
        ${conn.ultimo_teste_mensagem ? `<small class="muted">Último teste: ${esc(conn.ultimo_teste_mensagem)}${conn.ultimo_teste_latencia_ms ? ` (${conn.ultimo_teste_latencia_ms} ms)` : ''}</small>` : ''}
      </div>

      <div class="omieCard">
        <h3>Sincronização Bidirecional da Obra (${esc(obra.nome)})</h3>
        <div class="omieApiActions">
          <div class="omieActionCard">
            <div>
              <h4>1. Cadastrar cliente da obra no OMIE</h4>
              <p>Envia o cliente da obra via <code>UpsertClienteCpfCnpj</code> com código <code>EWGEST-CLI</code> (anti-duplicidade) reaproveitando os dados fiscais da Aba 3.</p>
            </div>
            <button id="omieBtnCadCliente" type="button" class="btn primary" ${!canSync || state.syncBusy ? 'disabled' : ''}>Cadastrar / atualizar cliente no OMIE</button>
          </div>
          <div class="omieActionCard">
            <div>
              <h4>2. Cadastrar obra como Projeto no OMIE</h4>
              <p>Cria ou atualiza o Projeto no OMIE (<code>IncluirProjeto</code> / <code>AlterarProjeto</code>) vinculado por <code>EWGEST-OBRA</code> para rastrear custos e compras.</p>
            </div>
            <button id="omieBtnCadProjeto" type="button" class="btn primary" ${!canSync || state.syncBusy ? 'disabled' : ''}>Cadastrar / atualizar projeto no OMIE</button>
          </div>
          <div class="omieActionCard">
            <div>
              <h4>3. Importar Pedidos de Compra da obra</h4>
              <p>Consulta <code>PesquisarPedCompra</code> no OMIE e importa para espelho controlado por obra, com bloqueio de duplicidade e sem alterar estoque físico.</p>
            </div>
            <button id="omieBtnImportarPC" type="button" class="btn secondary" ${!canSync || state.syncBusy ? 'disabled' : ''}>Consultar e importar pedidos de compra</button>
          </div>
        </div>
      </div>

      <form id="omieOsForm" class="omieCard">
        <h3>4. Enviar Ordem de Serviço ao OMIE (Etapa inicial 10 — sem faturar nem emitir NFS-e)</h3>
        <div class="omieGrid">
          <label>Referência única da OS *<input name="referencia" required value="${esc(`OS-${obra.codigo || obra.id.slice(0, 6)}-01`)}" ${canSync ? '' : 'disabled'}></label>
          <label>Descrição do serviço *<input name="descricao" required value="${esc(`Instalação técnica de esquadrias — Obra ${obra.nome}`)}" ${canSync ? '' : 'disabled'}></label>
          <label>Quantidade *<input name="quantidade" type="number" step="0.01" min="0.01" required value="1" ${canSync ? '' : 'disabled'}></label>
          <label>Valor unitário (R$) *<input name="valor_unitario" type="number" step="0.01" min="0.01" required value="${esc(valorSugeridoOs.toFixed(2))}" ${canSync ? '' : 'disabled'}></label>
          <label>Previsão<input name="data_previsao" type="date" value="${esc(obra.prazo_previsto || new Date().toISOString().slice(0, 10))}" ${canSync ? '' : 'disabled'}></label>
          <label>Código Serviço OMIE (opcional)<input name="codigo_servico_omie" placeholder="nCodServico" ${canSync ? '' : 'disabled'}></label>
        </div>
        <div class="omieActions">
          <button id="omieBtnEnviarOS" type="submit" class="btn primary" ${!canSync || state.syncBusy ? 'disabled' : ''}>Enviar Ordem de Serviço ao OMIE</button>
          <small class="muted">Requer cliente da obra vinculado (passo 1). Enviada sempre em etapa inicial sem faturamento.</small>
        </div>
      </form>

      <div class="omieCard">
        <h3>Pedidos de Compra importados do OMIE para a obra (${pedidosObra.length})</h3>
        ${pedidosObra.length ? `<div class="omieTableWrap"><table class="omieTable"><thead><tr><th>Nº Pedido</th><th>ID OMIE</th><th>Fornecedor</th><th>Previsão</th><th>Etapa</th><th>Itens</th><th>Valor</th></tr></thead><tbody>${pedidosObra.map(p => `<tr><td><strong>${esc(p.numero_pedido)}</strong></td><td>${esc(p.omie_n_cod_ped)}</td><td>${esc(p.fornecedor_nome)}${p.fornecedor_cnpj ? `<br><small>${esc(p.fornecedor_cnpj)}</small>` : ''}</td><td>${esc(p.data_previsao || '-')}</td><td>${esc(p.etapa || '-')}</td><td>${Array.isArray(p.itens) ? p.itens.length : 0}</td><td>${esc(money(Number(p.valor_total_centavos || 0) / 100))}</td></tr>`).join('')}</tbody></table></div>` : '<p class="muted">Nenhum pedido de compra importado do OMIE para esta obra ainda.</p>'}
      </div>

      <div class="omieCard">
        <h3>Ordens de Serviço enviadas ao OMIE (${osObra.length})</h3>
        ${osObra.length ? `<div class="omieTableWrap"><table class="omieTable"><thead><tr><th>Código Integração</th><th>Nº OS OMIE</th><th>Etapa</th><th>Valor</th><th>Status</th><th>Descrição</th></tr></thead><tbody>${osObra.map(o => `<tr><td><code>${esc(o.c_cod_int_os)}</code></td><td>${esc(o.omie_c_num_os || o.omie_n_cod_os || '-')}</td><td>${esc(o.etapa)}</td><td>${esc(money(Number(o.valor_total_centavos || 0) / 100))}</td><td><span class="omieBadge ok">${esc(o.status)}</span></td><td>${esc(o.descricao_servico)}</td></tr>`).join('')}</tbody></table></div>` : '<p class="muted">Nenhuma Ordem de Serviço enviada para esta obra ainda.</p>'}
      </div>

      <div class="omieCard">
        <h3>Vínculos e Equivalências EWGEST ↔ OMIE (${vinculosObra.length})</h3>
        ${vinculosObra.length ? `<div class="omieTableWrap"><table class="omieTable"><thead><tr><th>Entidade</th><th>Código Integração</th><th>ID OMIE</th><th>Documento / Chave</th><th>Referência</th><th>Status</th></tr></thead><tbody>${vinculosObra.slice(0, 25).map(v => `<tr><td>${esc(v.entidade)}</td><td><code>${esc(v.codigo_integracao)}</code></td><td><strong>${esc(v.omie_id || '-')}</strong></td><td>${esc(v.documento_chave || '-')}</td><td>${esc(v.nome_referencia || '-')}</td><td><span class="omieBadge ${v.status === 'erro' ? 'err' : 'ok'}">${esc(v.status || 'sincronizado')}</span></td></tr>`).join('')}</tbody></table></div>` : '<p class="muted">Nenhum vínculo sincronizado ainda.</p>'}
      </div>

      <div class="omieCard">
        <h3>Histórico de sincronizações API (${api.historico.length})</h3>
        ${api.historico.length ? `<div class="omieTableWrap"><table class="omieTable"><thead><tr><th>Data</th><th>Ação</th><th>Modo</th><th>Status</th><th>Resumo</th><th>Mensagem</th></tr></thead><tbody>${api.historico.map(h => `<tr><td>${esc(new Date(h.executado_em).toLocaleString('pt-BR'))}</td><td><code>${esc(h.acao)}</code></td><td>${esc(h.modo_operacao)}</td><td><span class="omieBadge ${h.status === 'erro' ? 'err' : 'ok'}">${esc(h.status)}</span></td><td>Proc: ${h.total_processados || 0} · Novos: ${h.total_criados || 0} · Dupl: ${h.total_duplicados_ignorados || 0}</td><td>${esc(h.mensagem)}</td></tr>`).join('')}</tbody></table></div>` : '<p class="muted">Nenhuma sincronização executada ainda.</p>'}
      </div>

      <form id="omieConexaoForm" class="omieCard">
        <h3>Configuração segura da conexão OMIE por empresa (restrito ao ADM)</h3>
        <p class="hint" style="margin:0">As credenciais reais nunca ficam no navegador nem são exibidas novamente após salvar. Prefira <strong>Supabase Secrets</strong> ou informe <code>App Key + App Secret</code> somente quando a Edge Function <code>ewgest-omie</code> estiver publicada no ambiente autorizado.</p>
        <div class="omieGrid">
          <label>Modo de operação
            <select name="modo_operacao" ${canCred ? '' : 'disabled'}>
              <option value="simulado" ${conn.modo_operacao === 'simulado' ? 'selected' : ''}>Simulado (Demonstração Diretoria GVG)</option>
              <option value="homologacao" ${conn.modo_operacao === 'homologacao' ? 'selected' : ''}>Homologação OMIE (Aplicativo Teste)</option>
              <option value="producao" ${conn.modo_operacao === 'producao' ? 'selected' : ''}>Produção OMIE (somente após autorização)</option>
            </select>
          </label>
          <label>Método de autenticação backend
            <select name="auth_tipo" ${canCred ? '' : 'disabled'}>
              <option value="supabase_secret" ${conn.auth_tipo === 'supabase_secret' ? 'selected' : ''}>Supabase Secrets (recomendado — zero segredo no banco)</option>
              <option value="app_key_secret" ${conn.auth_tipo === 'app_key_secret' ? 'selected' : ''}>App Key + App Secret (cifrado AES-256-GCM no backend)</option>
              <option value="bearer_token" ${conn.auth_tipo === 'bearer_token' ? 'selected' : ''}>Token do Aplicativo Bearer (cifrado AES-256-GCM)</option>
            </select>
          </label>
          <label>Referência Supabase Secret (se usar Secrets)<input name="secret_ref" value="${esc(conn.secret_ref || '')}" placeholder="Ex.: GVG_HOMOLOG" ${canCred ? '' : 'disabled'}></label>
          <label>App Key (gravada apenas no backend)<input name="app_key" type="password" autocomplete="off" placeholder="${conn.app_key_mascarada ? 'Atual: ' + esc(conn.app_key_mascarada) : 'Opcional em modo simulado'}" ${canCred ? '' : 'disabled'}></label>
          <label>App Secret / Bearer Token (nunca exibido)<input name="app_secret" type="password" autocomplete="off" placeholder="Deixe vazio para manter atual" ${canCred ? '' : 'disabled'}></label>
          <label style="display:flex;gap:8px;align-items:center;margin-top:22px"><input name="permitir_escrita_omie" type="checkbox" style="width:auto" ${conn.permitir_escrita_omie ? 'checked' : ''} ${canCred ? '' : 'disabled'}> Permitir envio de cadastros/OS ao OMIE</label>
        </div>
        <div class="omieActions">
          <button type="submit" class="btn secondary" ${canCred ? '' : 'disabled'}>Salvar configuração de conexão</button>
        </div>
      </form>`;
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
    const canSync = podeSincronizar();
    const canCred = podeConfigurarCredenciais();
    const conn = state.apiEstado?.conexao || defaultApiEstado().conexao;

    const persistBadge = state.backendDisponivel
      ? '<span class="omieBadge ok">Persistência: Supabase</span>'
      : '<span class="omieBadge info">Persistência local (aguardando migração SQL)</span>';

    let html = `<div class="omieWrap">
      <div class="omieCard">
        <div class="omieConnStrip">
          <div><strong>API OMIE:</strong> ${renderStatusBadgeConexao(conn)} ${conn.ultima_sincronizacao_em ? `<small class="muted"> · Última sync: ${esc(new Date(conn.ultima_sincronizacao_em).toLocaleString('pt-BR'))}</small>` : ''}</div>
          <div>${persistBadge}</div>
        </div>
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
        </div>
        <div class="omieTabs" role="tablist">
          <button type="button" class="omieTab ${state.tab === 'api' ? 'active' : ''}" data-omie-tab="api">API Direta OMIE</button>
          <button type="button" class="omieTab ${state.tab === 'geracao' ? 'active' : ''}" data-omie-tab="geracao">1. Geração de planilha</button>
          <button type="button" class="omieTab ${state.tab === 'obra' ? 'active' : ''}" data-omie-tab="obra">2. Cliente da obra e fornecedores</button>
          <button type="button" class="omieTab ${state.tab === 'empresa' ? 'active' : ''}" data-omie-tab="empresa">3. Parâmetros e equivalências</button>
        </div>
        <div id="omieFeedback" class="omieStatusLine" role="status" aria-live="polite"></div>
      </div>`;

    if (state.carregando) {
      html += '<div class="omieCard"><p class="muted">Carregando dados da obra, equivalências e status da API OMIE…</p></div></div>';
      root.innerHTML = html;
      bindBasicEvents();
      return;
    }

    if (!state.obraId || !state.obraData) {
      html += '<div class="omieCard"><p class="muted">Selecione uma obra acima para sincronizar pela API OMIE ou gerar planilhas oficiais.</p></div></div>';
      root.innerHTML = html;
      bindBasicEvents();
      return;
    }

    if (state.tab === 'api') {
      html += renderTabApi(canSync, canCred);
    } else if (state.tab === 'geracao') {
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
        <p class="hint" style="margin:0">Compartilhado automaticamente entre Planilhas OMIE e API Direta OMIE. No EWGEST a obra guarda apenas o nome textual (${esc(obra.cliente || 'não informado')}).</p>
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
          <label>Categoria de Serviço OMIE (OS)<input name="categoria_servico_padrao" value="${esc(cfg.categoria_servico_padrao || '')}" placeholder="Ex.: Prestação de Serviços" ${canEdit ? '' : 'disabled'}></label>
          <label>Categoria de Despesa padrão OMIE<input name="categoria_despesa_padrao" value="${esc(cfg.categoria_despesa_padrao || '')}" placeholder="Ex.: Compra de Matéria-Prima" ${canEdit ? '' : 'disabled'}></label>
          <label>Código Produto padrão (Fabricação)<input name="codigo_produto_fabricacao" value="${esc(cfg.codigo_produto_fabricacao || '')}" placeholder="Opcional" ${canEdit ? '' : 'disabled'}></label>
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

  async function executarAcaoApi(acao, extra = {}) {
    if (!podeSincronizar() || state.syncBusy || !state.apiCore) return;
    state.syncBusy = true;
    render();
    try {
      const conn = state.apiEstado?.conexao || defaultApiEstado().conexao;
      const usarSimulacao = !state.edgeDisponivel || conn.modo_operacao === 'simulado';
      const ctx = {
        obra: state.obraData.obra,
        obraDados: state.obraDados,
        configEmpresa: state.configEmpresa,
        fornecedores: state.obraData.fornecedores,
        fornecedoresDados: state.fornecedoresDados,
        osDados: extra.osDados,
      };

      if (usarSimulacao) {
        const res = state.apiCore.executarSimulacaoOmie(acao, ctx, state.apiEstado);
        state.apiEstado = res.estado;
        writeSimState(state.companyId, state.apiEstado);
        state.syncBusy = false;
        render();
        setFeedback(res.mensagem);
        return;
      }

      // Modo real (Homologação / Produção) via Supabase Edge Function ewgest-omie
      const opId = crypto.randomUUID ? crypto.randomUUID() : `${Date.now()}-${Math.random()}`;
      const body = { acao, empresa_id: state.companyId, obra_id: state.obraId, operacao_id: opId };

      if (acao === 'cadastrar_cliente_obra') {
        const req = state.apiCore.buildPayloadClienteOmie(ctx.obra, ctx.obraDados);
        body.payload = req.param;
      } else if (acao === 'cadastrar_obra_projeto') {
        const ja = state.apiEstado.vinculos.find(v => v.entidade === 'projeto' && v.ewgest_id === state.obraId);
        const req = state.apiCore.buildPayloadProjetoOmie(ctx.obra, ctx.obraDados, ja || null);
        body.call = req.call;
        body.payload = req.param;
      } else if (acao === 'enviar_ordem_servico') {
        const cliVinc = state.apiEstado.vinculos.find(v => v.entidade === 'cliente' && v.ewgest_id === state.obraId);
        const projVinc = state.apiEstado.vinculos.find(v => v.entidade === 'projeto' && v.ewgest_id === state.obraId);
        const ref = extra.osDados?.referencia || `OS-${ctx.obra.codigo || ctx.obra.id.slice(0, 6)}-01`;
        const codInt = state.apiCore.codigoIntegracao('ordem_servico', `${ctx.obra.id.slice(0, 8)}-${ref}`);
        const ja = state.apiEstado.vinculos.find(v => v.entidade === 'ordem_servico' && v.codigo_integracao === codInt);
        const req = state.apiCore.buildPayloadOrdemServicoOmie({
          obra: ctx.obra,
          obraDados: ctx.obraDados,
          configEmpresa: ctx.configEmpresa,
          clienteOmieId: cliVinc?.omie_id,
          projetoOmieId: projVinc?.omie_id,
          osDados: extra.osDados,
          vinculoExistente: ja || null,
        });
        body.call = req.call;
        body.payload = req.param;
      }

      const res = await omieEdgeCall(body);
      await carregarStatusApi(state.companyId, state.obraId);
      state.syncBusy = false;
      render();
      setFeedback(res?.mensagem || 'Sincronização OMIE concluída.');
    } catch (err) {
      state.syncBusy = false;
      render();
      const friendly = state.apiCore ? state.apiCore.traduzirErroOmie(err) : (err.message || String(err));
      setFeedback(friendly, true);
    }
  }

  function bindTabEvents() {
    // Eventos da aba API Direta OMIE
    el('omieBtnTestarConexao')?.addEventListener('click', () => void executarAcaoApi('testar_conexao'));
    el('omieBtnSyncClientes')?.addEventListener('click', () => void executarAcaoApi('sincronizar_clientes_fornecedores'));
    el('omieBtnCadCliente')?.addEventListener('click', () => void executarAcaoApi('cadastrar_cliente_obra'));
    el('omieBtnCadProjeto')?.addEventListener('click', () => void executarAcaoApi('cadastrar_obra_projeto'));
    el('omieBtnImportarPC')?.addEventListener('click', () => void executarAcaoApi('importar_pedidos_compra'));

    el('omieOsForm')?.addEventListener('submit', e => {
      e.preventDefault();
      const fd = new FormData(e.target);
      const osDados = Object.fromEntries([...fd.entries()].map(([k, v]) => [k, String(v).trim()]));
      void executarAcaoApi('enviar_ordem_servico', { osDados });
    });

    el('omieConexaoForm')?.addEventListener('submit', async e => {
      e.preventDefault();
      if (!podeConfigurarCredenciais()) return;
      const fd = new FormData(e.target);
      const modo = String(fd.get('modo_operacao') || 'simulado');
      const authTipo = String(fd.get('auth_tipo') || 'supabase_secret');
      const secretRef = String(fd.get('secret_ref') || '').trim();
      const appKey = String(fd.get('app_key') || '').trim();
      const appSecret = String(fd.get('app_secret') || '').trim();
      const permitirEscrita = fd.get('permitir_escrita_omie') === 'on';

      // Limpa imediatamente os campos sensíveis do DOM
      e.target.querySelectorAll('input[type="password"]').forEach(i => { i.value = ''; });

      if (!state.edgeDisponivel) {
        if (modo !== 'simulado' || appKey || appSecret) {
          setFeedback('Credenciais reais só são gravadas quando a Edge Function ewgest-omie estiver publicada no Supabase. Mantendo modo simulado seguro para demonstração.', true);
          return;
        }
        state.apiEstado.conexao = {
          ...state.apiEstado.conexao,
          modo_operacao: 'simulado',
          auth_tipo: authTipo,
          secret_ref: secretRef,
          permitir_escrita_omie: false,
        };
        writeSimState(state.companyId, state.apiEstado);
        render();
        setFeedback('Configuração salva em modo simulado seguro (zero credenciais armazenadas no navegador).');
        return;
      }

      try {
        const payload = {
          acao: 'salvar_conexao',
          empresa_id: state.companyId,
          modo_operacao: modo,
          auth_tipo: authTipo,
          secret_ref: secretRef,
          permitir_escrita_omie: permitirEscrita,
        };
        if (authTipo === 'bearer_token' && appSecret) payload.bearer_token = appSecret;
        if (authTipo === 'app_key_secret' && (appKey || appSecret)) {
          payload.app_key = appKey;
          payload.app_secret = appSecret;
        }
        const res = await omieEdgeCall(payload);
        await carregarStatusApi(state.companyId, state.obraId);
        render();
        setFeedback(res?.mensagem || 'Configuração de conexão OMIE salva no backend.');
      } catch (err) {
        setFeedback('Erro ao salvar conexão OMIE: ' + (err.message || err), true);
      }
    });

    // Eventos das abas de Planilhas (100% preservados)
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
      const [core, apiCore] = await Promise.all([loadCore(), loadApiCore()]);
      state.core = core;
      state.apiCore = apiCore;
      const obras = obrasDisponiveis();
      if (!state.obraId || !obras.some(w => w.id === state.obraId)) {
        state.obraId = selectedWork?.id && obras.some(w => w.id === selectedWork.id)
          ? selectedWork.id
          : (obras[0]?.id || '');
      }
      await Promise.all([
        carregarMapeamentos(compId, state.obraId),
        carregarStatusApi(compId, state.obraId),
      ]);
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
      state.syncBusy = false;
    },
    podeConsultar,
    podeConfigurar,
    podeExportar,
    podeSincronizar,
    podeConfigurarCredenciais,
  };
})();
