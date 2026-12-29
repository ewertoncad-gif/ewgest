// EWGEST — Núcleo da integração direta e bidirecional com a API oficial do OMIE.
// Referência oficial: https://developer.omie.com.br/service-list/ e https://api.omie.com.br/
// Reaproveita normalização, validação fiscal e mapeamentos de assets/omie-xlsx.mjs.
// Trava permanente de segurança: NENHUMA operação de faturamento, lançamento financeiro ou emissão NF-e/NFS-e.

import {
  analisarProntidaoObra,
  arredondar2,
  documentoValido,
  formatarDataBR,
  identificarClienteObra,
  identificarProjetoObra,
  montarLinhasOmie,
  montarMateriaisNecessariosObra,
  normalizarDocumento,
  normalizarTexto,
} from './omie-xlsx.mjs?v=20261228b';

export const OMIE_API_BASE = 'https://app.omie.com.br/api/v1';

export const OMIE_ENDPOINTS = {
  empresas: '/geral/empresas/',
  clientes: '/geral/clientes/',
  produtos: '/geral/produtos/',
  projetos: '/geral/projetos/',
  categorias: '/geral/categorias/',
  contas_correntes: '/geral/contacorrente/',
  pedidos_venda: '/produtos/pedido/',
  pedidos_compra: '/produtos/pedidocompra/',
  ordens_servico: '/servicos/os/',
  servicos: '/servicos/servico/',
};

// Lista explícita de métodos fiscais/financeiros BLOQUEADOS nesta etapa (segurança contra emissão/lançamento acidental).
export const OMIE_METODOS_BLOQUEADOS = new Set([
  'FaturarOS',
  'FaturarOSLote',
  'FaturarPedidoVenda',
  'FaturarRemessa',
  'IncluirContaReceber',
  'AlterarContaReceber',
  'LancarRecebimento',
  'IncluirContaPagar',
  'AlterarContaPagar',
  'LancarPagamento',
  'ExcluirCliente',
  'ExcluirProduto',
  'ExcluirProjeto',
  'ExcluirOS',
  'ExcluirPedido',
  'ExcluirPedCompra',
]);

export function exigirMetodoPermitido(call) {
  const nome = String(call || '').trim();
  if (!nome) throw Error('Método OMIE ausente.');
  if (OMIE_METODOS_BLOQUEADOS.has(nome) || /^(Faturar|Excluir|Lancar|Cancelar)/i.test(nome)) {
    throw Error(`Operação bloqueada por política de segurança do EWGEST: ${nome}. Nenhum lançamento financeiro ou emissão fiscal é executado automaticamente.`);
  }
  return nome;
}

export function mascararChave(valor) {
  const s = String(valor || '').trim();
  if (!s) return '';
  if (s.length <= 6) return '••••••';
  return `${s.slice(0, 4)}••••${s.slice(-3)}`;
}

export function codigoIntegracao(entidade, idOuChave) {
  const prefixos = {
    cliente: 'EWGEST-CLI',
    fornecedor: 'EWGEST-FORN',
    produto: 'EWGEST-PROD',
    projeto: 'EWGEST-OBRA',
    pedido_venda: 'EWGEST-PV',
    pedido_compra: 'EWGEST-PC',
    ordem_servico: 'EWGEST-OS',
  };
  const pref = prefixos[entidade] || 'EWGEST';
  const limpo = String(idOuChave || '')
    .trim()
    .replace(/[^a-zA-Z0-9._-]+/g, '-')
    .replace(/^-+|-+$/g, '');
  return `${pref}-${limpo}`.slice(0, 60);
}

export function buildOmieEnvelope(call, param, auth = {}) {
  const metodo = exigirMetodoPermitido(call);
  const body = { call: metodo, param: [param || {}] };
  const headers = { 'Content-Type': 'application/json', Accept: 'application/json' };
  if (auth.auth_tipo === 'bearer_token' && auth.bearer_token) {
    headers.Authorization = `Bearer ${auth.bearer_token}`;
  } else if (auth.app_key && auth.app_secret) {
    body.app_key = auth.app_key;
    body.app_secret = auth.app_secret;
  }
  return { headers, body };
}

function separarTelefone(telefone) {
  const d = normalizarDocumento(telefone);
  if (d.length >= 10) return { ddd: d.slice(0, 2), numero: d.slice(2, 11) };
  return { ddd: '', numero: d.slice(0, 15) };
}

function sanitizarNomeClienteOmie(nome) {
  let limpo = String(nome || '').trim().replace(/\s+/g, ' ');
  // Regra oficial da API OMIE: clientes cujo primeiro nome seja literalmente "Cliente" não podem ser faturados.
  if (/^cliente\b/i.test(limpo)) limpo = limpo.replace(/^cliente\b[\s:-]*/i, '').trim() || 'Obra ' + limpo;
  return limpo.slice(0, 60);
}

export function buildPayloadClienteOmie(obra, obraDados = {}, opcoes = {}) {
  const doc = normalizarDocumento(obraDados.cliente_cnpj_cpf);
  if (!documentoValido(doc)) {
    throw Error('Informe um CNPJ ou CPF válido para o cliente da obra antes de cadastrar no OMIE.');
  }
  const razao = sanitizarNomeClienteOmie(obraDados.cliente_razao_social || obra?.cliente || '');
  if (razao.length < 2) {
    throw Error('Informe a Razão Social do cliente da obra antes de cadastrar no OMIE.');
  }
  const fantasia = sanitizarNomeClienteOmie(obraDados.cliente_nome_fantasia || razao);
  const tel = separarTelefone(obraDados.cliente_telefone);
  const codInt = opcoes.codigo_cliente_integracao || codigoIntegracao('cliente', obra?.id || doc);

  const payload = {
    codigo_cliente_integracao: codInt,
    cnpj_cpf: doc,
    razao_social: razao,
    nome_fantasia: fantasia,
    codigo_pais: '1058',
    tags: [{ tag: 'Cliente' }],
    observacao: `Sincronizado do EWGEST · Obra ${obra?.codigo ? obra.codigo + ' - ' : ''}${obra?.nome || ''}`.trim().slice(0, 200),
  };

  if (obraDados.cliente_ie) payload.inscricao_estadual = String(obraDados.cliente_ie).trim().slice(0, 20);
  if (obraDados.cliente_email) payload.email = String(obraDados.cliente_email).trim().slice(0, 200);
  if (tel.ddd) payload.telefone1_ddd = tel.ddd;
  if (tel.numero) payload.telefone1_numero = tel.numero;
  if (obraDados.cliente_endereco) payload.endereco = String(obraDados.cliente_endereco).trim().slice(0, 60);
  if (obraDados.cliente_numero) payload.endereco_numero = String(obraDados.cliente_numero).trim().slice(0, 20);
  if (obraDados.cliente_bairro) payload.bairro = String(obraDados.cliente_bairro).trim().slice(0, 60);
  if (obraDados.cliente_cidade) {
    const uf = String(obraDados.cliente_uf || '').trim().toUpperCase().slice(0, 2);
    payload.cidade = uf ? `${String(obraDados.cliente_cidade).trim().slice(0, 34)} (${uf})` : String(obraDados.cliente_cidade).trim().slice(0, 40);
  }
  if (obraDados.cliente_uf) payload.estado = String(obraDados.cliente_uf).trim().toUpperCase().slice(0, 2);
  const cep = normalizarDocumento(obraDados.cliente_cep);
  if (cep.length >= 7) payload.cep = cep.slice(0, 8);

  return { endpoint: OMIE_ENDPOINTS.clientes, call: 'UpsertClienteCpfCnpj', param: payload };
}

export function buildPayloadProjetoOmie(obra, obraDados = {}, vinculoExistente = null) {
  if (!obra?.id || !String(obra?.nome || '').trim()) {
    throw Error('Selecione uma obra válida para cadastrar como Projeto no OMIE.');
  }
  const codInt = vinculoExistente?.codigo_integracao || codigoIntegracao('projeto', obra.id);
  const nomeBase = String(obraDados.omie_projeto_nome || `${obra.codigo ? obra.codigo + ' - ' : ''}${obra.nome}`).trim();
  const nome = nomeBase.slice(0, 50);
  const param = {
    codInt,
    nome,
    inativo: 'N',
  };
  if (vinculoExistente?.omie_id) {
    param.codigo = Number(vinculoExistente.omie_id);
    return { endpoint: OMIE_ENDPOINTS.projetos, call: 'AlterarProjeto', param };
  }
  return { endpoint: OMIE_ENDPOINTS.projetos, call: 'IncluirProjeto', param };
}

export function buildPayloadPesquisarPedCompra(filtros = {}) {
  const param = {
    nPagina: Number(filtros.pagina || 1),
    nRegsPorPagina: Math.min(100, Math.max(1, Number(filtros.registros_por_pagina || 50))),
    lApenasImportadoApi: false,
  };
  if (filtros.data_inicial) param.dDataInicial = formatarDataBR(filtros.data_inicial);
  if (filtros.data_final) param.dDataFinal = formatarDataBR(filtros.data_final);
  if (filtros.cCodIntPed) param.cCodIntPed = String(filtros.cCodIntPed).trim();
  return { endpoint: OMIE_ENDPOINTS.pedidos_compra, call: 'PesquisarPedCompra', param };
}

export function normalizarPedidoCompraOmie(raw, mapaProjetosPorOmieId = new Map(), mapaFornecedores = new Map()) {
  const cab = raw?.cabecalho_consulta || raw?.cabecalho || raw || {};
  const itensRaw = Array.isArray(raw?.produtos_consulta)
    ? raw.produtos_consulta
    : Array.isArray(raw?.produtos)
      ? raw.produtos
      : [];
  const nCodPed = Number(cab.nCodPed || cab.codigo_pedido || 0);
  const nCodProj = Number(cab.nCodProj || raw?.informacoes_adicionais?.nCodProj || 0) || null;
  const nCodFor = Number(cab.nCodFor || cab.codigo_fornecedor || 0) || null;
  const forn = nCodFor ? mapaFornecedores.get(nCodFor) : null;

  const itens = itensRaw.map(it => {
    const qtd = Number(it.nQtde || it.quantidade || 0);
    const unit = arredondar2(it.nValUnit || it.valor_unitario || 0);
    const total = arredondar2(it.nValTot || it.valor_total || (qtd * unit));
    return {
      codigo_produto: String(it.cProduto || it.codigo_produto || ''),
      descricao: String(it.cDescricao || it.descricao || ''),
      unidade: String(it.cUnidade || it.unidade || 'UN'),
      quantidade: qtd,
      valor_unitario: unit,
      valor_total: total,
    };
  });

  const valorTotal = arredondar2(
    cab.nValorTotal || cab.valor_total || itens.reduce((s, it) => s + Number(it.valor_total || 0), 0)
  );

  return {
    omie_n_cod_ped: nCodPed,
    omie_c_cod_int_ped: String(cab.cCodIntPed || ''),
    numero_pedido: String(cab.cNumero || cab.cNumPedido || nCodPed || ''),
    omie_n_cod_for: nCodFor,
    fornecedor_nome: String(cab.cNomeFornecedor || forn?.razao_social || forn?.nome_fantasia || `Fornecedor #${nCodFor || '-'}`),
    fornecedor_cnpj: normalizarDocumento(cab.cCnpjFornecedor || forn?.cnpj_cpf || ''),
    omie_n_cod_proj: nCodProj,
    obra_id: nCodProj ? (mapaProjetosPorOmieId.get(nCodProj) || null) : null,
    data_previsao: String(cab.dDtPrevisao || cab.dDtInc || ''),
    etapa: String(cab.cEtapa || cab.cSituacao || 'Aberto'),
    valor_total_centavos: Math.round(valorTotal * 100),
    itens,
  };
}

export function buildPayloadOrdemServicoOmie({ obra, obraDados = {}, configEmpresa = {}, clienteOmieId, projetoOmieId, osDados = {}, vinculoExistente = null }) {
  if (!obra?.id) throw Error('Selecione uma obra válida para enviar a Ordem de Serviço ao OMIE.');
  const nCodCli = Number(clienteOmieId || 0);
  if (!nCodCli) {
    throw Error('Cadastre ou sincronize primeiro o cliente da obra no OMIE para obter o código nCodCli antes de enviar a OS.');
  }
  const valor = arredondar2(osDados.valor_unitario ?? osDados.valor_total ?? 0);
  const qtd = Number(osDados.quantidade || 1);
  if (!(valor > 0) || !(qtd > 0)) {
    throw Error('Informe quantidade e valor maiores que zero para a Ordem de Serviço.');
  }
  const descricao = String(osDados.descricao || `Serviço de instalação/esquadrias — Obra ${obra.codigo ? obra.codigo + ' - ' : ''}${obra.nome}`).trim();
  const ref = String(osDados.referencia || obra.codigo || obra.id.slice(0, 8)).trim();
  const cCodIntOS = vinculoExistente?.codigo_integracao || codigoIntegracao('ordem_servico', `${obra.id.slice(0, 8)}-${ref}`);
  const previsao = formatarDataBR(osDados.data_previsao || obra.prazo_previsto || new Date().toISOString().slice(0, 10));

  const cabecalho = {
    cCodIntOS,
    nCodCli,
    cEtapa: '10', // Etapa inicial de inclusão/rascunho; JAMAIS fatura ou emite NFS-e automaticamente.
    dDtPrevisao: previsao,
    nQtdeParc: Number(obraDados.omie_parcelas || configEmpresa.parcelas_padrao || 1),
  };

  const infoAdicionais = {
    cDadosAdicNF: `EWGEST · Obra ${obra.codigo ? obra.codigo + ' - ' : ''}${obra.nome} · Ref: ${ref}`.slice(0, 250),
  };
  if (osDados.codigo_categoria || configEmpresa.categoria_servico_padrao || configEmpresa.categoria_venda_padrao) {
    infoAdicionais.cCodCateg = String(osDados.codigo_categoria || configEmpresa.categoria_servico_padrao || configEmpresa.categoria_venda_padrao).trim();
  }
  if (Number(osDados.codigo_conta_corrente || 0) > 0) {
    infoAdicionais.nCodCC = Number(osDados.codigo_conta_corrente);
  }
  if (Number(projetoOmieId || 0) > 0) {
    infoAdicionais.nCodProj = Number(projetoOmieId);
  }

  const servico = {
    nQtde: qtd,
    nValUnit: valor,
    cDescServ: descricao.slice(0, 1000),
    cTribServ: '01',
  };
  if (Number(osDados.codigo_servico_omie || 0) > 0) {
    servico.nCodServico = Number(osDados.codigo_servico_omie);
  }
  if (osDados.codigo_lc116) {
    servico.cCodServLC116 = String(osDados.codigo_lc116).trim();
  }

  const param = {
    Cabecalho: cabecalho,
    InformacoesAdicionais: infoAdicionais,
    ServicosPrestados: [servico],
    Observacoes: {
      cObsOS: String(osDados.observacoes || `Enviado do EWGEST em modo seguro (sem faturamento automático).`).slice(0, 500),
    },
  };

  if (vinculoExistente?.omie_id) {
    param.Cabecalho.nCodOS = Number(vinculoExistente.omie_id);
    return { endpoint: OMIE_ENDPOINTS.ordens_servico, call: 'AlterarOS', param };
  }
  return { endpoint: OMIE_ENDPOINTS.ordens_servico, call: 'IncluirOS', param };
}

export function reconciliarClientesFornecedores({ omieClientes = [], obra = {}, obraDados = {}, fornecedores = [], fornecedoresDados = [], vinculosAtuais = [] }) {
  const byDoc = new Map();
  const byNome = new Map();
  const byCodInt = new Map();

  for (const c of omieClientes) {
    const doc = normalizarDocumento(c.cnpj_cpf);
    if (doc) byDoc.set(doc, c);
    if (c.codigo_cliente_integracao) byCodInt.set(String(c.codigo_cliente_integracao), c);
    const n1 = normalizarTexto(c.razao_social);
    const n2 = normalizarTexto(c.nome_fantasia);
    if (n1) byNome.set(n1, c);
    if (n2 && !byNome.has(n2)) byNome.set(n2, c);
  }

  const vinculados = [];
  const pendentesCadastroOmie = [];
  let duplicadosIgnorados = 0;

  // 1. Cliente da obra
  const docObra = normalizarDocumento(obraDados.cliente_cnpj_cpf);
  const codIntObra = codigoIntegracao('cliente', obra.id || docObra);
  const matchObra = (docObra && byDoc.get(docObra))
    || byCodInt.get(codIntObra)
    || byNome.get(normalizarTexto(obraDados.cliente_razao_social || obra.cliente));

  if (matchObra) {
    const jaExiste = vinculosAtuais.some(v => v.entidade === 'cliente' && Number(v.omie_id) === Number(matchObra.codigo_cliente_omie));
    if (jaExiste) duplicadosIgnorados++;
    vinculados.push({
      entidade: 'cliente',
      ewgest_id: String(obra.id || ''),
      codigo_integracao: matchObra.codigo_cliente_integracao || codIntObra,
      omie_id: Number(matchObra.codigo_cliente_omie),
      documento_chave: normalizarDocumento(matchObra.cnpj_cpf),
      nome_referencia: matchObra.razao_social || matchObra.nome_fantasia || obra.cliente || '',
      ja_vinculado: jaExiste,
    });
  } else if (obra.id) {
    pendentesCadastroOmie.push({
      entidade: 'cliente',
      ewgest_id: obra.id,
      nome: obraDados.cliente_razao_social || obra.cliente || obra.nome,
      documento: docObra,
    });
  }

  // 2. Fornecedores do EWGEST
  for (const f of fornecedores) {
    const fd = fornecedoresDados.find(x => x.fornecedor_id === f.id) || {};
    const docF = normalizarDocumento(fd.cnpj_cpf);
    const codIntF = codigoIntegracao('fornecedor', f.id);
    const matchF = (docF && byDoc.get(docF))
      || byCodInt.get(codIntF)
      || byNome.get(normalizarTexto(fd.razao_social || f.nome));

    if (matchF) {
      const jaExiste = vinculosAtuais.some(v => v.entidade === 'fornecedor' && Number(v.omie_id) === Number(matchF.codigo_cliente_omie));
      if (jaExiste) duplicadosIgnorados++;
      vinculados.push({
        entidade: 'fornecedor',
        ewgest_id: String(f.id),
        codigo_integracao: matchF.codigo_cliente_integracao || codIntF,
        omie_id: Number(matchF.codigo_cliente_omie),
        documento_chave: normalizarDocumento(matchF.cnpj_cpf),
        nome_referencia: matchF.razao_social || matchF.nome_fantasia || f.nome,
        ja_vinculado: jaExiste,
      });
    } else {
      pendentesCadastroOmie.push({
        entidade: 'fornecedor',
        ewgest_id: f.id,
        nome: fd.razao_social || f.nome,
        documento: docF,
      });
    }
  }

  return {
    totalOmieLidos: omieClientes.length,
    vinculados,
    pendentesCadastroOmie,
    duplicadosIgnorados,
  };
}

export function traduzirErroOmie(errOrBody) {
  const code = String(errOrBody?.faultcode || errOrBody?.code || '');
  const msg = String(errOrBody?.faultstring || errOrBody?.message || errOrBody?.error || errOrBody || '').trim();
  const full = `${code} ${msg}`;
  if (/Client-101|APP_KEY|APP_SECRET|autentica/i.test(full)) {
    return 'Credenciais OMIE inválidas ou revogadas. Revise App Key / App Secret ou Token no painel de configuração segura.';
  }
  if (/425|406|bloqueio tempor[aá]rio|repetid[ao]s?\s+demais/i.test(full)) {
    return 'O OMIE aplicou um bloqueio temporário por excesso de chamadas em sequência. Os produtos já confirmados foram preservados; aguarde alguns instantes e clique em "Enviar pendências".';
  }
  if (/Client-8020|429|limite|consumo|simult/i.test(full)) {
    return 'Limite de requisições da API OMIE atingido temporariamente (rate limit). Aguarde 60 segundos antes de tentar novamente.';
  }
  if (/503|ocupado|indispon[ií]vel/i.test(full)) {
    return 'O OMIE está temporariamente ocupado. Os itens já confirmados foram preservados; aguarde alguns instantes e retome o envio.';
  }
  if (/n[aã]o existem registros/i.test(full)) {
    return 'Nenhum registro encontrado no OMIE para os filtros consultados.';
  }
  if (/Client-5113|duplicad|j[aá]\s+cadastrad/i.test(full)) {
    return 'Registro já existente no OMIE (controle de duplicidade acionado). Sincronize o vínculo antes de reenviar.';
  }
  if (/Client-4067|CNPJ|CPF|d[ií]gito/i.test(full)) {
    return `Validação fiscal do OMIE rejeitou o documento (CNPJ/CPF): ${msg}`;
  }
  if (/timeout|AbortError|TimeoutError|ETIMEDOUT/i.test(full)) {
    return 'Tempo limite excedido ao comunicar com a API do OMIE. Nenhuma alteração local foi aplicada — clique em Tentar novamente.';
  }
  if (/Failed to fetch|NetworkError|Load failed/i.test(full)) {
    return 'Falha de conexão com o servidor. Verifique sua internet e clique em Tentar novamente.';
  }
  return msg || 'Erro desconhecido na comunicação com o OMIE.';
}

// Motor simulado determinístico para demonstração segura à diretoria da GVG e testes automatizados
// (sem chamadas externas, sem gravação em produção, sem emissão fiscal).
export function executarSimulacaoOmie(acao, ctx, estado = {}) {
  const nowIso = new Date().toISOString();
  const next = {
    conexao: {
      configurada: true,
      modo_operacao: 'simulado',
      auth_tipo: estado.conexao?.auth_tipo || 'app_key_secret',
      app_key_mascarada: estado.conexao?.app_key_mascarada || 'SIMU••••GVG',
      ativo: true,
      permitir_escrita_omie: false,
      bloquear_faturamento_fiscal: true,
      omie_empresa_nome: estado.conexao?.omie_empresa_nome || 'GVG ESQUADRIAS LTDA (Ambiente Simulado OMIE)',
      omie_empresa_cnpj: estado.conexao?.omie_empresa_cnpj || '11.222.333/0001-81',
      ...(estado.conexao || {}),
    },
    vinculos: Array.isArray(estado.vinculos) ? [...estado.vinculos] : [],
    pedidos_venda: Array.isArray(estado.pedidos_venda) ? [...estado.pedidos_venda] : [],
    pedidos_compra: Array.isArray(estado.pedidos_compra) ? [...estado.pedidos_compra] : [],
    ordens_servico: Array.isArray(estado.ordens_servico) ? [...estado.ordens_servico] : [],
    historico: Array.isArray(estado.historico) ? [...estado.historico] : [],
  };

  const upsertVinculo = v => {
    const idx = next.vinculos.findIndex(x => x.entidade === v.entidade && x.codigo_integracao === v.codigo_integracao);
    if (idx >= 0) {
      next.vinculos[idx] = { ...next.vinculos[idx], ...v, ultima_sync_em: nowIso };
      return false;
    }
    next.vinculos.unshift({ ...v, status: 'sincronizado', ultimo_erro: '', ultima_sync_em: nowIso });
    return true;
  };

  const addHist = (h) => {
    next.conexao.ultima_sincronizacao_em = nowIso;
    next.historico.unshift({
      id: `sim-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
      obra_id: ctx?.obra?.id || null,
      modo_operacao: 'simulado',
      latencia_ms: 48,
      executado_em: nowIso,
      ...h,
    });
    next.historico = next.historico.slice(0, 30);
  };

  const obra = ctx?.obra || {};
  const obraDados = ctx?.obraDados || {};
  const fornecedores = ctx?.fornecedores || [];
  const fornecedoresDados = ctx?.fornecedoresDados || [];

  if (acao === 'testar_conexao') {
    next.conexao.ultimo_teste_em = nowIso;
    next.conexao.ultimo_teste_ok = true;
    next.conexao.ultimo_teste_latencia_ms = 42;
    next.conexao.ultimo_teste_mensagem = `Conexão simulada validada via ListarEmpresas — ${next.conexao.omie_empresa_nome}`;
    addHist({ acao, direcao: 'diagnostico', status: 'sucesso', total_processados: 1, total_criados: 0, total_atualizados: 0, total_duplicados_ignorados: 0, total_erros: 0, mensagem: next.conexao.ultimo_teste_mensagem });
    return { ok: true, mensagem: next.conexao.ultimo_teste_mensagem, estado: next };
  }

  if (acao === 'sincronizar_clientes_fornecedores') {
    const omieMock = [
      {
        codigo_cliente_omie: 7001001,
        codigo_cliente_integracao: codigoIntegracao('cliente', obra.id || 'obra'),
        cnpj_cpf: normalizarDocumento(obraDados.cliente_cnpj_cpf) || '12345678000199',
        razao_social: obraDados.cliente_razao_social || obra.cliente || 'Cliente Obra GVG',
        nome_fantasia: obraDados.cliente_nome_fantasia || obra.cliente || 'Cliente Obra',
      },
      ...fornecedores.slice(0, 5).map((f, i) => {
        const fd = fornecedoresDados.find(x => x.fornecedor_id === f.id) || {};
        return {
          codigo_cliente_omie: 7002001 + i,
          codigo_cliente_integracao: codigoIntegracao('fornecedor', f.id),
          cnpj_cpf: normalizarDocumento(fd.cnpj_cpf) || `987654320001${String(10 + i)}`,
          razao_social: fd.razao_social || f.nome,
          nome_fantasia: f.nome,
        };
      }),
    ];
    const rec = reconciliarClientesFornecedores({
      omieClientes: omieMock,
      obra,
      obraDados,
      fornecedores,
      fornecedoresDados,
      vinculosAtuais: next.vinculos,
    });
    let criados = 0, atualizados = 0;
    for (const v of rec.vinculados) {
      if (upsertVinculo(v)) criados++;
      else atualizados++;
    }
    const msg = `Sincronização bidirecional (ListarClientes): ${rec.vinculados.length} vínculo(s) conciliado(s), ${criados} novo(s), ${rec.duplicadosIgnorados} já vinculados sem duplicidade.`;
    addHist({ acao, direcao: 'bidirecional', status: 'sucesso', total_processados: rec.totalOmieLidos, total_criados: criados, total_atualizados: atualizados, total_duplicados_ignorados: rec.duplicadosIgnorados, total_erros: 0, mensagem: msg });
    return { ok: true, mensagem: msg, resultado: rec, estado: next };
  }

  if (acao === 'cadastrar_cliente_obra') {
    const req = buildPayloadClienteOmie(obra, obraDados);
    const ja = next.vinculos.find(v => v.entidade === 'cliente' && v.codigo_integracao === req.param.codigo_cliente_integracao);
    const omieId = ja?.omie_id || 7001001;
    const novo = upsertVinculo({
      entidade: 'cliente',
      ewgest_id: String(obra.id),
      codigo_integracao: req.param.codigo_cliente_integracao,
      omie_id: omieId,
      documento_chave: req.param.cnpj_cpf,
      nome_referencia: req.param.razao_social,
    });
    const msg = novo
      ? `Cliente "${req.param.razao_social}" cadastrado no OMIE via UpsertClienteCpfCnpj (ID OMIE ${omieId}).`
      : `Cliente "${req.param.razao_social}" atualizado no OMIE sem duplicidade (ID OMIE ${omieId}).`;
    addHist({ acao, direcao: 'ewgest_para_omie', status: 'sucesso', total_processados: 1, total_criados: novo ? 1 : 0, total_atualizados: novo ? 0 : 1, total_duplicados_ignorados: novo ? 0 : 1, total_erros: 0, mensagem: msg, detalhes: { endpoint: req.endpoint, call: req.call } });
    return { ok: true, mensagem: msg, payload: req, omie_id: omieId, estado: next };
  }

  if (acao === 'cadastrar_obra_projeto') {
    const ja = next.vinculos.find(v => v.entidade === 'projeto' && v.ewgest_id === String(obra.id));
    const req = buildPayloadProjetoOmie(obra, obraDados, ja || null);
    const omieId = ja?.omie_id || 8801001;
    const novo = upsertVinculo({
      entidade: 'projeto',
      ewgest_id: String(obra.id),
      codigo_integracao: req.param.codInt,
      omie_id: omieId,
      documento_chave: obra.codigo || '',
      nome_referencia: req.param.nome,
    });
    const msg = novo
      ? `Obra cadastrada como Projeto "${req.param.nome}" no OMIE via IncluirProjeto (ID OMIE ${omieId}).`
      : `Projeto "${req.param.nome}" atualizado no OMIE via AlterarProjeto sem duplicidade (ID OMIE ${omieId}).`;
    addHist({ acao, direcao: 'ewgest_para_omie', status: 'sucesso', total_processados: 1, total_criados: novo ? 1 : 0, total_atualizados: novo ? 0 : 1, total_duplicados_ignorados: novo ? 0 : 1, total_erros: 0, mensagem: msg, detalhes: { endpoint: req.endpoint, call: req.call } });
    return { ok: true, mensagem: msg, payload: req, omie_id: omieId, estado: next };
  }

  if (acao === 'importar_pedidos_compra') {
    const projVinc = next.vinculos.find(v => v.entidade === 'projeto' && v.ewgest_id === String(obra.id));
    const projId = projVinc?.omie_id || 8801001;
    const forn0 = fornecedores[0]?.nome || 'PerfilSul Alumínio';
    const rawPeds = [
      {
        cabecalho_consulta: {
          nCodPed: 9100501,
          cCodIntPed: `OMIE-PC-${obra.codigo || 'OBRA'}-1`,
          cNumero: 'PC-2026-0041',
          nCodFor: 7002001,
          cNomeFornecedor: forn0,
          cCnpjFornecedor: '98765432000110',
          nCodProj: projId,
          dDtPrevisao: '28/12/2026',
          cEtapa: 'Aguardando Entrega',
        },
        produtos_consulta: [
          { cProduto: 'AL-SUP-01', cDescricao: 'Perfil Alumínio Linha Suprema 6000mm', cUnidade: 'BR', nQtde: 24, nValUnit: 145.5 },
          { cProduto: 'VID-TMP-8', cDescricao: 'Vidro Temperado Incolor 8mm', cUnidade: 'M2', nQtde: 18.5, nValUnit: 210.0 },
        ],
      },
    ];
    const mapProj = new Map([[projId, obra.id]]);
    let criados = 0, duplicados = 0;
    for (const raw of rawPeds) {
      const pc = normalizarPedidoCompraOmie(raw, mapProj);
      const ja = next.pedidos_compra.some(x => Number(x.omie_n_cod_ped) === pc.omie_n_cod_ped);
      if (ja) {
        duplicados++;
      } else {
        criados++;
        next.pedidos_compra.unshift({ ...pc, id: `pc-${pc.omie_n_cod_ped}`, situacao: 'vinculado_obra', importado_em: nowIso });
        upsertVinculo({
          entidade: 'pedido_compra',
          ewgest_id: String(obra.id),
          codigo_integracao: pc.omie_c_cod_int_ped || `OMIE-PC-${pc.omie_n_cod_ped}`,
          omie_id: pc.omie_n_cod_ped,
          documento_chave: pc.numero_pedido,
          nome_referencia: `${pc.numero_pedido} · ${pc.fornecedor_nome}`,
        });
      }
    }
    const msg = `Consulta PesquisarPedCompra concluída para a obra: ${criados} pedido(s) importado(s) no espelho seguro, ${duplicados} duplicado(s) ignorado(s) (sem impacto em estoque físico ou despesas).`;
    addHist({ acao, direcao: 'omie_para_ewgest', status: 'sucesso', total_processados: rawPeds.length, total_criados: criados, total_atualizados: 0, total_duplicados_ignorados: duplicados, total_erros: 0, mensagem: msg });
    return { ok: true, mensagem: msg, estado: next };
  }

  if (acao === 'enviar_ordem_servico') {
    const cliVinc = next.vinculos.find(v => v.entidade === 'cliente' && v.ewgest_id === String(obra.id));
    const projVinc = next.vinculos.find(v => v.entidade === 'projeto' && v.ewgest_id === String(obra.id));
    const ref = ctx?.osDados?.referencia || `OS-${obra.codigo || 'OBRA'}-01`;
    const codIntOs = codigoIntegracao('ordem_servico', `${obra.id.slice(0, 8)}-${ref}`);
    const ja = next.vinculos.find(v => v.entidade === 'ordem_servico' && v.codigo_integracao === codIntOs);
    const req = buildPayloadOrdemServicoOmie({
      obra,
      obraDados,
      configEmpresa: ctx?.configEmpresa || {},
      clienteOmieId: cliVinc?.omie_id,
      projetoOmieId: projVinc?.omie_id,
      osDados: { ...(ctx?.osDados || {}), referencia: ref },
      vinculoExistente: ja || null,
    });
    const omieOsId = ja?.omie_id || 9903001;
    const numOs = `OS-${String(omieOsId).slice(-5)}`;
    const novo = upsertVinculo({
      entidade: 'ordem_servico',
      ewgest_id: String(obra.id),
      codigo_integracao: codIntOs,
      omie_id: omieOsId,
      documento_chave: numOs,
      nome_referencia: `${numOs} · ${obra.nome}`,
    });
    const valCent = Math.round(Number(req.param.ServicosPrestados[0].nQtde) * Number(req.param.ServicosPrestados[0].nValUnit) * 100);
    const osRecord = {
      id: `os-${omieOsId}`,
      obra_id: obra.id,
      c_cod_int_os: codIntOs,
      omie_n_cod_os: omieOsId,
      omie_c_num_os: numOs,
      etapa: '10',
      valor_total_centavos: valCent,
      descricao_servico: req.param.ServicosPrestados[0].cDescServ,
      faturamento_bloqueado: true,
      status: 'simulada',
      mensagem_retorno: 'OS registrada em etapa inicial (10) — faturamento/NFS-e bloqueado.',
      enviado_em: nowIso,
    };
    const idx = next.ordens_servico.findIndex(x => x.c_cod_int_os === codIntOs);
    if (idx >= 0) next.ordens_servico[idx] = osRecord;
    else next.ordens_servico.unshift(osRecord);

    const msg = novo
      ? `Ordem de Serviço ${numOs} preparada/enviada via IncluirOS em etapa inicial (10), sem faturar nem emitir NFS-e.`
      : `Ordem de Serviço ${numOs} atualizada via AlterarOS sem duplicidade (faturamento/NFS-e bloqueado).`;
    addHist({ acao, direcao: 'ewgest_para_omie', status: 'sucesso', total_processados: 1, total_criados: novo ? 1 : 0, total_atualizados: novo ? 0 : 1, total_duplicados_ignorados: novo ? 0 : 1, total_erros: 0, mensagem: msg, detalhes: { endpoint: req.endpoint, call: req.call, cCodIntOS: codIntOs } });
    return { ok: true, mensagem: msg, payload: req, omie_id: omieOsId, estado: next };
  }

  const simId = (chave, base) => {
    let h = 0;
    for (const ch of String(chave || '')) h = ((h * 31) + ch.charCodeAt(0)) % 90000;
    return base + h;
  };

  if (acao === 'cadastrar_produtos_obra') {
    const lote = prepararLoteProdutosObraOmie(ctx, next.vinculos);
    let criados = 0;
    let atualizados = 0;
    const enviados = [];
    for (const entry of lote.prontos) {
      const codIntProd = entry.payload.param.codigo_produto_integracao;
      const vinc = next.vinculos.find(v => v.entidade === 'produto' && v.codigo_integracao === codIntProd);
      const novo = !vinc?.omie_id;
      const omieProdId = vinc?.omie_id || simId(`PROD:${codIntProd}`, 600000);
      if (novo) criados++; else atualizados++;
      upsertVinculo({
        entidade: 'produto',
        ewgest_id: entry.item.codigo,
        codigo_integracao: codIntProd,
        omie_id: omieProdId,
        nome_referencia: entry.item.descricao,
        status: 'sincronizado',
        ultima_sync_em: nowIso,
      });
      enviados.push({ codigo: entry.item.codigo, grupo: entry.item.grupo, omie_id: omieProdId, call: entry.payload.call, ncm: entry.payload.param.ncm });
    }
    const msg = `Produtos sincronizados no OMIE: ${criados} criado(s), ${atualizados} atualizado(s)${lote.pendentesNcm.length ? ` · ${lote.pendentesNcm.length} item(ns) retido(s) sem NCM confirmado` : ''}.`;
    addHist({ acao, direcao: 'ewgest_para_omie', status: 'sucesso', total_processados: lote.prontos.length, total_criados: criados, total_atualizados: atualizados, total_duplicados_ignorados: atualizados, total_erros: 0, mensagem: msg, detalhes: { endpoint: OMIE_ENDPOINTS.produtos, retidos_sem_ncm: lote.pendentesNcm.length } });
    return { ok: true, mensagem: msg, enviados, pendentesNcm: lote.pendentesNcm, estado: next };
  }

  if (acao === 'enviar_pedido_venda') {
    const vincCli = next.vinculos.find(v => v.entidade === 'cliente' && v.ewgest_id === obra.id);
    const vincProj = next.vinculos.find(v => v.entidade === 'projeto' && v.ewgest_id === obra.id);
    const codIntPv = codigoIntegracao('pedido_venda', `${obra.codigo || obra.id || 'OBRA'}-FAB`);
    const vincPv = next.vinculos.find(v => v.entidade === 'pedido_venda' && v.codigo_integracao === codIntPv);
    const req = buildPayloadPedidoVendaOmie(ctx, vincCli, vincProj, vincPv);
    const novo = !vincPv?.omie_id;
    const omiePvId = vincPv?.omie_id || simId(`PV:${codIntPv}`, 700000);
    const numPv = `PV-${String(omiePvId).slice(-5)}`;
    upsertVinculo({
      entidade: 'pedido_venda',
      ewgest_id: obra.id || codIntPv,
      codigo_integracao: codIntPv,
      omie_id: omiePvId,
      documento_chave: numPv,
      nome_referencia: `${numPv} · Fabricação (${req.param.det.length} esquadria(s))`,
      status: 'sincronizado',
      ultima_sync_em: nowIso,
    });
    if (!Array.isArray(next.pedidos_venda)) next.pedidos_venda = [];
    const totalPv = arredondar2(req.param.det.reduce((acc, d) => acc + Number(d.produto.quantidade || 0) * Number(d.produto.valor_unitario || 0), 0));
    const pvRec = {
      codigo_pedido_integracao: codIntPv,
      omie_codigo_pedido: omiePvId,
      numero_pedido: numPv,
      etapa: '10',
      itens: req.param.det.length,
      valor_total: totalPv,
      faturamento_bloqueado: true,
      enviado_em: nowIso,
    };
    const pvIdx = next.pedidos_venda.findIndex(x => x.codigo_pedido_integracao === codIntPv);
    if (pvIdx >= 0) next.pedidos_venda[pvIdx] = pvRec;
    else next.pedidos_venda.unshift(pvRec);
    const msg = novo
      ? `Pedido de Venda ${numPv} (Fabricação) enviado via IncluirPedido em etapa inicial (10), ${req.param.det.length} esquadria(s), sem faturar NF-e.`
      : `Pedido de Venda ${numPv} (Fabricação) atualizado via AlterarPedido sem duplicidade (etapa 10, sem faturar NF-e).`;
    addHist({ acao, direcao: 'ewgest_para_omie', status: 'sucesso', total_processados: 1, total_criados: novo ? 1 : 0, total_atualizados: novo ? 0 : 1, total_duplicados_ignorados: novo ? 0 : 1, total_erros: 0, mensagem: msg, detalhes: { endpoint: req.endpoint, call: req.call, codigo_pedido_integracao: codIntPv } });
    return { ok: true, mensagem: msg, payload: req, omie_id: omiePvId, numero_pedido: numPv, estado: next };
  }

  if (acao === 'consultar_situacao_faturamentos') {
    const osList = (next.ordens_servico || []).map(o => ({
      tipo: 'Ordem de Serviço (Instalação)',
      codigo_integracao: o.c_cod_int_os,
      omie_id: o.omie_n_cod_os,
      numero: o.omie_c_num_os,
      etapa: o.etapa || '10',
      status: 'Em aberto (etapa inicial — sem NFS-e)',
      divergencia: null,
    }));
    const pvList = (next.pedidos_venda || []).map(p => ({
      tipo: 'Pedido de Venda (Fabricação)',
      codigo_integracao: p.codigo_pedido_integracao,
      omie_id: p.omie_codigo_pedido,
      numero: p.numero_pedido,
      etapa: p.etapa || '10',
      status: 'Em aberto (etapa inicial — sem NF-e)',
      divergencia: null,
    }));
    const pcList = (next.pedidos_compra || []).map(pc => ({
      tipo: 'Pedido de Compra',
      omie_id: pc.omie_n_cod_ped,
      numero: pc.numero_pedido,
      fornecedor: pc.fornecedor_nome,
      status: pc.status_omie || 'aberto',
      previsao_entrega: pc.data_previsao || '',
      valor_total: arredondar2((pc.valor_total_centavos || 0) / 100),
    }));
    const divergencias = [];
    const conf = resumirConferenciaObraOmie(ctx);
    if (conf.itensSemNcm > 0) {
      divergencias.push(`${conf.itensSemNcm} item(ns) técnicos sem NCM fiscal confirmado (não enviados ao catálogo OMIE).`);
    }
    const msg = `Retorno OMIE conciliado: ${pvList.length} Pedido(s) de Venda, ${osList.length} OS(s), ${pcList.length} Pedido(s) de Compra e ${divergencias.length} divergência(s).`;
    addHist({ acao, direcao: 'omie_para_ewgest', status: 'sucesso', total_processados: pvList.length + osList.length + pcList.length, total_criados: 0, total_atualizados: 0, total_duplicados_ignorados: 0, total_erros: 0, mensagem: msg });
    return { ok: true, mensagem: msg, pedidos_venda: pvList, ordens_servico: osList, pedidos_compra: pcList, divergencias, estado: next };
  }

  throw Error('Ação OMIE não suportada: ' + acao);
}

/**
 * Consolida a conferência unificada da obra (compartilhada entre Planilhas Excel e API Direta)
 * sem exigir redigitação de dados já cadastrados no EWGEST.
 */
export function resumirConferenciaObraOmie(ctx = {}) {
  const obra = ctx?.obra || {};
  const obraDados = ctx?.obraDados || {};
  const diag = analisarProntidaoObra(ctx);
  const materiais = montarMateriaisNecessariosObra(ctx);
  const precByEsq = new Map((ctx?.precificacaoItens || []).map(p => [p.esquadria_id, p]));
  let totalFab = 0;
  let totalInst = 0;
  for (const esq of (ctx?.esquadrias || [])) {
    if (Number(esq.quantidade || 0) <= 0) continue;
    const p = precByEsq.get(esq.id);
    if (p) {
      totalFab = arredondar2(totalFab + Number(p.fabricacao_centavos || 0) / 100);
      totalInst = arredondar2(totalInst + Number(p.instalacao_centavos || 0) / 100);
    }
  }
  const esquadrias = materiais.filter(m => m.grupo === 'Esquadria');
  const perfis = materiais.filter(m => m.grupo === 'Perfil de Alumínio');
  const acessorios = materiais.filter(m => m.grupo === 'Acessório');
  const itensComNcm = materiais.filter(m => m.ncm_confirmado);
  const itensSemNcm = materiais.filter(m => !m.ncm_confirmado);
  const linhasPv = montarLinhasOmie('pedido_venda', ctx);
  const linhasOs = montarLinhasOmie('ordem_servico', ctx);
  return {
    cliente: identificarClienteObra(obra, obraDados),
    projeto: identificarProjetoObra(obra, obraDados),
    esquadriasQtdTipos: esquadrias.length,
    esquadriasQtdPecas: esquadrias.reduce((acc, e) => acc + Number(e.quantidade || 0), 0),
    perfisQtdTipos: perfis.length,
    acessoriosQtdTipos: acessorios.length,
    totalFabricacao: totalFab,
    totalInstalacao: totalInst,
    totalContratado: arredondar2(totalFab + totalInst),
    itensComNcm: itensComNcm.length,
    itensSemNcm: itensSemNcm.length,
    itensNcmPreenchido: materiais.filter(m => m.ncm).length,
    itensNcmNaoRevisado: materiais.filter(m => m.ncm_sugerido).length,
    itensNcmAusente: materiais.filter(m => !m.ncm).length,
    pendenciasCriticas: diag.resumo.pendenciasCriticas,
    alertas: diag.resumo.alertas,
    registrosEnvioApi: {
      cliente: identificarClienteObra(obra, obraDados) ? 1 : 0,
      projeto: obra.id ? 1 : 0,
      produtosProntos: materiais.filter(m => m.ncm_confirmado || m.ncm_sugerido).length,
      produtosRetidosNcm: materiais.filter(m => !m.ncm_confirmado && !m.ncm_sugerido).length,
      itensPedidoVenda: linhasPv.length,
      itensOrdemServico: linhasOs.length,
    },
  };
}

/**
 * Separa esquadrias, perfis e acessórios da obra em:
 * - `prontos`: itens com NCM preenchido, revisado ou sugerido, para cadastro de produtos
 * - `pendentesNcm`: itens sem código NCM, retidos quando não há sugestão técnica
 */
export function prepararLoteProdutosObraOmie(ctx = {}, vinculos = []) {
  const materiais = montarMateriaisNecessariosObra(ctx);
  const prontos = [];
  const pendentesNcm = [];
  const vistos = new Set();
  for (const item of materiais) {
    const cod = String(item.codigo_omie || item.codigo || '').trim();
    if (!cod || vistos.has(cod)) continue;
    vistos.add(cod);
    if (!item.ncm_confirmado && !item.ncm_sugerido) {
      pendentesNcm.push({ codigo: cod, grupo: item.grupo, descricao: item.descricao, motivo: 'Sem NCM preenchido (8 dígitos)' });
      continue;
    }
    const codInt = codigoIntegracao('produto', cod);
    const vinc = (vinculos || []).find(v => v.entidade === 'produto' && v.codigo_integracao === codInt) || null;
    const payload = buildPayloadProdutoOmie(item, ctx?.configEmpresa || {}, vinc);
    prontos.push({ item, payload });
  }
  return { prontos, pendentesNcm };
}

/**
 * Monta o resultado apresentável de um envio de produtos ao OMIE:
 * - `enviados`: códigos incluídos/atualizados neste envio;
 * - `preservados`: códigos que já existiam no OMIE e foram mantidos sem duplicar;
 * - `retidos`: itens não enviados, com código, descrição e motivo (ex.: sem NCM confirmado),
 *   prontos para nova tentativa somente deles após a correção fiscal.
 */
export function montarResumoEnvioProdutos(lote = {}, resultados = [], vinculados = 0) {
  const enviados = [];
  const preservados = [];
  let confirmados = 0;
  for (const r of Array.isArray(resultados) ? resultados : []) {
    if (!r || typeof r !== 'object') continue;
    confirmados++;
    const codigo = String(r?.codigo || '').trim();
    if (!codigo) continue;
    (r?.call === 'Preservado' ? preservados : enviados).push(codigo);
  }
  const retidos = (Array.isArray(lote?.pendentesNcm) ? lote.pendentesNcm : []).map(p => ({
    codigo: String(p?.codigo || '').trim(),
    grupo: String(p?.grupo || ''),
    descricao: String(p?.descricao || ''),
    motivo: String(p?.motivo || 'Não enviado'),
  })).filter(p => p.codigo);
  const listar = lista => lista.length <= 20 ? lista.join(', ') : lista.slice(0, 20).join(', ') + ` e mais ${lista.length - 20}`;
  const linhas = [`Produtos confirmados pelo OMIE: ${confirmados} · vínculos fiscais: ${Number(vinculados) || 0}`];
  if (enviados.length) linhas.push(`Enviados/atualizados: ${listar(enviados)}`);
  if (preservados.length) linhas.push(`Já existentes, sem duplicar: ${listar(preservados)}`);
  if (retidos.length) {
    linhas.push(`Retidos (não enviados): ${retidos.length}`);
    for (const p of retidos) linhas.push(`- ${p.codigo} — ${p.motivo}`);
  }
  return { enviados, preservados, retidos, vinculados: Number(vinculados) || 0, linhas, mensagem: linhas.join('\n') };
}

/**
 * Monta payload oficial de Pedido de Venda (/produtos/pedido/) para Fabricação (NF-e / ICMS)
 * a partir da mesma base de esquadrias/precificação das planilhas, sempre em etapa inicial '10' (sem faturar).
 */
export function buildPayloadPedidoVendaOmie(ctx = {}, vinculoCliente = null, vinculoProjeto = null, vinculoPedidoExistente = null) {
  const obra = ctx?.obra || {};
  const obraDados = ctx?.obraDados || {};
  const configEmpresa = ctx?.configEmpresa || {};
  const linhasPv = montarLinhasOmie('pedido_venda', {...ctx, detalharQuantidadesApi:true}).flatMap(row => {
    if (row.pecasApi == null) return [row];
    const n=row.pecasApi, total=row.totalCentavosApi;
    if (!Number.isSafeInteger(n) || n<1 || !Number.isSafeInteger(total) || total<n) {
      throw Error('Confira quantidade e preço de fabricação de '+row.produto+' antes do envio.');
    }
    // Distribui os centavos restantes sem trocar a quantidade contratada por um lote.
    const base=Math.floor(total/n), resto=total%n;
    const linha=(quantidade,centavos)=>({...row,quantidade,preco_unitario:centavos/100});
    return resto ? [linha(n-resto,base),linha(resto,base+1)] : [linha(n,base)];
  });
  if (!linhasPv.length) {
    throw Error('Nenhuma esquadria ou faturamento de fabricação encontrado para gerar Pedido de Venda.');
  }
  const codIntPv = vinculoPedidoExistente?.codigo_integracao || codigoIntegracao('pedido_venda', `${obra.codigo || obra.id || 'OBRA'}-FAB`);
  const det = linhasPv.map((row, idx) => ({
    ide: {
      codigo_item_integracao: `${codIntPv}-IT${String(idx + 1).padStart(3, '0')}`.slice(0, 60),
    },
    produto: {
      codigo: String(row.produto || `ESQ-${idx + 1}`).slice(0, 60),
      descricao: String(row.descricaoApi || row.observacoes_item || row.observacoes || row.produto || 'Esquadria de alumínio').slice(0, 120),
      unidade: String(row.unidade || configEmpresa.unidade_padrao || 'UN').toUpperCase().slice(0, 6),
      quantidade: Number(row.quantidade || 1),
      valor_unitario: arredondar2(row.preco_unitario || 0),
    },
  }));
  const param = {
    cabecalho: {
      codigo_pedido_integracao: codIntPv,
      codigo_cliente: vinculoCliente?.omie_id ? Number(vinculoCliente.omie_id) : 0,
      data_previsao: linhasPv[0].previsao_faturamento || formatarDataBR(obra.prazo_previsto || new Date().toISOString().slice(0, 10)),
      etapa: '10', // Trava permanente: pedido em etapa inicial, SEM faturar NF-e
      quantidade_itens: det.length,
      codigo_parcela: '000',
    },
    det,
    informacoes_adicionais: {
      codigo_categoria: String(linhasPv[0].categoria || configEmpresa.categoria_venda_padrao || '').trim(),
      codProj: vinculoProjeto?.omie_id ? Number(vinculoProjeto.omie_id) : 0,
      dados_adicionais_nf: `Obra ${identificarProjetoObra(obra, obraDados)}`.slice(0, 200),
    },
  };
  if (vinculoPedidoExistente?.omie_id) {
    param.cabecalho.codigo_pedido = Number(vinculoPedidoExistente.omie_id);
    return { endpoint: OMIE_ENDPOINTS.pedidos_venda, call: 'AlterarPedido', param };
  }
  return { endpoint: OMIE_ENDPOINTS.pedidos_venda, call: 'IncluirPedido', param };
}

export function buildPayloadProdutoOmie(item = {}, configEmpresa = {}, vinculoExistente = null) {
  const codigo = String(item.codigo_omie || item.codigo || '').trim().slice(0, 60);
  const descricao = String(item.descricao || '').trim().slice(0, 120);
  if (!codigo || !descricao) {
    throw Error('Informe código e descrição válidos para cadastrar o produto no OMIE.');
  }
  const limparNcm8 = v => {
    const d = String(v || '').replace(/\D+/g, '');
    return /^\d{8}$/.test(d) ? d : '';
  };
  const isEsquadria = String(item.grupo || '').toLowerCase() === 'esquadria';
  const ncm = limparNcm8(item.ncm) || (isEsquadria ? limparNcm8(configEmpresa.ncm_esquadria_padrao) : '');
  if (!ncm) {
    throw Error(`NCM fiscal não confirmado para o produto ${codigo}. Cadastre um NCM válido de 8 dígitos antes de enviar ao OMIE.`);
  }
  const unidade = String(item.unidade || configEmpresa.unidade_padrao || 'UN').trim().toUpperCase().slice(0, 6);
  const codInt = vinculoExistente?.codigo_integracao || codigoIntegracao('produto', codigo);
  const param = {
    codigo_produto_integracao: codInt,
    codigo,
    descricao,
    unidade,
    ncm,
    valor_unitario: arredondar2(item.valor_unitario || 0),
  };
  if (vinculoExistente?.omie_id) {
    param.codigo_produto = Number(vinculoExistente.omie_id);
    return { endpoint: OMIE_ENDPOINTS.produtos, call: 'AlterarProduto', param, ncm_confirmado: !item.ncm_sugerido };
  }
  return { endpoint: OMIE_ENDPOINTS.produtos, call: 'IncluirProduto', param, ncm_confirmado: !item.ncm_sugerido };
}

/**
 * Executa uma sequência de etapas OMIE com checkpoint e recuperação segura:
 * - Se uma etapa já está marcada como concluída em `concluidas`, ela é pulada sem duplicar envio;
 * - Em caso de erro intermediário, retorna `parcial: true` com o ponto exato da falha e a lista
 *   de etapas concluídas para retomar apenas o que faltou.
 */
export async function executarFluxoComRecuperacao(etapas, executor, concluidasIniciais = []) {
  const concluidas = new Set(Array.isArray(concluidasIniciais) ? concluidasIniciais : []);
  const resultados = [];
  for (const etapa of etapas) {
    if (concluidas.has(etapa.id)) {
      resultados.push({ id: etapa.id, label: etapa.label, status: 'pulada_ja_concluida' });
      continue;
    }
    try {
      const res = await executor(etapa);
      concluidas.add(etapa.id);
      resultados.push({ id: etapa.id, label: etapa.label, status: 'concluida', resultado: res });
    } catch (err) {
      return {
        ok: false,
        parcial: concluidas.size > 0,
        etapaFalha: etapa,
        erro: traduzirErroOmie(err),
        concluidas: [...concluidas],
        resultados,
      };
    }
  }
  return {
    ok: true,
    parcial: false,
    etapaFalha: null,
    erro: null,
    concluidas: [...concluidas],
    resultados,
  };
}

const ORDEM_CATEGORIAS_PRODUTO = ['Esquadrias', 'Perfis', 'Acessórios', 'Vidros', 'Outros insumos'];

export function normalizarCategoriaProdutoOmie(grupo = '', descricao = '') {
  const g = normalizarTexto(grupo);
  const d = normalizarTexto(descricao);
  if (g.includes('esquadria')) return 'Esquadrias';
  if (g.includes('perfil')) return 'Perfis';
  if (g.includes('vidro') || /\bvidro\b/.test(d)) return 'Vidros';
  if (g.includes('acessorio') || g.includes('ferragem') || g.includes('borracha') || g.includes('guarnicao')) return 'Acessórios';
  if (g.includes('insumo') || g.includes('selante') || g.includes('silicone')) return 'Outros insumos';
  if (grupo && String(grupo).trim()) return String(grupo).trim();
  return 'Outros insumos';
}

function ordenarGruposProdutos(gruposMap) {
  return [...gruposMap.values()].sort((a, b) => {
    const ia = ORDEM_CATEGORIAS_PRODUTO.indexOf(a.categoria);
    const ib = ORDEM_CATEGORIAS_PRODUTO.indexOf(b.categoria);
    if (ia !== -1 || ib !== -1) return (ia === -1 ? 99 : ia) - (ib === -1 ? 99 : ib);
    return a.categoria.localeCompare(b.categoria, 'pt-BR');
  });
}

/**
 * Monta relatório estruturado e agrupado da transmissão de produtos ao OMIE:
 * - Contadores: totalPrevisto, enviados, existentes, rejeitados, restantes, incertos, retidosNcm
 * - Agrupamento por Esquadrias, Perfis, Acessórios, Vidros e demais categorias aplicáveis
 * - Lista unificada de itens não concluídos (padrão decisao: 'pendente') para decisão em lote ou individual
 */
export function construirRelatorioEnvioProdutos({
  previstos = [],
  resultados = [],
  rejeitados = [],
  incertos = [],
  restantes = [],
  pendentesNcm = [],
  motivoInterrupcao = '',
  categoriaInterrupcao = '',
  interrompido = false,
  vinculosConfirmados = 0,
  vinculosPendentes = [],
} = {}) {
  const norm = c => String(c || '').trim().toUpperCase();
  const metaPorCod = new Map();
  for (const p of previstos) {
    const cod = String(p?.codigo || p?.payload?.param?.codigo || p?.item?.codigo_omie || p?.item?.codigo || '').trim();
    const k = norm(cod);
    if (!k) continue;
    const grupo = p?.grupo || p?.item?.grupo || '';
    const descricao = p?.descricao || p?.item?.descricao || p?.payload?.param?.descricao || cod;
    metaPorCod.set(k, {
      codigo: cod,
      categoria: normalizarCategoriaProdutoOmie(grupo, descricao),
      descricao,
    });
  }

  const getMeta = (item) => {
    const cod = String(item?.codigo || '').trim();
    const k = norm(cod);
    const base = metaPorCod.get(k);
    if (base) return base;
    const desc = String(item?.descricao || cod);
    return {
      codigo: cod,
      categoria: normalizarCategoriaProdutoOmie(item?.grupo || '', desc),
      descricao: desc,
    };
  };

  const enviados = [];
  const existentes = [];
  const confirmadosSet = new Set();
  for (const r of (resultados || [])) {
    if (!Number(r?.omie_id)) continue;
    const m = getMeta(r);
    const k = norm(m.codigo);
    if (k) confirmadosSet.add(k);
    const reg = { ...m, omie_id: Number(r.omie_id), call: r.call || 'IncluirProduto', status: r.call === 'Preservado' ? 'existente' : 'enviado' };
    if (r.call === 'Preservado') existentes.push(reg);
    else enviados.push(reg);
  }

  const naoConcluidosMap = new Map();
  const addNaoConcluido = (item, status, motivoDefault, confirmacaoIncerta = false, permitirSeConfirmado = false) => {
    const m = getMeta(item);
    const k = norm(m.codigo);
    if (!k || (!permitirSeConfirmado && confirmadosSet.has(k)) || naoConcluidosMap.has(k)) return;
    naoConcluidosMap.set(k, {
      codigo: m.codigo,
      categoria: m.categoria,
      descricao: m.descricao,
      status, // 'rejeitado' | 'incerto' | 'restante' | 'sem_ncm' | 'vinculo_fornecedor'
      motivo: String(item?.motivo || motivoDefault || '').trim(),
      categoria_erro: String(item?.categoria_erro || (status === 'sem_ncm' ? 'sem_ncm' : (status === 'vinculo_fornecedor' ? 'vinculo_fornecedor' : categoriaInterrupcao)) || ''),
      confirmacao_incerta: Boolean(confirmacaoIncerta || item?.confirmacao_incerta),
      vinculo_fornecedor_pendente: status === 'vinculo_fornecedor' || item?.vinculo_fornecedor_pendente === true,
      decisao: 'pendente',
    });
  };

  const listaRejeitados = [];
  for (const r of (rejeitados || [])) {
    const m = getMeta(r);
    const k = norm(m.codigo);
    if (!k || confirmadosSet.has(k)) continue;
    const reg = { ...m, status: 'rejeitado', motivo: String(r?.motivo || 'Rejeitado pelo OMIE.'), categoria_erro: String(r?.categoria_erro || 'erro_cadastral') };
    listaRejeitados.push(reg);
    addNaoConcluido(reg, 'rejeitado', reg.motivo, false);
  }

  const listaIncertos = [];
  for (const r of (incertos || [])) {
    const m = getMeta(r);
    const k = norm(m.codigo);
    if (!k || confirmadosSet.has(k)) continue;
    const reg = { ...m, status: 'incerto', motivo: String(r?.motivo || 'Sem confirmação de resposta do OMIE; será verificado antes de reenviar.'), categoria_erro: String(r?.categoria_erro || 'indisponivel_timeout'), confirmacao_incerta: true };
    listaIncertos.push(reg);
    addNaoConcluido(reg, 'incerto', reg.motivo, true);
  }

  const listaRestantes = [];
  for (const r of (restantes || [])) {
    const m = getMeta(r);
    const k = norm(m.codigo);
    if (!k || confirmadosSet.has(k) || naoConcluidosMap.has(k)) continue;
    const reg = { ...m, status: 'restante', motivo: String(r?.motivo || motivoInterrupcao || 'Aguardando retomada do envio.'), categoria_erro: String(r?.categoria_erro || categoriaInterrupcao || '') };
    listaRestantes.push(reg);
    addNaoConcluido(reg, 'restante', reg.motivo, false);
  }

  const listaRetidosNcm = [];
  for (const r of (pendentesNcm || [])) {
    const m = getMeta(r);
    const k = norm(m.codigo);
    if (!k || confirmadosSet.has(k) || naoConcluidosMap.has(k)) continue;
    const reg = { ...m, status: 'sem_ncm', motivo: String(r?.motivo || 'Sem NCM fiscal confirmado (8 dígitos)'), categoria_erro: 'sem_ncm' };
    listaRetidosNcm.push(reg);
    addNaoConcluido(reg, 'sem_ncm', reg.motivo, false);
  }

  const listaVinculosPendentes = [];
  for (const r of (vinculosPendentes || [])) {
    const m = getMeta(r);
    const k = norm(m.codigo);
    if (!k || naoConcluidosMap.has(k)) continue;
    const reg = {
      ...m,
      status: 'vinculo_fornecedor',
      motivo: String(r?.motivo || 'Produto confirmado no OMIE; vínculo Produto × Fornecedor pendente.'),
      categoria_erro: String(r?.categoria_erro || 'vinculo_fornecedor'),
      vinculo_fornecedor_pendente: true,
    };
    listaVinculosPendentes.push(reg);
    addNaoConcluido(reg, 'vinculo_fornecedor', reg.motivo, false, true);
  }

  const naoConcluidos = [...naoConcluidosMap.values()];
  const gruposMap = new Map();
  const ensureGrupo = (cat) => {
    if (!gruposMap.has(cat)) {
      gruposMap.set(cat, {
        categoria: cat,
        previsto: 0,
        enviados: 0,
        existentes: 0,
        rejeitados: 0,
        restantes: 0,
        naoConcluidos: [],
      });
    }
    return gruposMap.get(cat);
  };

  for (const item of enviados) { const g = ensureGrupo(item.categoria); g.previsto++; g.enviados++; }
  for (const item of existentes) { const g = ensureGrupo(item.categoria); g.previsto++; g.existentes++; }
  for (const item of naoConcluidos) {
    const g = ensureGrupo(item.categoria);
    const jaContadoComoConfirmado = item.vinculo_fornecedor_pendente === true && confirmadosSet.has(norm(item.codigo));
    if (!jaContadoComoConfirmado) g.previsto++;
    if (item.status === 'rejeitado') g.rejeitados++;
    else g.restantes++;
    g.naoConcluidos.push(item);
  }

  const totalRestantes = listaRestantes.length + listaIncertos.length + listaRetidosNcm.length + listaVinculosPendentes.length;
  const unicosContados = enviados.length + existentes.length + listaRejeitados.length + listaRestantes.length + listaIncertos.length + listaRetidosNcm.length;
  const totalPrevisto = Math.max(previstos.length, unicosContados);
  const concluidoIntegralmente = !interrompido && naoConcluidos.length === 0;

  const linhasMsg = [
    interrompido
      ? `Transmissão interrompida: ${enviados.length} enviado(s), ${existentes.length} existente(s), ${listaRejeitados.length} rejeitado(s), ${totalRestantes} restante(s) de ${totalPrevisto} previsto(s).`
      : `Produtos confirmados pelo OMIE: ${enviados.length + existentes.length} de ${totalPrevisto} (${enviados.length} enviado(s), ${existentes.length} existente(s) sem duplicar${vinculosConfirmados ? `, ${vinculosConfirmados} vínculo(s) fiscal(is)` : ''})${listaRejeitados.length ? ` · ${listaRejeitados.length} rejeitado(s)` : ''}${listaVinculosPendentes.length ? ` · ${listaVinculosPendentes.length} vínculo(s) de fornecedor pendente(s)` : ''}${totalRestantes - listaVinculosPendentes.length > 0 ? ` · ${totalRestantes - listaVinculosPendentes.length} restante(s)` : ''}.`,
  ];
  if (motivoInterrupcao) linhasMsg.push(`Motivo: ${motivoInterrupcao}`);

  return {
    totalPrevisto,
    enviados,
    existentes,
    rejeitados: listaRejeitados,
    incertos: listaIncertos,
    restantes: listaRestantes,
    retidosNcm: listaRetidosNcm,
    vinculosPendentes: listaVinculosPendentes,
    totalRestantes,
    naoConcluidos,
    grupos: ordenarGruposProdutos(gruposMap),
    interrompido: Boolean(interrompido),
    concluidoIntegralmente,
    motivoInterrupcao: String(motivoInterrupcao || ''),
    categoriaInterrupcao: String(categoriaInterrupcao || ''),
    vinculosConfirmados: Number(vinculosConfirmados || 0),
    mensagem: linhasMsg.join('\n'),
  };
}

/**
 * Concilia os produtos da obra com os vínculos já confirmados no Supabase e as decisões persistidas
 * (pendente vs ignorado), garantindo que produtos já sincronizados nunca sejam retransmitidos
 * e preservando independentemente pendências de vínculo Produto × Fornecedor.
 */
export function conciliarEstadoProdutosObra(ctx = {}, produtosVinculados = [], decisoesPersistidas = []) {
  const norm = c => String(c || '').trim().toUpperCase();
  const lote = prepararLoteProdutosObraOmie(ctx, []);
  const sincPorCod = new Map();
  for (const v of (produtosVinculados || [])) {
    if (v?.entidade && v.entidade !== 'produto') continue;
    const omieId = Number(v?.omie_id || 0);
    if (v?.status !== 'sincronizado' || !Number.isFinite(omieId) || omieId <= 0) continue;
    const kEw = norm(v.ewgest_id);
    const kCi = norm(v.codigo_integracao);
    if (kEw) sincPorCod.set(kEw, omieId);
    if (kCi) sincPorCod.set(kCi, omieId);
  }

  const decisaoPorCod = new Map();
  for (const d of (decisoesPersistidas || [])) {
    const k = norm(d?.codigo || d?.codigo_produto);
    if (!k) continue;
    decisaoPorCod.set(k, {
      codigo: String(d.codigo || d.codigo_produto).trim(),
      categoria: normalizarCategoriaProdutoOmie(d.grupo || '', d.descricao || ''),
      descricao: String(d.descricao || '').trim(),
      decisao: d.decisao === 'ignorado' ? 'ignorado' : 'pendente',
      motivo: String(d.motivo || '').trim(),
      categoria_erro: String(d.categoria_erro || '').trim(),
      confirmacao_incerta: d.confirmacao_incerta === true,
      vinculo_fornecedor_pendente: d.vinculo_fornecedor_pendente === true,
      atualizado_em: String(d.atualizado_em || ''),
    });
  }

  const confirmados = [];
  const pendentes = [];
  const ignorados = [];
  const novosNaoEnviados = [];
  const codigosObra = new Set();

  const registrarItemObra = (cod, grupo, descricao, ncmOk, motivoBase, payload) => {
    const k = norm(cod);
    if (!k || codigosObra.has(k)) return;
    codigosObra.add(k);
    const categoria = normalizarCategoriaProdutoOmie(grupo, descricao);
    const codInt = payload?.param?.codigo_produto_integracao || codigoIntegracao('produto', cod);
    const omieId = sincPorCod.get(k) || sincPorCod.get(norm(codInt)) || 0;
    const dec = decisaoPorCod.get(k);
    if (omieId > 0) {
      confirmados.push({ codigo: cod, categoria, descricao, omie_id: omieId });
      if (dec && dec.vinculo_fornecedor_pendente === true) {
        const regForn = {
          ...dec,
          codigo: cod,
          categoria,
          descricao: descricao || dec.descricao,
          omie_id: omieId,
          produtoJaSincronizado: true,
          vinculo_fornecedor_pendente: true,
          ncmConfirmado: ncmOk,
          motivo: dec.motivo || 'Produto confirmado no OMIE; vínculo Produto × Fornecedor pendente.',
          payload,
        };
        if (dec.decisao === 'ignorado') ignorados.push(regForn);
        else pendentes.push(regForn);
      }
      return;
    }
    if (dec) {
      const reg = {
        ...dec,
        codigo: cod,
        categoria,
        descricao: descricao || dec.descricao,
        ncmConfirmado: ncmOk,
        motivo: dec.motivo || motivoBase || '',
        payload,
      };
      if (dec.decisao === 'ignorado') ignorados.push(reg);
      else pendentes.push(reg);
      return;
    }
    novosNaoEnviados.push({
      codigo: cod,
      categoria,
      descricao,
      ncmConfirmado: ncmOk,
      motivo: motivoBase || '',
      payload,
    });
  };

  for (const p of lote.prontos) {
    registrarItemObra(p.payload.param.codigo, p.item.grupo, p.item.descricao, true, '', p.payload);
  }
  for (const r of lote.pendentesNcm) {
    registrarItemObra(r.codigo, r.grupo, r.descricao, false, r.motivo, null);
  }

  // Preservar também decisões persistidas de itens que saíram temporariamente da obra sem perda
  let orfaos = 0;
  for (const [k, dec] of decisaoPorCod.entries()) {
    if (codigosObra.has(k)) continue;
    if (sincPorCod.has(k) && dec.vinculo_fornecedor_pendente !== true) continue;
    orfaos++;
    const regOrf = { ...dec, ncmConfirmado: false, produtoJaSincronizado: sincPorCod.has(k), payload: null };
    if (dec.decisao === 'ignorado') ignorados.push(regOrf);
    else pendentes.push(regOrf);
  }

  const agrupar = (lista) => {
    const m = new Map();
    for (const item of lista) {
      if (!m.has(item.categoria)) m.set(item.categoria, { categoria: item.categoria, itens: [] });
      m.get(item.categoria).itens.push(item);
    }
    return ordenarGruposProdutos(m);
  };

  return {
    totalObra: codigosObra.size + orfaos,
    confirmados,
    pendentes,
    ignorados,
    novosNaoEnviados,
    gruposPendentes: agrupar(pendentes),
    gruposIgnorados: agrupar(ignorados),
    integracaoProdutosConcluida: confirmados.length > 0 && pendentes.length === 0 && novosNaoEnviados.length === 0,
  };
}

/**
 * Calcula contagens mutuamente exclusivas para o resumo da interface (sem duplicar nenhum item):
 * confirmados + aindaNaoEnviados + pendentes + ignorados === total.
 * Produtos já cadastrados no OMIE mas com vínculo Produto × Fornecedor pendente são contabilizados
 * apenas em "pendentes" (com indicação auxiliar em `pendentesVinculoFornecedor`), evitando contagem dupla.
 */
export function resumirContagensProdutosSemDuplicar(estadoProd) {
  if (!estadoProd) {
    return { total: 0, confirmados: 0, aindaNaoEnviados: 0, pendentes: 0, ignorados: 0, pendentesVinculoFornecedor: 0 };
  }
  const norm = c => String(c || '').trim().toUpperCase();
  const pendSet = new Set((estadoProd.pendentes || []).map(x => norm(x.codigo)).filter(Boolean));
  const ignSet = new Set((estadoProd.ignorados || []).map(x => norm(x.codigo)).filter(Boolean));
  const confirmados = (estadoProd.confirmados || []).filter(x => {
    const k = norm(x.codigo);
    return k && !pendSet.has(k) && !ignSet.has(k);
  }).length;
  const aindaNaoEnviados = (estadoProd.novosNaoEnviados || []).length;
  const pendentes = (estadoProd.pendentes || []).length;
  const ignorados = (estadoProd.ignorados || []).length;
  const pendentesVinculoFornecedor = (estadoProd.pendentes || []).filter(x => x.vinculo_fornecedor_pendente === true).length;
  return {
    total: confirmados + aindaNaoEnviados + pendentes + ignorados,
    confirmados,
    aindaNaoEnviados,
    pendentes,
    ignorados,
    pendentesVinculoFornecedor,
  };
}



