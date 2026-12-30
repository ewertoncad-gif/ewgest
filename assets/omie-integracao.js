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

  // Integração OMIE oficial simplificada: conexão real por empresa via App Key + App Secret (protegidos no backend).
  // Bloqueios contra duplicidade, faturamento e emissão fiscal (NF-e/NFS-e) permanecem sempre ativos.
  const OMIE_CONEXAO_REAL_LIBERADA = true;
  const obraTreinamento = () => String(contextoAtual().obra?.codigo || '').trim().toUpperCase() === 'TESTE-TREINAMENTO';
  const modoConexaoAtual = () => String(state.apiEstado?.conexao?.modo_operacao || '');
  const temCredencialConfigurada = () => Boolean(
    state.apiEstado?.conexao?.secret_ref
    || (state.apiEstado?.conexao?.app_key_mascarada && state.apiEstado?.conexao?.app_key_mascarada !== 'SECRET:NAO_DEFINIDO')
  );
  const estaConectadoOmie = () => state.edgeDisponivel && state.apiEstado?.conexao?.ultimo_teste_ok === true && temCredencialConfigurada();
  const usaConexaoRealLeitura = () => state.edgeDisponivel && temCredencialConfigurada();
  const usaApiReal = () => usaConexaoRealLeitura() && state.apiEstado?.conexao?.permitir_escrita_omie === true;
  const destinoAplicativoTesteOmie = () => state.edgeDisponivel && modoConexaoAtual() === 'homologacao';
  const el = id => document.getElementById(id);
  const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const money = v => Number(v || 0).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

  let corePromise = null;
  let apiCorePromise = null;
  // A janela fiscal é compartilhada entre Cadastros e Integração OMIE, fora das telas ocultáveis.
  let aberturaFiscal = 0;
  function fecharRevisaoFiscal() {
    aberturaFiscal++;
    const dialog = el('fiscalOmie');
    if (dialog?.open) dialog.close();
    dialog?.querySelector('section')?.replaceChildren();
  }
  function avisarFalhaFiscal(mensagem) {
    if (el('omiePage') && !el('omiePage').classList.contains('hidden')) setFeedback(mensagem, true);
    else if (el('cadastrosMessage')) el('cadastrosMessage').textContent = mensagem;
  }
  async function abrirRevisaoFiscal(evento) {
    const empresa = currentCompany?.id;
    const modoObra = ['omieRevisarFiscal', 'omieRevisarFiscalConf'].includes(evento?.currentTarget?.id);
    const obraSelecionada = modoObra ? state.obraId : null;
    const podeEditar = () => podeConfigurar();
    const dialog = el('fiscalOmie');
    if (!empresa || !podeConsultar() || !temPermissao('cadastros.consultar')) {
      avisarFalhaFiscal('Acesso ao cadastro fiscal indisponível. Confira as permissões da sessão.');
      return;
    }
    if (!dialog || !dialog.querySelector('section')) {
      avisarFalhaFiscal('Não foi possível abrir o cadastro fiscal. Atualize a página e tente novamente.');
      return;
    }
    if (dialog.open) return;
    if (modoObra && (!obraSelecionada || state.companyId !== empresa || !state.obraData)) {
      avisarFalhaFiscal('Selecione uma obra e aguarde o carregamento dos materiais.');
      return;
    }
    const corpo = dialog.querySelector('section');
    const abertura = ++aberturaFiscal;
    const atual = () => aberturaFiscal === abertura && dialog.open && currentCompany?.id === empresa && podeConsultar() && temPermissao('cadastros.consultar') && (!modoObra || state.obraId === obraSelecionada);
    corpo.textContent = 'Consultando regras da empresa…';
    dialog.classList.toggle('omieFiscalModalObra', modoObra);
    el('fiscalOmieTitulo').textContent = modoObra ? 'Revisão fiscal da obra' : 'NCM e CFOP';
    try {
      dialog.showModal();
      dialog.scrollTop = 0;
      await ensureSession();
      const rpc = (nome, dados) => request('/rest/v1/rpc/ew_omie_'+nome,{method:'POST',token:session.access_token,body:{p_empresa_id:empresa,...dados}});
      const [core, data, fornecedores] = await Promise.all([loadCore(), rpc('consultar',{p_obra_id:null}),
        apiGet('ew_fornecedores',{select:'id,nome,ativo',empresa_id:'eq.'+empresa,order:'nome.asc',limit:'1000'}).catch(()=>[])]);
      if (!atual()) return;
      if (!Array.isArray(data?.equivalencias)) throw Error('Não foi possível consultar os parâmetros fiscais.');
      let mapa = core.regrasFiscais(data.equivalencias);
      const familias = core.familiasFiscais;
      const produtosObra = new Map();
      let materiaisDaObra = [];
      const chaveProduto = m => 'P:'+String(m.codigo_omie || m.codigo || '').trim().toUpperCase();
      function atualizarProdutos() {
        produtosObra.clear(); materiaisDaObra = [];
        if (!modoObra || state.companyId !== empresa || state.obraId !== obraSelecionada || !state.obraData) return;
        materiaisDaObra = core.montarMateriaisNecessariosObra({...contextoAtual(), equivalencias: data.equivalencias});
        for (const m of materiaisDaObra) {
          const id = chaveProduto(m);
          if (id !== 'P:' && !produtosObra.has(id)) produtosObra.set(id, m);
        }
      }
      atualizarProdutos();
      const obraFiscal = modoObra ? contextoAtual().obra : {};
      corpo.innerHTML = `<div id="omieFiscalListaObra" ${modoObra?'':'hidden'}>
          <div class="omieFiscalSubhead">
            <div><strong>${esc([obraFiscal.codigo,obraFiscal.nome].filter(Boolean).join(' · '))}</strong><div class="muted" id="omieFiscalTotal"></div></div>
            <button type="button" class="btn secondary" id="omieFiscalRegrasGerais">Regras gerais da empresa</button>
          </div>
          <div class="omieTabs omieFiscalFiltros" role="group" aria-label="Classificação fiscal">
            <button type="button" class="omieTab" data-fiscal-filtro="sugeridos">Sugestões automáticas</button>
            <button type="button" class="omieTab" data-fiscal-filtro="cadastrados">Já cadastrados / informados</button>
            <button type="button" class="omieTab" data-fiscal-filtro="sem">Sem classificação</button>
          </div>
          <label class="omieFiscalBusca">Buscar na obra<input type="search" id="omieFiscalBuscaObra" placeholder="Código, descrição, NCM ou CFOP"></label>
          <p class="hint">Sugestões ainda precisam de revisão. O CFOP aparece quando há uma classificação de entrada definida.</p>
          <p id="omieFiscalListaAviso" role="status" aria-live="polite"></p>
          <div id="omieFiscalGrupos"></div>
        </div>
        <div id="omieFiscalEditor" ${modoObra?'hidden':''}>
        ${modoObra?'<button type="button" class="btn secondary" id="omieFiscalVoltar">← Voltar à lista da obra</button>':''}
        <p id="omieFiscalEditorTitulo" class="muted">${esc(currentCompany.nome)} · Regras revisadas valem para as próximas integrações.</p>
        <form class="cadastrosNovoForm">
        <label>Aplicar a<select name="grupo"><option value="">Produto específico</option>${familias.map(([id,n])=>'<option value="'+id+'">'+esc(n)+'</option>').join('')}</select></label>
        <label>Código do produto no Omie<input name="codigo" maxlength="60" required placeholder="Mesmo código da coluna C"></label>
        <label>NCM<input name="ncm" inputmode="numeric" maxlength="10" required placeholder="8 dígitos"></label>
        <fieldset style="width:100%;border:1px solid #d4dee7;border-radius:8px"><legend>CFOP de entrada · opcional</legend>
        <label>Fornecedor<select name="forn"><option value="">Sem vínculo de compra</option>${(fornecedores||[]).filter(x=>x.ativo!==false).map(x=>'<option value="'+esc(x.id)+'">'+esc(x.nome)+'</option>').join('')}</select></label>
        <label>Código no fornecedor<input name="ref" maxlength="60"></label>
        <label>Operação<select name="op"><option value="">Informar CFOP manualmente</option>
        <option value="1101">Industrialização · mesma UF</option><option value="2101">Industrialização · outra UF</option>
        <option value="1102">Revenda · mesma UF</option><option value="2102">Revenda · outra UF</option></select></label>
        <label>CFOP de entrada<input name="cfop" maxlength="5" inputmode="numeric"></label>
        <p class="muted">Selecione a operação e a UF para preencher o CFOP automaticamente. A regra pode ser salva sem fornecedor; o vínculo de compra exige fornecedor e referência reais.</p></fieldset>
        <label style="flex-basis:100%"><input type="checkbox" style="width:auto" name="revisado" required> Revisei a classificação e a operação fiscal.</label>
        <button class="btn primary" type="submit">Salvar regra</button>
        <button class="btn secondary" type="button" name="inativar" hidden>Desativar regra</button></form>
        <p id="omieFiscalEditorAviso" role="status"></p>
        <div id="omieFiscalRegrasLista"><label>Buscar produto ou família<input type="search" name="buscaFiscal" placeholder="Código, descrição ou NCM"></label><div class="cadastrosList"></div></div></div>`;
      const listaObra = corpo.querySelector('#omieFiscalListaObra');
      const editor = corpo.querySelector('#omieFiscalEditor');
      const form = editor.querySelector('form'), f = form.elements, aviso = editor.querySelector('[role=status]');
      const listaRegras = editor.querySelector('#omieFiscalRegrasLista');
      const avisoLista = corpo.querySelector('#omieFiscalListaAviso');
      let filtroObra = 'sugeridos', modoEditor = 'geral', matSelecionado = null;
      const categoria = m => (m.ncm_sugerido || m.cfop_sugerido) ? 'sugeridos' : (m.ncm || m.cfop_entrada) ? 'cadastrados' : 'sem';
      const tituloGrupo = g => ({'Esquadria':'Esquadrias','Perfil de Alumínio':'Perfis de alumínio','Acessório':'Acessórios'})[g] || g || 'Outros itens';
      const campoFiscal = (codigo, sugerido, sessao = false) => codigo
        ? '<strong>'+esc(codigo)+'</strong><small class="omieFiscalOrigem '+(sugerido?'sugerido':'')+'">'+(sugerido?'Sugerido':sessao?'Informado na sessão':'Cadastrado')+'</small>'
        : '<span class="muted">—</span><small class="omieFiscalOrigem">Não definido</small>';
      function listarObra() {
        if (!modoObra) return;
        const grupos = new Map();
        const contagens = {sugeridos:0,cadastrados:0,sem:0};
        const busca = core.normalizarTexto(corpo.querySelector('#omieFiscalBuscaObra').value);
        materiaisDaObra.forEach((m,idx)=>{
          const cat=categoria(m); contagens[cat]++;
          const grupo=tituloGrupo(m.grupo);
          if (cat!==filtroObra || (busca && !core.normalizarTexto([m.codigo_visivel,m.codigo,m.codigo_omie,m.descricao,m.ncm,m.cfop_entrada,grupo].filter(Boolean).join(' ')).includes(busca))) return;
          if (!grupos.has(grupo)) grupos.set(grupo,[]);
          grupos.get(grupo).push({m,idx});
        });
        corpo.querySelector('#omieFiscalTotal').textContent= materiaisDaObra.length+' item(ns) da obra';
        const nomes={sugeridos:'Sugestões automáticas',cadastrados:'Já cadastrados / informados',sem:'Sem classificação'};
        corpo.querySelectorAll('[data-fiscal-filtro]').forEach(b=>{
          const cat=b.dataset.fiscalFiltro;
          b.textContent=nomes[cat]+' ('+contagens[cat]+')';
          b.classList.toggle('active',cat===filtroObra);
          b.setAttribute('aria-pressed',String(cat===filtroObra));
        });
        const destino=corpo.querySelector('#omieFiscalGrupos');
        destino.innerHTML='';
        if (!grupos.size) {
          destino.innerHTML='<p class="omieFiscalVazio muted">'+(busca?'Nenhum item encontrado para a busca.':'Nenhum item nesta classificação.')+'</p>';
          return;
        }
        for (const [grupo,linhas] of grupos) {
          const bloco=document.createElement('details'); bloco.open=true; bloco.className='omieFiscalGrupo'; bloco.dataset.grupo=grupo;
          const linhasHtml=linhas.map(({m,idx})=>'<tr data-fiscal-item="'+idx+'"><td data-label="Código"><strong>'+esc(m.codigo_omie||m.codigo)+'</strong></td><td data-label="Descrição">'+esc(m.descricao)+'</td><td data-label="NCM">'+campoFiscal(m.ncm,m.ncm_sugerido,m.ncm_status==='Confirmado na sessão')+'</td><td data-label="CFOP de entrada">'+campoFiscal(m.cfop_entrada,m.cfop_sugerido)+'</td>'+ (podeEditar()?'<td data-label="Ação"><button type="button" class="btn secondary" data-fiscal-editar="'+idx+'">'+(categoria(m)==='cadastrados'?'Editar regra':'Revisar')+'</button></td>':'')+'</tr>').join('');
          bloco.innerHTML='<summary>'+esc(grupo)+' <span>'+linhas.length+' item(ns)</span></summary><div class="omieTableWrap"><table class="omieTable omieFiscalTabela"><thead><tr><th>Código</th><th>Descrição</th><th>NCM</th><th>CFOP de entrada</th>'+(podeEditar()?'<th>Ação</th>':'')+'</tr></thead><tbody>'+linhasHtml+'</tbody></table></div>';
          destino.append(bloco);
        }
        destino.querySelectorAll('[data-fiscal-editar]').forEach(b=>b.onclick=()=>abrirEditorProduto(materiaisDaObra[Number(b.dataset.fiscalEditar)]));
      }
      function mostrarListaObra(mensagem='') {
        modoEditor='geral'; matSelecionado=null; editor.hidden=true; listaObra.hidden=false;
        avisoLista.textContent=mensagem;
        listarObra(); dialog.scrollTop=0;
      }
      function abrirEditorProduto(m) {
        if (!m || !podeEditar() || !atual()) return;
        modoEditor='produto'; matSelecionado=m;
        listaObra.hidden=true; editor.hidden=false; listaRegras.hidden=true;
        f.grupo.disabled=true; f.codigo.readOnly=true;
        f.grupo.value=''; f.codigo.value=m.codigo_omie||m.codigo;
        corpo.querySelector('#omieFiscalEditorTitulo').textContent=[m.codigo_omie||m.codigo,m.descricao].filter(Boolean).join(' · ')+' — a regra vale para as próximas integrações.';
        selecionar('lista'); dialog.scrollTop=0; f.ncm.focus({preventScroll:true});
      }
      function abrirEditorGeral() {
        modoEditor='geral'; matSelecionado=null; listaObra.hidden=true; editor.hidden=false; listaRegras.hidden=false;
        f.grupo.disabled=false; f.codigo.readOnly=false;
        f.grupo.value=''; f.codigo.value='';
        corpo.querySelector('#omieFiscalEditorTitulo').textContent=currentCompany.nome+' · Regras revisadas valem para as próximas integrações.';
        selecionar('lista'); listar(); dialog.scrollTop=0;
      }
      corpo.querySelectorAll('[data-fiscal-filtro]').forEach(b=>b.onclick=()=>{filtroObra=b.dataset.fiscalFiltro; listarObra();});
      corpo.querySelector('#omieFiscalBuscaObra').oninput=listarObra;
      corpo.querySelector('#omieFiscalRegrasGerais').onclick=abrirEditorGeral;
      corpo.querySelector('#omieFiscalVoltar')?.addEventListener('click',()=>mostrarListaObra());
      const chave = () => f.grupo.value ? 'F:'+f.grupo.value : 'P:'+f.codigo.value.trim().toUpperCase();
      let chaveCarregada = '';
      function selecionar(origem = 'troca') {
        const id = chave(), r = mapa.get(id), fam = familias.find(a=>a[0]===f.grupo.value), mat = modoEditor==='produto' && matSelecionado && chaveProduto(matSelecionado)===id ? matSelecionado : produtosObra.get(id);
        f.codigo.disabled = !!fam;
        f.forn.disabled = !!fam; f.ref.disabled = !!fam;
        f.forn.closest('label').hidden = !!fam; f.ref.closest('label').hidden = !!fam;
        if (origem !== 'codigo' || r || chaveCarregada) {
          f.ncm.value = r?.ncm || fam?.[2] || mat?.ncm || '';
          f.forn.value = r?.forn || ''; f.ref.value = r?.ref || ''; f.cfop.value = r?.cfop || mat?.cfop_entrada || '';
          f.op.value = ['1101','2101','1102','2102'].includes(f.cfop.value) ? f.cfop.value : '';
        } else if (mat) {
          // Ao digitar um código sem regra salva, complete somente campos ainda vazios.
          // Não sobrescreva uma classificação que o profissional já começou a informar.
          if (!f.ncm.value.trim()) f.ncm.value = mat.ncm || '';
          if (!f.cfop.value.trim()) f.cfop.value = mat.cfop_entrada || '';
          if (!f.op.value && ['1101','2101','1102','2102'].includes(f.cfop.value)) f.op.value = f.cfop.value;
        }
        chaveCarregada = (r || mat || fam) ? id : '';
        f.revisado.checked = false;
        f.inativar.hidden = !r;
        aviso.textContent = r ? 'Regra revisada. Confira antes de alterar.' : (fam || mat?.ncm_sugerido) ? 'NCM/CFOP não revisado · pendente de validação fiscal.' : '';
      }
      function listar() {
        const lista = corpo.querySelector('.cadastrosList');
        lista.replaceChildren();
        const ids = new Set([...familias.map(([id])=>'F:'+id),...mapa.keys()]);
        const busca = core.normalizarTexto(corpo.querySelector('[name=buscaFiscal]').value);
        for (const id of ids) {
          const fam = familias.find(a=>'F:'+a[0]===id), r = mapa.get(id), mat = produtosObra.get(id);
          const btn = document.createElement('button');
          btn.type='button'; btn.className='btn secondary';
          btn.style.cssText='width:100%;margin-bottom:5px;text-align:left;white-space:normal';
          btn.textContent = [fam?.[1] || id.slice(2),mat?.descricao,r?.ncm || fam?.[2] || mat?.ncm,r?.cfop || mat?.cfop_entrada,r?'Revisado':(mat?.ncm_confirmado?'NCM cadastrado':'Não revisado · pendente de validação fiscal')].filter(Boolean).join(' · ');
          if (busca && !core.normalizarTexto(btn.textContent).includes(busca)) continue;
          btn.onclick = () => {if (!podeEditar()) return; f.grupo.value=fam?.[0]||''; f.codigo.value=fam?'':id.slice(2); selecionar('lista'); f.ncm.focus();};
          lista.append(btn);
        }
      }
      listar();
      if (modoObra) listarObra();
      corpo.querySelector('[name=buscaFiscal]').oninput = listar;
      if (!podeEditar()) {form.hidden=true;aviso.textContent='Somente consulta. Edição requer permissão de configuração Omie.';return;}
      f.grupo.onchange=()=>selecionar('grupo'); f.codigo.oninput=()=>selecionar('codigo');
      f.op.onchange=()=>{if(f.op.value) f.cfop.value=f.op.value;};
      form.oninput=e=>{if(e.target!==f.revisado) f.revisado.checked=false;};
      let busy=false;
      async function salvar(ativo) {
        if (busy || !atual() || !podeConfigurar()) return;
        const id=chave(), ncm=f.ncm.value.replace(/[.\s]/g,''), cfop=f.cfop.value.replace(/[.\s]/g,'');
        const regra={ativo};
        if (ativo) {
          if (!f.revisado.checked || id==='P:' || !/^[0-9]{8}$/.test(ncm) || /^0+$/.test(ncm)) {aviso.textContent='Confira o código e o NCM de oito dígitos.';return;}
          if (cfop && !/^[123]\d{3}$/.test(cfop)) {aviso.textContent='Confira o CFOP de entrada de quatro dígitos.';return;}
          if (cfop) regra.cfop = cfop;
          if (!f.grupo.value && (f.forn.value || f.ref.value.trim())) {
            if (!f.forn.value || !f.ref.value.trim() || !cfop) {aviso.textContent='Para vínculo de compra, informe fornecedor, código no fornecedor e CFOP de entrada.';return;}
            Object.assign(regra,{forn:f.forn.value,ref:f.ref.value.trim()});
          }
        } else if (!mapa.has(id) || !confirm('Desativar esta regra para as próximas exportações?')) return;
        busy=true; aviso.textContent='Salvando…';
        try {
          const eq={tipo:'tipologia_produto',chave_ewgest:core.prefixoFiscal+id,ncm:ativo?ncm:'',observacao:JSON.stringify(regra)};
          if(eq.observacao.length>240) throw Error('Código do fornecedor muito extenso.');
          await ensureSession();
          if(!atual() || !podeConfigurar()) return;
          const res=await rpc('salvar_equivalencias',{p_equivalencias:[eq]});
          if (!atual()) return;
          if(!res?.equivalencias?.some(e=>e.chave_ewgest===eq.chave_ewgest && e.observacao===eq.observacao && e.ncm===eq.ncm)) throw Error('O servidor não confirmou a gravação.');
          mapa=core.regrasFiscais(res.equivalencias);
          data.equivalencias=res.equivalencias; atualizarProdutos();
          if(state.companyId===empresa) { state.equivalencias=res.equivalencias; recalcularAnalise(); render(); }
          const mensagem=ativo?'Regra salva para as próximas exportações.':'Regra desativada.';
          if (modoObra && modoEditor==='produto') mostrarListaObra(mensagem);
          else {listar(); if (modoObra) listarObra(); selecionar('salvar'); aviso.textContent=mensagem;}
        } catch(err) {aviso.textContent=err.message;} finally {busy=false;}
      }
      form.onsubmit=e=>{e.preventDefault();void salvar(true);};
      f.inativar.onclick=()=>void salvar(false);
    } catch(err) {
      if (atual()) corpo.textContent = err.message || 'Não foi possível consultar as regras fiscais.';
      else if (aberturaFiscal === abertura && !dialog.open) avisarFalhaFiscal(err.message || 'Não foi possível abrir o cadastro fiscal.');
    }
  }
  el('abrirFiscalOmie')?.addEventListener('click', abrirRevisaoFiscal);
  el('fiscalOmie')?.addEventListener('close', () => {
    // Descartar conteúdo e invalidar respostas de uma abertura anterior.
    if (!el('fiscalOmie')?.open) fecharRevisaoFiscal();
  });

  const loadCore = () => {
    if (!corePromise) corePromise = import('/assets/omie-xlsx.mjs?v=20261228b');
    return corePromise;
  };
  const loadApiCore = () => {
    if (!apiCorePromise) apiCorePromise = import('/assets/omie-api-core.mjs?v=20261229c');
    return apiCorePromise;
  };

  let opSeq = 0;
  const activeOps = new Map(); // chave -> { opId, controller }

  function iniciarOperacaoControlada(chave) {
    const prev = activeOps.get(chave);
    if (prev) {
      try { prev.controller.abort('superseded'); } catch {}
    }
    const controller = new AbortController();
    const opId = ++opSeq;
    const entry = { opId, controller };
    activeOps.set(chave, entry);
    return {
      opId,
      controller,
      signal: controller.signal,
      isAtual: () => activeOps.get(chave)?.opId === opId,
      finalizar: () => {
        if (activeOps.get(chave)?.opId === opId) activeOps.delete(chave);
      },
    };
  }

  function abortarTodasOperacoes(motivo = 'session_reset') {
    for (const entry of activeOps.values()) {
      try { entry.controller.abort(motivo); } catch {}
    }
    activeOps.clear();
  }

  function comTimeout(promise, ms, etapaLabel, controller = null) {
    let timer;
    const timeoutPromise = new Promise((_, reject) => {
      timer = setTimeout(() => {
        if (controller) {
          try { controller.abort('timeout'); } catch {}
        }
        const err = new Error(`Tempo limite excedido (${Math.round(ms / 1000)}s) na etapa: ${etapaLabel}. A operação anterior foi interrompida; clique em "Tentar novamente".`);
        err.name = 'TimeoutError';
        reject(err);
      }, ms);
    });
    return Promise.race([promise, timeoutPromise]).finally(() => clearTimeout(timer));
  }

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
  const nivelAtual = () => (typeof currentAccessLevel !== 'undefined' ? Number(currentAccessLevel || 0) : 0);
  const podeConfigurarCredenciais = () => temFlagOmie('omie.configurar_credenciais', () => nivelAtual() === 1);
  const podeConsultarDemoReal = () => nivelAtual() === 1 && temFlagOmie('omie.configurar_credenciais', () => temPermissao('niveis.gerenciar'));

  // Armazenamento EXCLUSIVAMENTE em memória volátil da sessão atual (descartado ao recarregar/sair).
  // NUNCA utiliza localStorage, sessionStorage ou IndexedDB.
  const memTemplates = new Map();
  const memSessaoEmpresa = new Map(); // companyId -> { obras: { [obraId]: {...} }, fornecedores: { [key]: {...} }, itensOsManuais: { [obraId]: [] } }
  const memSimApi = new Map(); // companyId -> estado simulado da API em memória

  function defaultApiEstado() {
    return {
      conexao: {
        configurada: false,
        modo_operacao: 'simulado',
        auth_tipo: 'supabase_secret',
        app_key_mascarada: '',
        secret_ref: '',
        permitir_escrita_omie: false,
        bloquear_faturamento_fiscal: true,
        ativo: true,
        ultimo_teste_status: 'nao_testado',
        ultimo_teste_mensagem: 'Pronto para demonstração em modo simulado seguro.',
        ultima_sincronizacao_em: null,
        ultima_sincronizacao_status: null,
      },
      vinculos: [],
      produtos_vinculados: [],
      produtos_pendencias: [],
      pedidos_compra: [],
      ordens_servico: [],
      historico: [],
    };
  }

  function readSimStateMem(companyId) {
    if (!memSimApi.has(companyId)) memSimApi.set(companyId, defaultApiEstado());
    return memSimApi.get(companyId);
  }
  function writeSimStateMem(companyId, st) {
    memSimApi.set(companyId, st);
  }

  function getMemEmpresa(companyId) {
    if (!memSessaoEmpresa.has(companyId)) {
      memSessaoEmpresa.set(companyId, { obras: {}, fornecedores: {}, itensOsManuais: {} });
    }
    return memSessaoEmpresa.get(companyId);
  }

  const embeddedTemplatesCache = new Map(); // tipoId -> { bytes, filename, info, origem: 'embutido_oficial' }

  function saveTemplateMem(companyId, tipoId, record) {
    memTemplates.set(`${companyId}:${tipoId}`, record);
  }
  function loadTemplateMem(companyId, tipoId) {
    return memTemplates.get(`${companyId}:${tipoId}`) || null;
  }
  function deleteTemplateMem(companyId, tipoId) {
    memTemplates.delete(`${companyId}:${tipoId}`);
  }

  async function carregarModelosEmbutidos(companyId) {
    if (!companyId || !state.core?.OMIE_MODELOS_EMBUTIDOS) return;
    const entries = Object.entries(state.core.OMIE_MODELOS_EMBUTIDOS).filter(([, spec]) => spec && spec.url);
    await Promise.all(entries.map(async ([tipoId, spec]) => {
      if (loadTemplateMem(companyId, tipoId)) return;
      try {
        let cached = embeddedTemplatesCache.get(tipoId);
        if (!cached) {
          const resp = await fetch(spec.url, { cache: 'force-cache' });
          if (!resp.ok) return;
          const bytes = new Uint8Array(await resp.arrayBuffer());
          const info = await state.core.inspecionarModeloOmie(bytes, tipoId);
          cached = { bytes, filename: spec.arquivo, fileName: spec.arquivo, info, origem: 'embutido_oficial', carregadoEm: new Date().toISOString() };
          embeddedTemplatesCache.set(tipoId, cached);
        }
        if (!loadTemplateMem(companyId, tipoId)) {
          saveTemplateMem(companyId, tipoId, cached);
        }
      } catch {
        // Falha silenciosa em ambiente offline; mantém fallback de carga manual ou conferência
      }
    }));
  }

  async function omieEdgeCall(payload) {
    await ensureSession();
    if (typeof request === 'function' && typeof API_BASE === 'undefined') {
      return request('/functions/v1/ewgest-omie', { method: 'POST', token: session.access_token, body: payload, timeoutMs: 30000 });
    }
    const exec = async () => {
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), 30000);
      try {
        const resp = await fetch(API_BASE + '/functions/v1/ewgest-omie', {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            Accept: 'application/json',
            apikey: typeof PUBLIC_KEY !== 'undefined' ? PUBLIC_KEY : '',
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
    };
    return window.ewLoading ? window.ewLoading.trackNetwork({ url: '/functions/v1/ewgest-omie', timeoutMs: 30000 }, exec) : exec();
  }

  const state = {
    companyId: null,
    obraId: '',
    tipoId: 'produtos',
    tab: null, // Nenhum fluxo aberto até uma escolha explícita.
    configAvancadasOpen: false,
    apiAdvanced: false,
    apiDetails: false,
    spreadsheetAdvanced: false,
    integracaoEtapa: 'selecao', // 'selecao' | 'conferencia'
    selecaoEnvio: { produtos: true, cliente: false, projeto: false, pedido_venda: false, ordem_servico: false },
    backendDisponivel: false,
    edgeDisponivel: false,
    demoAutorizada: false,
    demoAtivadaNesteAcesso: false,
    carregando: false,
    syncBusy: false,
    decisoesBusy: false,
    exportBusy: false,
    processo: null, // { ativo, etapa, erro, retryFn }
    confirmacao: null, // { titulo, detalhe, timestamp }
    syncProgresso: null, // { ativo, parcial, etapas: [{ id, label, status, detalhe }], concluidas: [] }
    ultimoEnvioProdutos: null, // { retidos: [codigo] } do último envio de produtos, para reenvio só dos retidos
    relatorioProdutos: null, // relatório agrupado da transmissão de produtos na mesma tela
    decisoesRascunho: new Map(), // CODIGO_UPPER -> 'pendente' | 'ignorado'
    visaoPendencias: null, // null | 'resultado' | 'pendencias' | 'ignorados'
    filtroPendencias: '',
    etapaValidada: false,
    core: null,
    apiCore: null,
    configEmpresa: {},
    obraDados: {},
    fornecedoresDados: [],
    itensOsManuais: [],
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

  async function carregarConfigTecnica(companyId, obraId) {
    // Carrega apenas parâmetros técnicos NÃO sensíveis e equivalências do Supabase (se RPC existir).
    try {
      await ensureSession();
      const res = await request('/rest/v1/rpc/ew_omie_consultar', {
        method: 'POST',
        token: session.access_token,
        body: { p_empresa_id: companyId, p_obra_id: obraId || null },
      });
      if (companyId !== state.companyId || obraId !== state.obraId) return;
      state.backendDisponivel = true;
      const cfg = { ...(res?.config_empresa || {}) };
      delete cfg.conta_corrente_padrao; // Garantia defensiva: nunca persistida
      state.configEmpresa = cfg;
      state.equivalencias = Array.isArray(res?.equivalencias) ? res.equivalencias : [];
      state.exportacoes = Array.isArray(res?.exportacoes) ? res.exportacoes : [];
    } catch {
      if (companyId !== state.companyId || obraId !== state.obraId) return;
      state.backendDisponivel = false;
      state.configEmpresa = {}; state.equivalencias = [];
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
        const res = await comTimeout(apiGet(table, params), 15000, `Consulta ${table}`);
        return Array.isArray(res) ? res : [];
      } catch {
        return [];
      }
    };

    const [
      niveisOrcamento, orcamentoRows, esquadrias, faturamentos, despesas, romaneios, fornecedores, locais, revisoes,
      materiaisObra, perfis, acessorios, variacoes, comprasSolicitacoes, comprasPedidos, estoqueMovimentos,
      insumos, insumosMovimentos,
    ] = await Promise.all([
      temPermissao('financeiro.consultar') ? safeGet('ew_obra_orcamento_niveis',{select:'nivel_nome,categoria_base,faturar,valor,empresa_faturamento_nome',empresa_id:eqEmp,obra_id:eqObra,order:'linha.asc'}) : null,
      temPermissao('financeiro.consultar') ? safeGet('ew_obra_orcamento',{select:'aluminio,acessorios,vidros,outros,fabricacao,instalacao',empresa_id:eqEmp,obra_id:eqObra,limit:'1'}) : [],
      safeGet('esquadrias', { select: 'id,codigo,descricao,localizacao,largura_mm,altura_mm,quantidade,qtd_liberada,qtd_fabricada', empresa_id: eqEmp, obra_id: eqObra, limit: '2000' }),
      safeGet('ew_obra_faturamentos', { select: '*', empresa_id: eqEmp, obra_id: eqObra, order: 'criado_em.desc', limit: '1000' }),
      safeGet('ew_obra_despesas', { select: '*', empresa_id: eqEmp, obra_id: eqObra, order: 'criado_em.desc', limit: '1000' }),
      safeGet('romaneios', { select: 'id,obra_id,numero,data_saida,motorista,placa,observacoes,criado_em,status', empresa_id: eqEmp, obra_id: eqObra, order: 'criado_em.desc', limit: '500' }),
      safeGet('ew_fornecedores', { select: 'id,nome,ativo', empresa_id: eqEmp, order: 'nome.asc', limit: '1000' }),
      safeGet('ew_locais_fisicos', { select: 'nome,ativo', empresa_id: eqEmp, order: 'nome.asc', limit: '300' }),
      safeGet('ew_precificacao_revisoes', { select: 'id,versao,aprovado_em', empresa_id: eqEmp, obra_id: eqObra, order: 'versao.desc', limit: '1' }),
      safeGet('ew_cem_obras_materiais', { select: 'id,tipo,perfil_id,acessorio_id,variacao_id,quantidade_prevista,unidade_prevista,comprimento_total_m,barras_planejadas', empresa_id: eqEmp, obra_id: eqObra, limit: '5000' }),
      safeGet('ew_perfis', { select: 'id,codigo,descricao,fabricante,comprimento_comercial_mm', empresa_id: eqEmp, limit: '5000' }),
      safeGet('ew_acessorios', { select: 'id,codigo,descricao,fabricante,unidade_item,unidade_embalagem', empresa_id: eqEmp, limit: '5000' }),
      safeGet('ew_materiais_variacoes', { select: 'id,perfil_id,acessorio_id,tipo,cor,acabamento', empresa_id: eqEmp, limit: '5000' }),
      safeGet('ew_compras_solicitacoes', { select: 'id,numero,status,criado_em,observacoes', empresa_id: eqEmp, obra_id: eqObra, order: 'criado_em.desc', limit: '500' }),
      safeGet('ew_compras_pedidos', { select: 'id,numero,status,criado_em,fornecedor_nome,observacoes', empresa_id: eqEmp, obra_id: eqObra, order: 'criado_em.desc', limit: '500' }),
      safeGet('ew_estoque_obras_movimentos', { select: 'variacao_id,quantidade_delta,unidade,comprimento_mm', empresa_id: eqEmp, obra_id: eqObra, limit: '5000' }),
      safeGet('ew_insumos', { select: 'id,categoria,codigo,descricao,unidade', empresa_id: eqEmp, limit: '2000' }),
      safeGet('ew_estoque_insumos_movimentos', { select: 'insumo_id,categoria,codigo,descricao,unidade,quantidade_delta', empresa_id: eqEmp, obra_id: eqObra, limit: '2000' }),
    ]);

    const fatIds = faturamentos.map(f => f.id).filter(Boolean);
    const romIds = romaneios.map(r => r.id).filter(Boolean);
    const pedIds = comprasPedidos.map(p => p.id).filter(Boolean);
    const revId = revisoes[0]?.id || null;

    const [faturamentoItens, romaneioItens, precificacaoItens, comprasPedidosItens] = await Promise.all([
      fatIds.length ? safeGet('ew_obra_faturamentos_itens', { select: 'faturamento_id,esquadria_id,quantidade,valor_total,area_m2', empresa_id: eqEmp, faturamento_id: `in.(${fatIds.join(',')})`, limit: '5000' }) : [],
      romIds.length ? safeGet('romaneios_itens', { select: 'romaneio_id,esquadria_id,codigo,descricao,localizacao,fabrica,unidade,quantidade', romaneio_id: `in.(${romIds.join(',')})`, limit: '5000' }) : [],
      revId ? safeGet('ew_precificacao_revisoes_itens', { select: 'esquadria_id,categoria_nome_snapshot,quantidade,area_m2,fabricacao_centavos,instalacao_centavos', empresa_id: eqEmp, obra_id: eqObra, revisao_id: `eq.${revId}`, limit: '3000' }) : [],
      pedIds.length ? safeGet('ew_compras_pedidos_itens', { select: 'id,pedido_id,codigo,descricao,unidade,quantidade,valor_unitario,valor_desconto,observacoes', empresa_id: eqEmp, pedido_id: `in.(${pedIds.join(',')})`, limit: '5000' }) : [],
    ]);

    return {
      niveisOrcamento,
      orcamento: Array.isArray(orcamentoRows) ? (orcamentoRows[0] || null) : null,
      esquadrias,
      faturamentos,
      faturamentoItens,
      despesas,
      romaneios,
      romaneioItens,
      fornecedores,
      locais,
      precificacaoItens,
      materiaisObra,
      perfis,
      acessorios,
      variacoes,
      comprasSolicitacoes,
      comprasPedidos,
      comprasPedidosItens,
      estoqueMovimentos,
      insumos,
      insumosMovimentos,
    };
  }

  function templatesEmpresaMap() {
    const out = {};
    if (!state.companyId || !state.core?.OMIE_TIPOS) return out;
    for (const tipoId of Object.keys(state.core.OMIE_TIPOS)) {
      const rec = loadTemplateMem(state.companyId, tipoId);
      if (rec) out[tipoId] = rec;
    }
    return out;
  }

  function contextoAtual() {
    const obra = obrasDisponiveis().find(w => w.id === state.obraId) || {};
    const d = state.obraData || {};
    const localAtivoPadrao = (d.locais || []).find(l => l.ativo !== false && l.nome)?.nome || '';
    const cfgEfetiva = {
      ...(state.configEmpresa || {}),
      local_estoque_padrao: (state.configEmpresa?.local_estoque_padrao || localAtivoPadrao || '').trim(),
    };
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
      empresaNome: currentCompany?.nome || '',
      homologacaoFiscal: destinoAplicativoTesteOmie(),
      obra,
      configEmpresa: cfgEfetiva,
      obraDados: state.obraDados || {},
      fornecedoresDados: fornComMem,
      itensOsManuais: state.itensOsManuais || [],
      equivalencias: state.equivalencias || [],
      niveisOrcamento: d.niveisOrcamento || [],
      orcamento: d.orcamento || null,
      esquadrias: d.esquadrias || [],
      precificacaoItens: d.precificacaoItens || [],
      faturamentos: d.faturamentos || [],
      faturamentoItens: d.faturamentoItens || [],
      despesas: d.despesas || [],
      romaneios: d.romaneios || [],
      romaneioItens: d.romaneioItens || [],
      fornecedores: d.fornecedores || [],
      materiaisObra: d.materiaisObra || [],
      perfis: d.perfis || [],
      acessorios: d.acessorios || [],
      variacoes: d.variacoes || [],
      comprasSolicitacoes: d.comprasSolicitacoes || [],
      comprasPedidos: d.comprasPedidos || [],
      comprasPedidosItens: d.comprasPedidosItens || [],
      estoqueMovimentos: d.estoqueMovimentos || [],
      insumos: d.insumos || [],
      insumosMovimentos: d.insumosMovimentos || [],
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

  function avisoEnvio() {
    const aviso = el('omieAvisoEnvio');
    if (!aviso) return;
    const ocupado = state.syncBusy || state.processo?.ativo;
    const etapa = state.syncProgresso?.etapas?.find(x=>x.status==='executando');
    const titulo = ocupado ? (state.etapaEnvio || etapa?.label?.split(' (/')[0] || state.processo?.etapa || 'Aguardando resposta do OMIE…') : state.feedback?.msg;
    aviso.hidden = !titulo;
    aviso.style.borderLeftColor = ocupado ? '#1571bb' : state.feedback?.isError ? '#bc322b' : '#087655';
    aviso.innerHTML = ocupado
      ? '<div style="display:flex;align-items:center;gap:12px"><progress aria-label="Em andamento" style="width:60px;flex:none;accent-color:#1571bb"></progress><div><strong>'+esc(titulo)+'</strong><div style="font-size:13px;color:#526678">Aguarde a resposta. Não precisa clicar novamente.</div></div></div>'
      : '<button type="button" class="btn secondary" style="float:right;margin-left:10px" aria-label="Fechar aviso">×</button><strong>'+(state.feedback?.isError?'Atenção':'Resultado')+'</strong><div style="white-space:pre-line">'+esc(titulo||'')+'</div>';
    aviso.querySelector('button')?.addEventListener('click',()=>{aviso.hidden=true;state.feedback=null;const box=el('omieFeedback');if(box)box.textContent='';});
  }

  function setFeedback(msg, isError = false) {
    state.feedback = {msg, isError};
    avisoEnvio();
    const box = el('omieFeedback');

    if (!box) return;
    box.style.whiteSpace = 'pre-line';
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

  async function carregarStatusApi(companyId, obraId) {
    if (!companyId) {
      state.edgeDisponivel = false;
      state.edgeErro = '';
      state.apiEstado = defaultApiEstado();
      return;
    }
    try {
      const res = await omieEdgeCall({ acao: 'status', empresa_id: companyId, obra_id: obraId || null });
      if (companyId !== state.companyId || obraId !== state.obraId) return;
      if (res && res.conexao) {
        state.demoAutorizada = res.demo_autorizada === true;
        state.edgeDisponivel = true;
        state.edgeErro = '';
        state.apiEstado = {
          conexao: { ...defaultApiEstado().conexao, ...res.conexao },
          vinculos: Array.isArray(res.vinculos) ? res.vinculos : [],
          produtos_vinculados: Array.isArray(res.produtos_vinculados) ? res.produtos_vinculados : (Array.isArray(res.vinculos) ? res.vinculos.filter(v => v.entidade === 'produto') : []),
          produtos_pendencias: Array.isArray(res.produtos_pendencias) ? res.produtos_pendencias : [],
          pedidos_compra: Array.isArray(res.pedidos_compra) ? res.pedidos_compra : [],
          ordens_servico: Array.isArray(res.ordens_servico) ? res.ordens_servico : [],
          historico: Array.isArray(res.historico) ? res.historico : [],
        };
        return;
      }
    } catch (err) {
      if (companyId !== state.companyId || obraId !== state.obraId) return;
      state.edgeErro = err?.message || String(err || '');
    }
    if (companyId !== state.companyId || obraId !== state.obraId) return;
    state.demoAutorizada = false;
    state.edgeDisponivel = false;
    state.apiEstado = defaultApiEstado();
  }

  function resumoFinanceiroOmie() {
    if (!temPermissao('financeiro.consultar')) return '';
    let itens = state.obraData?.niveisOrcamento;
    if ((!Array.isArray(itens) || !itens.length) && state.obraData?.orcamento && state.core?.montarTetosOrcamentariosObra) {
      const tetos = state.core.montarTetosOrcamentariosObra(contextoAtual());
      if (tetos?.itens?.length) {
        itens = tetos.itens.map(t => ({
          nivel_nome: t.nivel_nome,
          categoria_base: t.categoria_base,
          faturar: t.faturar === true,
          valor: Number(t.valor_previsto || 0),
          empresa_faturamento_nome: t.empresa_faturamento || (t.faturar ? 'Empresa a definir' : 'Teto orçamentário de gasto'),
        }));
      }
    }
    if (!itens) return '';
    if (!itens.length || itens.some(x=>typeof x.faturar!=='boolean'||x.valor==null||!Number.isFinite(Number(x.valor)))) return '<p class="hint">Orçamento por categoria indisponível. Consulte o financeiro da obra.</p>';
    const moeda=centavos=>(centavos/100).toLocaleString('pt-BR',{style:'currency',currency:'BRL'});
    const total=lista=>lista.reduce((n,x)=>n+Math.round(Number(x.valor)*100),0);
    const grupo=(faturar,titulo)=>{
      const linhas=itens.filter(x=>x.faturar===faturar);
      return `<section style="padding:14px;border:1px solid #dbe5ec;border-radius:12px">
        <div style="display:flex;justify-content:space-between;gap:8px;flex-wrap:wrap;color:#123c54"><b>${titulo}</b><b>${moeda(total(linhas))}</b></div>
        ${linhas.map(x=>`<div style="display:flex;justify-content:space-between;gap:8px;align-items:start;flex-wrap:wrap;border-top:1px solid #e3ebf1;padding-top:8px;margin-top:8px"><div>${esc(x.nivel_nome)}<div class="hint">${esc(x.empresa_faturamento_nome||'Empresa a definir')}${faturar && !['fabricacao','instalacao'].includes(x.categoria_base)?' · Fora do envio automático, requer composição e vínculo próprios':''}</div></div><strong>${moeda(total([x]))}</strong></div>`).join('')}
      </section>`;
    };
    return `<div style="margin:14px 0"><strong>Orçamento da obra · ${moeda(total(itens))}</strong><div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,310px),1fr));gap:12px;margin:10px 0">${grupo(true,'Faturável')}${grupo(false,'Tetos de gastos')}</div><p class="hint">Valores previstos no EWGEST. Os tetos não geram pedidos, despesas nem cobranças no OMIE (exportados na aba Tetos_Orcamentarios_Obra do arquivo 10 de apoio).</p></div>`;
  }

  function obterEstadoProdutosObra() {
    if (!state.apiCore?.conciliarEstadoProdutosObra || !state.obraData) return null;
    const api = state.apiEstado || defaultApiEstado();
    const vincs = Array.isArray(api.produtos_vinculados) && api.produtos_vinculados.length
      ? api.produtos_vinculados
      : (api.vinculos || []).filter(v => v.entidade === 'produto');
    return state.apiCore.conciliarEstadoProdutosObra(contextoAtual(), vincs, api.produtos_pendencias || []);
  }

  function renderPainelProdutosOmie(estadoProd, canSync, envioReal) {
    const rel = state.relatorioProdutos;
    const visao = state.visaoPendencias || (rel ? 'resultado' : null);
    if (!visao) return '';
    const filtro = String(state.filtroPendencias || '').trim().toLowerCase();
    const matchFiltro = (item) => {
      if (!filtro) return true;
      return `${item.codigo || ''} ${item.descricao || ''} ${item.motivo || ''} ${item.categoria || ''}`.toLowerCase().includes(filtro);
    };
    const busy = state.syncBusy || state.decisoesBusy;

    if (visao === 'ignorados') {
      const ignorados = estadoProd?.ignorados || [];
      const filtrados = ignorados.filter(matchFiltro);
      const gruposMap = new Map();
      for (const it of filtrados) {
        if (!gruposMap.has(it.categoria)) gruposMap.set(it.categoria, []);
        gruposMap.get(it.categoria).push(it);
      }
      return `
        <div id="omieProdutosResultadoPanel" class="panel" style="margin-top:12px;border-left:4px solid #64748b">
          <div style="display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap">
            <div>
              <strong>Itens retirados da integração (${ignorados.length})</strong>
              <div class="hint">Os dados originais da obra continuam intactos. Você pode voltar qualquer item para pendentes quando quiser.</div>
            </div>
            <div class="omieActions" style="margin:0">
              ${ignorados.length ? `<button id="omieBtnRecuperarTodosIgnorados" type="button" class="btn secondary" ${!canSync || busy ? 'disabled' : ''}>Voltar todos para pendentes</button>` : ''}
              <button id="omieBtnFecharPainelProdutos" type="button" class="btn secondary">Fechar</button>
            </div>
          </div>
          ${ignorados.length ? `
            <div style="margin:10px 0">
              <input id="omieBuscaPendencias" type="search" value="${esc(state.filtroPendencias || '')}" placeholder="Pesquisar por código, nome ou motivo…" style="width:100%;max-width:420px;box-sizing:border-box">
            </div>
            ${[...gruposMap.entries()].map(([cat, itens]) => `
              <details class="omieDisclosure omieProdGroup" open style="margin-top:8px">
                <summary style="display:flex;justify-content:space-between;gap:8px;flex-wrap:wrap">
                  <span><strong>${esc(cat)}</strong> · ${itens.length} retirado(s)</span>
                </summary>
                <div style="padding:8px 0">
                  <div class="omieActions" style="margin:0 0 8px">
                    <button type="button" class="btn secondary" data-omie-recuperar-grupo="${esc(cat)}" ${!canSync || busy ? 'disabled' : ''}>Voltar grupo para pendentes (${itens.length})</button>
                  </div>
                  <div style="display:flex;flex-direction:column;gap:6px">
                    ${itens.map(it => `
                      <div style="display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;padding:8px;border:1px solid #e2e8f0;border-radius:8px;overflow-wrap:anywhere">
                        <div style="min-width:0;flex:1 1 200px">
                          <strong>${esc(it.codigo)}</strong> · ${esc(it.descricao || '')}
                          ${it.motivo ? `<div class="hint">${esc(it.motivo)}</div>` : ''}
                        </div>
                        <button type="button" class="btn secondary" data-omie-recuperar-item="${esc(it.codigo)}" ${!canSync || busy ? 'disabled' : ''}>Voltar para pendentes</button>
                      </div>
                    `).join('')}
                  </div>
                </div>
              </details>
            `).join('') || '<p class="hint">Nenhum item retirado corresponde à pesquisa.</p>'}
          ` : '<p class="hint" style="margin-top:8px">Nenhum item retirado desta integração.</p>'}
        </div>
      `;
    }

    // Visão 'resultado' (após transmissão) ou 'pendencias' (gerenciamento centralizado de pendências)
    const isResultado = visao === 'resultado' && Boolean(rel);
    const itensDecisao = isResultado
      ? (rel.naoConcluidos || [])
      : (estadoProd?.pendentes || []).map(p => ({
        codigo: p.codigo,
        categoria: p.categoria,
        descricao: p.descricao,
        status: p.vinculo_fornecedor_pendente ? 'vinculo_fornecedor' : (p.confirmacao_incerta ? 'incerto' : (p.ncmConfirmado === false ? 'sem_ncm' : 'restante')),
        motivo: p.motivo || 'Aguardando envio para o OMIE.',
        categoria_erro: p.categoria_erro || '',
        confirmacao_incerta: p.confirmacao_incerta === true,
        vinculo_fornecedor_pendente: p.vinculo_fornecedor_pendente === true,
        decisao: 'pendente',
      }));

    const decisaoDe = (cod) => state.decisoesRascunho.get(String(cod || '').trim().toUpperCase()) || 'pendente';
    const filtrados = itensDecisao.filter(matchFiltro);
    const gruposResumo = isResultado
      ? (rel.grupos || [])
      : (() => {
        const gm = new Map();
        for (const it of itensDecisao) {
          if (!gm.has(it.categoria)) gm.set(it.categoria, { categoria: it.categoria, previsto: 0, enviados: 0, existentes: 0, rejeitados: 0, restantes: 0, naoConcluidos: [] });
          const g = gm.get(it.categoria);
          g.previsto++;
          g.restantes++;
          g.naoConcluidos.push(it);
        }
        return [...gm.values()];
      })();

    const countPendSel = itensDecisao.filter(x => decisaoDe(x.codigo) === 'pendente').length;
    const countIgnSel = itensDecisao.filter(x => decisaoDe(x.codigo) === 'ignorado').length;

    return `
      <div id="omieProdutosResultadoPanel" class="panel" style="margin-top:12px;border-left:4px solid ${isResultado && rel.interrompido ? '#d97706' : (isResultado && rel.concluidoIntegralmente ? '#15803d' : '#1571bb')}">
        <div style="display:flex;justify-content:space-between;align-items:flex-start;gap:8px;flex-wrap:wrap">
          <div>
            <strong>${isResultado ? 'Resultado do envio de produtos para o OMIE' : `Pendências da integração (${itensDecisao.length})`}</strong>
            <div class="hint">${isResultado
              ? (rel.concluidoIntegralmente ? 'Todos os produtos previstos foram confirmados no OMIE.' : 'Itens não enviados ficam salvos automaticamente como pendentes. Você pode reenviar depois ou retirar desta integração sem alterar a obra.')
              : 'Escolha "Manter pendente" para enviar depois ou "Retirar da integração" (sem excluir da obra), por grupo ou item a item.'}</div>
          </div>
          <button id="omieBtnFecharPainelProdutos" type="button" class="btn secondary">Fechar</button>
        </div>

        ${isResultado ? `
          <div id="omieProdutosMetricas" style="display:grid;grid-template-columns:repeat(auto-fit,minmax(110px,1fr));gap:8px;margin-top:10px">
            <div style="padding:8px 10px;border:1px solid #dbe5ec;border-radius:8px"><div class="hint">Previsto</div><strong id="omieMetPrevisto">${rel.totalPrevisto}</strong></div>
            <div style="padding:8px 10px;border:1px solid #bbf7d0;border-radius:8px;background:#f0fdf4"><div class="hint">Enviados</div><strong id="omieMetEnviados">${rel.enviados.length}</strong></div>
            <div style="padding:8px 10px;border:1px solid #dbeafe;border-radius:8px;background:#eff6ff"><div class="hint">Já existiam</div><strong id="omieMetExistentes">${rel.existentes.length}</strong></div>
            <div style="padding:8px 10px;border:1px solid #fecaca;border-radius:8px;background:#fef2f2"><div class="hint">Recusados</div><strong id="omieMetRejeitados">${rel.rejeitados.length}</strong></div>
            <div style="padding:8px 10px;border:1px solid #fde68a;border-radius:8px;background:#fffbeb"><div class="hint">Restantes</div><strong id="omieMetRestantes">${rel.totalRestantes}</strong></div>
          </div>
          ${rel.motivoInterrupcao ? `
            <div id="omieMotivoInterrupcao" style="margin-top:10px;padding:10px 12px;border-radius:8px;background:#fffbeb;border:1px solid #f59e0b;color:#78350f;overflow-wrap:anywhere">
              <strong>Por que o envio parou:</strong> ${esc(rel.motivoInterrupcao)}
            </div>
          ` : ''}
        ` : ''}

        ${itensDecisao.length ? `
          <div style="margin-top:12px;display:flex;gap:8px;flex-wrap:wrap;align-items:center">
            <input id="omieBuscaPendencias" type="search" value="${esc(state.filtroPendencias || '')}" placeholder="Pesquisar produto por código, nome ou motivo…" style="flex:1 1 220px;min-width:0;max-width:360px;box-sizing:border-box">
            <button id="omieBtnDecisaoTodosPend" type="button" class="btn secondary" ${!canSync || busy ? 'disabled' : ''}>Manter todos pendentes</button>
            <button id="omieBtnDecisaoTodosIgn" type="button" class="btn secondary" ${!canSync || busy ? 'disabled' : ''}>Retirar todos da integração</button>
            ${filtro ? `<button id="omieBtnDecisaoFiltradosPend" type="button" class="btn secondary" ${!canSync || busy ? 'disabled' : ''}>Manter filtrados (${filtrados.length})</button>` : ''}
            ${filtro ? `<button id="omieBtnDecisaoFiltradosIgn" type="button" class="btn secondary" ${!canSync || busy ? 'disabled' : ''}>Retirar filtrados (${filtrados.length})</button>` : ''}
          </div>
          <div class="hint" style="margin-top:6px">Escolhido: <strong>${countPendSel}</strong> para enviar depois · <strong>${countIgnSel}</strong> para retirar desta integração.</div>
        ` : ''}

        <div id="omieProdutosGruposWrap" style="margin-top:10px">
          ${gruposResumo.map(g => {
            const itensGrupo = (g.naoConcluidos || []).filter(matchFiltro);
            if (filtro && !itensGrupo.length) return '';
            return `
              <details class="omieDisclosure omieProdGroup" data-omie-grupo="${esc(g.categoria)}" ${itensGrupo.length ? 'open' : ''} style="margin-top:8px">
                <summary style="display:flex;justify-content:space-between;gap:8px;flex-wrap:wrap">
                  <span><strong>${esc(g.categoria)}</strong></span>
                  <span class="hint">Previsto: ${g.previsto} · Enviados: ${g.enviados} · Já existiam: ${g.existentes} · Recusados: ${g.rejeitados} · Restantes: ${g.restantes}</span>
                </summary>
                <div style="padding:8px 0">
                  ${itensGrupo.length ? `
                    <div class="omieActions" style="margin:0 0 8px">
                      <button type="button" class="btn secondary" data-omie-grupo-acao="pendente" data-omie-grupo-nome="${esc(g.categoria)}" ${!canSync || busy ? 'disabled' : ''}>Manter grupo pendente (${itensGrupo.length})</button>
                      <button type="button" class="btn secondary" data-omie-grupo-acao="ignorado" data-omie-grupo-nome="${esc(g.categoria)}" ${!canSync || busy ? 'disabled' : ''}>Retirar grupo da integração (${itensGrupo.length})</button>
                    </div>
                    <div style="display:flex;flex-direction:column;gap:6px">
                      ${itensGrupo.map(it => {
                        const dec = decisaoDe(it.codigo);
                        const statusLbl = it.status === 'rejeitado'
                          ? 'Recusado'
                          : (it.vinculo_fornecedor_pendente || it.status === 'vinculo_fornecedor'
                            ? 'Vínculo fornecedor'
                            : (it.confirmacao_incerta ? 'Aguardando confirmação' : (it.status === 'sem_ncm' ? 'Sem NCM' : 'Pendente')));
                        return `
                          <div class="omiePendItemRow" data-omie-item-cod="${esc(it.codigo)}" style="display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;padding:8px;border:1px solid #e2e8f0;border-radius:8px;overflow-wrap:anywhere">
                            <div style="min-width:0;flex:1 1 210px">
                              <div><strong>${esc(it.codigo)}</strong> · ${esc(it.descricao || '')} <span class="omieBadge ${it.status === 'rejeitado' ? 'err' : 'warn'}">${esc(statusLbl)}</span></div>
                              ${it.motivo ? `<div class="hint">${esc(it.motivo)}</div>` : ''}
                            </div>
                            <select aria-label="Escolha para ${esc(it.codigo)}" data-omie-item-decisao="${esc(it.codigo)}" ${!canSync || busy ? 'disabled' : ''} style="min-width:175px;max-width:100%">
                              <option value="pendente" ${dec === 'pendente' ? 'selected' : ''}>Manter pendente</option>
                              <option value="ignorado" ${dec === 'ignorado' ? 'selected' : ''}>Retirar da integração</option>
                            </select>
                          </div>
                        `;
                      }).join('')}
                    </div>
                  ` : '<p class="hint" style="margin:4px 0">Todos os itens deste grupo já estão confirmados no OMIE.</p>'}
                </div>
              </details>
            `;
          }).join('')}
        </div>

        ${itensDecisao.length ? `
          <div class="omieActions" style="margin-top:12px">
            <button id="omieBtnSalvarDecisoesProdutos" type="button" class="btn primary" ${!canSync || busy ? 'disabled' : ''}>${state.decisoesBusy ? 'Salvando escolhas…' : 'Salvar escolhas'}</button>
            ${countPendSel > 0 ? `<button id="omieBtnEnviarPendenciasPainel" type="button" class="btn secondary" ${!canSync || !envioReal || busy ? 'disabled' : ''}>Enviar pendências (${countPendSel})</button>` : ''}
          </div>
        ` : ''}
      </div>
    `;
  }

  function renderTabApi(obraAtual, canSync, canCred) {
    canCred = canCred && OMIE_CONEXAO_REAL_LIBERADA;
    const api = state.apiEstado || defaultApiEstado();
    const conn = api.conexao || defaultApiEstado().conexao;
    const pedidosObra = (api.pedidos_compra || []).filter(p => !p.obra_id || p.obra_id === obraAtual.id);
    const osObra = (api.ordens_servico || []).filter(o => o.obra_id === obraAtual.id);
    const vinculosObra = (api.vinculos || []).filter(v => !v.ewgest_id || v.ewgest_id === obraAtual.id || v.entidade === 'fornecedor');
    const vincCliente = vinculosObra.find(x => x.entidade === 'cliente' && x.ewgest_id === obraAtual.id && Number(x.omie_id) > 0);
    const vincProjeto = vinculosObra.find(x => x.entidade === 'projeto' && x.ewgest_id === obraAtual.id && Number(x.omie_id) > 0);
    const totalInst = (state.obraData?.precificacaoItens || []).reduce((acc, p) => acc + Number(p.instalacao_centavos || 0), 0) / 100;
    const valorSugeridoOs = Number(state.obraDados.os_valor_unitario || 0) || totalInst;
    const conectado = estaConectadoOmie();
    const temCred = temCredencialConfigurada();
    const envioReal = usaApiReal();
    const estadoProd = obterEstadoProdutosObra();
    const resumoProd = state.apiCore?.resumirContagensProdutosSemDuplicar
      ? state.apiCore.resumirContagensProdutosSemDuplicar(estadoProd)
      : { total: 0, confirmados: 0, aindaNaoEnviados: 0, pendentes: 0, ignorados: 0, pendentesVinculoFornecedor: 0 };
    const ctxAtual = contextoAtual();
    const lotePreview = state.apiCore?.prepararLoteProdutosObraOmie && state.obraData
      ? state.apiCore.prepararLoteProdutosObraOmie(ctxAtual, [])
      : { prontos: [], pendentesNcm: [] };
    const confObra = state.apiCore?.resumirConferenciaObraOmie && state.obraData
      ? state.apiCore.resumirConferenciaObraOmie(ctxAtual)
      : { totalFabricacao: 0, totalInstalacao: 0, esquadriasQtdTipos: 0, itensNcmAusente: 0 };
    const sel = state.selecaoEnvio || { produtos: true, cliente: false, projeto: false, pedido_venda: false, ordem_servico: false };
    const qtdSelecionados = Object.values(sel).filter(Boolean).length;
    const clienteDoc = String(state.obraDados?.cliente_cnpj_cpf || '').trim();
    const clienteNome = String(state.obraDados?.cliente_razao_social || obraAtual.cliente || '').trim();
    const prodElegiveisAgora = resumoProd.aindaNaoEnviados + resumoProd.pendentes;

    const nomeAcaoSimples = (acao) => ({
      cadastrar_produtos_obra: 'Envio de produtos',
      cadastrar_cliente_obra: 'Cadastro de cliente',
      cadastrar_obra_projeto: 'Cadastro de projeto',
      enviar_pedido_venda: 'Pedido de venda (Fabricação)',
      enviar_ordem_servico: 'Ordem de serviço (Instalação)',
      consultar_situacao_faturamentos: 'Consulta de retornos e faturamentos',
      importar_pedidos_compra: 'Consulta de pedidos de compra',
      sincronizar_clientes_fornecedores: 'Sincronização de clientes e fornecedores',
      testar_conexao: 'Teste de conexão',
    }[acao] || acao);

    const prog = state.syncProgresso;
    const progHtml = prog?.etapas?.length ? `
      <div class="omiePreviewWrap" style="margin-top:10px">
        <table class="omieTable" id="omieSyncProgressTable">
          <thead><tr><th>Item</th><th>Situação</th><th>Resultado</th></tr></thead>
          <tbody>
            ${prog.etapas.map(et => {
              const cls = et.status === 'concluida' || et.status === 'pulada_ja_concluida' ? 'ok' : (et.status === 'erro' ? 'err' : 'warn');
              const lbl = et.status === 'pendente' ? 'Pendente' : et.status === 'concluida' ? 'Confirmado no OMIE' : (et.status === 'pulada_ja_concluida' ? 'Já confirmado' : (et.status === 'erro' ? 'Não enviado' : (et.status === 'executando' ? 'Enviando…' : 'Aguardando')));
              return `<tr>
                <td><strong>${esc(et.label)}</strong></td>
                <td><span class="omieBadge ${cls}">${esc(lbl)}</span></td>
                <td>${esc(et.detalhe || '—')}</td>
              </tr>`;
            }).join('')}
          </tbody>
        </table>
      </div>
    ` : '';

    const osFormHtml = `
      <form id="omieOsForm" class="panel" style="margin-top:10px">
        <h4 style="margin:0 0 4px">Dados da ordem de serviço (Instalação)</h4>
        <p class="hint" style="margin:0 0 10px">Revise o serviço e o valor antes de enviar. Nenhuma nota fiscal será emitida.</p>
        <div class="omieGrid2">
          <div><label for="omieApiDoc">CNPJ ou CPF do cliente *</label><input id="omieApiDoc" name="cliente_cnpj_cpf" required autocomplete="off" inputmode="numeric" value="${esc(clienteDoc)}"></div>
          <div><label for="omieApiCliente">Nome ou razão social *</label><input id="omieApiCliente" name="cliente_razao_social" required value="${esc(clienteNome)}"></div>
          <div><label>Referência da OS *</label><input name="referencia" required value="${esc(`OS-${obraAtual.codigo || obraAtual.id.slice(0, 6)}-01`)}" ${canSync ? '' : 'disabled'}></div>
          <div><label>Descrição do serviço *</label><input name="descricao" required value="${esc(`Instalação de esquadrias — Obra ${obraAtual.nome}`)}" ${canSync ? '' : 'disabled'}></div>
          <div><label>Quantidade *</label><input name="quantidade" type="number" step="0.01" min="0.01" required value="1" ${canSync ? '' : 'disabled'}></div>
          <div><label>Valor unitário (R$) *</label><input name="valor_unitario" type="number" step="0.01" min="0.01" required value="${esc(valorSugeridoOs > 0 ? valorSugeridoOs.toFixed(2) : '')}" ${canSync ? '' : 'disabled'}></div>
          <div><label>Data prevista</label><input name="data_previsao" type="date" value="${esc(obraAtual.prazo_previsto || new Date().toISOString().slice(0, 10))}" ${canSync ? '' : 'disabled'}></div>
          <div><label>Código do serviço no OMIE *</label><input name="codigo_servico_omie" placeholder="Código cadastrado no OMIE" required inputmode="numeric" ${canSync ? '' : 'disabled'}></div>
          <div><label>Categoria do serviço no OMIE *</label><input name="codigo_categoria" required value="${esc(state.configEmpresa?.categoria_servico_padrao || '')}" ${canSync ? '' : 'disabled'}></div>
          <div><label>Código da conta corrente no OMIE *</label><input name="codigo_conta_corrente" required inputmode="numeric" ${canSync ? '' : 'disabled'}></div>
        </div>
        <div class="omieActions" style="margin-top:10px">
          <button id="omieBtnEnviarOS" type="submit" class="btn secondary" ${!canSync || !envioReal || state.syncBusy ? 'disabled' : ''}>Enviar somente esta OS</button>
        </div>
      </form>
    `;

    const resumoCardsHtml = `
      <div id="omieProdutosResumoCards" aria-label="Resumo dos produtos da obra">
        <div class="omieResumoCards">
          <div class="omieResumoCard ok">
            <small>Confirmados</small>
            <strong id="omieResumoConfirmados">${resumoProd.confirmados}</strong>
          </div>
          <div class="omieResumoCard info">
            <small>Ainda não enviados</small>
            <strong id="omieResumoNaoEnviados">${resumoProd.aindaNaoEnviados}</strong>
          </div>
          <div class="omieResumoCard warn">
            <small>Pendentes</small>
            <strong id="omieResumoPendentes">${resumoProd.pendentes}</strong>
            ${resumoProd.pendentesVinculoFornecedor > 0 ? `<div class="hint" style="font-size:.74rem">${resumoProd.pendentesVinculoFornecedor} aguardando fornecedor</div>` : ''}
          </div>
          <div class="omieResumoCard muted">
            <small>Ignorados</small>
            <strong id="omieResumoIgnorados">${resumoProd.ignorados}</strong>
          </div>
        </div>
        <div class="hint" style="margin-top:2px">Total da obra: <strong>${resumoProd.total}</strong> produto(s) (cada produto é contado em apenas uma situação).</div>
      </div>
    `;

    const pendenciasBarHtml = (resumoProd.pendentes > 0 || resumoProd.ignorados > 0 || resumoProd.confirmados > 0) ? `
      <div id="omieProdutosPendenciasBar" style="margin-top:10px;padding:10px 12px;border:1px solid ${resumoProd.pendentes > 0 ? '#f59e0b' : '#cbd5e1'};border-radius:10px;background:${resumoProd.pendentes > 0 ? '#fffbeb' : '#f8fafc'};display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap">
        <div style="min-width:0;flex:1 1 220px">
          ${resumoProd.pendentes > 0
            ? `<strong>${resumoProd.pendentes} produto(s) pendente(s) de envio ao OMIE</strong>`
            : `<strong>${resumoProd.confirmados} produto(s) confirmado(s) no OMIE</strong>`}
          <div class="hint">Confirmados: ${resumoProd.confirmados} · Ainda não enviados: ${resumoProd.aindaNaoEnviados}${resumoProd.pendentes ? ` · Pendentes: ${resumoProd.pendentes}` : ''}${resumoProd.ignorados ? ` · Ignorados: ${resumoProd.ignorados}` : ''}</div>
        </div>
        <div class="omieActions" style="margin:0">
          ${resumoProd.pendentes > 0 ? `<button id="omieBtnEnviarPendencias" type="button" class="btn primary" ${!canSync || !envioReal || state.syncBusy ? 'disabled' : ''}>Enviar pendências (${resumoProd.pendentes})</button>` : ''}
          ${resumoProd.pendentes > 0 ? `<button id="omieBtnConsultarPendencias" type="button" class="btn secondary" ${state.syncBusy ? 'disabled' : ''}>Gerenciar pendências</button>` : ''}
          ${resumoProd.ignorados > 0 ? `<button id="omieBtnVerIgnorados" type="button" class="btn secondary" ${state.syncBusy ? 'disabled' : ''}>Ver ignorados (${resumoProd.ignorados})</button>` : ''}
        </div>
      </div>
    ` : '';

    const statusDetalhe = conectado
      ? (conn.ultimo_teste_mensagem || 'Conexão validada com o OMIE.')
      : (state.edgeErro || conn.ultimo_teste_mensagem || (temCred ? 'Conexão cadastrada — teste em Configurações avançadas.' : 'Conexão ainda não configurada. Abra Configurações avançadas para conectar.'));

    const conferenciaHtml = (() => {
      const linhas = [];
      if (sel.cliente) {
        const alerta = !clienteDoc || !clienteNome;
        linhas.push(`
          <div class="omieConfRow ${alerta ? 'warn' : ''}">
            <strong>Cliente da obra</strong>
            <div class="hint">${vincCliente
              ? `Já cadastrado no OMIE (será mantido sem duplicar).`
              : (alerta
                ? 'Falta informar o CNPJ/CPF e o nome do cliente antes de enviar.'
                : `Será enviado: ${esc(clienteNome)} · ${esc(clienteDoc)}`)}</div>
          </div>
        `);
      }
      if (sel.projeto) {
        linhas.push(`
          <div class="omieConfRow">
            <strong>Projeto da obra</strong>
            <div class="hint">${vincProjeto
              ? `Já vinculado no OMIE (será mantido sem duplicar).`
              : `Será cadastrado o projeto "${esc(obraAtual.codigo ? `${obraAtual.codigo} - ${obraAtual.nome}` : obraAtual.nome)}".`}</div>
          </div>
        `);
      }
      if (sel.produtos) {
        const qtdSemNcm = lotePreview.pendentesNcm.length;
        const qtdProntosEnviar = Math.max(0, prodElegiveisAgora - qtdSemNcm);
        linhas.push(`
          <div class="omieConfRow ${qtdSemNcm > 0 ? 'warn' : ''}">
            <strong>Produtos da obra</strong>
            <div class="hint">
              ${prodElegiveisAgora > 0
                ? `${qtdProntosEnviar} produto(s) prontos serão enviados agora (${resumoProd.confirmados} já confirmados serão mantidos sem duplicar${resumoProd.ignorados ? `; ${resumoProd.ignorados} retirados não serão enviados` : ''}).`
                : `Todos os ${resumoProd.confirmados} produto(s) já estão confirmados no OMIE (nenhum será duplicado).`}
              ${qtdSemNcm > 0 ? `<br><strong>Atenção:</strong> ${qtdSemNcm} item(ns) ainda estão sem NCM confirmado e não serão enviados até a revisão.` : ''}
            </div>
            ${qtdSemNcm > 0 && podeConsultar() && temPermissao('cadastros.consultar') ? `<div style="margin-top:6px"><button type="button" id="omieRevisarFiscalConf" class="btn secondary">Revisar NCM e CFOP</button></div>` : ''}
          </div>
        `);
      }
      if (sel.pedido_venda) {
        const alertaPv = !vincCliente && !sel.cliente && (!clienteDoc || !clienteNome);
        linhas.push(`
          <div class="omieConfRow ${alertaPv ? 'warn' : ''}">
            <strong>Pedido de venda (Fabricação)</strong>
            <div class="hint">${alertaPv
              ? 'Marque também "Cliente da obra" e "Projeto da obra" antes de enviar o pedido de venda.'
              : `Valor previsto: ${esc(money(confObra.totalFabricacao))} (${confObra.esquadriasQtdTipos} esquadria(s)). Sem emissão de nota fiscal.`}</div>
          </div>
        `);
      }
      if (sel.ordem_servico) {
        linhas.push(`
          <div class="omieConfRow">
            <strong>Ordem de serviço (Instalação)</strong>
            <div class="hint">Valor previsto: ${esc(money(valorSugeridoOs))}. Será registrada sem faturamento e sem emissão de nota fiscal.</div>
          </div>
        `);
      }
      return `
        <div id="omieIntegracaoConferenciaPanel">
          <strong style="font-size:1.02rem">Confira antes de confirmar o envio</strong>
          <div class="hint">Revise abaixo o que será enviado para o OMIE.</div>
          <div class="omieConfList">${linhas.join('')}</div>
          <div class="omieSafetyNote">Nenhuma nota fiscal será emitida e nenhum cadastro já existente será duplicado.</div>
          <div class="omieActions" style="margin-top:12px">
            <button id="omieBtnConfirmarEnvio" type="button" class="btn primary" ${!canSync || !envioReal || state.syncBusy || !qtdSelecionados ? 'disabled' : ''}>Confirmar e enviar para o OMIE</button>
            <button id="omieBtnVoltarSelecao" type="button" class="btn secondary" ${state.syncBusy ? 'disabled' : ''}>Voltar e alterar seleção</button>
          </div>
        </div>
      `;
    })();

    const selecaoHtml = `
      <div id="omieIntegracaoSelecaoPanel">
        <strong style="font-size:1.02rem">O que você deseja enviar para o OMIE?</strong>
        <div class="hint">Marque os itens desejados e clique em <strong>Conferir envio</strong>. Nenhuma nota fiscal será emitida automaticamente.</div>
        <div class="omieSelectList">
          <label class="omieSelectCard ${sel.produtos ? 'checked' : ''}">
            <input type="checkbox" data-omie-sel="produtos" ${sel.produtos ? 'checked' : ''} ${state.syncBusy ? 'disabled' : ''}>
            <div class="omieSelectCardBody">
              <div class="omieSelectCardHead">
                <strong>Produtos da obra</strong>
                <span class="omieBadge ${prodElegiveisAgora > 0 ? 'info' : 'ok'}">${prodElegiveisAgora > 0 ? `${prodElegiveisAgora} para enviar` : 'Todos confirmados'}</span>
              </div>
              <div class="hint">Envia esquadrias, perfis, acessórios e vidros sem duplicar os que já estão no OMIE.</div>
            </div>
          </label>
          <label class="omieSelectCard ${sel.cliente ? 'checked' : ''}">
            <input type="checkbox" data-omie-sel="cliente" ${sel.cliente ? 'checked' : ''} ${state.syncBusy ? 'disabled' : ''}>
            <div class="omieSelectCardBody">
              <div class="omieSelectCardHead">
                <strong>Cliente da obra</strong>
                <span class="omieBadge ${vincCliente ? 'ok' : (clienteDoc ? 'info' : 'warn')}">${vincCliente ? 'Já cadastrado' : (clienteDoc ? 'Pronto' : 'Informar CNPJ/CPF')}</span>
              </div>
              <div class="hint">Cadastra ou vincula o cliente desta obra no OMIE (dados mantidos apenas nesta sessão).</div>
            </div>
          </label>
          ${sel.cliente && !vincCliente ? `
            <div class="omieGrid2" style="padding:10px 12px;border:1px solid #dbe5ec;border-radius:10px;background:#f8fafc">
              <div><label for="omieInlineCliDoc">CNPJ ou CPF do cliente *</label><input id="omieInlineCliDoc" name="cliente_cnpj_cpf" autocomplete="off" inputmode="numeric" value="${esc(clienteDoc)}" placeholder="00.000.000/0000-00" ${state.syncBusy ? 'disabled' : ''}></div>
              <div><label for="omieInlineCliNome">Nome ou razão social *</label><input id="omieInlineCliNome" name="cliente_razao_social" value="${esc(clienteNome)}" placeholder="Razão social do cliente" ${state.syncBusy ? 'disabled' : ''}></div>
            </div>
          ` : ''}
          <label class="omieSelectCard ${sel.projeto ? 'checked' : ''}">
            <input type="checkbox" data-omie-sel="projeto" ${sel.projeto ? 'checked' : ''} ${state.syncBusy ? 'disabled' : ''}>
            <div class="omieSelectCardBody">
              <div class="omieSelectCardHead">
                <strong>Projeto da obra</strong>
                <span class="omieBadge ${vincProjeto ? 'ok' : 'info'}">${vincProjeto ? 'Já vinculado' : 'Pronto'}</span>
              </div>
              <div class="hint">Cria o projeto da obra no OMIE para organizar pedidos e custos.</div>
            </div>
          </label>
          <label class="omieSelectCard ${sel.pedido_venda ? 'checked' : ''}">
            <input type="checkbox" data-omie-sel="pedido_venda" ${sel.pedido_venda ? 'checked' : ''} ${state.syncBusy ? 'disabled' : ''}>
            <div class="omieSelectCardBody">
              <div class="omieSelectCardHead">
                <strong>Pedido de venda (Fabricação)</strong>
                <span class="omieBadge info">Sem nota fiscal</span>
              </div>
              <div class="hint">Envia o pedido de fabricação das esquadrias (${esc(money(confObra.totalFabricacao))}) sem faturar.</div>
            </div>
          </label>
          <label class="omieSelectCard ${sel.ordem_servico ? 'checked' : ''}">
            <input type="checkbox" data-omie-sel="ordem_servico" ${sel.ordem_servico ? 'checked' : ''} ${state.syncBusy ? 'disabled' : ''}>
            <div class="omieSelectCardBody">
              <div class="omieSelectCardHead">
                <strong>Ordem de serviço (Instalação)</strong>
                <span class="omieBadge info">Sem nota fiscal</span>
              </div>
              <div class="hint">Envia o serviço de instalação (${esc(money(valorSugeridoOs))}) sem faturar.</div>
            </div>
          </label>
          ${sel.ordem_servico ? osFormHtml : ''}
        </div>
        <div class="omieActions" style="margin-top:12px">
          <button id="omieBtnConferirEnvio" type="button" class="btn primary" ${!canSync || !envioReal || state.syncBusy || !qtdSelecionados ? 'disabled' : ''}>Conferir envio (${qtdSelecionados})</button>
          ${prog?.parcial ? `<button id="omieBtnRetomarSyncObra" type="button" class="btn secondary" ${!canSync || !envioReal || state.syncBusy ? 'disabled' : ''}>Retomar etapas pendentes</button>` : ''}
        </div>
      </div>
    `;

    return `
      <div id="omieConexaoResumoTopo" class="omieConnInline">
        <span style="display:inline-flex;align-items:center;gap:6px;font-weight:700;color:${conectado ? '#15803d' : '#b91c1c'}">
          <span aria-hidden="true" style="width:10px;height:10px;border-radius:50%;display:inline-block;background:${conectado ? '#16a34a' : '#dc2626'}"></span>
          ${conectado ? 'Conectado ao OMIE' : 'Não conectado ao OMIE'}
        </span>
        <span class="hint">${esc(conectado ? 'Pronto para integrar com segurança.' : 'Configure a conexão em Configurações avançadas abaixo.')}</span>
      </div>

      <div class="panel" id="omieProdutosResumoPanel">
        <strong>Situação dos produtos desta obra</strong>
        ${resumoCardsHtml}
        ${pendenciasBarHtml}
        ${renderPainelProdutosOmie(estadoProd, canSync, envioReal)}
      </div>

      <div class="panel" id="omieApiFluxoObraPanel">
        ${state.integracaoEtapa === 'conferencia' ? conferenciaHtml : selecaoHtml}
        ${progHtml}
      </div>

      <details id="omieApiDetails" class="panel omieDisclosure" ${state.apiDetails ? 'open' : ''}>
        <summary>Retornos, faturamentos e histórico (${(api.historico || []).length})</summary>
        <div class="omieActions" style="margin-bottom:12px">
          <button id="omieBtnConsultarRetorno" type="button" class="btn secondary" ${!canSync || !usaConexaoRealLeitura() || state.syncBusy ? 'disabled' : ''}>Consultar retornos e faturamentos do OMIE</button>
          <button id="omieBtnImportarPC" type="button" class="btn secondary" ${!canSync || !usaConexaoRealLeitura() || state.syncBusy ? 'disabled' : ''}>Consultar pedidos de compra do OMIE</button>
        </div>

        <div class="panel">
          <h3>Pedidos de compra consultados no OMIE (${pedidosObra.length})</h3>
          ${pedidosObra.length ? `<div class="omiePreviewWrap"><table class="omieTable"><thead><tr><th>Nº Pedido</th><th>Código OMIE</th><th>Fornecedor</th><th>Previsão</th><th>Etapa</th><th>Valor</th></tr></thead><tbody>${pedidosObra.map(p => `<tr><td><strong>${esc(p.numero_pedido)}</strong></td><td>${esc(p.omie_n_cod_ped)}</td><td>${esc(p.fornecedor_nome)}</td><td>${esc(p.data_previsao || '-')}</td><td>${esc(p.etapa || '-')}</td><td>${esc(money(Number(p.valor_total_centavos || 0) / 100))}</td></tr>`).join('')}</tbody></table></div>` : '<p class="muted">Nenhum pedido de compra consultado para esta obra ainda.</p>'}
        </div>

        <div class="panel">
          <h3>Ordens de serviço enviadas ao OMIE (${osObra.length})</h3>
          ${osObra.length ? `<div class="omiePreviewWrap"><table class="omieTable"><thead><tr><th>Referência</th><th>Nº OS OMIE</th><th>Etapa</th><th>Valor</th><th>Situação</th><th>Descrição</th></tr></thead><tbody>${osObra.map(o => `<tr><td><code>${esc(o.c_cod_int_os)}</code></td><td>${esc(o.omie_c_num_os || o.omie_n_cod_os || '-')}</td><td>${esc(o.etapa)}</td><td>${esc(money(Number(o.valor_total_centavos || 0) / 100))}</td><td><span class="omieBadge ok">${esc(o.status)}</span></td><td>${esc(o.descricao_servico)}</td></tr>`).join('')}</tbody></table></div>` : '<p class="muted">Nenhuma ordem de serviço enviada ainda.</p>'}
        </div>

        <div class="panel">
          <h3>Histórico de integrações (${(api.historico || []).length})</h3>
          ${(api.historico || []).length ? `<div class="omiePreviewWrap"><table class="omieTable"><thead><tr><th>Data</th><th>Operação</th><th>Situação</th><th>Resumo</th><th>Detalhes</th></tr></thead><tbody>${api.historico.map(h => `<tr><td>${esc(new Date(h.executado_em).toLocaleString('pt-BR'))}</td><td>${esc(nomeAcaoSimples(h.acao))}</td><td><span class="omieBadge ${h.status === 'erro' ? 'err' : 'ok'}">${esc(h.status)}</span></td><td>Proc: ${h.total_processados || 0} · Novos: ${h.total_criados || 0} · Mantidos: ${h.total_duplicados_ignorados || 0}</td><td>${esc(h.mensagem)}</td></tr>`).join('')}</tbody></table></div>` : '<p class="muted">Nenhuma integração realizada ainda.</p>'}
        </div>

        ${resumoFinanceiroOmie()}
      </details>

      <details id="omieConfigAvancadas" class="panel omieDisclosure" ${state.configAvancadasOpen ? 'open' : ''}>
        <summary>Configurações avançadas</summary>

        <form id="omieConexaoForm" class="panel">
          <div style="margin-bottom:10px">
            <h3 style="margin:0">Conexão com o OMIE</h3>
            <div class="hint" style="margin-top:2px">${esc(currentCompany?.nome || '')} · As chaves são protegidas no servidor e nunca ficam salvas no navegador.</div>
          </div>
          <div class="omieGrid2">
            <div>
              <label for="omieAppKeyInput">App Key</label>
              <input id="omieAppKeyInput" name="app_key" type="password" autocomplete="off" placeholder="${temCred ? 'Chave salva (' + esc(conn.app_key_mascarada || 'configurada') + ') — deixe vazio para manter' : 'Informe a App Key do aplicativo OMIE'}" ${canCred ? '' : 'disabled'}>
            </div>
            <div>
              <label for="omieAppSecretInput">App Secret</label>
              <input id="omieAppSecretInput" name="app_secret" type="password" autocomplete="off" placeholder="${temCred ? 'Deixe vazio para manter a App Secret salva' : 'Informe a App Secret do aplicativo OMIE'}" ${canCred ? '' : 'disabled'}>
            </div>
          </div>
          <div class="omieActions" style="margin-top:12px">
            <button id="omieBtnSalvarConexao" type="submit" class="btn primary" ${!canCred || state.syncBusy ? 'disabled' : ''}>Salvar conexão</button>
            <button id="omieBtnTestarConexao" type="button" class="btn secondary" ${!canSync || state.syncBusy ? 'disabled' : ''}>Testar conexão</button>
          </div>
          <div id="omieStatusConexao" style="margin-top:12px;display:flex;align-items:center;gap:8px;flex-wrap:wrap">
            <span style="display:inline-flex;align-items:center;gap:6px;font-weight:700;color:${conectado ? '#15803d' : '#b91c1c'}">
              <span aria-hidden="true" style="width:10px;height:10px;border-radius:50%;display:inline-block;background:${conectado ? '#16a34a' : '#dc2626'}"></span>
              ${conectado ? 'Conectado ao OMIE' : 'Desconectado'}
            </span>
            <span class="hint">${esc(statusDetalhe)}</span>
          </div>
        </form>

        <details id="omieApiAdvanced" class="omieDisclosure" ${state.apiAdvanced ? 'open' : ''}>
          <summary>Operações individuais</summary>
          <div class="omieActions" style="margin:0 0 10px">
            <button id="omieBtnCadProdutos" type="button" class="btn secondary" ${!canSync || !envioReal || state.syncBusy ? 'disabled' : ''}>Enviar somente produtos</button>
            ${state.ultimoEnvioProdutos?.retidos?.length ? `<button id="omieBtnReenviarRetidos" type="button" class="btn secondary" ${!canSync || !envioReal || state.syncBusy ? 'disabled' : ''}>Reenviar somente retidos (${state.ultimoEnvioProdutos.retidos.length})</button>` : ''}
            <button id="omieBtnSyncObraCompleta" type="button" class="btn secondary" ${!canSync || !envioReal || state.syncBusy ? 'disabled' : ''}>Enviar obra completa (todas as etapas)</button>
          </div>
          <div class="omieApiActions">
            <div class="omieActionCard">
              <div>
                <strong>Cliente</strong>
                <p>Usa os dados informados nesta sessão.</p>
              </div>
              <button id="omieBtnCadCliente" type="button" class="btn secondary" ${!canSync || !envioReal || state.syncBusy ? 'disabled' : ''}>Enviar cliente</button>
            </div>
            <div class="omieActionCard">
              <div>
                <strong>Projeto</strong>
                <p>Vincula a obra ao projeto no OMIE.</p>
              </div>
              <button id="omieBtnCadProjeto" type="button" class="btn secondary" ${!canSync || !envioReal || state.syncBusy ? 'disabled' : ''}>Enviar projeto</button>
            </div>
            <div class="omieActionCard">
              <div>
                <strong>Pedido de venda</strong>
                <p>Envia a fabricação sem emitir nota fiscal.</p>
              </div>
              <button id="omieBtnEnviarPV" type="button" class="btn secondary" ${!canSync || !envioReal || state.syncBusy ? 'disabled' : ''}>Enviar pedido de venda</button>
            </div>
            <div class="omieActionCard">
              <div>
                <strong>Clientes e fornecedores</strong>
                <p>Confere cadastros já existentes no OMIE.</p>
              </div>
              <button id="omieBtnSyncClientes" type="button" class="btn secondary" ${!canSync || !usaConexaoRealLeitura() || state.syncBusy ? 'disabled' : ''}>Sincronizar clientes e fornecedores</button>
            </div>
          </div>
          ${!sel.ordem_servico ? osFormHtml : ''}
        </details>
      </details>
    `;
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

    let tabBody = '';
    if (!state.tab && obraAtual) {
      // A entrada do módulo mantém somente os seletores e as duas operações.
      tabBody = '';
    } else if (!obraAtual) {
      tabBody = '<div class="panel"><p class="muted">Selecione uma obra ativa acima para gerar planilhas oficiais OMIE (incluindo Omie_Ordens_Servico_v1_3_2.xlsx) ou operar a API Direta OMIE.</p></div>';
    } else if (state.carregando) {
      const dots = window.ewLoading ? window.ewLoading.dotsHtml({ size: 'md' }) : '<span class="ew-dots" role="status" aria-live="polite" aria-label="Processando"><span></span><span></span><span></span></span>';
      tabBody = `<div class="panel" style="display:flex;align-items:center;justify-content:center;min-height:92px">${dots}</div>`;
    } else if (state.tab === 'api') {
      tabBody = renderTabApi(obraAtual, podeSincronizar(), podeConfigurarCredenciais());
    } else if (state.tab === 'geracao') {
      tabBody = renderTabGeracao(obraAtual, tipoDef, prontoTipo);
    } else if (state.tab === 'cadastros') {
      tabBody = renderTabCadastros(obraAtual);
    } else if (state.tab === 'equivalencias') {
      tabBody = renderTabEquivalencias();
    } else {
      tabBody = renderTabDiagnostico(diag);
    }

    const etapaNum = state.confirmacao
      ? 5
      : !state.tab
        ? 1
        : state.etapaValidada
          ? 4
          : (prontoTipo.bloqueios === 0 ? 3 : 2);
    const stepperHtml = obraAtual ? `
      <ol class="omieStepper" aria-label="Etapas da integração OMIE">
        ${[
          [1, '1. Obra e método'],
          [2, '2. Conferência'],
          [3, '3. Validação'],
          [4, state.tab === 'api' ? '4. Envio API' : '4. Planilha Excel'],
          [5, '5. Confirmação'],
        ].map(([n, lbl]) => `<li class="${etapaNum === n ? 'active' : etapaNum > n ? 'done' : ''}">${esc(lbl)}</li>`).join('')}
      </ol>
    ` : '';

    const procDots = window.ewLoading
      ? window.ewLoading.dotsHtml({ size: 'sm' })
      : '<span class="ew-dots ew-dots-sm" aria-hidden="true"><span></span><span></span><span></span></span>';
    const procHtml = state.processo ? `
      <div id="omieProcessBar" class="omieProcessBar ${state.processo.erro ? 'err' : 'busy'}" role="status" aria-live="polite">
        <div class="omieProcessText">
          ${state.processo.ativo ? `<span class="omieSpinner" aria-hidden="true">${procDots}</span>` : ''}
          <div>
            <strong>${esc(state.processo.etapa || 'Processando…')}</strong>
            ${state.processo.erro ? `<p class="hint" style="margin:4px 0 0;color:#8e1f1c">${esc(state.processo.erro)}</p>` : '<p class="hint" style="margin:2px 0 0">Aguarde a confirmação efetiva (proteção ativa contra travamento e envio duplicado).</p>'}
          </div>
        </div>
        ${state.processo.erro && typeof state.processo.retryFn === 'function' ? '<button type="button" id="omieBtnRetry" class="btn secondary">Tentar novamente</button>' : ''}
      </div>
    ` : '';

    const confirmHtml = state.confirmacao ? `
      <div id="omieConfirmBox" class="omieConfirmBox" role="status" aria-live="polite">
        <strong>${esc(state.confirmacao.titulo)}</strong>
        <p style="margin:4px 0 0">${esc(state.confirmacao.detalhe)}</p>
      </div>
    ` : '';

    const anterior = el('omieOsForm');
    const rascunho = anterior && anterior.dataset.obra===String(state.obraId) && anterior.dataset.empresa===String(state.companyId) && anterior.dataset.real===String(usaApiReal()) ? Array.from(anterior.querySelectorAll('input[name]'),x=>[x.name,x.value]) : [];
    root.innerHTML = `
      <div class="panel">
        ${state.tab==='api' ? '' : stepperHtml}
        <div class="omieHeaderBar">
          <div>
            <label for="omieObraSelect">Obra</label>
            <select id="omieObraSelect" ${state.syncBusy ? 'disabled' : ''}>
              <option value="">— Selecione uma obra —</option>
              ${obras.map(w => `<option value="${esc(w.id)}" ${w.id === state.obraId ? 'selected' : ''}>${esc(w.codigo ? `${w.codigo} · ${w.nome}` : w.nome)}${w.cliente ? ` (${esc(w.cliente)})` : ''}</option>`).join('')}
            </select>
          </div>
          <div ${state.tab === 'api' ? 'hidden' : ''}>
            <label for="omieTipoSelect">Tipo de planilha</label>
            <select id="omieTipoSelect">
              ${tipos.map(t => `<option value="${esc(t.id)}" ${t.id === state.tipoId ? 'selected' : ''}>${esc(t.titulo)}</option>`).join('')}
            </select>
          </div>
        </div>
        <div class="omieTabs omieMainTabs" role="group" aria-label="Escolha como integrar">
          <button type="button" class="omieTab ${state.tab === 'api' ? 'active' : ''}" aria-pressed="${state.tab === 'api'}" data-omie-tab="api">Integrar com OMIE</button>
          <button type="button" class="omieTab ${state.tab === 'geracao' ? 'active' : ''}" aria-pressed="${state.tab === 'geracao'}" data-omie-tab="geracao">Gerar planilha OMIE</button>
        </div>
        ${obraAtual && state.obraData && state.apiCore?.resumirConferenciaObraOmie ? (() => {
          const conf = state.apiCore.resumirConferenciaObraOmie(contextoAtual());
          const fmtR = v => state.core?.formatarMoedaBR ? `R$ ${state.core.formatarMoedaBR(v)}` : `R$ ${Number(v || 0).toFixed(2)}`;
          return `
            <div id="omieConferenciaObraCard" class="omieConnStrip" style="margin-top:10px;flex-wrap:wrap;gap:12px">
              <div>
                <strong>${esc(conf.projeto)}</strong>
                <div class="hint">Cliente: ${esc(conf.cliente || '(informar CNPJ ou CPF ao enviar)')}</div>
              </div>
              <div class="hint">
                <strong>${conf.esquadriasQtdTipos}</strong> tipologia(s) (${conf.esquadriasQtdPecas} pç) ·
                Fabricação: <strong>${esc(fmtR(conf.totalFabricacao))}</strong> ·
                Instalação: <strong>${esc(fmtR(conf.totalInstalacao))}</strong>
              </div>
              <div class="hint">
                Perfis: <strong>${conf.perfisQtdTipos}</strong> · Acessórios: <strong>${conf.acessoriosQtdTipos}</strong> ·
                NCM preenchido: <strong>${conf.itensNcmPreenchido}</strong> · Revisados: <strong>${conf.itensComNcm}</strong>
                ${conf.itensNcmNaoRevisado ? ` · <span>${conf.itensNcmNaoRevisado} não revisado(s)</span>` : ''}
                ${conf.itensNcmAusente ? ` · <strong style="color:#92400e">${conf.itensNcmAusente} sem NCM</strong>` : ''}
                ${podeConsultar() && temPermissao('cadastros.consultar') ? '<button type="button" id="omieRevisarFiscal" class="btn secondary" style="padding:4px 8px;font-size:12px">Revisar NCM e CFOP</button>' : ''}
                ${state.tab === 'geracao' && state.diagnostico?.prontoPorTipo?.[state.tipoId]?.bloqueios ? ` · <strong style="color:#991b1b">${state.diagnostico.prontoPorTipo[state.tipoId].bloqueios} pendência(s) deste modelo</strong>` : ''}
              </div>
            </div>
          `;
        })() : ''}
        ${state.tab === 'geracao' ? resumoFinanceiroOmie() : ''}
        <details id="omieGeneralAdvanced" class="omieDisclosure" ${['cadastros','equivalencias','diagnostico'].includes(state.tab) ? 'open' : ''}>
          <summary>Dados da obra e ajustes complementares</summary>
          <div class="omieActions">
            <button type="button" class="omieTab ${state.tab === 'cadastros' ? 'active' : ''}" data-omie-tab="cadastros">Dados da obra</button>
            <button type="button" class="omieTab ${state.tab === 'equivalencias' ? 'active' : ''}" data-omie-tab="equivalencias">Parâmetros e equivalências</button>
            <button type="button" class="omieTab ${state.tab === 'diagnostico' ? 'active' : ''}" data-omie-tab="diagnostico">Diagnóstico e histórico</button>
          </div>
        </details>
        ${procHtml}
        ${confirmHtml}
        <p id="omieFeedback" class="feedback" role="status" aria-live="polite"></p>
      </div>
      ${tabBody}
      ${state.tab==='api'||state.processo?.ativo ? '<aside hidden id="omieAvisoEnvio" role="status" aria-live="polite" aria-atomic="true" style="position:fixed;right:16px;bottom:18px;width:min(420px,calc(100vw - 32px));max-height:33vh;overflow:auto;overflow-wrap:anywhere;box-sizing:border-box;z-index:1000;background:white;color:#16344a;border:1px solid #d5e2eb;border-left:5px solid #1571bb;border-radius:12px;padding:16px;box-shadow:0 8px 32px #102f4930"></aside>' : ''}
    `;
    avisoEnvio();
    if (state.syncBusy) root.querySelectorAll('[data-omie-tab],#omieOsForm input,#omieOsForm select,#omieBtnRetry').forEach(x=>x.disabled=true);

    el('omieBtnRetry')?.addEventListener('click', () => {
      const fn = state.processo?.retryFn;
      if (typeof fn === 'function') void fn();
    });
    el('omieRevisarFiscal')?.addEventListener('click', abrirRevisaoFiscal);
    el('omieObraSelect')?.addEventListener('change', e => {
      if (state.syncBusy) return;
      state.obraId = e.target.value;
      state.syncProgresso = null;
      state.relatorioProdutos = null;
      state.decisoesRascunho = new Map();
      state.visaoPendencias = null;
      state.filtroPendencias = '';
      state.integracaoEtapa = 'selecao';
      state.feedback = null;
      state.tab = null;
      state.etapaValidada = false;
      state.confirmacao = null;
      void carregarObraSelecionada();
    });
    el('omieTipoSelect')?.addEventListener('change', e => {
      state.tipoId = e.target.value;
      state.tab = null;
      state.integracaoEtapa = 'selecao';
      state.etapaValidada = false;
      state.confirmacao = null;
      state.templateAtual = state.companyId ? loadTemplateMem(state.companyId, state.tipoId) : null;
      recalcularAnalise();
      render();
    });
    root.querySelectorAll('[data-omie-tab]').forEach(btn => {
      btn.addEventListener('click', () => {
        const tab = btn.getAttribute('data-omie-tab');
        state.tab = state.tab === tab ? null : tab;
        state.integracaoEtapa = 'selecao';
        state.etapaValidada = false;
        state.confirmacao = null;
        render();
      });
    });

    const atual=el('omieOsForm');
    if(atual){
      atual.dataset.obra=String(state.obraId);
      atual.dataset.empresa=String(state.companyId);
      atual.dataset.real=String(usaApiReal());
      for(const [nome,valor] of rascunho){const campo=atual.elements.namedItem(nome);if(campo)campo.value=valor;}
    }
    bindTabEvents();
    if (state.feedback) setFeedback(state.feedback.msg,state.feedback.isError);
    bindFormatadoresBR();
    organizarCamposPendentes();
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
        <input name="os_tributacao_servico" value="${esc(od.os_tributacao_servico || cfg.tributacao_servico_padrao || '')}" placeholder="Informe a tributação confirmada no OMIE">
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
        <input name="os_etapa" value="${esc(od.os_etapa || '')}" placeholder="Nome exato da etapa no OMIE (opcional)">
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
        <h3>Dados necessários</h3>
        <p class="hint">${prontoTipo.bloqueios ? 'Complete os campos pendentes para gerar a planilha.' : 'Confira os dados da obra antes de gerar.'} CPF e dados complementares permanecem apenas nesta sessão.</p>
        <details class="omieDisclosure" id="omiePlanilhaComplementar" ${state.spreadsheetAdvanced ? 'open' : ''}>
          <summary>Importar ou baixar dados complementares</summary>
          <div class="omieActions">
            <button type="button" class="btn secondary" id="omieBtnBaixarComplementar">Baixar planilha complementar (.xlsx)</button>
            <label class="btn secondary" style="cursor:pointer;display:inline-flex;align-items:center;gap:6px">
              Importar planilha complementar (.xlsx)
              <input type="file" id="omieComplementarInput" accept=".xlsx" style="display:none">
            </label>
            <button type="button" class="btn secondary" id="omieBtnLimparMemoria">Limpar dados da sessão</button>
          </div>
        </details>
        <form id="omieExportManualForm" style="margin-top:12px">
          <div class="omieGrid2">
            <div>
              <label>CNPJ / CPF do Cliente (somente memória) *</label>
              <input name="cliente_cnpj_cpf" data-fmt="cpfcnpj" inputmode="numeric" value="${esc(state.core?.formatarCpfCnpj ? state.core.formatarCpfCnpj(od.cliente_cnpj_cpf || '') : (od.cliente_cnpj_cpf || ''))}" placeholder="00.000.000/0001-00">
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
          <details class="omieDisclosure" id="omieNcmSessaoBox" style="margin-top:10px" ${(od.ncm_esquadrias_sessao || od.ncm_perfis_sessao || od.ncm_acessorios_sessao) ? 'open' : ''}>
            <summary>Classificação fiscal complementar (NCM — opcional, somente nesta sessão)</summary>
            <p class="hint" style="margin:6px 0 8px">As sugestões automáticas e regras permanentes já são aplicadas. Prefira revisar em Cadastros do sistema → NCM e CFOP. Os campos abaixo são opcionais, para códigos validados exclusivamente nesta sessão.</p>
            <div class="omieGrid2">
              <div>
                <label>NCM Esquadrias (8 dígitos)</label>
                <input name="ncm_esquadrias_sessao" inputmode="numeric" maxlength="8" pattern="[0-9]{8}" value="${esc(od.ncm_esquadrias_sessao || '')}" placeholder="Validar com contador (ex.: 8 dígitos)">
              </div>
              <div>
                <label>NCM Perfis de Alumínio (8 dígitos)</label>
                <input name="ncm_perfis_sessao" inputmode="numeric" maxlength="8" pattern="[0-9]{8}" value="${esc(od.ncm_perfis_sessao || '')}" placeholder="Validar com contador (ex.: 8 dígitos)">
              </div>
              <div>
                <label>NCM Acessórios (8 dígitos)</label>
                <input name="ncm_acessorios_sessao" inputmode="numeric" maxlength="8" pattern="[0-9]{8}" value="${esc(od.ncm_acessorios_sessao || '')}" placeholder="Validar com contador (ex.: 8 dígitos)">
              </div>
            </div>
            ${destinoAplicativoTesteOmie() ? `<div class="omieActions" style="margin-top:8px"><button type="button" id="omieBtnNcmHomolog" class="btn secondary">Conferir NCMs automáticos de teste</button></div>` : ''}
          </details>
          <div class="omieActions">
            <button type="submit" class="btn secondary">Conferir e seguir para próxima etapa</button>
          </div>
        </form>
      </div>

      <div class="panel" id="omiePacoteObraPanel">
        <h3>Pacote completo da obra — ordem oficial de importação no OMIE</h3>
        <p class="hint">
          O OMIE exige arquivos separados por finalidade comercial/fiscal. Todos os dados já cadastrados no EWGEST (cliente, obra/projeto, esquadrias, valores contratados de fabricação e instalação, perfis, acessórios e necessidades de materiais) são aproveitados automaticamente.
        </p>
        ${(() => {
          if (!state.core?.montarPacoteObraOmie) return '';
          const pacote = state.core.montarPacoteObraOmie(contextoAtual(), templatesEmpresaMap());
          const aplicaveis = pacote.itens.filter(i => i.aplicavel);
          const qtdEsq = pacote.materiais.filter(m => m.grupo === 'Esquadria').length;
          const qtdPerf = pacote.materiais.filter(m => m.grupo === 'Perfil de Alumínio').length;
          const qtdAces = pacote.materiais.filter(m => m.grupo === 'Acessório').length;
          const semNcm = pacote.diagnostico?.resumo?.itensNcmAusente || 0;
          const sugeridos = pacote.diagnostico?.resumo?.itensNcmSugerido || 0;
          return `
            <div class="omieActions" style="margin:10px 0 12px;align-items:center">
              <button type="button" class="btn primary" id="omieBtnBaixarPacoteZip" ${(!podeExp || !aplicaveis.length) ? 'disabled' : ''}>
                Baixar pacote completo da obra (.zip — ${aplicaveis.length} arquivo(s))
              </button>
              <span class="hint">
                <strong>${qtdEsq}</strong> esquadria(s) · <strong>${qtdPerf}</strong> perfil(is) · <strong>${qtdAces}</strong> acessório(s)
                ${semNcm ? ` · <strong style="color:#92400e">${semNcm} item(ns) sem NCM</strong>` : ''}
                ${sugeridos ? ` · ${sugeridos} NCM não revisado(s)` : ''}
              </span>
            </div>
            <div class="omiePreviewWrap">
              <table class="omieTable" id="omiePacoteTable">
                <thead>
                  <tr>
                    <th>Ordem</th>
                    <th>Arquivo / Finalidade</th>
                    <th>Natureza</th>
                    <th>Linhas</th>
                    <th>Status</th>
                    <th>Ações</th>
                  </tr>
                </thead>
                <tbody>
                  ${pacote.itens.map(item => {
                    const badgeCls = !item.aplicavel
                      ? 'warn'
                      : (!item.suportadoOficialOmie
                        ? 'info'
                        : (item.temModeloOficialCarregado && item.pronto ? 'ok' : 'warn'));
                    const badgeTxt = !item.aplicavel
                      ? 'Sem lançamentos'
                      : (!item.suportadoOficialOmie
                        ? 'Apoio EWGEST (não importar)'
                        : (item.temModeloOficialCarregado
                          ? (item.pronto ? 'Modelo oficial pronto' : `${item.bloqueios} pendência(s)`)
                          : (item.pronto ? 'Pronto (conferência)' : `${item.bloqueios} pendência(s)`)));
                    return `
                      <tr>
                        <td><strong>${String(item.ordem).padStart(2, '0')}</strong></td>
                        <td>
                          <strong>${esc(item.titulo)}</strong>
                          <div class="hint" style="margin-top:2px">${esc(item.finalidade)}</div>
                          ${item.limitacao ? `<div class="hint" style="margin-top:2px;color:#92400e"><strong>Limitação OMIE:</strong> ${esc(item.limitacao)} ${esc(item.fluxoAlternativo || '')}</div>` : ''}
                          ${!item.aplicavel && item.motivoVazio ? `<div class="hint" style="margin-top:2px">${esc(item.motivoVazio)}</div>` : ''}
                        </td>
                        <td>${esc(item.naturezaFiscal)}</td>
                        <td>${item.linhas}</td>
                        <td><span class="omieBadge ${badgeCls}">${esc(badgeTxt)}</span></td>
                        <td>
                          <div style="display:flex;gap:6px;flex-wrap:wrap">
                            <button type="button" class="btn secondary" data-omie-baixar-item="${esc(item.tipoId)}" ${(!podeExp || !item.aplicavel) ? 'disabled' : ''}>
                              Baixar .xlsx
                            </button>
                            ${item.suportadoOficialOmie ? `
                              <button type="button" class="btn secondary" data-omie-switch-tipo="${esc(item.tipoId)}" ${item.tipoId === state.tipoId ? 'disabled' : ''}>
                                ${item.tipoId === state.tipoId ? 'Selecionado' : 'Modelo oficial'}
                              </button>
                            ` : ''}
                          </div>
                        </td>
                      </tr>
                    `;
                  }).join('')}
                </tbody>
              </table>
            </div>
            <p class="hint" style="margin-top:8px">
              <strong>Transparência fiscal:</strong> Fabricação (produto/NF-e) sai em <em>04 — Pedido de Venda</em>; Instalação (serviço/NFS-e) sai em <em>05 — Ordem de Serviço (v1.3.2)</em>; necessidades de perfis/acessórios e compras saem no arquivo <em>10</em> e <strong>nunca</strong> são convertidas em Contas a Pagar automaticamente.
            </p>
          `;
        })()}
      </div>

      <div class="panel" id="omieGerarPlanilhaPanel">
        <h3>Gerar planilha oficial OMIE (${esc(state.core?.OMIE_TIPOS?.[state.tipoId]?.titulo || state.tipoId)})</h3>
        <p class="hint">${tpl ? 'Modelo carregado automaticamente. Use o arquivo individual ou o pacote completo.' : 'Para usar o modelo oficial, carregue o arquivo original do Omie.'}</p>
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
          <button type="button" class="btn primary" id="omieBtnGerarOficial" ${(!podeExp || !tpl || !state.linhasPrevias.length || prontoTipo.bloqueios > 0) ? 'disabled' : ''}>
            Gerar planilha pronta para importar no OMIE
          </button>
          <button type="button" class="btn secondary" id="omieBtnGerarConferencia" ${!podeExp ? 'disabled' : ''}>
            Baixar planilha de conferência (.xlsx)
          </button>
        </div>
        ${prontoTipo.bloqueios ? `<p class="hint">Faltam ${prontoTipo.bloqueios} dados obrigatórios. Complete os campos acima ou consulte o diagnóstico.</p>` : ''}
      </div>

      <details class="panel omieDisclosure">
        <summary>Conferir linhas da planilha selecionada (${state.linhasPrevias.length})</summary>
        ${previewHtml}
      </details>
    `;
  }

  function organizarCamposPendentes() {
    const form = el('omieExportManualForm');
    const grid = form?.querySelector('.omieGrid2');
    if (!grid) return;
    const isOs = state.tipoId === 'ordem_servico';
    const obrigatorios = new Set();
    const map = {
      'CNPJ / CPF do cliente': 'cliente_cnpj_cpf',
      'Conta Corrente OMIE': 'omie_conta_corrente',
      'Categoria de Serviço OMIE': 'omie_categoria_servico',
      'Categoria de Venda / Receita OMIE': 'omie_categoria_venda',
      'Tributação do Serviço': 'os_tributacao_servico',
      'Código do Serviço Municipal': 'os_codigo_servico_municipal',
      'Código do Serviço LC116': 'os_codigo_servico_lc116',
      'Razão Social do cliente': 'cliente_razao_social',
    };
    for (const p of state.diagnostico?.pendencias || []) {
      if (p.severidade === 'CRITICA' && p.tipos?.includes(state.tipoId) && map[p.campo]) obrigatorios.add(map[p.campo]);
    }
    const temInstPrec = (state.obraData?.precificacaoItens || []).some(p => Number(p.instalacao_centavos || 0) > 0);
    if (isOs && !(state.obraData?.faturamentos || []).some(f => f.status !== 'cancelado') &&
        !temInstPrec && !state.itensOsManuais?.length) {
      obrigatorios.add('os_descricao_servico');
      obrigatorios.add('os_quantidade');
      obrigatorios.add('os_valor_unitario');
    }
    const details = document.createElement('details');
    details.className = 'omieDisclosure';
    details.id = 'omieDadosCompletos';
    const summary = document.createElement('summary');
    summary.textContent = 'Conferir ou editar demais dados';
    details.appendChild(summary);
    const extras = document.createElement('div');
    extras.className = 'omieGrid2';
    details.appendChild(extras);
    for (const field of [...grid.children]) {
      const input = field.querySelector('input,select');
      if (!input || obrigatorios.has(input.name)) continue;
      extras.appendChild(field);
    }
    if (extras.children.length) grid.after(details);
    if (!grid.children.length) {
      const p = document.createElement('p');
      p.className = 'hint';
      p.textContent = 'Nenhum campo manual obrigatório pendente.';
      grid.appendChild(p);
    }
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

  async function ativarEnvioDemo(ativar = true) {
    if (!state.demoAutorizada || !obraTreinamento() || !podeConfigurarCredenciais() || state.syncBusy) return;
    const empresa = state.companyId, obra = state.obraId;
    state.feedback=null; state.syncBusy = true;
    state.etapaEnvio=ativar?'Ativando conexão com o OMIE…':'Desativando envio…';
    state.syncProgresso = null;
    render();
    try {
      const base = {empresa_id: empresa, obra_id: obra};
      const req = await omieEdgeCall({...base, acao:'salvar_conexao', modo_operacao: ativar ? 'homologacao' : 'simulado', auth_tipo:'supabase_secret', secret_ref:'GVG_HOMOLOG', permitir_escrita_omie:ativar});
      if (req?.ok !== true) throw Error(req?.error || 'Conexão não salva.');
      state.demoAtivadaNesteAcesso = ativar;
      if (ativar) {
        const teste = await omieEdgeCall({...base, acao:'testar_conexao'});
        if (teste?.ok !== true || teste.simulado === true) throw Error(teste?.error || 'Conexão real não confirmada.');
      }
      await carregarStatusApi(empresa, obra);
      if (ativar && (!usaApiReal() || !state.apiEstado.conexao.ultimo_teste_ok)) throw Error('Conexão real não confirmada pelo servidor.');
      setFeedback(ativar ? 'Envio real ativado apenas para TESTE-TREINAMENTO no OMIE de demonstração. Nenhum documento enviado ainda.' : 'Envio real desativado.');
    } catch (err) {
      await carregarStatusApi(empresa, obra);
      setFeedback(err.message || String(err), true);
    } finally {
      state.etapaEnvio=null; state.syncBusy = false;
      render();
    }
  }

  async function executarAcaoReal(acao, ctx, extra = {}, empresa = state.companyId, obra = state.obraId) {
    if ((acao === 'testar_conexao' ? !state.edgeDisponivel : !usaApiReal()) || !podeSincronizar() || empresa !== state.companyId || obra !== state.obraId || ctx.obra.id !== obra || currentCompany?.id !== empresa) {
      throw Error('Confira a empresa, a obra selecionada e a conexão OMIE.');
    }
    if (acao !== 'testar_conexao' && state.apiEstado.conexao.ultimo_teste_ok !== true) throw Error('Valide a conexão OMIE antes de enviar.');
    const core = state.apiCore;
    if (!state.syncProgresso?.ativo) {
      state.etapaEnvio=({cadastrar_cliente_obra:'Sincronizando cliente…',cadastrar_obra_projeto:'Vinculando projeto…',enviar_ordem_servico:'Enviando ordem de serviço…',enviar_pedido_venda:'Enviando pedido de venda…',cadastrar_produtos_obra:'Enviando produtos…',testar_conexao:'Verificando conexão…',importar_pedidos_compra:'Consultando compras…',sincronizar_clientes_fornecedores:'Sincronizando cadastros…',consultar_situacao_faturamentos:'Consultando faturamentos…'})[acao] || 'Consultando OMIE…';
      avisoEnvio();
    }
    const base = {acao, empresa_id: empresa, obra_id: obra};
    const enviar = async (dados = {}) => {
      if (empresa !== state.companyId || obra !== state.obraId || currentCompany?.id !== empresa) throw Error('Empresa/obra alterada. Operação interrompida.');
      const res = await omieEdgeCall({...base, operacao_id: crypto.randomUUID(), ...dados});
      if (res?.ok !== true || res.simulado === true) throw Error(res?.error || 'OMIE não confirmou a operação real.');
      return res;
    };
    const vinc = ent => state.apiEstado.vinculos.find(v => v.entidade === ent && v.ewgest_id === obra && Number(v.omie_id) > 0);
    let res;
    if (acao === 'cadastrar_cliente_obra') {
      res = await enviar({payload: core.buildPayloadClienteOmie(ctx.obra, ctx.obraDados).param});
      if (!Number(res.omie_id)) throw Error('O OMIE não retornou um identificador de cliente.');
    } else if (acao === 'cadastrar_obra_projeto') {
      const p = core.buildPayloadProjetoOmie(ctx.obra, ctx.obraDados, null);
      res = await enviar({call:p.call,payload:p.param});
      if (!Number(res.omie_id)) throw Error('OMIE não retornou o ID do projeto.');
    } else if (acao === 'cadastrar_produtos_obra') {
      const normCod = c => String(c || '').trim().toUpperCase();
      const loteCompleto = core.prepararLoteProdutosObraOmie(ctx, []);
      const estadoProd = obterEstadoProdutosObra();
      const confirmadosSet = new Set((estadoProd?.confirmados || []).map(x => normCod(x.codigo)));
      const ignoradosSet = new Set((estadoProd?.ignorados || []).map(x => normCod(x.codigo)));
      const incertosSet = new Set((estadoProd?.pendentes || []).filter(x => x.confirmacao_incerta).map(x => normCod(x.codigo)));
      const vinculosPendentesSet = new Set((estadoProd?.pendentes || []).filter(x => x.vinculo_fornecedor_pendente).map(x => normCod(x.codigo)));
      const somente = Array.isArray(extra.somenteCodigos) && extra.somenteCodigos.length
        ? new Set(extra.somenteCodigos.map(normCod))
        : (extra.modoPendencias
          ? new Set((estadoProd?.pendentes || []).map(x => normCod(x.codigo)))
          : null);

      const lote = somente
        ? {
          prontos: loteCompleto.prontos.filter(p => somente.has(normCod(p.payload.param.codigo))),
          pendentesNcm: loteCompleto.pendentesNcm.filter(p => somente.has(normCod(p.codigo))),
        }
        : {
          prontos: loteCompleto.prontos.filter(p => !ignoradosSet.has(normCod(p.payload.param.codigo))),
          pendentesNcm: loteCompleto.pendentesNcm.filter(p => !ignoradosSet.has(normCod(p.codigo))),
        };

      // Produtos já confirmados que NÃO têm pendência de vínculo Produto × Fornecedor são preservados sem reenvio.
      // Produtos já confirmados COM vínculo Produto × Fornecedor pendente entram em aEnviar para o servidor
      // preservar o produto (0 IncluirProduto) e concluir somente IncluirProdutoFornecedor.
      const jaConfirmadosNoEscopo = lote.prontos.filter(p => {
        const k = normCod(p.payload.param.codigo);
        return confirmadosSet.has(k) && !vinculosPendentesSet.has(k);
      });
      const aEnviar = lote.prontos.filter(p => {
        const k = normCod(p.payload.param.codigo);
        return !confirmadosSet.has(k) || vinculosPendentesSet.has(k);
      });

      if (!lote.prontos.length) throw Error(extra.modoPendencias
        ? 'Nenhuma pendência elegível com NCM preenchido. Revise o cadastro fiscal ou as pendências.'
        : (somente
          ? 'Nenhum dos retidos possui NCM preenchido ainda. Corrija o cadastro fiscal (NCM/CFOP) e tente novamente.'
          : 'Nenhum produto com NCM preenchido. Cadastre uma regra fiscal para enviar.'));

      let vinculosConfirmados = 0;
      const resultadosTodos = jaConfirmadosNoEscopo.map(p => {
        const conf = (estadoProd?.confirmados || []).find(x => normCod(x.codigo) === normCod(p.payload.param.codigo));
        return { codigo: p.payload.param.codigo, grupo: p.item.grupo, omie_id: conf?.omie_id || 1, call: 'Preservado', origem_reconciliacao: 'supabase' };
      });
      const rejeitadosTodos = [];
      const incertosTodos = [];
      const restantesTodos = [];
      const vinculosPendentesTodos = [];
      let interrompido = false;
      let motivoInterrupcao = '';
      let categoriaInterrupcao = '';
      const TAMANHO_LOTE = 20;
      const reconciliadosFuturosMap = new Map();
      const todosCodigosObra = aEnviar.map(p => ({
        codigo: p.payload.param.codigo,
        codigo_integracao: p.payload.param.codigo_produto_integracao,
        grupo: p.item.grupo,
        descricao: p.item.descricao,
        requer_vinculo_fornecedor: Boolean(p.item.compraFiscal),
      }));

      for (let i = 0; i < aEnviar.length; i += TAMANHO_LOTE) {
        const fatia = aEnviar.slice(i, i + TAMANHO_LOTE);
        if (interrompido) {
          for (const p of fatia) {
            const k = normCod(p.payload.param.codigo);
            const recFut = reconciliadosFuturosMap.get(k);
            if (recFut && recFut.omie_id > 0) {
              resultadosTodos.push({
                codigo: p.payload.param.codigo,
                grupo: p.item.grupo,
                omie_id: recFut.omie_id,
                call: 'Preservado',
                origem_reconciliacao: 'catalogo_omie',
              });
              if (recFut.vinculo_fornecedor_pendente || vinculosPendentesSet.has(k)) {
                vinculosPendentesTodos.push({
                  codigo: p.payload.param.codigo,
                  grupo: p.item.grupo,
                  descricao: p.item.descricao,
                  motivo: motivoInterrupcao || 'Produto já existente no OMIE; vínculo Produto × Fornecedor aguardando retomada.',
                  categoria_erro: 'vinculo_fornecedor',
                  vinculo_fornecedor_pendente: true,
                });
              }
            } else if (vinculosPendentesSet.has(k)) {
              vinculosPendentesTodos.push({
                codigo: p.payload.param.codigo,
                grupo: p.item.grupo,
                descricao: p.item.descricao,
                motivo: motivoInterrupcao || 'Produto confirmado no OMIE; vínculo Produto × Fornecedor aguardando retomada.',
                categoria_erro: categoriaInterrupcao || 'vinculo_fornecedor',
                vinculo_fornecedor_pendente: true,
              });
            } else {
              restantesTodos.push({
                codigo: p.payload.param.codigo,
                grupo: p.item.grupo,
                descricao: p.item.descricao,
                motivo: motivoInterrupcao || 'Aguardando retomada do envio.',
                categoria_erro: categoriaInterrupcao,
              });
            }
          }
          continue;
        }
        const itens = fatia.map(p => ({
          ...p.payload.param,
          _grupo: p.item.grupo,
          _confirmacao_incerta: incertosSet.has(normCod(p.payload.param.codigo)),
        }));
        const codigosIncertosFatia = itens.filter(x => x._confirmacao_incerta).map(x => x.codigo);
        state.etapaEnvio = `Enviando produtos ${i + 1} a ${i + itens.length} de ${aEnviar.length}…`;
        avisoEnvio();
        const esperados = fatia.filter(p => p.item.compraFiscal).length;
        try {
          const r = await enviar({
            itens,
            incluir_fornecedores: true,
            codigos_incertos: codigosIncertosFatia,
            ...(i === 0 ? { todos_codigos_obra: todosCodigosObra } : {}),
          });
          state.etapaEnvio = null;
          if (Array.isArray(r.reconciliados_futuros)) {
            for (const rf of r.reconciliados_futuros) {
              const kr = normCod(rf?.codigo);
              if (!kr) continue;
              reconciliadosFuturosMap.set(kr, rf);
              if (rf.vinculo_fornecedor_pendente === true) vinculosPendentesSet.add(kr);
            }
          }
          const resLote = Array.isArray(r.resultados) ? r.resultados : [];
          const rejLote = Array.isArray(r.rejeitados) ? r.rejeitados : [];
          const incLote = Array.isArray(r.incertos) ? r.incertos : [];
          const restLote = Array.isArray(r.restantes) ? r.restantes : [];
          const vincPendLote = Array.isArray(r.vinculos_pendentes) ? r.vinculos_pendentes : [];
          const totalContabilizado = resLote.length + rejLote.length + incLote.length + restLote.length;
          if (!r.interrompido && !r.parcial && (resLote.length !== itens.length || resLote.some(x => !Number(x.omie_id)))) {
            throw Error('O OMIE não confirmou todos os produtos do lote.');
          }
          if (!r.interrompido && !r.parcial && !rejLote.length && !vincPendLote.length && esperados && Number(r.vinculados || 0) !== esperados) {
            throw Error('Produto processado, mas o CFOP de entrada não foi confirmado. Confira os vínculos no OMIE.');
          }
          vinculosConfirmados += Number(r.vinculados || 0);
          resultadosTodos.push(...resLote);
          rejeitadosTodos.push(...rejLote);
          incertosTodos.push(...incLote);
          restantesTodos.push(...restLote);
          vinculosPendentesTodos.push(...vincPendLote);
          if (r.interrompido) {
            interrompido = true;
            motivoInterrupcao = String(r.motivo_interrupcao || r.mensagem || 'Transmissão interrompida temporariamente pela API do OMIE.');
            categoriaInterrupcao = String(r.categoria_interrupcao || '');
          } else if (totalContabilizado < itens.length) {
            const vistos = new Set([...resLote, ...rejLote, ...incLote, ...restLote].map(x => normCod(x.codigo)));
            for (const p of fatia) {
              if (!vistos.has(normCod(p.payload.param.codigo))) {
                incertosTodos.push({
                  codigo: p.payload.param.codigo,
                  grupo: p.item.grupo,
                  descricao: p.item.descricao,
                  motivo: 'Sem confirmação de resposta do OMIE; será verificado antes de reenviar.',
                  categoria_erro: 'indisponivel_timeout',
                  confirmacao_incerta: true,
                });
              }
            }
          }
        } catch (errLote) {
          state.etapaEnvio = null;
          interrompido = true;
          motivoInterrupcao = core.traduzirErroOmie(errLote);
          categoriaInterrupcao = /timeout|AbortError|Failed to fetch|NetworkError/i.test(String(errLote?.message || errLote)) ? 'indisponivel_timeout' : 'limite_consumo';
          for (const p of fatia) {
            const k = normCod(p.payload.param.codigo);
            if (vinculosPendentesSet.has(k)) {
              vinculosPendentesTodos.push({
                codigo: p.payload.param.codigo,
                grupo: p.item.grupo,
                descricao: p.item.descricao,
                motivo: motivoInterrupcao,
                categoria_erro: categoriaInterrupcao || 'vinculo_fornecedor',
                vinculo_fornecedor_pendente: true,
              });
            } else if (categoriaInterrupcao === 'indisponivel_timeout') {
              incertosTodos.push({
                codigo: p.payload.param.codigo,
                grupo: p.item.grupo,
                descricao: p.item.descricao,
                motivo: motivoInterrupcao,
                categoria_erro: categoriaInterrupcao,
                confirmacao_incerta: true,
              });
            } else {
              restantesTodos.push({
                codigo: p.payload.param.codigo,
                grupo: p.item.grupo,
                descricao: p.item.descricao,
                motivo: motivoInterrupcao,
                categoria_erro: categoriaInterrupcao,
              });
            }
          }
        }
      }

      const previstosTodos = [...lote.prontos, ...lote.pendentesNcm];
      const relatorio = core.construirRelatorioEnvioProdutos({
        previstos: previstosTodos,
        resultados: resultadosTodos,
        rejeitados: rejeitadosTodos,
        incertos: incertosTodos,
        restantes: restantesTodos,
        pendentesNcm: lote.pendentesNcm,
        vinculosPendentes: vinculosPendentesTodos,
        motivoInterrupcao,
        categoriaInterrupcao,
        interrompido,
        vinculosConfirmados,
      });

      // Persistir automaticamente todos os itens não concluídos como pendentes no servidor
      // (garante que fechar a tela antes de decidir preserve integralmente as pendências).
      if (relatorio.naoConcluidos.length || resultadosTodos.length) {
        try {
          const naoConclCodSet = new Set(relatorio.naoConcluidos.map(x => normCod(x.codigo)));
          const decisoesAuto = [
            ...resultadosTodos.filter(x => x.codigo && !naoConclCodSet.has(normCod(x.codigo))).map(x => ({ codigo: x.codigo, decisao: 'remover' })),
            ...relatorio.naoConcluidos.map(x => ({
              codigo: x.codigo,
              grupo: x.categoria,
              descricao: x.descricao,
              decisao: 'pendente',
              motivo: x.motivo,
              categoria_erro: x.categoria_erro,
              confirmacao_incerta: x.confirmacao_incerta === true,
              vinculo_fornecedor_pendente: x.vinculo_fornecedor_pendente === true,
            })),
          ];
          await omieEdgeCall({ acao: 'salvar_decisoes_produtos', empresa_id: empresa, obra_id: obra, decisoes: decisoesAuto });
        } catch { /* já persistido lote a lote no servidor */ }
      }

      state.relatorioProdutos = relatorio;
      state.decisoesRascunho = new Map(relatorio.naoConcluidos.map(x => [normCod(x.codigo), 'pendente']));
      state.visaoPendencias = 'resultado';
      state.filtroPendencias = '';

      const resumo = core.montarResumoEnvioProdutos(lote, resultadosTodos, vinculosConfirmados);
      state.ultimoEnvioProdutos = resumo.retidos.length ? { retidos: resumo.retidos.map(p => p.codigo) } : null;
      const msgFinal = (relatorio.interrompido || relatorio.rejeitados.length || relatorio.restantes.length || relatorio.incertos.length || relatorio.vinculosPendentes.length)
        ? relatorio.mensagem
        : resumo.mensagem;
      res = {
        ok: true,
        parcial: !relatorio.concluidoIntegralmente,
        interrompido: relatorio.interrompido,
        mensagem: msgFinal,
        relatorio,
      };
    } else if (acao === 'enviar_pedido_venda') {
      if (!vinc('cliente') || !vinc('projeto')) throw Error('Cadastre primeiro o cliente e o projeto da obra.');
      const p = core.buildPayloadPedidoVendaOmie(ctx,vinc('cliente'),vinc('projeto'),null);
      const lote = core.prepararLoteProdutosObraOmie(ctx, []);
      const prontos = new Set(lote.prontos.map(x=>x.payload.param.codigo));
      if (p.param.det.some(x=>!prontos.has(x.produto.codigo))) throw Error('Há esquadrias do pedido sem NCM preenchido. Não foi enviado.');
      res = await enviar({call:p.call,payload:p.param});
      if (!Number(res.omie_codigo_pedido)) throw Error('O OMIE não retornou um identificador de pedido.');
    } else if (acao === 'enviar_ordem_servico') {
      if (!vinc('cliente') || !vinc('projeto')) throw Error('Cadastre primeiro o cliente e o projeto da obra.');
      const osDados = extra.osDados || ctx.osDados || {};
      if (!(Number(osDados.codigo_servico_omie)>0) || !String(osDados.codigo_categoria || '').trim() || !(Number(osDados.codigo_conta_corrente)>0)) throw Error('Informe serviço, categoria e conta corrente do aplicativo OMIE de demonstração.');
      const p = core.buildPayloadOrdemServicoOmie({obra:ctx.obra,obraDados:ctx.obraDados,configEmpresa:ctx.configEmpresa,clienteOmieId:vinc('cliente').omie_id,projetoOmieId:vinc('projeto').omie_id,osDados,vinculoExistente:null});
      res = await enviar({call:p.call,payload:p.param});
      if (!Number(res.omie_n_cod_os || res.omie_id || res.nCodOS)) throw Error('Confira o identificador da OS no retorno do OMIE.');
    } else {
      res = await enviar();
    }
    await carregarStatusApi(empresa, obra);
    if (!state.edgeDisponivel) throw Error('OMIE respondeu, mas não foi possível conferir os vínculos no EWGEST. Confira o histórico antes de repetir.');
    return res;
  }

  async function salvarDecisoesProdutosServidor(decisoes, mensagemSucesso) {
    if (!podeSincronizar() || state.decisoesBusy || !state.companyId || !state.obraId || !decisoes.length) return;
    const empresa = state.companyId, obra = state.obraId;
    state.decisoesBusy = true;
    render();
    try {
      const r = await omieEdgeCall({ acao: 'salvar_decisoes_produtos', empresa_id: empresa, obra_id: obra, decisoes });
      if (r?.ok !== true) throw Error(r?.error || 'Não foi possível salvar as decisões.');
      if (Array.isArray(r.produtos_pendencias)) {
        state.apiEstado = { ...state.apiEstado, produtos_pendencias: r.produtos_pendencias };
      } else {
        await carregarStatusApi(empresa, obra);
      }
      if (state.relatorioProdutos) {
        const ignCod = new Set((state.apiEstado.produtos_pendencias || []).filter(x => x.decisao === 'ignorado').map(x => String(x.codigo || '').trim().toUpperCase()));
        state.relatorioProdutos = {
          ...state.relatorioProdutos,
          naoConcluidos: (state.relatorioProdutos.naoConcluidos || []).filter(x => !ignCod.has(String(x.codigo || '').trim().toUpperCase())),
          grupos: (state.relatorioProdutos.grupos || []).map(g => ({
            ...g,
            naoConcluidos: (g.naoConcluidos || []).filter(x => !ignCod.has(String(x.codigo || '').trim().toUpperCase())),
          })),
        };
      }
      setFeedback(mensagemSucesso || 'Decisões salvas permanentemente para esta obra.');
    } catch (err) {
      setFeedback(state.apiCore?.traduzirErroOmie ? state.apiCore.traduzirErroOmie(err) : (err.message || String(err)), true);
    } finally {
      state.decisoesBusy = false;
      render();
    }
  }

  async function executarAcaoApi(acao, extra = {}) {
    if (!podeSincronizar() || state.syncBusy || !state.apiCore) return;
    const empresa=state.companyId, obra=state.obraId;
    const ctx = {...contextoAtual(), osDados:extra.osDados};
    state.feedback=null; state.syncBusy = true;
    state.confirmacao=null;
    state.processo=null;
    state.etapaEnvio=acao === 'testar_conexao' ? 'Testando conexão real com o OMIE…' : 'Comunicando com a API do OMIE…';
    render();
    try {
      if (acao !== 'testar_conexao' && !usaConexaoRealLeitura()) {
        throw Error('Conexão OMIE não configurada. Informe a App Key e a App Secret acima e clique em "Salvar conexão".');
      }
      let res;
      if (acao === 'enviar_ordem_servico') {
        if (!(Number(extra.osDados?.codigo_servico_omie)>0) || !String(extra.osDados?.codigo_categoria||'').trim() || !(Number(extra.osDados?.codigo_conta_corrente)>0)) throw Error('Preencha serviço, categoria e conta corrente OMIE.');
        state.apiCore.buildPayloadClienteOmie(ctx.obra,ctx.obraDados);
        for (const etapa of ['cadastrar_cliente_obra','cadastrar_obra_projeto','enviar_ordem_servico']) res = await executarAcaoReal(etapa,ctx,extra,empresa,obra);
        state.apiDetails = true;
      } else {
        res = await executarAcaoReal(acao,ctx,extra,empresa,obra);
      }
      setFeedback(res.mensagem || 'Operação confirmada pelo OMIE.');
    } catch (err) {
      setFeedback(state.apiCore.traduzirErroOmie(err), true);
    } finally {
      state.etapaEnvio=null; state.syncBusy = false;
      render();
    }
  }

  function bindFormatadoresBR() {
    const core = state.core;
    if (!core) return;
    const root = el('omieContent');
    if (!root) return;
    root.querySelectorAll('input[name="cliente_cnpj_cpf"], input[data-field="cnpj_cpf"], input[data-fmt="cpfcnpj"]').forEach(inp => {
      inp.addEventListener('blur', () => { if (inp.value.trim()) inp.value = core.formatarCpfCnpj(inp.value); });
    });
    root.querySelectorAll('input[name="cliente_cep"], input[data-fmt="cep"]').forEach(inp => {
      inp.addEventListener('blur', () => { if (inp.value.trim()) inp.value = core.formatarCep(inp.value); });
    });
    root.querySelectorAll('input[name="cliente_telefone"], input[data-fmt="tel"]').forEach(inp => {
      inp.addEventListener('blur', () => { if (inp.value.trim()) inp.value = core.formatarTelefoneBR(inp.value); });
    });
    root.querySelectorAll('[data-omie-switch-tipo]').forEach(btn => {
      btn.addEventListener('click', () => {
        const nextTipo = btn.getAttribute('data-omie-switch-tipo');
        if (!nextTipo) return;
        state.tipoId = nextTipo;
        state.etapaValidada = false;
        state.confirmacao = null;
        state.templateAtual = state.companyId ? loadTemplateMem(state.companyId, state.tipoId) : null;
        recalcularAnalise();
        render();
      });
    });
  }

  async function consultarDemoReal() {
    if (!podeConsultarDemoReal() || state.syncBusy || !state.companyId) return;
    const empresa = state.companyId;
    const op = iniciarOperacaoControlada('consulta_demo');
    state.feedback=null; state.syncBusy = true;
    state.confirmacao = null;
    state.processo = { ativo: true, etapa: 'Consultando aplicativo OMIE de demonstração (somente leitura)…', erro: null, retryFn: consultarDemoReal };
    render();
    let msg, erro = false;
    try {
      await comTimeout(ensureSession(), 10000, 'Validação de sessão EWGEST', op.controller);
      if (!op.isAtual() || !podeConsultarDemoReal() || state.companyId !== empresa || !session?.access_token) throw Error('Acesse novamente a empresa.');
      const execConsulta = () => comTimeout(fetch(API_BASE + '/functions/v1/ewgest-omie-consulta', {
        method: 'POST', cache: 'no-store',
        headers: {'Content-Type': 'application/json', Accept: 'application/json', apikey: PUBLIC_KEY, Authorization: 'Bearer ' + session.access_token},
        body: JSON.stringify({empresa_id: empresa}),
        signal: op.signal,
      }), 25000, 'Consulta ao aplicativo OMIE de demonstração', op.controller);
      const resp = window.ewLoading
        ? await window.ewLoading.trackNetwork({ url: '/functions/v1/ewgest-omie-consulta', timeoutMs: 25000 }, execConsulta)
        : await execConsulta();
      if (!op.isAtual()) return;
      let result = {};
      try { result = await resp.json(); } catch { result = {}; }
      if (!op.isAtual()) return;
      if (!resp.ok || result.ok !== true || result.consulta_real !== true || !Number.isSafeInteger(result.total_registros) ||
          result.total_registros < 0 || !Number.isSafeInteger(result.latencia_ms)) {
        const serverMsg = typeof result?.error === 'string' && result.error.length <= 220 ? result.error : '';
        throw Error(serverMsg || 'Consulta real indisponível ou não autorizada. Verifique a configuração do OMIE de demonstração.');
      }
      msg = 'Consulta REAL ao OMIE de demonstração: ' + result.total_registros + ' cadastro(s), ' + result.latencia_ms + ' ms. Somente leitura; nenhum registro alterado.';
      state.processo = null;
      state.confirmacao = { titulo: 'Consulta ao OMIE confirmada', detalhe: msg, timestamp: new Date().toISOString() };
    } catch (err) {
      if (!op.isAtual()) return;
      erro = true;
      msg = state.apiCore ? state.apiCore.traduzirErroOmie(err) : (err?.message || 'Não foi possível consultar o OMIE de demonstração. Confira a conexão e a autorização da empresa.');
      state.processo = { ativo: false, etapa: 'Falha na consulta ao OMIE de demonstração', erro: msg, retryFn: consultarDemoReal };
    } finally {
      op.finalizar();
      if (op.isAtual() || !activeOps.has('consulta_demo')) {
        state.etapaEnvio=null; state.syncBusy = false;
        if (state.companyId === empresa) {
          render();
          setFeedback(msg, erro);
        }
      }
    }
  }

  async function executarSyncObraCompleta(retomar = false) {
    if (!podeSincronizar() || state.syncBusy || !state.apiCore) return;
    const ctx = contextoAtual();
    const real = usaApiReal(), empresa=state.companyId, obra=state.obraId;
    if (!real) {
      setFeedback('Conecte o EWGEST ao OMIE acima (informe App Key e App Secret e clique em "Salvar conexão") antes de sincronizar a obra.', true);
      return;
    }
    let osReal = null;
    const pendencias = new Map();
    let retidos = 0;
    if (real) {
      try {
        const form = el('omieOsForm');
        osReal = form ? Object.fromEntries(new FormData(form).entries()) : {};
        const patch = {};
        if (osReal.cliente_cnpj_cpf) patch.cliente_cnpj_cpf = osReal.cliente_cnpj_cpf;
        if (osReal.cliente_razao_social) patch.cliente_razao_social = osReal.cliente_razao_social;
        if (Object.keys(patch).length) atualizarDadosSessaoEmMemoria(patch);
        ctx.obraDados = { ...(state.obraDados || {}), ...patch };
        try {
          state.apiCore.buildPayloadClienteOmie(ctx.obra,ctx.obraDados);
          if (!ctx.obraDados.cliente_cnpj_cpf?.trim() || !(ctx.obraDados.cliente_razao_social || ctx.obra?.cliente || '').trim()) throw Error();
        } catch {
          pendencias.set('cliente','Confira o CNPJ/CPF e a razão social no formulário abaixo.');
          pendencias.set('pedido_venda','Aguardando identificação do cliente.');
          pendencias.set('ordem_servico','Aguardando identificação do cliente.');
        }
        if (!form?.checkValidity() || !(Number(osReal.codigo_servico_omie)>0) || !osReal.codigo_categoria?.trim() || !(Number(osReal.codigo_conta_corrente)>0)) {
          pendencias.set('ordem_servico','Complete os dados da OS abaixo, incluindo cliente, serviço, categoria e conta corrente.');
        }
        const lote = state.apiCore.prepararLoteProdutosObraOmie(ctx,[]);
        retidos = lote.pendentesNcm.length;
        if (!lote.prontos.length) pendencias.set('produtos',retidos ? retidos+' itens aguardam preenchimento do NCM.' : 'Sem produtos disponíveis.');
        if (!lote.prontos.some(p=>p.item.grupo==='Esquadria') || lote.pendentesNcm.some(p=>p.grupo==='Esquadria')) {
          pendencias.set('pedido_venda','Aguardando esquadrias com NCM preenchido.');
        }
        if (pendencias.has('pedido_venda') && pendencias.has('ordem_servico') &&
            !state.apiEstado.vinculos.some(v=>v.ewgest_id===obra && ['ordem_servico','pedido_venda'].includes(v.entidade) && Number(v.omie_id)>0)) {
          pendencias.set('retorno','Sem pedido ou OS vinculados para consultar.');
        }
      } catch (err) { setFeedback(err.message || String(err), true); return; }
    }
    const etapasDef = [
      { id: 'cliente', label: '1. Cliente e Fornecedores (/geral/clientes/)', acao: 'cadastrar_cliente_obra' },
      { id: 'projeto', label: '2. Obra como Projeto (/geral/projetos/)', acao: 'cadastrar_obra_projeto' },
      { id: 'produtos', label: '3. Cadastro de produtos (/geral/produtos/)', acao: 'cadastrar_produtos_obra' },
      { id: 'pedido_venda', label: '4. Pedido de Venda — Fabricação NF-e (/produtos/pedido/)', acao: 'enviar_pedido_venda' },
      { id: 'ordem_servico', label: '5. Ordem de Serviço — Instalação NFS-e (/servicos/os/)', acao: 'enviar_ordem_servico' },
      { id: 'retorno', label: '6. Retorno OMIE → EWGEST (Compras, Faturamentos e Divergências)', acao: 'consultar_situacao_faturamentos' },
    ];
    const concluidasIniciais = !real && retomar && Array.isArray(state.syncProgresso?.concluidas)
      ? [...state.syncProgresso.concluidas]
      : [];
    const etapasUi = etapasDef.map(e => ({
      id: e.id,
      label: e.label,
      status: concluidasIniciais.includes(e.id) ? 'pulada_ja_concluida' : 'aguardando',
      detalhe: concluidasIniciais.includes(e.id) ? 'Mantida de execução anterior (sem duplicar).' : '',
    }));
    for (const ui of etapasUi) {
      if (pendencias.has(ui.id)) Object.assign(ui,{status:'pendente',detalhe:pendencias.get(ui.id)});
    }
    state.feedback=null; state.syncBusy = true;
    state.confirmacao = null;
    state.syncProgresso = { ativo: true, parcial: false, modoSimulado: !real, etapas: etapasUi, concluidas: [...concluidasIniciais] };
    state.processo = { ativo: true, etapa: real ? 'Enviando obra etapa por etapa ao OMIE…' : 'Executando simulação local (nenhum dado será enviado ao OMIE)…', erro: null, retryFn: () => executarSyncObraCompleta(true) };
    render();
    try {
      const totalInst = (ctx.precificacaoItens || []).reduce((acc, p) => acc + Number(p.instalacao_centavos || 0), 0) / 100;
      const osDados = osReal || {
        referencia: `OS-${ctx.obra?.codigo || String(ctx.obra?.id || '01').slice(0, 6)}-01`,
        descricao: `Instalação técnica de esquadrias — Obra ${ctx.obra?.nome || ''}`.trim(),
        quantidade: 1,
        valor_unitario: totalInst > 0 ? totalInst : Number(ctx.obraDados?.os_valor_unitario || 1),
      };
      let produtosParciais = false;
      const fluxo = await state.apiCore.executarFluxoComRecuperacao(
        etapasDef.filter(e=>!pendencias.has(e.id)),
        async etapa => {
          const ui = etapasUi.find(x => x.id === etapa.id);
          if (ui) { ui.status = 'executando'; ui.detalhe = real ? 'Enviando ao OMIE…' : 'Simulando localmente…'; }
          render();
          const res = real ? await executarAcaoReal(etapa.acao,{...ctx,osDados},{osDados},empresa,obra) : state.apiCore.executarSimulacaoOmie(etapa.acao, { ...ctx, osDados }, state.apiEstado);
          if (!real) { state.apiEstado = res.estado; writeSimStateMem(state.companyId, state.apiEstado); }
          if (real && etapa.id === 'produtos' && (res?.parcial || res?.interrompido)) {
            produtosParciais = true;
            if (ui) { ui.status = 'pendente'; ui.detalhe = res.mensagem || 'Envio parcial de produtos — há pendências restantes.'; }
          } else if (ui) {
            ui.status = 'concluida';
            ui.detalhe = res.mensagem || (real ? 'Confirmada pelo OMIE.' : 'Simulada (nenhum dado enviado).');
          }
          render();
          return res;
        },
        concluidasIniciais
      );
      const estadoProdPos = obterEstadoProdutosObra();
      const temPendenciasProdutos = real && (produtosParciais || (estadoProdPos?.pendentes?.length || 0) > 0);
      if (!fluxo.ok) {
        const uiErr = etapasUi.find(x => x.id === fluxo.etapaFalha?.id);
        if (uiErr) { uiErr.status = 'erro'; uiErr.detalhe = fluxo.erro; }
        state.syncProgresso = { ativo: false, parcial: fluxo.parcial, modoSimulado: !real, etapas: etapasUi, concluidas: fluxo.concluidas };
        state.processo = { ativo: false, etapa: `Falha na etapa: ${fluxo.etapaFalha?.label || ''}`, erro: fluxo.erro, retryFn: () => executarSyncObraCompleta(true) };
        setFeedback(fluxo.erro, true);
      } else if (real && (pendencias.size || retidos || temPendenciasProdutos)) {
        const concluidasReais = temPendenciasProdutos ? fluxo.concluidas.filter(id => id !== 'produtos') : fluxo.concluidas;
        state.syncProgresso = { ativo:false, parcial:true, modoSimulado: false, etapas:etapasUi, concluidas:concluidasReais };
        state.processo=null;
        state.confirmacao=null;
        setFeedback('Sincronização parcial no OMIE. '+concluidasReais.length+' de '+etapasDef.length+' etapas concluídas integralmente. '+(estadoProdPos?.pendentes?.length ? estadoProdPos.pendentes.length+' produto(s) pendente(s). ' : '')+(retidos ? retidos+' itens aguardam NCM. ' : '')+'Confira as pendências abaixo. Tetos e níveis adicionais não enviados.');
      } else {
        state.syncProgresso = { ativo: false, parcial: false, modoSimulado: !real, etapas: etapasUi, concluidas: fluxo.concluidas };
        state.processo = null;
        const msgOk = real ? 'Etapas da integração confirmadas no OMIE. Tetos e níveis adicionais não foram enviados.' : 'Simulação concluída nas 6 etapas (modo simulado — nenhum dado foi enviado ao OMIE nem documento fiscal emitido).';
        state.confirmacao = { titulo: real ? 'Envio real ao OMIE confirmado' : 'Simulação concluída (nenhum dado enviado ao OMIE)', detalhe: msgOk, timestamp: new Date().toISOString() };
        setFeedback(msgOk);
      }
    } catch(err) {
      state.processo=null;
      if(state.syncProgresso)state.syncProgresso.ativo=false;
      setFeedback(state.apiCore.traduzirErroOmie(err),true);
    } finally {
      state.etapaEnvio=null; state.syncBusy = false;
      render();
    }
  }

  async function executarIntegracaoSelecionada() {
    if (!podeSincronizar() || state.syncBusy || !state.apiCore) return;
    if (!usaApiReal()) {
      setFeedback('Configure e valide a conexão com o OMIE em Configurações avançadas antes de enviar.', true);
      return;
    }
    const sel = state.selecaoEnvio || {};
    const ordem = [
      { id: 'cliente', label: 'Cliente da obra', acao: 'cadastrar_cliente_obra' },
      { id: 'projeto', label: 'Projeto da obra', acao: 'cadastrar_obra_projeto' },
      { id: 'produtos', label: 'Produtos da obra', acao: 'cadastrar_produtos_obra' },
      { id: 'pedido_venda', label: 'Pedido de venda (Fabricação)', acao: 'enviar_pedido_venda' },
      { id: 'ordem_servico', label: 'Ordem de serviço (Instalação)', acao: 'enviar_ordem_servico' },
    ].filter(x => sel[x.id] === true);

    if (!ordem.length) {
      setFeedback('Selecione pelo menos um item para enviar ao OMIE.', true);
      return;
    }
    const formOs = el('omieOsForm');
    const osDados = formOs ? Object.fromEntries(new FormData(formOs).entries()) : (state.osRascunho || {});
    if (osDados.cliente_cnpj_cpf || osDados.cliente_razao_social) {
      atualizarDadosSessaoEmMemoria({
        ...(osDados.cliente_cnpj_cpf ? { cliente_cnpj_cpf: osDados.cliente_cnpj_cpf } : {}),
        ...(osDados.cliente_razao_social ? { cliente_razao_social: osDados.cliente_razao_social } : {}),
      });
    }

    state.integracaoEtapa = 'selecao';
    state.osRascunho = null;
    if (ordem.length === 1) {
      const unico = ordem[0];
      await executarAcaoApi(unico.acao, unico.id === 'ordem_servico' ? { osDados } : {});
      return;
    }

    const empresa = state.companyId, obra = state.obraId;
    const ctx = { ...contextoAtual(), osDados };
    const etapasUi = ordem.map(e => ({ id: e.id, label: e.label, status: 'aguardando', detalhe: '' }));
    state.feedback = null;
    state.syncBusy = true;
    state.confirmacao = null;
    state.syncProgresso = { ativo: true, parcial: false, modoSimulado: false, etapas: etapasUi, concluidas: [] };
    state.processo = { ativo: true, etapa: 'Enviando itens selecionados para o OMIE…', erro: null, retryFn: executarIntegracaoSelecionada };
    render();
    try {
      let produtosParciais = false;
      const fluxo = await state.apiCore.executarFluxoComRecuperacao(
        ordem,
        async etapa => {
          const ui = etapasUi.find(x => x.id === etapa.id);
          if (ui) { ui.status = 'executando'; ui.detalhe = 'Enviando para o OMIE…'; }
          render();
          const res = await executarAcaoReal(etapa.acao, { ...ctx, osDados }, etapa.id === 'ordem_servico' ? { osDados } : {}, empresa, obra);
          if (etapa.id === 'produtos' && (res?.parcial || res?.interrompido)) {
            produtosParciais = true;
            if (ui) { ui.status = 'pendente'; ui.detalhe = res.mensagem || 'Envio parcial — confira as pendências acima.'; }
          } else if (ui) {
            ui.status = 'concluida';
            ui.detalhe = res.mensagem || 'Confirmado no OMIE.';
          }
          render();
          return res;
        },
        [],
      );
      if (!fluxo.ok) {
        const uiErr = etapasUi.find(x => x.id === fluxo.etapaFalha?.id);
        if (uiErr) { uiErr.status = 'erro'; uiErr.detalhe = fluxo.erro; }
        state.syncProgresso = { ativo: false, parcial: true, modoSimulado: false, etapas: etapasUi, concluidas: fluxo.concluidas };
        state.processo = { ativo: false, etapa: `Não foi possível concluir: ${fluxo.etapaFalha?.label || ''}`, erro: fluxo.erro, retryFn: executarIntegracaoSelecionada };
        setFeedback(fluxo.erro, true);
      } else if (produtosParciais) {
        state.syncProgresso = { ativo: false, parcial: true, modoSimulado: false, etapas: etapasUi, concluidas: fluxo.concluidas.filter(id => id !== 'produtos') };
        state.processo = null;
        setFeedback('Envio parcial concluído. Confira as pendências de produtos acima para continuar depois.');
      } else {
        state.syncProgresso = { ativo: false, parcial: false, modoSimulado: false, etapas: etapasUi, concluidas: fluxo.concluidas };
        state.processo = null;
        const msgOk = `${ordem.length} item(ns) enviado(s) e confirmado(s) no OMIE sem emissão de nota fiscal.`;
        state.confirmacao = { titulo: 'Envio confirmado no OMIE', detalhe: msgOk, timestamp: new Date().toISOString() };
        setFeedback(msgOk);
      }
    } catch (err) {
      state.processo = null;
      if (state.syncProgresso) state.syncProgresso.ativo = false;
      setFeedback(state.apiCore.traduzirErroOmie(err), true);
    } finally {
      state.etapaEnvio = null;
      state.syncBusy = false;
      render();
    }
  }

  function bindTabEvents() {
    for (const [id, key] of [['omieConfigAvancadas','configAvancadasOpen'], ['omieApiAdvanced','apiAdvanced'], ['omieApiDetails','apiDetails'], ['omiePlanilhaComplementar','spreadsheetAdvanced']]) {
      el(id)?.addEventListener('toggle', e => { state[key] = e.target.open; });
    }
    const salvarCamposClienteInline = () => {
      const docEl = el('omieInlineCliDoc');
      const nomeEl = el('omieInlineCliNome');
      if (!docEl && !nomeEl) return;
      const patch = {};
      if (docEl) patch.cliente_cnpj_cpf = docEl.value.trim();
      if (nomeEl) patch.cliente_razao_social = nomeEl.value.trim();
      atualizarDadosSessaoEmMemoria(patch);
    };
    el('omieInlineCliDoc')?.addEventListener('change', salvarCamposClienteInline);
    el('omieInlineCliNome')?.addEventListener('change', salvarCamposClienteInline);
    el('omieApiFluxoObraPanel')?.querySelectorAll('[data-omie-sel]').forEach(chk => {
      chk.addEventListener('change', () => {
        salvarCamposClienteInline();
        const k = chk.getAttribute('data-omie-sel');
        if (k) state.selecaoEnvio = { ...state.selecaoEnvio, [k]: chk.checked };
        render();
      });
    });
    el('omieBtnConferirEnvio')?.addEventListener('click', () => {
      salvarCamposClienteInline();
      const formOsAtual = el('omieOsForm');
      state.osRascunho = formOsAtual ? Object.fromEntries(new FormData(formOsAtual).entries()) : null;
      const sel = state.selecaoEnvio || {};
      if (!Object.values(sel).some(Boolean)) {
        setFeedback('Marque pelo menos uma opção para continuar.', true);
        return;
      }
      state.integracaoEtapa = 'conferencia';
      render();
    });
    el('omieBtnVoltarSelecao')?.addEventListener('click', () => {
      state.integracaoEtapa = 'selecao';
      render();
    });
    el('omieBtnConfirmarEnvio')?.addEventListener('click', () => void executarIntegracaoSelecionada());
    el('omieRevisarFiscalConf')?.addEventListener('click', abrirRevisaoFiscal);
    el('omieBtnAtivarDemo')?.addEventListener('click', () => void ativarEnvioDemo(true));
    el('omieBtnDesativarDemo')?.addEventListener('click', () => void ativarEnvioDemo(false));
    el('omieBtnConsultaReal')?.addEventListener('click', () => void consultarDemoReal());
    el('omieBtnSyncObraCompleta')?.addEventListener('click', () => void executarSyncObraCompleta(false));
    el('omieBtnRetomarSyncObra')?.addEventListener('click', () => void executarSyncObraCompleta(true));
    el('omieBtnConsultarRetorno')?.addEventListener('click', () => void executarAcaoApi('consultar_situacao_faturamentos'));
    el('omieBtnTestarConexao')?.addEventListener('click', () => void executarAcaoApi('testar_conexao'));
    el('omieBtnSyncClientes')?.addEventListener('click', () => void executarAcaoApi('sincronizar_clientes_fornecedores'));
    el('omieBtnCadCliente')?.addEventListener('click', () => void executarAcaoApi('cadastrar_cliente_obra'));
    el('omieBtnCadProjeto')?.addEventListener('click', () => void executarAcaoApi('cadastrar_obra_projeto'));
    el('omieBtnCadProdutos')?.addEventListener('click', () => void executarAcaoApi('cadastrar_produtos_obra'));
    el('omieBtnReenviarRetidos')?.addEventListener('click', () => void executarAcaoApi('cadastrar_produtos_obra', { somenteCodigos: [...(state.ultimoEnvioProdutos?.retidos || [])] }));
    el('omieBtnEnviarPendencias')?.addEventListener('click', () => void executarAcaoApi('cadastrar_produtos_obra', { modoPendencias: true }));
    el('omieBtnEnviarPendenciasPainel')?.addEventListener('click', async () => {
      const codsPend = [];
      const listaAtual = state.visaoPendencias === 'resultado' && state.relatorioProdutos
        ? (state.relatorioProdutos.naoConcluidos || [])
        : (obterEstadoProdutosObra()?.pendentes || []);
      const decisoesParaSalvar = [];
      for (const it of listaAtual) {
        const k = String(it.codigo || '').trim().toUpperCase();
        const dec = state.decisoesRascunho.get(k) || 'pendente';
        decisoesParaSalvar.push({
          codigo: it.codigo,
          grupo: it.categoria || 'Outros',
          descricao: it.descricao || '',
          decisao: dec,
          motivo: it.motivo || '',
          categoria_erro: it.categoria_erro || '',
          confirmacao_incerta: it.confirmacao_incerta === true,
          vinculo_fornecedor_pendente: it.vinculo_fornecedor_pendente === true,
        });
        if (dec === 'pendente') codsPend.push(it.codigo);
      }
      if (decisoesParaSalvar.some(d => d.decisao === 'ignorado')) {
        await salvarDecisoesProdutosServidor(decisoesParaSalvar, 'Decisões aplicadas antes do reenvio.');
      }
      if (codsPend.length) void executarAcaoApi('cadastrar_produtos_obra', { somenteCodigos: codsPend, modoPendencias: true });
    });
    el('omieBtnConsultarPendencias')?.addEventListener('click', () => {
      const est = obterEstadoProdutosObra();
      state.visaoPendencias = state.visaoPendencias === 'pendencias' ? null : 'pendencias';
      state.filtroPendencias = '';
      if (state.visaoPendencias === 'pendencias') {
        state.decisoesRascunho = new Map((est?.pendentes || []).map(x => [String(x.codigo || '').trim().toUpperCase(), 'pendente']));
      }
      render();
    });
    el('omieBtnVerIgnorados')?.addEventListener('click', () => {
      state.visaoPendencias = state.visaoPendencias === 'ignorados' ? null : 'ignorados';
      state.filtroPendencias = '';
      render();
    });
    el('omieBtnFecharPainelProdutos')?.addEventListener('click', () => {
      state.visaoPendencias = null;
      state.relatorioProdutos = null;
      state.filtroPendencias = '';
      render();
    });
    el('omieBuscaPendencias')?.addEventListener('input', e => {
      const pos = e.target.selectionStart;
      state.filtroPendencias = e.target.value;
      render();
      const inp = el('omieBuscaPendencias');
      if (inp) { inp.focus(); if (typeof pos === 'number') inp.setSelectionRange(pos, pos); }
    });

    const itensVisaoAtual = () => {
      if (state.visaoPendencias === 'resultado' && state.relatorioProdutos) return state.relatorioProdutos.naoConcluidos || [];
      return obterEstadoProdutosObra()?.pendentes || [];
    };
    const aplicarDecisaoLista = (lista, dec) => {
      for (const it of lista) {
        const k = String(it.codigo || '').trim().toUpperCase();
        if (k) state.decisoesRascunho.set(k, dec);
      }
      render();
    };
    el('omieBtnDecisaoTodosPend')?.addEventListener('click', () => aplicarDecisaoLista(itensVisaoAtual(), 'pendente'));
    el('omieBtnDecisaoTodosIgn')?.addEventListener('click', () => aplicarDecisaoLista(itensVisaoAtual(), 'ignorado'));
    el('omieBtnDecisaoFiltradosPend')?.addEventListener('click', () => {
      const f = String(state.filtroPendencias || '').trim().toLowerCase();
      aplicarDecisaoLista(itensVisaoAtual().filter(it => `${it.codigo || ''} ${it.descricao || ''} ${it.motivo || ''} ${it.categoria || ''}`.toLowerCase().includes(f)), 'pendente');
    });
    el('omieBtnDecisaoFiltradosIgn')?.addEventListener('click', () => {
      const f = String(state.filtroPendencias || '').trim().toLowerCase();
      aplicarDecisaoLista(itensVisaoAtual().filter(it => `${it.codigo || ''} ${it.descricao || ''} ${it.motivo || ''} ${it.categoria || ''}`.toLowerCase().includes(f)), 'ignorado');
    });
    el('omieProdutosResultadoPanel')?.querySelectorAll('[data-omie-grupo-acao]').forEach(btn => {
      btn.addEventListener('click', () => {
        const acaoG = btn.getAttribute('data-omie-grupo-acao') === 'ignorado' ? 'ignorado' : 'pendente';
        const nomeG = btn.getAttribute('data-omie-grupo-nome') || '';
        const f = String(state.filtroPendencias || '').trim().toLowerCase();
        aplicarDecisaoLista(itensVisaoAtual().filter(it => it.categoria === nomeG && (!f || `${it.codigo || ''} ${it.descricao || ''} ${it.motivo || ''} ${it.categoria || ''}`.toLowerCase().includes(f))), acaoG);
      });
    });
    el('omieProdutosResultadoPanel')?.querySelectorAll('[data-omie-item-decisao]').forEach(sel => {
      sel.addEventListener('change', () => {
        const k = String(sel.getAttribute('data-omie-item-decisao') || '').trim().toUpperCase();
        if (k) state.decisoesRascunho.set(k, sel.value === 'ignorado' ? 'ignorado' : 'pendente');
        render();
      });
    });
    el('omieBtnSalvarDecisoesProdutos')?.addEventListener('click', () => {
      const lista = itensVisaoAtual();
      const decisoes = lista.map(it => {
        const k = String(it.codigo || '').trim().toUpperCase();
        return {
          codigo: it.codigo,
          grupo: it.categoria || 'Outros',
          descricao: it.descricao || '',
          decisao: state.decisoesRascunho.get(k) === 'ignorado' ? 'ignorado' : 'pendente',
          motivo: it.motivo || '',
          categoria_erro: it.categoria_erro || '',
          confirmacao_incerta: it.confirmacao_incerta === true,
          vinculo_fornecedor_pendente: it.vinculo_fornecedor_pendente === true,
        };
      });
      const qtdIgn = decisoes.filter(d => d.decisao === 'ignorado').length;
      const qtdPend = decisoes.length - qtdIgn;
      void salvarDecisoesProdutosServidor(decisoes, `Decisões salvas permanentemente: ${qtdPend} pendente(s) e ${qtdIgn} ignorado(s).`);
    });
    el('omieBtnRecuperarTodosIgnorados')?.addEventListener('click', () => {
      const igs = obterEstadoProdutosObra()?.ignorados || [];
      const decisoes = igs.map(it => ({ codigo: it.codigo, grupo: it.categoria, descricao: it.descricao, decisao: 'pendente', motivo: it.motivo, categoria_erro: it.categoria_erro, confirmacao_incerta: it.confirmacao_incerta === true, vinculo_fornecedor_pendente: it.vinculo_fornecedor_pendente === true }));
      void salvarDecisoesProdutosServidor(decisoes, `${decisoes.length} item(ns) recuperado(s) como pendente(s).`);
    });
    el('omieProdutosResultadoPanel')?.querySelectorAll('[data-omie-recuperar-grupo]').forEach(btn => {
      btn.addEventListener('click', () => {
        const cat = btn.getAttribute('data-omie-recuperar-grupo') || '';
        const igs = (obterEstadoProdutosObra()?.ignorados || []).filter(it => it.categoria === cat);
        const decisoes = igs.map(it => ({ codigo: it.codigo, grupo: it.categoria, descricao: it.descricao, decisao: 'pendente', motivo: it.motivo, categoria_erro: it.categoria_erro, confirmacao_incerta: it.confirmacao_incerta === true, vinculo_fornecedor_pendente: it.vinculo_fornecedor_pendente === true }));
        void salvarDecisoesProdutosServidor(decisoes, `${decisoes.length} item(ns) de ${cat} recuperado(s) como pendente(s).`);
      });
    });
    el('omieProdutosResultadoPanel')?.querySelectorAll('[data-omie-recuperar-item]').forEach(btn => {
      btn.addEventListener('click', () => {
        const cod = btn.getAttribute('data-omie-recuperar-item') || '';
        const it = (obterEstadoProdutosObra()?.ignorados || []).find(x => x.codigo === cod);
        if (!it) return;
        void salvarDecisoesProdutosServidor([{ codigo: it.codigo, grupo: it.categoria, descricao: it.descricao, decisao: 'pendente', motivo: it.motivo, categoria_erro: it.categoria_erro, confirmacao_incerta: it.confirmacao_incerta === true, vinculo_fornecedor_pendente: it.vinculo_fornecedor_pendente === true }], `Produto ${it.codigo} recuperado como pendente.`);
      });
    });
    el('omieBtnEnviarPV')?.addEventListener('click', () => void executarAcaoApi('enviar_pedido_venda'));
    el('omieBtnImportarPC')?.addEventListener('click', () => void executarAcaoApi('importar_pedidos_compra'));

    el('omieOsForm')?.addEventListener('submit', e => {
      e.preventDefault();
      const fd = new FormData(e.target);
      const osDados = Object.fromEntries([...fd.entries()].map(([k, v]) => [k, String(v).trim()]));
      if (!podeSincronizar() || state.syncBusy || !state.apiCore) return;
      const patchCliente = {};
      for (const key of ['cliente_cnpj_cpf','cliente_razao_social']) {
        if (Object.hasOwn(osDados,key)) {
          patchCliente[key] = osDados[key];
          delete osDados[key];
        }
      }
      if (Object.keys(patchCliente).length) atualizarDadosSessaoEmMemoria(patchCliente);
      if (!usaApiReal()) {
        setFeedback('Conecte o EWGEST ao OMIE acima antes de enviar a Ordem de Serviço.', true);
        return;
      }
      void executarAcaoApi('enviar_ordem_servico', { osDados });
    });

    el('omieConexaoForm')?.addEventListener('submit', async e => {
      e.preventDefault();
      if (!OMIE_CONEXAO_REAL_LIBERADA || !podeConfigurarCredenciais() || state.syncBusy) return;
      const fd = new FormData(e.target);
      const appKey = String(fd.get('app_key') || '').trim();
      const appSecret = String(fd.get('app_secret') || '').trim();
      e.target.querySelectorAll('input[type="password"]').forEach(i => { i.value = ''; });

      if ((appKey && !appSecret) || (!appKey && appSecret)) {
        setFeedback('Informe tanto a App Key quanto a App Secret do OMIE.', true);
        return;
      }

      state.syncBusy = true;
      state.feedback = null;
      state.etapaEnvio = 'Salvando credenciais e validando conexão real com o OMIE…';
      render();
      try {
        const payload = {
          acao: 'salvar_conexao',
          empresa_id: state.companyId,
        };
        if (appKey && appSecret) {
          if (!confirm('Salvar as novas credenciais e permitir o envio a este aplicativo Omie?')) throw Error('Operação cancelada.');
          payload.permitir_escrita_omie = true;
          payload.app_key = appKey;
          payload.app_secret = appSecret;
        }
        const res = await omieEdgeCall(payload);
        await carregarStatusApi(state.companyId, state.obraId);
        state.etapaEnvio = null;
        state.syncBusy = false;
        render();
        setFeedback(res?.mensagem || 'Conexão OMIE salva no backend.', res?.conectado === false);
      } catch (err) {
        state.etapaEnvio = null;
        state.syncBusy = false;
        render();
        const msg = state.apiCore?.traduzirErroOmie ? state.apiCore.traduzirErroOmie(err) : (err.message || String(err));
        setFeedback('Erro ao salvar conexão OMIE: ' + msg, true);
      }
    });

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

    el('omieBtnNcmHomolog')?.addEventListener('click', () => {
      if (!destinoAplicativoTesteOmie()) return;
      recalcularAnalise();
      render();
      setFeedback('NCMs de teste preenchidos automaticamente, sinalizados como não revisados.');
    });

    el('omieExportManualForm')?.addEventListener('submit', e => {
      e.preventDefault();
      const fd = new FormData(e.target);
      const patch = {};
      for (const [k, v] of fd.entries()) {
        const val = String(v || '').trim();
        patch[k] = k === 'os_valor_unitario' && state.core?.parseMoedaBR && val
          ? String(state.core.parseMoedaBR(val))
          : val;
      }
      atualizarDadosSessaoEmMemoria(patch);
      state.etapaValidada = true;
      state.confirmacao = null;
      render();
      const pends = state.diagnostico?.prontoPorTipo?.[state.tipoId]?.bloqueios || 0;
      setFeedback(
        pends === 0
          ? 'Preenchimento manual aplicado somente na memória desta sessão. Prossiga para a próxima etapa.'
          : `Preenchimento manual aplicado somente na memória desta sessão (${pends} pendência(s) restante(s) para este modelo).`
      );
      if (pends === 0) {
        el('omieGerarPlanilhaPanel')?.scrollIntoView?.({ behavior: 'smooth', block: 'nearest' });
      }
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
      if (state.exportBusy) return;
      state.exportBusy = true;
      state.confirmacao = null;
      state.processo = { ativo: true, etapa: 'Gerando planilha oficial OMIE preservando estrutura original…', erro: null, retryFn: null };
      render();
      try {
        if (!podeExportar()) throw Error('Sem permissão para exportar planilhas OMIE.');
        if (!state.templateAtual?.bytes) throw Error('Carregue primeiro a planilha modelo oficial baixada do OMIE.');
        if (!state.diagnostico?.prontoPorTipo?.[state.tipoId]?.pronto) throw Error('Complete os dados obrigatórios antes de gerar a planilha.');
        const obra = obrasDisponiveis().find(w => w.id === state.obraId) || {};
        const linhasSnapshot = [...state.linhasPrevias];
        const out = await comTimeout(
          state.core.injetarNoModeloOmie(state.templateAtual.bytes, state.tipoId, linhasSnapshot),
          20000,
          'Injeção no modelo oficial OMIE'
        );
        const baseName = state.tipoId === 'ordem_servico'
          ? `Omie_Ordens_Servico_v1_3_2_${String(obra.codigo || obra.nome || 'obra').replace(/[^A-Za-z0-9_-]+/g, '_').slice(0, 32)}.xlsx`
          : `OMIE_${state.tipoId}_${String(obra.codigo || obra.nome || 'obra').replace(/[^A-Za-z0-9_-]+/g, '_').slice(0, 32)}.xlsx`;
        baixarBlob(out.blob, baseName);
        await registrarLogExportacao('modelo_oficial', baseName, linhasSnapshot);
        descartarDadosSensiveisMemoria();
        state.processo = null;
        state.etapaValidada = false;
        const msgOk = `Planilha "${baseName}" gerada com ${out.report.linhasInjetadas} linha(s) preservando 100% da estrutura original do OMIE. Dados sensíveis descartados automaticamente da memória.`;
        state.confirmacao = { titulo: 'Exportação confirmada', detalhe: msgOk, timestamp: new Date().toISOString() };
        state.exportBusy = false;
        render();
        setFeedback(msgOk);
      } catch (err) {
        state.exportBusy = false;
        const msgErr = err.message || String(err);
        state.processo = { ativo: false, etapa: 'Falha ao gerar planilha oficial OMIE', erro: msgErr, retryFn: null };
        render();
        setFeedback(msgErr, true);
      }
    });

    const sincronizarFormularioEmMemoria = () => {
      const form = el('omieExportManualForm');
      if (!form || !state.companyId || !state.obraId) return;
      const fd = new FormData(form);
      const patch = {};
      for (const [k, v] of fd.entries()) {
        const val = String(v || '').trim();
        if (!val) continue;
        if (k === 'os_valor_unitario') patch[k] = state.core?.parseMoedaBR ? state.core.parseMoedaBR(val) : (Number(val.replace(',', '.')) || 0);
        else if (k === 'os_quantidade') patch[k] = Number(val.replace(',', '.')) || 1;
        else patch[k] = val;
      }
      if (Object.keys(patch).length) {
        const mem = getMemEmpresa(state.companyId);
        mem.obras[state.obraId] = { ...(mem.obras[state.obraId] || {}), ...patch };
        state.obraDados = { ...mem.obras[state.obraId] };
        recalcularAnalise();
      }
    };

    el('omieBtnGerarConferencia')?.addEventListener('click', async () => {
      if (state.exportBusy) return;
      sincronizarFormularioEmMemoria();
      state.exportBusy = true;
      state.confirmacao = null;
      state.processo = { ativo: true, etapa: 'Gerando planilha de conferência completa da obra (esquadrias, perfis e acessórios)…', erro: null, retryFn: null };
      render();
      try {
        if (!podeExportar()) throw Error('Sem permissão para exportar planilhas OMIE.');
        const ctx = contextoAtual();
        const obra = ctx.obra || {};
        const linhasSnapshot = [...state.linhasPrevias];
        const materiaisDet = state.core.montarMateriaisNecessariosObra ? state.core.montarMateriaisNecessariosObra(ctx) : [];
        const blob = state.core.gerarPlanilhaConferenciaOmie(
          state.tipoId,
          { empresa: currentCompany?.nome || '', obra: obra.nome || '' },
          linhasSnapshot,
          state.diagnostico?.pendencias || [],
          state.equivalencias || [],
          materiaisDet
        );
        const nome = `EWGEST_OMIE_Conferencia_${state.tipoId}_${String(obra.codigo || obra.nome || 'obra').replace(/[^A-Za-z0-9_-]+/g, '_').slice(0, 32)}.xlsx`;
        baixarBlob(blob, nome);
        await registrarLogExportacao('conferencia', nome, linhasSnapshot);
        state.processo = null;
        const msgOk = `Planilha de conferência "${nome}" gerada (${linhasSnapshot.length} linha(s) OMIE · ${materiaisDet.length} item(ns) técnicos). Dados da sessão mantidos em memória para o pacote ZIP.`;
        state.confirmacao = { titulo: 'Planilha de conferência confirmada', detalhe: msgOk, timestamp: new Date().toISOString() };
        state.exportBusy = false;
        render();
        setFeedback(msgOk);
      } catch (err) {
        state.exportBusy = false;
        const msgErr = err.message || String(err);
        state.processo = { ativo: false, etapa: 'Falha ao gerar planilha de conferência', erro: msgErr, retryFn: null };
        render();
        setFeedback(msgErr, true);
      }
    });

    el('omieBtnBaixarPacoteZip')?.addEventListener('click', async () => {
      if (state.exportBusy) return;
      sincronizarFormularioEmMemoria();
      state.exportBusy = true;
      state.confirmacao = null;
      state.processo = { ativo: true, etapa: 'Gerando pacote completo da obra (.zip) na ordem oficial de importação no OMIE…', erro: null, retryFn: null };
      render();
      try {
        if (!podeExportar()) throw Error('Sem permissão para exportar planilhas OMIE.');
        const ctx = contextoAtual();
        const templates = templatesEmpresaMap();
        const out = await comTimeout(
          state.core.gerarPacoteZipObraOmie(ctx, templates),
          25000,
          'Geração do pacote completo da obra (.zip)'
        );
        baixarBlob(out.blob, out.nomeZip);
        await registrarLogExportacao('pacote_zip', out.nomeZip, out.arquivos);
        descartarDadosSensiveisMemoria();
        state.processo = null;
        state.etapaValidada = false;
        const msgOk = `Pacote "${out.nomeZip}" gerado com ${out.arquivos.length} arquivo(s) + guia 00_LEIA_ME_ORDEM_IMPORTACAO.txt. Dados sensíveis descartados automaticamente da memória.`;
        state.confirmacao = { titulo: 'Pacote completo (.zip) confirmado', detalhe: msgOk, timestamp: new Date().toISOString() };
        state.exportBusy = false;
        render();
        setFeedback(msgOk);
      } catch (err) {
        state.exportBusy = false;
        const msgErr = err.message || String(err);
        state.processo = { ativo: false, etapa: 'Falha ao gerar pacote completo (.zip)', erro: msgErr, retryFn: null };
        render();
        setFeedback(msgErr, true);
      }
    });

    el('omieContent')?.querySelectorAll('[data-omie-baixar-item]').forEach(btn => {
      btn.addEventListener('click', async () => {
        if (state.exportBusy) return;
        sincronizarFormularioEmMemoria();
        const tipoItem = btn.getAttribute('data-omie-baixar-item');
        if (!tipoItem) return;
        state.exportBusy = true;
        state.confirmacao = null;
        state.processo = { ativo: true, etapa: `Gerando arquivo individual (${tipoItem})…`, erro: null, retryFn: null };
        render();
        try {
          if (!podeExportar()) throw Error('Sem permissão para exportar planilhas OMIE.');
          const ctx = contextoAtual();
          const templates = templatesEmpresaMap();
          const pacote = state.core.montarPacoteObraOmie(ctx, templates);
          const item = pacote.itens.find(i => i.tipoId === tipoItem);
          if (!item || !item.aplicavel) throw Error(item?.motivoVazio || 'Arquivo sem registros para exportação.');
          const out = await comTimeout(
            state.core.gerarArquivoPacoteOmie(item, ctx, templates),
            20000,
            `Geração do arquivo ${item.titulo}`
          );
          baixarBlob(out.blob, out.nomeArquivo);
          await registrarLogExportacao(out.modo, out.nomeArquivo, item.dados || []);
          state.processo = null;
          const msgOk = `Arquivo "${out.nomeArquivo}" gerado com ${out.linhas} linha(s) (${out.modo === 'oficial_omie' ? 'modelo oficial OMIE' : (out.modo === 'apoio_tecnico' ? 'apoio técnico/compras' : 'conferência')}).`;
          state.confirmacao = { titulo: 'Download individual confirmado', detalhe: msgOk, timestamp: new Date().toISOString() };
          state.exportBusy = false;
          render();
          setFeedback(msgOk);
        } catch (err) {
          state.exportBusy = false;
          const msgErr = err.message || String(err);
          state.processo = { ativo: false, etapa: 'Falha ao gerar arquivo individual', erro: msgErr, retryFn: null };
          render();
          setFeedback(msgErr, true);
        }
      });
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
      state.equivalencias = [...state.equivalencias.filter(e=>e.chave_ewgest?.startsWith(state.core.prefixoFiscal)),...eqs];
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
      state.carregando = false;
      state.processo = null;
      state.obraData = null;
      state.diagnostico = null;
      state.linhasPrevias = [];
      render();
      return;
    }
    state.carregando = true;
    state.processo = { ativo: true, etapa: 'Carregando dados técnicos, esquadrias, perfis e acessórios da obra…', erro: null, retryFn: carregarObraSelecionada };
    render();
    try {
      const [,, , data] = await Promise.all([
        comTimeout(carregarConfigTecnica(state.companyId, state.obraId), 15000, 'Consulta de parâmetros técnicos OMIE').catch(() => {}),
        comTimeout(carregarModelosEmbutidos(state.companyId), 15000, 'Carga de modelos oficiais OMIE').catch(() => {}),
        comTimeout(carregarStatusApi(state.companyId, state.obraId), 10000, 'Status da conexão API OMIE').catch(() => {
          if (seq === state.seq) {
            state.edgeDisponivel = false;
            state.edgeErro = 'Tempo limite ao consultar o status da conexão OMIE.';
            state.apiEstado = defaultApiEstado();
          }
        }),
        comTimeout(carregarDadosObra(state.companyId, state.obraId), 20000, 'Carga de dados técnicos, esquadrias, perfis e acessórios da obra'),
      ]);
      if (seq !== state.seq) return;
      state.obraData = data;
      state.templateAtual = loadTemplateMem(state.companyId, state.tipoId);
      state.processo = null;
      recalcularAnalise();
    } catch (err) {
      if (seq !== state.seq) return;
      const msg = err.message || String(err);
      state.processo = { ativo: false, etapa: 'Falha ao carregar dados da obra', erro: msg, retryFn: carregarObraSelecionada };
      setFeedback(msg, true);
    } finally {
      if (seq === state.seq) {
        state.carregando = false;
        render();
      }
    }
  }

  async function loadOmieView() {
    state.tab = null;
    if (!state.core) state.core = await loadCore();
    if (!state.apiCore) {
      try { state.apiCore = await loadApiCore(); } catch { state.apiCore = null; }
    }
    const compId = currentCompany?.id || null;
    if (state.companyId !== compId) {
      state.companyId = compId;
      state.demoAutorizada = false;
      state.demoAtivadaNesteAcesso = false;
      state.edgeDisponivel = false;
      state.syncProgresso = null;
      state.feedback = null;
      state.obraId = '';
      state.obraData = null;
      state.templateAtual = null;
      state.configEmpresa = {};
      state.obraDados = {};
      state.fornecedoresDados = [];
      state.itensOsManuais = [];
      state.equivalencias = [];
      state.exportacoes = [];
      state.apiEstado = compId ? readSimStateMem(compId) : defaultApiEstado();
    }
    if (state.companyId) {
      if (!obrasDisponiveis().length) carregarModelosEmbutidos(state.companyId).then(() => {
        if (state.companyId === compId) {
          state.templateAtual = loadTemplateMem(state.companyId, state.tipoId);
          render();
        }
      }).catch(() => {});
    }
    const obras = obrasDisponiveis();
    if (!state.obraId && obras.length) state.obraId = obras[0].id;
    render();
    if (state.companyId && state.obraId) await carregarObraSelecionada();
  }

  function encerrarSessaoOmie() {
    fecharRevisaoFiscal();
    abortarTodasOperacoes('session_end');
    state.tab = null;
    descartarDadosSensiveisMemoria({ limparTodasEmpresas: true });
    memSimApi.clear();
    state.apiEstado = defaultApiEstado();
    state.companyId = null;
    state.demoAutorizada = false;
    state.edgeDisponivel = false;
    state.demoAtivadaNesteAcesso = false;
    state.syncProgresso = null;
    state.obraId = '';
    state.obraData = null;
    const root = el('omieContent');
    if (root) root.innerHTML = '';
  }

  function limparOmieView() {
    fecharRevisaoFiscal();
    abortarTodasOperacoes('view_clear');
    state.tab = null;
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
