/* EWGEST — Componente centralizado e reutilizável de indicação de carregamento e processamento.
 * Uso padrão para módulos atuais e funcionalidades futuras:
 *   - window.ewLoading.show(target, { trigger, timeoutMs, size })
 *   - window.ewLoading.hide(token)
 *   - await window.ewLoading.wrap(target, async () => { ... }, { trigger, timeoutMs })
 *   - window.ewLoading.guardAction(buttonOrForm, targetOrFn, asyncHandler, opts)
 *   - window.ewLoading.dotsHtml({ size: 'sm' | 'md' | 'lg' })
 */
(() => {
  'use strict';

  const DEFAULT_TIMEOUT_MS = 60000;
  const TRIGGER_WINDOW_MS = 280;
  const TABLE_TAGS = new Set(['TABLE', 'THEAD', 'TBODY', 'TFOOT', 'TR', 'TD', 'TH', 'COLGROUP']);
  const FORM_FILTER_TAGS = new Set(['INPUT', 'SELECT', 'TEXTAREA']);

  // Endpoints silenciosos/em segundo plano que não devem exibir indicador de carregamento.
  const SILENT_URL_PATTERNS = [
    /\/rpc\/ew_controlar_sessao_unica\b/i,
    /\/rpc\/ew_registrar_acesso_usuario\b/i,
  ];

  // Mapeamento de seções principais para seu container de conteúdo preferencial (evita bloquear filtros/barra lateral).
  const SECTION_PREFERRED_TARGET = {
    rhPage: '#rhConteudo',
    toolsPage: '#toolConteudo',
    auditoriaPage: '#auditConteudo',
    omiePage: '#omieContent',
    compras: '#comprasConteudo',
    financeiroEmpresa: '#corpConteudo',
    relatorios: '#reportTable',
  };

  let tokenSeq = 0;
  const activeTokens = new Map(); // tokenId -> { id, host, trigger, triggerKey, visualActive, lockActive, timer, closed }
  const hostStates = new Map(); // Element -> { count, overlay, track, addedRel, addedMin, prevAriaBusy, observer, isTall }
  const lockedTriggers = new Map(); // Element -> { count, prevAriaBusy }
  const lockedTriggerKeys = new Map(); // string -> count (mantém bloqueio mesmo se a tela re-renderizar durante operação em andamento)

  let lastInteraction = {
    trigger: null,
    origin: null,
    time: 0,
  };
  let scrollRepositionBound = false;
  let repositionRaf = 0;

  function sizeClass(size) {
    if (size === 'sm') return 'ew-dots ew-dots-sm';
    if (size === 'lg') return 'ew-dots ew-dots-lg';
    return 'ew-dots';
  }

  function escapeAttr(val) {
    return String(val ?? '').replace(/[&<>"']/g, (c) => (
      { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]
    ));
  }

  function dotsHtml(opts) {
    const o = opts || {};
    const cls = sizeClass(o.size);
    const label = escapeAttr(o.label || 'Processando');
    return `<span class="${cls}" role="status" aria-live="polite" aria-label="${label}"><span></span><span></span><span></span></span>`;
  }

  function createDots(opts) {
    const o = opts || {};
    const span = document.createElement('span');
    span.className = sizeClass(o.size);
    span.setAttribute('role', 'status');
    span.setAttribute('aria-live', 'polite');
    span.setAttribute('aria-label', o.label || 'Processando');
    for (let i = 0; i < 3; i++) {
      span.appendChild(document.createElement('span'));
    }
    return span;
  }

  function isVisibleElement(el) {
    if (!el || !(el instanceof Element) || !el.isConnected) return false;
    if (el.hidden || el.classList.contains('hidden')) return false;
    if (el.tagName === 'DIALOG' && !el.open) return false;
    try {
      const style = window.getComputedStyle(el);
      if (style.display === 'none' || style.visibility === 'hidden') return false;
    } catch {
      return false;
    }
    return true;
  }

  function isNeverOverlayTarget(el) {
    if (!el || !(el instanceof Element)) return true;
    if (el === document.documentElement || el === document.body) return true;
    if (el.id === 'workspaceNav' || el.closest('#workspaceNav')) return true;
    if (el.classList.contains('top') || el.closest('header.top')) return true;
    if (el.tagName === 'MAIN') return true;
    return false;
  }

  function normalizeHostElement(el) {
    if (!el || !(el instanceof Element) || !el.isConnected) return null;
    let candidate = el;
    if (TABLE_TAGS.has(candidate.tagName)) {
      candidate = candidate.closest('.finTableWrap, .omieTableWrap, .omiePreviewWrap, .tableWrap, .panel, section, dialog') || candidate.parentElement;
    }
    if (!candidate || isNeverOverlayTarget(candidate)) return null;
    // Evitar anexar overlay diretamente em elementos vazios/substituídos (input, select, button, img, svg, etc.)
    if (['INPUT', 'SELECT', 'TEXTAREA', 'BUTTON', 'IMG', 'SVG', 'CANVAS', 'VIDEO', 'HR', 'BR'].includes(candidate.tagName)) {
      candidate = candidate.closest('.modalbox, dialog[open], .panel, details.panel, .omieCard, .recebimentoNotaCard, section') || candidate.parentElement;
    }
    if (!candidate || isNeverOverlayTarget(candidate)) return null;
    return candidate;
  }

  function getElement(target) {
    if (!target) return null;
    if (typeof target === 'string') {
      try {
        return document.querySelector(target);
      } catch {
        return null;
      }
    }
    if (target instanceof Element) return target;
    return null;
  }

  function findOpenDialog() {
    const dialogs = document.querySelectorAll('dialog[open]');
    for (let i = dialogs.length - 1; i >= 0; i--) {
      if (isVisibleElement(dialogs[i])) return dialogs[i];
    }
    return null;
  }

  function findOpenModalBox() {
    const overlays = document.querySelectorAll('.modaloverlay:not(.hidden)');
    for (let i = overlays.length - 1; i >= 0; i--) {
      const ov = overlays[i];
      if (!isVisibleElement(ov)) continue;
      const box = ov.querySelector('.modalbox') || ov.firstElementChild;
      if (box && isVisibleElement(box)) return box;
    }
    return null;
  }

  function findActiveSection() {
    const main = document.querySelector('main');
    if (!main) return null;
    const sections = main.querySelectorAll(':scope > section:not(.hidden)');
    for (let i = sections.length - 1; i >= 0; i--) {
      const sec = sections[i];
      if (isVisibleElement(sec)) return sec;
    }
    return null;
  }

  function resolveTargetFromTrigger(origin, urlHint) {
    if (!origin || !origin.isConnected || isNeverOverlayTarget(origin)) return null;

    // Painel da diretoria (<dialog id="ewDiretoria">)
    const diretoria = origin.closest('#ewDiretoria');
    if (diretoria && diretoria.open) {
      if (origin.closest('#dirGalpoes') || origin.matches('[data-period], #dirData')) {
        return document.getElementById('dirGalpoes') || diretoria;
      }
      if (origin.id === 'dirExcel' || origin.id === 'dirObra') {
        return document.getElementById('dirResumo') || diretoria;
      }
      return diretoria;
    }

    // Modal fiscal OMIE (<dialog id="fiscalOmie">)
    const fiscal = origin.closest('#fiscalOmie');
    if (fiscal && fiscal.open) {
      const sec = fiscal.querySelector('section');
      return (sec && isVisibleElement(sec)) ? sec : fiscal;
    }

    // Outros dialogs ou modais
    const dlg = origin.closest('dialog[open]');
    if (dlg) return dlg;
    const modalBox = origin.closest('.modaloverlay:not(.hidden) .modalbox');
    if (modalBox) return modalBox;

    // Visão gerencial no dashboard (não bloqueia a lista de obras nem a navegação)
    if (origin.closest('#gerencialPanel')) {
      const gc = document.getElementById('gerencialConteudo');
      return (gc && isVisibleElement(gc)) ? gc : document.getElementById('gerencialPanel');
    }

    // Auditoria (conferência atual vs histórico)
    if (origin.id === 'auditHistorico' || origin.id === 'auditRegistrar') {
      const hist = document.getElementById('auditHistoricoConteudo');
      return (hist && isVisibleElement(hist)) ? hist : origin.closest('.panel');
    }
    if (origin.id === 'auditRefresh') {
      const aud = document.getElementById('auditConteudo');
      return (aud && isVisibleElement(aud)) ? aud : origin.closest('section');
    }

    // Sub-painéis expansíveis com saída dedicada (ex.: Financeiro Empresarial, DRE, Diretoria anual)
    const details = origin.closest('details.panel');
    if (details && isVisibleElement(details)) {
      const resultBox = details.querySelector('[id$="Resultado"], [id$="Result"]');
      if (resultBox && isVisibleElement(resultBox)) return resultBox;
      return details;
    }

    // Relatórios
    if (origin.closest('#relatorios')) {
      const tbl = document.getElementById('reportTable');
      const panel = tbl ? tbl.closest('.panel') : null;
      if (panel && isVisibleElement(panel)) return panel;
      if (tbl && isVisibleElement(tbl)) return tbl;
    }

    // RH e Ferramentas
    if (origin.closest('#rhPage')) {
      const c = document.getElementById('rhConteudo');
      if (c && isVisibleElement(c)) return c;
    }
    if (origin.closest('#toolsPage')) {
      const c = document.getElementById('toolConteudo');
      if (c && isVisibleElement(c)) return c;
    }

    // Compras
    if (origin.closest('#compras')) {
      const c = document.getElementById('comprasConteudo');
      if (c && isVisibleElement(c)) return c;
    }

    // Financeiro empresarial: aba ativa
    if (origin.closest('#financeiroEmpresa')) {
      const pane = origin.closest('.corpPane');
      if (pane && isVisibleElement(pane)) return pane;
      const activePane = document.querySelector('#financeiroEmpresa .corpPane:not(.hidden)');
      if (activePane && isVisibleElement(activePane)) return activePane;
      const c = document.getElementById('corpConteudo');
      if (c && isVisibleElement(c)) return c;
    }

    // Recebimento: painel específico ativo
    if (origin.closest('#recebimento')) {
      const sub = origin.closest('#ewComprasRecebimento, #finReceivePanel, #finPendingPanel, #finExpensePanel, #recebimentoHistoricoNotas, .recebimentoNotaCard');
      if (sub && isVisibleElement(sub)) return sub;
    }

    // Estoque: painel específico ativo
    if (origin.closest('#stock')) {
      const sub = origin.closest('#stockProducaoArea, #stockMateriaisPanel, #ewEstoqueEmpresaPainel, #ewTransferLocalPanel, #insumosTransferFormPanel');
      if (sub && isVisibleElement(sub)) return sub;
    }

    // OMIE: card ou conteúdo (preservando barra detalhada quando ativa)
    if (origin.closest('#omiePage')) {
      const card = origin.closest('.omieCard, .omieActionCard, .panel');
      if (card && isVisibleElement(card) && !card.querySelector('#omieProcessBar.busy')) return card;
      const c = document.getElementById('omieContent');
      if (c && isVisibleElement(c)) return c;
    }

    // Importação CEM
    if (origin.closest('#cemImport')) {
      const sub = origin.closest('#cemCatalogPanel, #cemObraReview, #cemObraChoices, .panel');
      if (sub && isVisibleElement(sub)) return sub;
    }

    // Genérico: tabela, painel ou seção mais próxima
    const tableWrap = origin.closest('.finTableWrap, .omieTableWrap, .omiePreviewWrap, .tableWrap');
    if (tableWrap && isVisibleElement(tableWrap)) return tableWrap;

    const panel = origin.closest('.panel, .omieCard, .recebimentoNotaCard');
    if (panel && isVisibleElement(panel) && !panel.matches('section#dashboard')) {
      // Se o botão estiver num cabeçalho fora do painel principal (ex.: #refresh), usa a seção
      return panel;
    }

    const sec = origin.closest('main > section:not(.hidden)');
    if (sec && isVisibleElement(sec)) return sec;

    // Fallback por URL se disponível
    if (urlHint) return resolveTargetFromEndpoint(urlHint);
    return null;
  }

  function resolveTargetFromEndpoint(urlHint) {
    const u = String(urlHint || '');
    const diretoria = document.getElementById('ewDiretoria');
    if (diretoria && diretoria.open && /ew_resultados_gerenciais/i.test(u)) {
      return document.getElementById('dirGalpoes') || diretoria;
    }
    const dash = document.getElementById('dashboard');
    if (dash && isVisibleElement(dash)) {
      const gerPanel = document.getElementById('gerencialPanel');
      if (gerPanel && isVisibleElement(gerPanel) &&
          /ew_estoque_valorizado_resumo|ew_resultados_gerenciais|ew_obra_faturamentos|ew_obra_despesas|ew_compras_notas_empresa/i.test(u)) {
        const gc = document.getElementById('gerencialConteudo');
        return (gc && isVisibleElement(gc)) ? gc : gerPanel;
      }
    }
    if (/ewgest-omie|ew_omie_/i.test(u)) {
      const fiscal = document.getElementById('fiscalOmie');
      if (fiscal && fiscal.open) return fiscal.querySelector('section') || fiscal;
      const oc = document.getElementById('omieContent');
      if (oc && isVisibleElement(oc)) return oc;
    }
    return null;
  }

  function resolveTarget(hint, urlHint) {
    // 1. Alvo explícito: se foi passado, respeita-o sem saltar para outra área caso esteja oculto.
    if (hint !== undefined && hint !== null) {
      const explicit = getElement(hint);
      return (explicit && isVisibleElement(explicit)) ? normalizeHostElement(explicit) : null;
    }

    // 2. Dialog aberto (ex.: Painel da Diretoria, Revisão Fiscal OMIE)
    const openDialog = findOpenDialog();
    if (openDialog) {
      if (openDialog.id === 'ewDiretoria') {
        const galp = document.getElementById('dirGalpoes');
        if (/ew_resultados_gerenciais/i.test(String(urlHint || '')) && galp && isVisibleElement(galp)) {
          return normalizeHostElement(galp);
        }
      }
      if (openDialog.id === 'fiscalOmie') {
        const sec = openDialog.querySelector('section');
        if (sec && isVisibleElement(sec)) return normalizeHostElement(sec);
      }
      return normalizeHostElement(openDialog);
    }

    // 3. Modal aberto (.modaloverlay:not(.hidden))
    const modalBox = findOpenModalBox();
    if (modalBox) {
      return normalizeHostElement(modalBox);
    }

    // 4. Contexto da última interação recente do usuário
    const now = Date.now();
    if (lastInteraction.origin && (now - lastInteraction.time) <= TRIGGER_WINDOW_MS) {
      const fromTrigger = resolveTargetFromTrigger(lastInteraction.origin, urlHint);
      if (fromTrigger && isVisibleElement(fromTrigger)) {
        return normalizeHostElement(fromTrigger);
      }
    }

    // 5. Endpoint específico (ex.: carga automática da Visão Gerencial no Dashboard)
    const fromEndpoint = resolveTargetFromEndpoint(urlHint);
    if (fromEndpoint && isVisibleElement(fromEndpoint)) {
      return normalizeHostElement(fromEndpoint);
    }

    // 6. Seção ativa em <main>
    const activeSec = findActiveSection();
    if (!activeSec) return null;
    if (activeSec.id === 'startup') {
      // A tela inicial #startup já exibe os três pontos animados do EWGEST; evita duplicar overlay.
      return null;
    }

    const prefSel = SECTION_PREFERRED_TARGET[activeSec.id];
    if (prefSel) {
      if (activeSec.id === 'financeiroEmpresa') {
        const activePane = activeSec.querySelector('.corpPane:not(.hidden)');
        if (activePane && isVisibleElement(activePane)) return normalizeHostElement(activePane);
      }
      const pref = document.querySelector(prefSel);
      if (pref && isVisibleElement(pref)) return normalizeHostElement(pref);
    }

    return normalizeHostElement(activeSec);
  }

  function updateTallOverlayPosition(host, state) {
    if (!host || !state || !state.overlay || !state.track || !host.isConnected) return;
    const rect = host.getBoundingClientRect();
    const vh = window.innerHeight || document.documentElement.clientHeight || 800;
    const tall = rect.height > Math.max(vh * 0.82, 520);
    state.isTall = tall;
    state.overlay.classList.toggle('ew-loading-tall', tall);
    if (!tall) {
      state.track.style.marginTop = '';
      return;
    }
    const visibleTop = Math.max(0, rect.top);
    const visibleBottom = Math.min(vh, rect.bottom);
    const visibleCenter = visibleBottom > visibleTop
      ? (visibleTop + visibleBottom) / 2
      : vh / 2;
    const offsetInHost = Math.round(visibleCenter - rect.top - 16);
    const clamped = Math.max(24, Math.min(Math.max(24, Math.round(rect.height - 56)), offsetInHost));
    state.track.style.marginTop = clamped + 'px';
  }

  function scheduleRepositionAll() {
    if (repositionRaf) return;
    repositionRaf = window.requestAnimationFrame(() => {
      repositionRaf = 0;
      let anyTall = false;
      for (const [host, state] of hostStates.entries()) {
        if (!host.isConnected) continue;
        updateTallOverlayPosition(host, state);
        if (state.isTall) anyTall = true;
      }
      if (!anyTall && scrollRepositionBound) {
        window.removeEventListener('scroll', scheduleRepositionAll, true);
        window.removeEventListener('resize', scheduleRepositionAll);
        scrollRepositionBound = false;
      }
    });
  }

  function ensureScrollListener() {
    if (scrollRepositionBound) return;
    scrollRepositionBound = true;
    window.addEventListener('scroll', scheduleRepositionAll, true);
    window.addEventListener('resize', scheduleRepositionAll);
  }

  function attachOverlay(host, size, label) {
    let state = hostStates.get(host);
    if (state) {
      state.count += 1;
      if (state.overlay.parentNode !== host && host.isConnected) {
        host.appendChild(state.overlay);
      }
      updateTallOverlayPosition(host, state);
      return state;
    }

    const computedPos = window.getComputedStyle(host).position;
    const addedRel = computedPos === 'static';
    if (addedRel) host.classList.add('ew-loading-rel');

    const rect = host.getBoundingClientRect();
    const addedMin = rect.height < 72 && !host.matches('dialog, .modalbox');
    if (addedMin) host.classList.add('ew-loading-min');

    const prevAriaBusy = host.getAttribute('aria-busy');
    host.setAttribute('aria-busy', 'true');

    const overlay = document.createElement('div');
    overlay.className = 'ew-loading-overlay';
    overlay.setAttribute('data-ew-loading-overlay', '1');

    const track = document.createElement('div');
    track.className = 'ew-loading-track';
    track.appendChild(createDots({ size: size || 'md', label: label || 'Processando' }));
    overlay.appendChild(track);

    host.appendChild(overlay);

    state = {
      count: 1,
      overlay,
      track,
      addedRel,
      addedMin,
      prevAriaBusy,
      observer: null,
      isTall: false,
    };

    // Mantém o indicador visível se o módulo limpar o conteúdo do container (innerHTML/replaceChildren) durante a carga.
    if (typeof MutationObserver === 'function') {
      const obs = new MutationObserver(() => {
        const cur = hostStates.get(host);
        if (!cur || cur.count <= 0) {
          obs.disconnect();
          return;
        }
        if (host.isConnected && cur.overlay.parentNode !== host) {
          host.appendChild(cur.overlay);
          updateTallOverlayPosition(host, cur);
        }
      });
      obs.observe(host, { childList: true });
      state.observer = obs;
    }

    hostStates.set(host, state);
    updateTallOverlayPosition(host, state);
    if (state.isTall) ensureScrollListener();
    return state;
  }

  function detachOverlay(host) {
    const state = hostStates.get(host);
    if (!state) return;
    state.count -= 1;
    if (state.count > 0) return;

    if (state.observer) {
      state.observer.disconnect();
      state.observer = null;
    }
    if (state.overlay && state.overlay.parentNode) {
      state.overlay.remove();
    }
    if (state.addedRel) host.classList.remove('ew-loading-rel');
    if (state.addedMin) host.classList.remove('ew-loading-min');
    if (state.prevAriaBusy === null) host.removeAttribute('aria-busy');
    else host.setAttribute('aria-busy', state.prevAriaBusy);

    hostStates.delete(host);

    if (hostStates.size === 0 && scrollRepositionBound) {
      window.removeEventListener('scroll', scheduleRepositionAll, true);
      window.removeEventListener('resize', scheduleRepositionAll);
      scrollRepositionBound = false;
    }
  }

  function isLockableTrigger(el) {
    if (!el || !(el instanceof Element) || !el.isConnected) return false;
    if (el.id === 'workspaceNav' || el.closest('#workspaceNav')) return false;
    if (FORM_FILTER_TAGS.has(el.tagName)) return false;
    return el.tagName === 'BUTTON' || el.tagName === 'FORM' || (el.tagName === 'INPUT' && el.type === 'submit');
  }

  function getTriggerKey(el) {
    if (!el || !(el instanceof Element)) return null;
    if (el.id) return 'id:' + el.id;
    const attrs = [];
    for (const attr of el.attributes) {
      if (attr.name.startsWith('data-') && !attr.name.startsWith('data-ew-')) {
        attrs.push(attr.name + '=' + attr.value);
      }
    }
    if (attrs.length) {
      const sec = el.closest('section[id], dialog[id], .modaloverlay[id]');
      return 'data:' + (sec?.id || '') + '|' + el.tagName + '|' + attrs.sort().join('&');
    }
    return null;
  }

  function lockTrigger(el) {
    if (!isLockableTrigger(el)) return { trigger: null, triggerKey: null };
    const cur = lockedTriggers.get(el);
    if (cur) {
      cur.count += 1;
    } else {
      const prevAriaBusy = el.getAttribute('aria-busy');
      el.setAttribute('aria-busy', 'true');
      if (el.tagName !== 'FORM') el.classList.add('ew-btn-busy');
      lockedTriggers.set(el, { count: 1, prevAriaBusy });
    }
    const triggerKey = getTriggerKey(el);
    if (triggerKey) {
      lockedTriggerKeys.set(triggerKey, (lockedTriggerKeys.get(triggerKey) || 0) + 1);
    }
    return { trigger: el, triggerKey };
  }

  function unlockTrigger(el, triggerKey) {
    if (el) {
      const cur = lockedTriggers.get(el);
      if (cur) {
        cur.count -= 1;
        if (cur.count <= 0) {
          if (cur.prevAriaBusy === null) el.removeAttribute('aria-busy');
          else el.setAttribute('aria-busy', cur.prevAriaBusy);
          el.classList.remove('ew-btn-busy');
          lockedTriggers.delete(el);
        }
      }
    }
    if (triggerKey) {
      const kCount = (lockedTriggerKeys.get(triggerKey) || 0) - 1;
      if (kCount <= 0) lockedTriggerKeys.delete(triggerKey);
      else lockedTriggerKeys.set(triggerKey, kCount);
    }
  }

  function isElementOrKeyLocked(el) {
    if (!el || !(el instanceof Element)) return false;
    if (lockedTriggers.has(el)) return true;
    const key = getTriggerKey(el);
    return Boolean(key && lockedTriggerKeys.has(key));
  }

  function isTriggerLocked(el) {
    if (!el || !(el instanceof Element)) return false;
    if (isElementOrKeyLocked(el)) return true;
    const btn = el.closest('button, input[type="submit"]');
    if (btn && isElementOrKeyLocked(btn)) return true;
    const form = el.closest('form');
    if (form && isElementOrKeyLocked(form)) return true;
    return false;
  }

  function dismissVisual(tokenOrId) {
    const id = typeof tokenOrId === 'number' ? tokenOrId : tokenOrId?.id;
    if (!id) return;
    const record = activeTokens.get(id);
    if (!record || !record.visualActive) return;
    record.visualActive = false;
    if (record.timer) {
      clearTimeout(record.timer);
      record.timer = null;
    }
    if (record.host) detachOverlay(record.host);
    // Se não houver trava de operação pendente, encerra o registro completamente.
    if (!record.lockActive) {
      record.closed = true;
      activeTokens.delete(id);
    }
  }

  function releaseLock(record) {
    if (!record || !record.lockActive) return;
    record.lockActive = false;
    unlockTrigger(record.trigger, record.triggerKey);
  }

  function show(target, opts) {
    const o = opts || {};
    const host = o.noOverlay ? null : resolveTarget(target, o.urlHint);
    const locked = o.trigger ? lockTrigger(getElement(o.trigger)) : { trigger: null, triggerKey: null };

    if (!host && !locked.trigger) {
      return { id: 0, target: null, hide() {}, dismissVisual() {}, touch() {} };
    }

    if (host) attachOverlay(host, o.size, o.label);

    const id = ++tokenSeq;
    const timeoutMs = Number.isFinite(o.timeoutMs) && o.timeoutMs > 0 ? o.timeoutMs : DEFAULT_TIMEOUT_MS;

    const record = {
      id,
      host,
      trigger: locked.trigger,
      triggerKey: locked.triggerKey,
      visualActive: Boolean(host),
      lockActive: Boolean(locked.trigger),
      closed: false,
      timer: null,
    };

    const armTimer = (ms) => {
      if (record.timer) clearTimeout(record.timer);
      if (!record.visualActive) return;
      const safeMs = Math.max(1500, Math.min(ms, 300000));
      // Timeout encerra apenas o indicador visual (evitando carregamento infinito),
      // sem liberar a proteção contra operações duplicadas ainda em andamento.
      record.timer = window.setTimeout(() => {
        dismissVisual(id);
      }, safeMs);
    };

    if (record.visualActive) armTimer(timeoutMs);
    activeTokens.set(id, record);

    return {
      id,
      target: host,
      hide() {
        hide(id);
      },
      dismissVisual() {
        dismissVisual(id);
      },
      touch(extraMs) {
        if (!record.closed && record.visualActive) {
          armTimer(Number.isFinite(extraMs) && extraMs > 0 ? extraMs : timeoutMs);
        }
      },
    };
  }

  function hide(tokenOrId) {
    const id = typeof tokenOrId === 'number' ? tokenOrId : tokenOrId?.id;
    if (!id) return;
    const record = activeTokens.get(id);
    if (!record || record.closed) return;
    dismissVisual(id);
    releaseLock(record);
    record.closed = true;
    activeTokens.delete(id);
  }

  function clearAll(scopeRoot, opts) {
    const root = getElement(scopeRoot);
    const releaseLocks = Boolean(opts && opts.releaseLocks === true);
    for (const [id, rec] of [...activeTokens.entries()]) {
      if (!root) {
        if (releaseLocks) hide(id);
        else dismissVisual(id);
        continue;
      }
      const inHost = rec.host && (rec.host === root || root.contains(rec.host) || !rec.host.isConnected);
      const inTrigger = rec.trigger && (rec.trigger === root || root.contains(rec.trigger) || !rec.trigger.isConnected);
      if (inHost || (releaseLocks && inTrigger)) {
        if (releaseLocks) hide(id);
        else dismissVisual(id);
      }
    }
  }

  async function wrap(target, fnOrPromise, opts) {
    const o = opts || {};
    const trig = o.trigger ? getElement(o.trigger) : null;
    if (trig && isTriggerLocked(trig)) return undefined;
    const token = show(target, o);
    try {
      const value = typeof fnOrPromise === 'function' ? fnOrPromise(token) : fnOrPromise;
      return await value;
    } finally {
      hide(token);
    }
  }

  function guardAction(triggerEl, targetOrFn, fn, opts) {
    const el = getElement(triggerEl);
    return async function guardedHandler(event) {
      const btn = el || event?.currentTarget || event?.target?.closest?.('button, form');
      if (btn && isTriggerLocked(btn)) {
        if (event && typeof event.preventDefault === 'function') event.preventDefault();
        return undefined;
      }
      const resolvedTarget = typeof targetOrFn === 'function' ? targetOrFn(event) : targetOrFn;
      return wrap(resolvedTarget, (token) => fn.call(this, event, token), { ...(opts || {}), trigger: btn });
    };
  }

  function isBusy(targetOrTrigger) {
    if (!targetOrTrigger) return hostStates.size > 0 || lockedTriggers.size > 0 || lockedTriggerKeys.size > 0;
    const el = getElement(targetOrTrigger);
    if (!el) return false;
    return hostStates.has(el) || isTriggerLocked(el);
  }

  function isSilentRequest(url, opts) {
    if (opts && (opts.silentLoading || opts.loading === false)) return true;
    const u = String(url || '');
    for (const rx of SILENT_URL_PATTERNS) {
      if (rx.test(u)) return true;
    }
    // Renovação silenciosa de token em segundo plano (quando não foi disparada por clique nem no startup).
    if (/\/auth\/v1\/token\?grant_type=refresh_token/i.test(u)) {
      const startup = document.getElementById('startup');
      const startupVisible = startup && isVisibleElement(startup);
      const recentRestoreClick = lastInteraction.trigger?.id === 'restoreSessionBtn' && (Date.now() - lastInteraction.time) < 1500;
      if (!startupVisible && !recentRestoreClick) return true;
    }
    return false;
  }

  function shouldDeferToOmieProcessBar(target, url) {
    if (!/ewgest-omie/i.test(String(url || ''))) return false;
    const fiscal = document.getElementById('fiscalOmie');
    if (fiscal && fiscal.open) return false;
    const bar = document.getElementById('omieProcessBar');
    if (!bar || !bar.classList.contains('busy') || !isVisibleElement(bar)) return false;
    // Se a barra detalhada de progresso do OMIE já está ativa, preserva visibilidade total dela sem cobri-la.
    if (!target || target.id === 'omieContent' || target.id === 'omiePage' || target.contains(bar)) {
      return true;
    }
    return false;
  }

  async function trackNetwork(meta, fn) {
    const m = meta || {};
    const url = String(m.url || '');
    if (isSilentRequest(url, m)) {
      return fn();
    }

    const now = Date.now();
    const recentTrigger = (lastInteraction.trigger && (now - lastInteraction.time) <= TRIGGER_WINDOW_MS)
      ? lastInteraction.trigger
      : null;

    const target = resolveTarget(m.target, url);
    const suppressOverlay = shouldDeferToOmieProcessBar(target, url);
    const timeoutMs = (Number.isFinite(m.timeoutMs) && m.timeoutMs > 0 ? m.timeoutMs : 30000) + 2500;

    const token = show(target, {
      noOverlay: suppressOverlay,
      trigger: m.trigger || recentTrigger,
      timeoutMs,
      urlHint: url,
      size: m.size,
    });

    try {
      return await fn();
    } finally {
      hide(token);
    }
  }

  // Captura interações do usuário para associar o carregamento à área correta e bloquear cliques duplicados.
  document.addEventListener('click', (ev) => {
    const raw = ev.target instanceof Element ? ev.target : null;
    if (!raw) return;

    // Cliques dentro do overlay ativo são absorvidos sem propagar.
    if (raw.closest('[data-ew-loading-overlay="1"]')) {
      ev.preventDefault();
      ev.stopImmediatePropagation();
      return;
    }

    const btn = raw.closest('button, input[type="submit"]');
    if (btn && isTriggerLocked(btn)) {
      ev.preventDefault();
      ev.stopImmediatePropagation();
      return;
    }

    lastInteraction = {
      trigger: btn && isLockableTrigger(btn) ? btn : null,
      origin: btn || raw,
      time: Date.now(),
    };
  }, true);

  document.addEventListener('submit', (ev) => {
    const form = ev.target instanceof HTMLFormElement ? ev.target : null;
    if (!form) return;
    const submitter = ev.submitter || form.querySelector('button[type="submit"], input[type="submit"]');
    if (isTriggerLocked(form) || (submitter && isTriggerLocked(submitter))) {
      ev.preventDefault();
      ev.stopImmediatePropagation();
      return;
    }
    lastInteraction = {
      trigger: submitter && isLockableTrigger(submitter) ? submitter : form,
      origin: submitter || form,
      time: Date.now(),
    };
  }, true);

  document.addEventListener('change', (ev) => {
    const raw = ev.target instanceof Element ? ev.target : null;
    if (!raw) return;
    lastInteraction = {
      trigger: null,
      origin: raw,
      time: Date.now(),
    };
  }, true);

  document.addEventListener('input', (ev) => {
    const raw = ev.target instanceof Element ? ev.target : null;
    if (!raw) return;
    lastInteraction = {
      trigger: null,
      origin: raw,
      time: Date.now(),
    };
  }, true);

  // Limpa apenas overlays visuais ao fechar qualquer <dialog>, mantendo travas de operações ainda em andamento.
  document.addEventListener('close', (ev) => {
    if (ev.target && ev.target.tagName === 'DIALOG') {
      clearAll(ev.target);
    }
  }, true);

  // Proteção extra: limpa apenas overlays visuais cujos containers foram desconectados do DOM.
  window.addEventListener('error', () => {
    for (const [id, rec] of [...activeTokens.entries()]) {
      if (rec.host && !rec.host.isConnected) dismissVisual(id);
    }
  });

  window.ewLoading = Object.freeze({
    dotsHtml,
    createDots,
    show,
    hide,
    dismissVisual,
    wrap,
    guardAction,
    isBusy,
    resolveTarget,
    clearAll,
    trackNetwork,
  });
})();
