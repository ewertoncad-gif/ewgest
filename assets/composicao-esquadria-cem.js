/* EWGEST — Composição individual das esquadrias via CEM, consulta,
 * recuperação segura de obras legadas e aviso de estoque físico zerado na liberação.
 *
 * Regras preservadas:
 *  - Não altera códigos visíveis de esquadrias, tipologias, financeiro ou integração OMIE.
 *  - Aviso de estoque na liberação é informativo (não bloqueante) e não baixa/reserva estoque.
 *  - Reaproveita window.ewLoading (3 pontos animados) e protege contra respostas obsoletas.
 */
(() => {
  'use strict';

  const el = (id) => document.getElementById(id);
  const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => (
    { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]
  ));
  const fmtNum = (n, max = 3) => (
    n === null || n === undefined || !Number.isFinite(Number(n))
      ? '—'
      : Number(n).toLocaleString('pt-BR', { maximumFractionDigits: max })
  );

  let corePromise = null;
  function getCore() {
    if (!corePromise) corePromise = import('/assets/composicao-esquadria-cem-core.mjs?v=20261230b');
    return corePromise;
  }

  // Cópia síncrona enxuta da extração para enriquecer payload imediatamente na análise do ZIP,
  // mantendo 100% de paridade com assets/composicao-esquadria-cem-core.mjs.
  function roundNum(n, dec) {
    const f = 10 ** dec;
    return Math.round((Number(n) + Number.EPSILON) * f) / f;
  }

  function enriquecerEsquadriasImportacao(parsedCem, opts = {}) {
    const incluirPerfis = opts.incluirPerfis !== false;
    const incluirAcessorios = opts.incluirAcessorios !== false;
    // O fluxo CEM atual importa apenas perfis (OBCALCP) e acessórios (OBCALCA), sem confirmar
    // vidros ou outros componentes; só marca COMPLETA com confirmação explícita de composição integral.
    const composicaoIntegralConfirmada = opts.composicaoIntegralConfirmada === true;
    const valid = Array.isArray(parsedCem?.valid) ? parsedCem.valid : [];
    const esqs = Array.isArray(parsedCem?.esquadriasPayload) ? parsedCem.esquadriasPayload : [];
    if (!valid.length || valid.length !== esqs.length) return esqs;

    const perfByCode = new Map();
    for (const p of parsedCem.perfCatalog || []) {
      const c = cemNome(p.CODPERF);
      if (c && !perfByCode.has(c)) perfByCode.set(c, p);
    }
    const aceByCode = new Map();
    for (const a of parsedCem.acesCatalog || []) {
      const c = cemNome(a.CODACES);
      if (c && !aceByCode.has(c)) aceByCode.set(c, a);
    }

    const profByItem = new Map();
    for (const m of parsedCem.profMovs || []) {
      const k = String(m.ITEMOBRA ?? '').trim();
      if (!k) continue;
      if (!profByItem.has(k)) profByItem.set(k, []);
      profByItem.get(k).push(m);
    }
    const aceByItem = new Map();
    for (const m of parsedCem.aceMovs || []) {
      const k = String(m.ITEMOBRA ?? '').trim();
      if (!k) continue;
      if (!aceByItem.has(k)) aceByItem.set(k, []);
      aceByItem.get(k).push(m);
    }

    return esqs.map((esq, idx) => {
      const row = valid[idx];
      const itemobra = String(row.ITEMOBRA ?? '').trim();
      const qtdEsq = Number(esq.quantidade);
      const qtdValida = Number.isSafeInteger(qtdEsq) && qtdEsq >= 1;
      const rawPerfis = profByItem.get(itemobra) || [];
      const rawAces = aceByItem.get(itemobra) || [];

      if (!rawPerfis.length && !rawAces.length) {
        return {
          ...esq,
          cem_itemobra: itemobra,
          composicao_status: 'NAO_IMPORTADA',
          composicao_integral_confirmada: false,
          composicao: [],
        };
      }

      let parcial = !composicaoIntegralConfirmada
        || (!incluirPerfis && rawPerfis.length > 0)
        || (!incluirAcessorios && rawAces.length > 0);
      const grouped = new Map();

      if (incluirPerfis) {
        for (const mov of rawPerfis) {
          const codigo = cemNome(mov.CODPERF);
          if (!codigo) { parcial = true; continue; }
          const cat = perfByCode.get(codigo) || null;
          if (!cat) parcial = true;
          const fabricante = cemNome(cat?.REF);
          const descricao = String(cat?.DESCRICAO || '').trim();
          const varInfo = cemVarPerfil(mov);
          const rawQty = mov.QTDE === '' || mov.QTDE == null ? NaN : Number(mov.QTDE);
          const qtyOk = Number.isFinite(rawQty) && rawQty >= 0;
          if (!qtyOk) parcial = true;
          const rawTam = mov.TAM === '' || mov.TAM == null ? NaN : Number(mov.TAM);
          const tamOk = Number.isFinite(rawTam) && rawTam >= 0 && rawTam <= 100000;
          if (!tamOk) parcial = true;
          const comprimento = tamOk ? roundNum(rawTam, 3) : null;
          const key = ['perfil', codigo, fabricante, varInfo.acabamento, varInfo.cor, varInfo.codigo_cor, 'CORTE', comprimento === null ? 'NULL' : String(comprimento)].join('|');
          if (!grouped.has(key)) {
            grouped.set(key, {
              tipo: 'perfil', codigo_cem: codigo, fabricante_cem: fabricante, descricao_cem: descricao,
              acabamento: varInfo.acabamento, cor: varInfo.cor, codigo_cor: varInfo.codigo_cor,
              unidade: 'CORTE', comprimento_corte_mm: comprimento,
              quantidade_calculo_total: qtyOk ? 0 : null, linhas_calculo: 0, _qtyInvalida: !qtyOk,
            });
          }
          const entry = grouped.get(key);
          entry.linhas_calculo += 1;
          if (qtyOk && !entry._qtyInvalida) entry.quantidade_calculo_total = roundNum((entry.quantidade_calculo_total || 0) + rawQty, 4);
          else { entry._qtyInvalida = true; entry.quantidade_calculo_total = null; }
        }
      }

      if (incluirAcessorios) {
        for (const mov of rawAces) {
          const codigo = cemNome(mov.CODACES);
          if (!codigo) { parcial = true; continue; }
          const cat = aceByCode.get(codigo) || null;
          if (!cat) parcial = true;
          const fabricante = cemNome(cat?.REF);
          const descricao = String(cat?.DESCRICAO || '').trim();
          const varInfo = cemVarAcessorio(mov);
          const unidade = cemNome(mov.UNID || cat?.UNID) || 'PC';
          const rawQty = mov.QTDE === '' || mov.QTDE == null ? NaN : Number(mov.QTDE);
          const qtyOk = Number.isFinite(rawQty) && rawQty >= 0;
          if (!qtyOk) parcial = true;
          const key = ['acessorio', codigo, fabricante, varInfo.acabamento, varInfo.cor, varInfo.codigo_cor, unidade, 'NULL'].join('|');
          if (!grouped.has(key)) {
            grouped.set(key, {
              tipo: 'acessorio', codigo_cem: codigo, fabricante_cem: fabricante, descricao_cem: descricao,
              acabamento: varInfo.acabamento, cor: varInfo.cor, codigo_cor: varInfo.codigo_cor,
              unidade, comprimento_corte_mm: null,
              quantidade_calculo_total: qtyOk ? 0 : null, linhas_calculo: 0, _qtyInvalida: !qtyOk,
            });
          }
          const entry = grouped.get(key);
          entry.linhas_calculo += 1;
          if (qtyOk && !entry._qtyInvalida) entry.quantidade_calculo_total = roundNum((entry.quantidade_calculo_total || 0) + rawQty, 4);
          else { entry._qtyInvalida = true; entry.quantidade_calculo_total = null; }
        }
      }

      const itens = [...grouped.values()]
        .sort((a, b) =>
          a.tipo.localeCompare(b.tipo) ||
          a.codigo_cem.localeCompare(b.codigo_cem, 'pt-BR') ||
          a.cor.localeCompare(b.cor, 'pt-BR') ||
          ((a.comprimento_corte_mm ?? -1) - (b.comprimento_corte_mm ?? -1))
        )
        .map(({ _qtyInvalida, ...item }) => ({
          ...item,
          quantidade_calculo_unitaria:
            qtdValida && item.quantidade_calculo_total !== null
              ? roundNum(item.quantidade_calculo_total / qtdEsq, 6)
              : null,
        }));

      const status = !itens.length
        ? (parcial ? 'PARCIAL' : 'NAO_IMPORTADA')
        : (parcial ? 'PARCIAL' : 'COMPLETA');

      return {
        ...esq,
        cem_itemobra: itemobra,
        composicao_status: status,
        composicao_integral_confirmada: status === 'COMPLETA' && composicaoIntegralConfirmada,
        composicao: itens,
      };
    });
  }

  function isRpcAusente(err) {
    const msg = String(err?.message || '');
    const code = String(err?.code || '');
    return code === 'PGRST202' || code === '42883' || /Could not find the function|does not exist|404/i.test(msg);
  }

  // ==========================================================================
  // 1. MODAL DE CONSULTA DA COMPOSIÇÃO INDIVIDUAL DA ESQUADRIA
  // ==========================================================================
  let consultaSeq = 0;

  function garantirModais() {
    if (!el('esqCompOverlay')) {
      const ov = document.createElement('div');
      ov.id = 'esqCompOverlay';
      ov.className = 'modaloverlay hidden';
      ov.setAttribute('role', 'presentation');
      ov.innerHTML = `
        <div class="panel modalbox esqCompDialog" role="dialog" aria-modal="true" aria-labelledby="esqCompTitle">
          <div class="esqCompHeader">
            <div>
              <h2 id="esqCompTitle">Composição de materiais</h2>
              <p id="esqCompSubtitle" class="muted" style="margin:4px 0 0"></p>
            </div>
            <button id="esqCompCloseTop" type="button" class="btn secondary">Fechar</button>
          </div>
          <div id="esqCompBody" style="min-height:80px"></div>
          <div class="modalbuttons">
            <button id="esqCompClose" type="button" class="btn secondary">Fechar</button>
          </div>
        </div>
      `;
      document.body.appendChild(ov);
      el('esqCompClose').addEventListener('click', fecharConsulta);
      el('esqCompCloseTop').addEventListener('click', fecharConsulta);
      ov.addEventListener('click', (ev) => { if (ev.target === ov) fecharConsulta(); });
    }

    if (!el('esqCompLegacyOverlay')) {
      const ov = document.createElement('div');
      ov.id = 'esqCompLegacyOverlay';
      ov.className = 'modaloverlay hidden';
      ov.setAttribute('role', 'presentation');
      ov.innerHTML = `
        <div class="panel modalbox esqCompDialog" role="dialog" aria-modal="true" aria-labelledby="esqCompLegacyTitle">
          <div class="esqCompHeader">
            <div>
              <h2 id="esqCompLegacyTitle">Recuperar composição da obra pelo ZIP original</h2>
              <p id="esqCompLegacyWork" class="muted" style="margin:4px 0 0"></p>
            </div>
            <button id="esqCompLegacyCloseTop" type="button" class="btn secondary">Fechar</button>
          </div>
          <p class="hint">Selecione o arquivo ZIP original exportado pelo CEM para preencher a composição individual das esquadrias desta obra. Somente correspondências inequívocas serão vinculadas; estoque físico, financeiro, orçamento, liberações e históricos permanecem intocados.</p>
          <div style="display:flex;flex-wrap:wrap;gap:10px;align-items:center;margin:12px 0">
            <input id="esqCompLegacyFile" type="file" accept=".zip,application/zip" style="max-width:100%">
            <button id="esqCompLegacyAnalyze" type="button" class="btn secondary">Analisar ZIP</button>
          </div>
          <div id="esqCompLegacyStatus" class="hint" role="status" aria-live="polite"></div>
          <div id="esqCompLegacyPreview"></div>
          <div class="modalbuttons">
            <button id="esqCompLegacyClose" type="button" class="btn secondary">Cancelar</button>
            <button id="esqCompLegacySave" type="button" class="btn primary" disabled>Salvar composições vinculadas</button>
          </div>
        </div>
      `;
      document.body.appendChild(ov);
      el('esqCompLegacyClose').addEventListener('click', fecharRecuperacaoLegado);
      el('esqCompLegacyCloseTop').addEventListener('click', fecharRecuperacaoLegado);
      el('esqCompLegacyAnalyze').addEventListener('click', analisarZipLegado);
      el('esqCompLegacySave').addEventListener('click', salvarRecuperacaoLegado);
      el('esqCompLegacyFile').addEventListener('change', () => {
        legacyState.analise = null;
        legacyState.opId = null;
        el('esqCompLegacyPreview').replaceChildren();
        el('esqCompLegacySave').disabled = true;
        el('esqCompLegacyStatus').textContent = el('esqCompLegacyFile').files?.length
          ? 'Arquivo selecionado. Clique em “Analisar ZIP”.'
          : '';
      });
      ov.addEventListener('click', (ev) => { if (ev.target === ov) fecharRecuperacaoLegado(); });
    }
  }

  function fecharConsulta() {
    consultaSeq++;
    const ov = el('esqCompOverlay');
    if (ov) {
      ov.classList.add('hidden');
      window.ewLoading?.clearAll(ov);
    }
  }

  function statusBadge(status) {
    if (status === 'COMPLETA') return '<span class="esqCompBadge ok">Composição completa</span>';
    if (status === 'PARCIAL') return '<span class="esqCompBadge warn">Composição parcial</span>';
    return '<span class="esqCompBadge muted">Composição não importada</span>';
  }

  async function abrirConsulta(esquadriaId) {
    if (!session || !currentCompany?.id || !temPermissao('obras.consultar')) return;
    const item = elements.find((e) => e.id === esquadriaId && e.empresa_id === currentCompany.id);
    if (!item) return;

    garantirModais();
    const seq = ++consultaSeq;
    const empresaId = currentCompany.id;
    const ov = el('esqCompOverlay');
    const body = el('esqCompBody');

    el('esqCompSubtitle').textContent =
      `${item.codigo} · ${fmtNum(item.largura_mm, 1)} × ${fmtNum(item.altura_mm, 1)} mm · ${Number(item.quantidade) || 0} un.`;
    body.replaceChildren();
    ov.classList.remove('hidden');

    const run = async () => {
      try {
        await ensureSession();
        if (seq !== consultaSeq || !session || currentCompany?.id !== empresaId || ov.classList.contains('hidden')) return;
        const res = await request('/rest/v1/rpc/ew_consultar_composicao_esquadria', {
          method: 'POST',
          token: session.access_token,
          timeoutMs: 20000,
          loadingTarget: body,
          body: { p_empresa_id: empresaId, p_esquadria_id: item.id },
        });
        if (seq !== consultaSeq || !session || currentCompany?.id !== empresaId || ov.classList.contains('hidden')) return;

        const esq = res?.esquadria || {};
        const itens = Array.isArray(res?.itens) ? res.itens : [];
        const perfis = itens.filter((x) => x.tipo === 'perfil');
        const aces = itens.filter((x) => x.tipo === 'acessorio');

        const metaHtml = `
          <div class="esqCompMeta">
            ${statusBadge(esq.composicao_status)}
            ${esq.cem_itemobra ? `<span class="esqCompBadge info">Origem CEM · Item ${esc(esq.cem_itemobra)}</span>` : ''}
            ${esq.variante_assinatura_curta ? `<span class="esqCompBadge muted" title="Identificador interno da variante técnica (não altera o código exibido da esquadria)">Variante interna v${Number(esq.variante_versao || 1)} · ${esc(esq.variante_assinatura_curta)}</span>` : ''}
          </div>
        `;

        if (!itens.length) {
          body.innerHTML = metaHtml + `
            <p class="muted">Composição não importada para esta esquadria.</p>
            <p class="hint">Obras importadas anteriormente mantêm seu histórico preservado. Se o administrador possuir o ZIP original do CEM, é possível preencher a composição na tela da obra sem alterar estoque, financeiro ou liberações.</p>
          `;
          return;
        }

        const renderPerfis = () => !perfis.length
          ? '<p class="hint">Nenhum perfil listado nesta esquadria.</p>'
          : `<div class="esqCompTableWrap"><table class="esqCompTable">
              <thead><tr>
                <th>Código</th><th>Descrição</th><th>Acabamento / Cor</th>
                <th>Corte (mm)</th><th>Qtd. cálculo (total)</th><th>Qtd. unitária</th><th>Vínculo</th>
              </tr></thead>
              <tbody>
                ${perfis.map((p) => `<tr>
                  <td><strong>${esc(p.codigo_catalogo || p.codigo_cem)}</strong>${p.fabricante ? `<br><span class="hint">${esc(p.fabricante)}</span>` : ''}</td>
                  <td>${esc(p.descricao || '—')}</td>
                  <td>${esc(p.cor)}${p.acabamento && p.acabamento !== p.cor ? ' · ' + esc(p.acabamento) : ''}</td>
                  <td>${p.comprimento_corte_mm !== null ? esc(fmtNum(p.comprimento_corte_mm, 1)) + ' mm' : '—'}</td>
                  <td>${fmtNum(p.quantidade_calculo_total, 3)} ${esc(p.unidade || 'CORTE')}</td>
                  <td>${fmtNum(p.quantidade_calculo_unitaria, 3)}</td>
                  <td>${p.status_vinculo === 'VINCULADO' ? '<span class="esqCompBadge ok">Catalogado</span>' : '<span class="esqCompBadge warn">Sem vínculo</span>'}</td>
                </tr>`).join('')}
              </tbody>
            </table></div>`;

        const renderAces = () => !aces.length
          ? '<p class="hint">Nenhum acessório listado nesta esquadria.</p>'
          : `<div class="esqCompTableWrap"><table class="esqCompTable">
              <thead><tr>
                <th>Código</th><th>Descrição</th><th>Cor / Acabamento</th>
                <th>Qtd. cálculo (total)</th><th>Qtd. unitária</th><th>Vínculo</th>
              </tr></thead>
              <tbody>
                ${aces.map((a) => `<tr>
                  <td><strong>${esc(a.codigo_catalogo || a.codigo_cem)}</strong>${a.fabricante ? `<br><span class="hint">${esc(a.fabricante)}</span>` : ''}</td>
                  <td>${esc(a.descricao || '—')}</td>
                  <td>${esc(a.cor)}</td>
                  <td>${fmtNum(a.quantidade_calculo_total, 3)} ${esc(a.unidade || 'PC')}</td>
                  <td>${fmtNum(a.quantidade_calculo_unitaria, 3)}</td>
                  <td>${a.status_vinculo === 'VINCULADO' ? '<span class="esqCompBadge ok">Catalogado</span>' : '<span class="esqCompBadge warn">Sem vínculo</span>'}</td>
                </tr>`).join('')}
              </tbody>
            </table></div>`;

        body.innerHTML = metaHtml +
          '<h3>Perfis (peças de corte do cálculo CEM)</h3>' +
          '<p class="hint">Os valores abaixo representam peças/cortes do cálculo técnico do CEM e não equivalem a barras comerciais nem a baixa de estoque físico.</p>' +
          renderPerfis() +
          '<h3>Acessórios</h3>' +
          renderAces() +
          (esq.composicao_status === 'PARCIAL'
            ? '<p class="hint">Atenção: esta composição está marcada como parcial (contempla apenas os perfis e acessórios importados, podendo haver itens sem vínculo ou ausência de informações sobre vidros e outros componentes). Não representa a composição integral do produto.</p>'
            : '');
      } catch (err) {
        if (seq !== consultaSeq || ov.classList.contains('hidden')) return;
        body.innerHTML = isRpcAusente(err)
          ? '<p class="muted">Consulta de composição individual aguardando aplicação da migração SQL da versão v46.30.17 no servidor.</p>'
          : `<p class="error">Não foi possível consultar a composição desta esquadria: ${esc(err.message)}</p>`;
      }
    };

    if (window.ewLoading) await window.ewLoading.wrap(body, run, { timeoutMs: 22000 });
    else await run();
  }

  // ==========================================================================
  // 2. AVISO AUTOMÁTICO DE ESTOQUE FÍSICO ZERADO NA LIBERAÇÃO (NÃO BLOQUEANTE)
  // ==========================================================================
  let liberacaoSeq = 0;

  function limparAvisoLiberacao() {
    liberacaoSeq++;
    const box = el('releaseStockWarning');
    if (box) {
      window.ewLoading?.clearAll(box);
      box.className = 'releaseStockWarning hidden';
      box.replaceChildren();
    }
  }

  function renderAvisoLiberacao(box, data) {
    const status = data?.composicao_status || 'NAO_IMPORTADA';
    const escopoGalpao = data?.escopo_galpao || null;
    const itens = Array.isArray(data?.itens) ? data.itens : [];

    const escopoLabel = escopoGalpao
      ? `Galpão selecionado: ${escopoGalpao} (estoque físico desta obra)`
      : 'Escopo atual: saldo físico geral da obra (todos os galpões). Selecione a fábrica para conferir o galpão específico.';

    if (status === 'NAO_IMPORTADA' || !itens.length) {
      box.className = 'releaseStockWarning hasInfo';
      box.innerHTML = `
        <div class="releaseStockWarningTitle">
          <span>Composição de materiais não importada</span>
          <span class="esqCompBadge muted">Legado / sem composição</span>
        </div>
        <p class="releaseStockWarningNote">Não há composição individual salva para conferir estoque físico desta esquadria. A liberação técnica pode continuar normalmente, sem baixa de estoque.</p>
      `;
      return;
    }

    const zerados = itens.filter((i) => i.status_estoque === 'ZERADO');
    const outroGalpao = itens.filter((i) => i.status_estoque === 'SOMENTE_OUTRO_GALPAO');
    const semVinculo = itens.filter((i) => i.status_estoque === 'SEM_VINCULO');
    const semNecessidade = itens.filter((i) => i.status_estoque === 'SEM_NECESSIDADE_CONFIRMADA' || i.status_estoque === 'SEM_CALCULO_POSITIVO');
    const positivos = itens.filter((i) => i.status_estoque === 'SALDO_POSITIVO');

    const formatItem = (i, extra) =>
      `<li><strong>${esc(i.codigo)}</strong> — ${esc(i.descricao || 'Material')} (${esc(i.cor)}${i.acabamento && i.acabamento !== i.cor ? ' · ' + esc(i.acabamento) : ''})${extra ? ' — ' + extra : ''}</li>`;

    const partesResumo = [];
    if (zerados.length) partesResumo.push(`${zerados.length} sem estoque físico`);
    if (outroGalpao.length) partesResumo.push(`${outroGalpao.length} somente em outro galpão da obra`);
    if (semVinculo.length) partesResumo.push(`${semVinculo.length} sem vínculo no catálogo`);
    if (semNecessidade.length) partesResumo.push(`${semNecessidade.length} sem necessidade efetiva confirmada`);
    if (positivos.length) partesResumo.push(`${positivos.length} com saldo físico positivo`);

    let cls = 'releaseStockWarning hasInfo';
    let titulo = 'Conferência de estoque físico dos materiais da esquadria';
    let badge = '<span class="esqCompBadge ok">Sem falta zerada</span>';

    if (zerados.length > 0) {
      cls = 'releaseStockWarning hasMissing';
      titulo = `Aviso: ${zerados.length} material(is) sem estoque físico`;
      badge = '<span class="esqCompBadge err">Sem estoque</span>';
    } else if (outroGalpao.length > 0) {
      cls = 'releaseStockWarning hasOtherWarehouse';
      titulo = `Aviso: ${outroGalpao.length} material(is) sem saldo em ${escopoGalpao} (há saldo em outro galpão da obra)`;
      badge = '<span class="esqCompBadge warn">Outro galpão</span>';
    } else if (semVinculo.length > 0 || semNecessidade.length > 0 || status === 'PARCIAL') {
      cls = 'releaseStockWarning hasOtherWarehouse';
      titulo = 'Conferência parcial de estoque físico';
      badge = '<span class="esqCompBadge warn">Composição parcial</span>';
    }

    const listaFaltantes = [
      ...zerados.map((i) => formatItem(i, '<strong>Sem estoque físico</strong>')),
      ...outroGalpao.map((i) => {
        const locs = (i.outros_galpoes_com_saldo || [])
          .map((g) => `${esc(g.local_estoque)}: ${fmtNum(g.saldo, 3)} ${esc(g.unidade)}`)
          .join(', ');
        return formatItem(i, `Sem saldo em ${esc(escopoGalpao)}; disponível apenas em outro galpão da obra (${locs})`);
      }),
      ...semVinculo.map((i) => formatItem(i, 'Sem vínculo no catálogo (saldo não conferido)')),
      ...semNecessidade.map((i) => formatItem(i, 'Quantidade necessária zerada ou desconhecida no cálculo (não apontado como falta)')),
    ].join('');

    box.className = cls;
    box.innerHTML = `
      <div class="releaseStockWarningTitle">
        <span>${esc(titulo)}</span>
        ${badge}
      </div>
      <div class="releaseStockWarningNote">${esc(escopoLabel)}</div>
      <div class="releaseStockWarningNote">Resumo (${itens.length} componente(s)): ${esc(partesResumo.join(' · '))}.</div>
      ${listaFaltantes ? `<ul class="releaseStockWarningList">${listaFaltantes}</ul>` : ''}
      ${positivos.length ? '<p class="releaseStockWarningNote">Nota: saldo físico positivo indica apenas existência de estoque físico real (não confirma suficiência de barras ou consumo).</p>' : ''}
      ${status === 'PARCIAL' ? '<p class="releaseStockWarningNote">Composição marcada como parcial: não contempla informações ausentes sobre vidros ou outros componentes nem itens sem vínculo.</p>' : ''}
      <p class="releaseStockWarningNote"><strong>Aviso informativo:</strong> você pode continuar a liberação técnica normalmente. Nenhuma baixa, reserva ou transferência de estoque será feita.</p>
    `;
  }

  async function consultarAvisoLiberacao(esquadria, localEstoque) {
    const box = el('releaseStockWarning');
    if (!box) return;
    if (!session || !currentCompany?.id || !esquadria?.id || !temPermissao('liberacoes.criar')) {
      limparAvisoLiberacao();
      return;
    }

    const seq = ++liberacaoSeq;
    const empresaId = currentCompany.id;
    const esqId = esquadria.id;
    const obraId = esquadria.obra_id;
    const localNorm = String(localEstoque || '').trim().toUpperCase() || null;

    box.className = 'releaseStockWarning hasInfo';
    box.replaceChildren();

    const stillValid = () => (
      seq === liberacaoSeq &&
      Boolean(session) &&
      currentCompany?.id === empresaId &&
      selectedItem?.id === esqId &&
      selectedItem?.obra_id === obraId &&
      !el('releaseModal')?.classList.contains('hidden') &&
      (String(el('releaseFactory')?.value || '').trim().toUpperCase() || null) === localNorm
    );

    const run = async () => {
      try {
        await ensureSession();
        if (!stillValid()) return;
        const data = await request('/rest/v1/rpc/ew_consultar_estoque_composicao_esquadria', {
          method: 'POST',
          token: session.access_token,
          timeoutMs: 20000,
          loadingTarget: box,
          body: {
            p_empresa_id: empresaId,
            p_esquadria_id: esqId,
            p_local_estoque: localNorm,
          },
        });
        if (!stillValid()) return;
        renderAvisoLiberacao(box, data);
      } catch (err) {
        if (!stillValid()) return;
        box.className = 'releaseStockWarning hasInfo';
        box.innerHTML = isRpcAusente(err)
          ? '<div class="releaseStockWarningTitle"><span>Conferência automática de composição indisponível</span><span class="esqCompBadge muted">Migração pendente</span></div><p class="releaseStockWarningNote">A liberação técnica pode continuar normalmente, sem baixa de estoque.</p>'
          : `<div class="releaseStockWarningTitle"><span>Não foi possível conferir o estoque físico da composição</span><span class="esqCompBadge warn">Erro de consulta</span></div><p class="releaseStockWarningNote">${esc(err.message)}. A liberação técnica continua liberada, sem baixa de estoque.</p>`;
      }
    };

    if (window.ewLoading) await window.ewLoading.wrap(box, run, { timeoutMs: 22000, size: 'sm' });
    else await run();
  }

  // ==========================================================================
  // 3. RECUPERAÇÃO DE COMPOSIÇÃO DE OBRAS LEGADAS PELO ZIP ORIGINAL
  // ==========================================================================
  const legacyState = {
    seq: 0,
    obra: null,
    empresaId: null,
    analise: null,
    opId: null,
    busy: false,
  };

  function fecharRecuperacaoLegado() {
    legacyState.seq++;
    legacyState.obra = null;
    legacyState.empresaId = null;
    legacyState.analise = null;
    legacyState.opId = null;
    const ov = el('esqCompLegacyOverlay');
    if (ov) {
      ov.classList.add('hidden');
      window.ewLoading?.clearAll(ov);
    }
  }

  function podeRecuperarLegado() {
    return Boolean(session && currentCompany?.id && temPermissao('obras.importar') && isFullAdminUser());
  }

  function abrirRecuperacaoLegado(obra) {
    if (!podeRecuperarLegado() || !obra?.id || obra.empresa_id !== currentCompany.id) return;
    garantirModais();
    legacyState.seq++;
    legacyState.obra = obra;
    legacyState.empresaId = currentCompany.id;
    legacyState.analise = null;
    legacyState.opId = null;

    el('esqCompLegacyWork').textContent = `${obra.nome} (${obra.codigo || 'sem código'})`;
    el('esqCompLegacyFile').value = '';
    el('esqCompLegacyStatus').textContent = 'Selecione o ZIP original do CEM e clique em “Analisar ZIP”.';
    el('esqCompLegacyPreview').replaceChildren();
    el('esqCompLegacySave').disabled = true;
    el('esqCompLegacyOverlay').classList.remove('hidden');
  }

  async function analisarZipLegado() {
    if (!podeRecuperarLegado() || !legacyState.obra || legacyState.busy) return;
    const file = el('esqCompLegacyFile').files?.[0];
    const status = el('esqCompLegacyStatus');
    const preview = el('esqCompLegacyPreview');
    const saveBtn = el('esqCompLegacySave');
    if (!file || !/\.zip$/i.test(file.name)) {
      status.textContent = 'Selecione um arquivo ZIP original exportado pelo CEM.';
      return;
    }

    const seq = ++legacyState.seq;
    const obra = legacyState.obra;
    const empresaId = legacyState.empresaId;
    legacyState.analise = null;
    legacyState.opId = null;
    saveBtn.disabled = true;
    preview.replaceChildren();
    status.textContent = 'Analisando ZIP original e conferindo correspondências inequívocas…';

    const run = async () => {
      try {
        const xml = await cemExtrairXML(file);
        if (seq !== legacyState.seq || currentCompany?.id !== empresaId) return;
        const parsed = cemLerObra(xml);
        const core = await getCore();
        if (seq !== legacyState.seq || currentCompany?.id !== empresaId) return;

        const esqObra = elements.filter((e) => e.obra_id === obra.id && e.empresa_id === empresaId);
        const res = core.vincularLegadoSemAmbiguidade(obra.codigo, esqObra, parsed);
        if (seq !== legacyState.seq) return;

        legacyState.analise = res;
        legacyState.opId = crypto.randomUUID();
        saveBtn.disabled = res.vinculados.length === 0;

        status.textContent = res.vinculados.length
          ? `Análise concluída: ${res.vinculados.length} esquadria(s) pronta(s) para recuperar composição.`
          : 'Nenhuma esquadria pendente com correspondência inequívoca para vincular.';

        preview.innerHTML = `
          <div class="esqCompMeta">
            <span class="esqCompBadge ok">Inequívocas: ${res.vinculados.length}</span>
            ${res.jaCompletos.length ? `<span class="esqCompBadge info">Já completas: ${res.jaCompletos.length}</span>` : ''}
            ${res.ambiguos.length ? `<span class="esqCompBadge warn">Ambíguas (não vinculadas): ${res.ambiguos.length}</span>` : ''}
            ${res.naoEncontrados.length ? `<span class="esqCompBadge muted">Não encontradas no ZIP: ${res.naoEncontrados.length}</span>` : ''}
          </div>
          ${res.ambiguos.length ? '<p class="hint">Esquadrias ambíguas (mesmo código, medidas e quantidade sem ITEMOBRA salvo) não serão vinculadas automaticamente para evitar mistura indevida de composições.</p>' : ''}
        `;
      } catch (err) {
        if (seq !== legacyState.seq) return;
        status.textContent = 'Não foi possível analisar o ZIP: ' + err.message;
        saveBtn.disabled = true;
      }
    };

    if (window.ewLoading) {
      await window.ewLoading.wrap('#esqCompLegacyOverlay .modalbox', run, {
        trigger: el('esqCompLegacyAnalyze'),
        timeoutMs: 60000,
      });
    } else {
      await run();
    }
  }

  async function salvarRecuperacaoLegado() {
    if (!podeRecuperarLegado() || !legacyState.obra || !legacyState.analise?.vinculados?.length || legacyState.busy) return;
    const obra = legacyState.obra;
    const empresaId = legacyState.empresaId;
    const seq = legacyState.seq;
    const analise = legacyState.analise;
    const opId = legacyState.opId || crypto.randomUUID();
    legacyState.opId = opId;

    if (!window.confirm(
      `Confirmar recuperação da composição de ${analise.vinculados.length} esquadria(s) da obra ${obra.nome} (${obra.codigo})?\n\n` +
      'Nenhuma esquadria será recriada e nenhum registro de estoque físico, financeiro, orçamento ou liberação será alterado.'
    )) return;

    legacyState.busy = true;
    const saveBtn = el('esqCompLegacySave');
    const status = el('esqCompLegacyStatus');
    saveBtn.disabled = true;

    const run = async () => {
      try {
        await ensureSession();
        if (seq !== legacyState.seq || currentCompany?.id !== empresaId || !podeRecuperarLegado()) return;
        const ans = await request('/rest/v1/rpc/ew_recuperar_composicao_obra_cem', {
          method: 'POST',
          token: session.access_token,
          timeoutMs: 90000,
          loadingTarget: el('esqCompLegacyOverlay')?.querySelector('.modalbox'),
          loadingTrigger: saveBtn,
          body: {
            p_empresa_id: empresaId,
            p_obra_id: obra.id,
            p_vinculos: analise.vinculados,
            p_operacao_id: opId,
          },
        });
        if (seq !== legacyState.seq || currentCompany?.id !== empresaId) return;
        if (!ans || ans.ok !== true || ans.estoque_fisico_alterado !== false || ans.financeiro_alterado !== false || ans.liberacoes_alteradas !== false) {
          throw new Error('A resposta do servidor não confirmou a preservação dos históricos.');
        }
        status.textContent =
          `Composição recuperada com sucesso: ${Number(ans.esquadrias_atualizadas || 0)} esquadria(s) atualizada(s) ` +
          `(${Number(ans.composicoes_completas || 0)} completa(s), ${Number(ans.composicoes_parciais || 0)} parcial(is)). ` +
          'Estoque físico, financeiro e liberações preservados.';
        legacyState.analise = null;
        saveBtn.disabled = true;
      } catch (err) {
        if (seq !== legacyState.seq) return;
        status.textContent = isRpcAusente(err)
          ? 'Recuperação de composição legada aguardando aplicação da migração SQL v46.30.17 no servidor.'
          : 'Não foi possível salvar a composição recuperada: ' + err.message;
        saveBtn.disabled = false;
      } finally {
        legacyState.busy = false;
      }
    };

    if (window.ewLoading) {
      await window.ewLoading.wrap('#esqCompLegacyOverlay .modalbox', run, {
        trigger: saveBtn,
        timeoutMs: 95000,
      });
    } else {
      await run();
    }
  }

  window.ewComposicaoEsquadria = Object.freeze({
    enriquecerEsquadriasImportacao,
    abrirConsulta,
    fecharConsulta,
    consultarAvisoLiberacao,
    limparAvisoLiberacao,
    abrirRecuperacaoLegado,
    fecharRecuperacaoLegado,
    podeRecuperarLegado,
  });
})();
