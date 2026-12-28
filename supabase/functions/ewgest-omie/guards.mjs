// EWGEST — Guardas puras da Edge Function ewgest-omie (compartilhadas entre Deno e testes Node).

export function normalizarSecretRef(valor) {
  return String(valor || '').trim().toUpperCase().replace(/[^A-Z0-9_]/g, '').slice(0, 40);
}

/**
 * Garante segregação explícita de secret_ref por modo de operação:
 * - Em modo 'homologacao' com 'supabase_secret', exige secret_ref explícito contendo marca de homologação/teste
 *   (ex.: HOMOLOG, TESTE, HML, SANDBOX), impedindo fallback silencioso para segredos globais/produção.
 * - Em modo 'producao' com 'supabase_secret', exige secret_ref não vazio e proíbe apontar para segredo de teste.
 */
export function validarSecretRefPorModo(modo, authTipo, secretRefRaw) {
  const ref = normalizarSecretRef(secretRefRaw);
  const usaSecret = authTipo === 'supabase_secret' || Boolean(ref);
  if (!usaSecret) return ref;

  if (modo === 'homologacao') {
    if (!ref) {
      throw new Error('Modo homologação com Supabase Secrets exige secret_ref segregado (ex.: HOMOLOG_GVG ou TESTE_GVG); fallback global é proibido.');
    }
    if (!/(HOMOLOG|TESTE|SANDBOX|HML)/i.test(ref)) {
      throw new Error('Em modo homologação, secret_ref deve identificar explicitamente ambiente de teste/homologação (HOMOLOG, TESTE, HML ou SANDBOX).');
    }
    if (/PROD/i.test(ref)) {
      throw new Error('secret_ref com referência de produção não pode ser utilizado em modo homologação.');
    }
  } else if (modo === 'producao') {
    if (!ref) {
      throw new Error('Modo produção com Supabase Secrets exige secret_ref explícito por empresa.');
    }
    if (/(HOMOLOG|TESTE|SANDBOX|HML)/i.test(ref)) {
      throw new Error('secret_ref de teste/homologação não pode ser utilizado em modo produção.');
    }
  }
  return ref;
}

/**
 * Soma integral em centavos de TODOS os itens de ServicosPrestados de uma Ordem de Serviço OMIE.
 */
export function calcularTotalCentavosOs(servicos) {
  if (!Array.isArray(servicos) || !servicos.length) return 0;
  let total = 0;
  for (const s of servicos) {
    if (!s || typeof s !== 'object') continue;
    const qtd = Number(s.nQtde ?? 0);
    const unit = Number(s.nValUnit ?? 0);
    if (!Number.isFinite(qtd) || !Number.isFinite(unit)) continue;
    total += Math.round(qtd * unit * 100);
  }
  return total;
}

/**
 * Distingue ausência confirmada no OMIE (registro realmente não existe) de falhas transitórias
 * (timeout, rede, HTTP 5xx, rate limit 429, erro de autenticação).
 * NUNCA retornar true em caso de timeout ou erro transitório, para evitar inclusão duplicada.
 */
export function ehAusenciaConfirmadaOmie(err) {
  if (!err) return false;
  if (err.isTimeout === true || err.isTransient === true) return false;
  const httpStatus = Number(err.httpStatus || 0);
  if (httpStatus === 401 || httpStatus === 403 || httpStatus === 408 || httpStatus === 429 || httpStatus >= 502) {
    return false;
  }
  const faultcode = String(err.faultcode || '');
  const faultstring = String(err.faultstring || err.message || '');
  const txt = `${faultcode} ${faultstring}`;
  if (/AbortError|TimeoutError|timed out|Tempo limite|network|fetch failed|ECONN|ENOTFOUND|429|Client-8020|Client-101|autentica/i.test(txt)) {
    return false;
  }
  if (/Client-5113/i.test(faultcode) && /n[aã]o\s+(existem\s+registros|encontrad|cadastrad|localizad)/i.test(faultstring)) {
    return true;
  }
  if (/(n[aã]o\s+encontrad[oa]|n[aã]o\s+cadastrad[oa]|n[aã]o\s+localizad[oa]|registro\s+inexistente|n[aã]o\s+existem\s+registros)/i.test(txt)) {
    return true;
  }
  return false;
}

/**
 * Valida explicitamente o retorno de escrita/leitura do Supabase — nunca ignora erros de banco.
 */
export function assertDbOk(result, contexto) {
  if (result && result.error) {
    throw new Error(`Falha de banco de dados (${contexto}): ${result.error.message || String(result.error)}`);
  }
  return result?.data;
}

/**
 * Classifica falhas retornadas pela API OMIE distinguindo:
 * - bloqueio_temporario (HTTP 425 / 406 / bloqueio por repetição excessiva)
 * - limite_consumo (HTTP 429 / Client-8020 / limite por minuto ou dia)
 * - indisponivel_timeout (HTTP 408 / 502 / 503 / 504 / AbortError / rede) -> confirmação incerta
 * - credenciais (HTTP 401 / 403 / Client-101)
 * - duplicidade_produto (já cadastrado)
 * - erro_cadastral (HTTP 500 de negócio/validação de parâmetro do item)
 */
export function classificarErroOmie(err) {
  const httpStatus = Number(err?.httpStatus || err?.status || 0);
  const faultcode = String(err?.faultcode || '');
  const faultstring = String(err?.faultstring || err?.message || err || '').trim();
  const txt = `${faultcode} ${faultstring}`;

  if (httpStatus === 401 || httpStatus === 403 || /Client-101|APP_KEY|APP_SECRET|autentica|pacote de api|sem permiss[aã]o/i.test(txt)) {
    return {
      categoria: 'credenciais',
      interromperLote: true,
      confirmacaoIncerta: false,
      mensagemSimples: 'As credenciais ou a permissão da API do OMIE precisam ser verificadas antes de continuar.',
      detalheTecnico: faultstring,
    };
  }

  if (httpStatus === 425 || httpStatus === 406 || /bloquead|repetid[ao]s?\s+demais|muitas\s+chamadas\s+iguais|425/i.test(txt)) {
    return {
      categoria: 'bloqueio_temporario',
      interromperLote: true,
      confirmacaoIncerta: false,
      mensagemSimples: 'O OMIE aplicou um bloqueio temporário por excesso de chamadas em sequência. Os produtos já confirmados foram preservados; aguarde alguns instantes e clique em "Enviar pendências".',
      detalheTecnico: faultstring,
    };
  }

  if (httpStatus === 429 || /Client-8020|too many requests|limite\s+de|consumo|requisi[cç][oõ]es\s+por|simult[aâ]ne/i.test(txt)) {
    return {
      categoria: 'limite_consumo',
      interromperLote: true,
      confirmacaoIncerta: false,
      mensagemSimples: 'O limite de uso da API do OMIE foi atingido temporariamente. Os produtos já confirmados foram preservados; aguarde alguns instantes e clique em "Enviar pendências".',
      detalheTecnico: faultstring,
    };
  }

  if (
    err?.isTimeout === true
    || httpStatus === 408 || httpStatus === 502 || httpStatus === 503 || httpStatus === 504
    || /AbortError|TimeoutError|timed out|tempo limite|fetch failed|network|ECONN|ENOTFOUND|indispon[ií]vel|ocupado/i.test(txt)
  ) {
    return {
      categoria: 'indisponivel_timeout',
      interromperLote: true,
      confirmacaoIncerta: true,
      mensagemSimples: 'O OMIE demorou ou ficou indisponível durante o envio. Itens sem confirmação serão verificados no OMIE antes de qualquer reenvio para evitar duplicidade.',
      detalheTecnico: faultstring,
    };
  }

  if (/Client-5113|j[aá]\s+(cadastrad|exist)|duplicad/i.test(txt) && !/outro\s+produto/i.test(txt)) {
    return {
      categoria: 'duplicidade_produto',
      interromperLote: false,
      confirmacaoIncerta: false,
      mensagemSimples: 'Produto já cadastrado no OMIE (preservado sem duplicidade).',
      detalheTecnico: faultstring,
    };
  }

  const motivoLimpo = faultstring
    .replace(/^ERROR:\s*/i, '')
    .replace(/^SOAP-ENV:\S+\s*/i, '')
    .trim();

  return {
    categoria: 'erro_cadastral',
    interromperLote: false,
    confirmacaoIncerta: false,
    mensagemSimples: motivoLimpo || 'O OMIE recusou os dados cadastrais deste produto. Confira NCM, código, unidade e descrição.',
    detalheTecnico: faultstring,
  };
}

export const REGISTROS_POR_PAGINA_OMIE = 100;
export const MAX_PAGINAS_CATALOGO_OMIE = 20;
export const TTL_CONCILIACAO_CATALOGO_MS = 10 * 60 * 1000;

/**
 * Indexa produtos retornados por ListarProdutosResumido / ListarProdutos do OMIE
 * por código de integração e por código do produto para comparação local sem consultas individuais.
 */
export function indexarCatalogoProdutosOmie(registros = []) {
  const porCodInt = new Map();
  const porCodigo = new Map();
  if (!Array.isArray(registros)) return { porCodInt, porCodigo, total: 0 };
  for (const r of registros) {
    if (!r || typeof r !== 'object') continue;
    const omieId = Number(r.codigo_produto || 0);
    if (!Number.isFinite(omieId) || omieId <= 0) continue;
    const codInt = String(r.codigo_produto_integracao || '').trim();
    const codigo = String(r.codigo || '').trim();
    const item = {
      omie_id: omieId,
      codigo,
      codigo_integracao: codInt,
      descricao: String(r.descricao || '').trim(),
    };
    if (codInt) porCodInt.set(codInt.toUpperCase(), item);
    if (codigo) porCodigo.set(codigo.toUpperCase(), item);
  }
  return { porCodInt, porCodigo, total: Math.max(porCodInt.size, porCodigo.size) };
}

/**
 * Coleta páginas do catálogo de produtos do OMIE respeitando o limite oficial de
 * 100 registros por página. Só marca `completo: true` quando todas as páginas foram
 * lidas integralmente, sem falhas, sem páginas restantes e sem truncamento pelo limite.
 */
export async function coletarCatalogoProdutosOmiePaginado(chamarPagina, opcoes = {}) {
  const registrosPorPagina = Math.max(1, Math.min(REGISTROS_POR_PAGINA_OMIE, Number(opcoes.registrosPorPagina || REGISTROS_POR_PAGINA_OMIE)));
  const maxPaginas = Math.max(1, Number(opcoes.maxPaginas || MAX_PAGINAS_CATALOGO_OMIE));
  const todos = [];
  let pagina = 1;
  let totalPaginas = 1;
  let paginasLidas = 0;
  let metodo = 'ListarProdutosResumido';
  let truncado = false;
  let falhou = false;
  let leuUltimaPagina = false;
  let erro = null;
  let erroInterrupcao = null;

  while (pagina <= totalPaginas && paginasLidas < maxPaginas) {
    try {
      const resp = await chamarPagina(metodo, {
        pagina,
        registros_por_pagina: registrosPorPagina,
        apenas_importado_api: 'N',
        filtrar_apenas_omiepdv: 'N',
      });
      const data = resp?.data ?? resp ?? {};
      const lista = Array.isArray(data?.produto_servico_resumido)
        ? data.produto_servico_resumido
        : (Array.isArray(data?.produto_servico_cadastro) ? data.produto_servico_cadastro : []);
      todos.push(...lista);
      paginasLidas++;

      const totalInformado = Number(data?.total_de_paginas || 0);
      if (Number.isInteger(totalInformado) && totalInformado > 0) {
        totalPaginas = totalInformado;
        if (pagina >= totalPaginas) {
          leuUltimaPagina = true;
          break;
        }
        if (!lista.length) {
          // Há páginas restantes segundo total_de_paginas, mas retornou lista vazia — não marcar completo.
          falhou = true;
          break;
        }
      } else if (!lista.length || lista.length < registrosPorPagina) {
        totalPaginas = pagina;
        leuUltimaPagina = true;
        break;
      } else {
        // Página cheia sem total_de_paginas informado — não pode assumir completude.
        totalPaginas = pagina + 1;
      }

      if (paginasLidas >= maxPaginas) {
        truncado = true;
        break;
      }
      pagina++;
    } catch (err) {
      if (metodo === 'ListarProdutosResumido' && pagina === 1) {
        const cls = classificarErroOmie(err);
        if (!cls.interromperLote) {
          metodo = 'ListarProdutos';
          continue;
        }
      }
      falhou = true;
      erro = err;
      if (classificarErroOmie(err).interromperLote) {
        erroInterrupcao = err;
      }
      break;
    }
  }

  const completo = !falhou && !truncado && leuUltimaPagina && paginasLidas > 0 && pagina >= totalPaginas;
  return {
    ...indexarCatalogoProdutosOmie(todos),
    completo,
    truncado,
    falhou,
    paginasLidas,
    totalPaginas,
    registrosPorPagina,
    erro,
    erroInterrupcao,
  };
}

/**
 * Compara todos os códigos informados da obra contra o catálogo indexado do OMIE
 * para conciliar antecipadamente itens existentes (inclusive após o 1º lote de 20).
 */
export function conciliarCodigosObraNoCatalogo(catalogo, codigosObra = []) {
  const encontrados = [];
  const vistos = new Set();
  if (!catalogo || !Array.isArray(codigosObra)) return encontrados;
  for (const item of codigosObra) {
    const codigo = String(item?.codigo || '').trim();
    const codInt = String(item?.codigo_integracao || item?.codigo_produto_integracao || '').trim();
    const kCod = codigo.toUpperCase();
    const kInt = codInt.toUpperCase();
    const chaveUnica = kInt || kCod;
    if (!chaveUnica || vistos.has(chaveUnica)) continue;
    const match = (kInt && catalogo.porCodInt?.get(kInt)) || (kCod && catalogo.porCodigo?.get(kCod)) || null;
    if (match && Number(match.omie_id) > 0) {
      vistos.add(chaveUnica);
      encontrados.push({
        codigo: codigo || match.codigo || codInt,
        codigo_integracao: codInt || match.codigo_integracao || codigo,
        omie_id: Number(match.omie_id),
        descricao: String(match.descricao || item?.descricao || codigo || '').trim(),
      });
    }
  }
  return encontrados;
}

/**
 * Verifica no servidor se uma conciliação prévia completa do catálogo ainda é válida
 * e cobre todos os itens não vinculados do lote atual (sem confiar em flag do navegador).
 */
export function reconciliacaoCatalogoCobreLote(marcaServidor, itensNaoVinculados = [], agoraMs = Date.now(), ttlMs = TTL_CONCILIACAO_CATALOGO_MS) {
  if (!marcaServidor || marcaServidor.catalogo_completo !== true) return false;
  const ts = Date.parse(String(marcaServidor.conciliado_em || ''));
  if (!Number.isFinite(ts) || (agoraMs - ts) > ttlMs || (agoraMs - ts) < -60_000) return false;
  if (!Array.isArray(itensNaoVinculados) || !itensNaoVinculados.length) return true;
  const cods = new Set((Array.isArray(marcaServidor.codigos_conciliados) ? marcaServidor.codigos_conciliados : []).map(x => String(x || '').trim().toUpperCase()).filter(Boolean));
  const codsInt = new Set((Array.isArray(marcaServidor.codigos_integracao_conciliados) ? marcaServidor.codigos_integracao_conciliados : []).map(x => String(x || '').trim().toUpperCase()).filter(Boolean));
  return itensNaoVinculados.every(item => {
    const kCod = String(item?.codigo || '').trim().toUpperCase();
    const kInt = String(item?.codigo_produto_integracao || item?.codigo_integracao || '').trim().toUpperCase();
    return (kInt && codsInt.has(kInt)) || (kCod && cods.has(kCod));
  });
}

/**
 * Gera atualizações de pendência no servidor para os lotes futuros (fora do `itensLote` atual)
 * já na primeira chamada da transmissão, garantindo:
 * 1) que o fechamento abrupto do navegador não perca os lotes futuros; e
 * 2) que produtos encontrados antecipadamente no catálogo OMIE (já gravados em `ew_omie_vinculos`)
 *    que ainda dependem de vínculo Produto × Fornecedor permaneçam pendentes de forma independente.
 */
export function montarPendenciasLotesFuturosObra({
  itensLote = [],
  todosCodigosObra = [],
  vinculosPorCodigo = new Map(),
  vinculosPorCodInt = new Map(),
  requerFornecedorSet = new Set(),
  motivoLotePendente = 'Aguardando processamento dos próximos lotes da transmissão.',
} = {}) {
  const atualizacoes = [];
  const reconciliadosFuturos = [];
  const loteKeys = new Set();
  for (const raw of (Array.isArray(itensLote) ? itensLote : [])) {
    const kCod = String(raw?.codigo || '').trim().toUpperCase();
    const kInt = String(raw?.codigo_produto_integracao || raw?.codigo_integracao || '').trim().toUpperCase();
    if (kCod) loteKeys.add(kCod);
    if (kInt) loteKeys.add(kInt);
  }
  const vistos = new Set();
  for (const c of (Array.isArray(todosCodigosObra) ? todosCodigosObra : [])) {
    const codigo = String(c?.codigo || '').trim();
    const codInt = String(c?.codigo_integracao || c?.codigo_produto_integracao || '').trim();
    const kCod = codigo.toUpperCase();
    const kInt = codInt.toUpperCase();
    const chave = kCod || kInt;
    if (!chave || vistos.has(chave) || (kCod && loteKeys.has(kCod)) || (kInt && loteKeys.has(kInt))) continue;
    vistos.add(chave);
    const omieId = Number((kInt && vinculosPorCodInt.get(kInt)) || (kCod && vinculosPorCodigo.get(kCod)) || 0);
    const requerForn = c?.requer_vinculo_fornecedor === true || (kCod && requerFornecedorSet.has(kCod));
    const grupo = String(c?.grupo || 'Outros').trim();
    const descricao = String(c?.descricao || codigo || '').trim();
    if (omieId > 0) {
      reconciliadosFuturos.push({
        codigo: codigo || codInt,
        omie_id: omieId,
        grupo,
        descricao,
        vinculo_fornecedor_pendente: Boolean(requerForn),
      });
      if (requerForn) {
        atualizacoes.push({
          codigo: codigo || codInt,
          grupo,
          descricao,
          decisao: 'pendente',
          motivo: `Produto já existente no OMIE (conciliado no catálogo); vínculo Produto × Fornecedor ainda pendente para ${codigo || codInt}.`,
          categoria_erro: 'vinculo_fornecedor',
          confirmacao_incerta: false,
          vinculo_fornecedor_pendente: true,
        });
      } else {
        atualizacoes.push({ codigo: codigo || codInt, decisao: 'remover' });
      }
    } else {
      atualizacoes.push({
        codigo: codigo || codInt,
        grupo,
        descricao,
        decisao: 'pendente',
        motivo: motivoLotePendente,
        categoria_erro: 'lote_pendente',
        confirmacao_incerta: false,
        vinculo_fornecedor_pendente: false,
      });
    }
  }
  return { atualizacoes, reconciliadosFuturos };
}

/**
 * Filtra decisões persistidas preservando pendências independentes de vínculo Produto × Fornecedor
 * mesmo quando o produto já possui vínculo sincronizado em ew_omie_vinculos.
 */
export function filtrarDecisoesProdutosAtivas(lista = [], codigosSincronizados) {
  if (!Array.isArray(lista)) return [];
  return lista.filter(x => {
    const cod = String(x?.codigo || '').trim();
    if (!cod) return false;
    if (x.vinculo_fornecedor_pendente === true) return true;
    if (!codigosSincronizados) return true;
    return !codigosSincronizados.has(cod.toUpperCase());
  });
}

/**
 * Mescla decisões lidas da tabela dedicada ew_omie_produtos_pendencias com decisões ainda
 * não migradas salvas no fallback ew_omie_sync_historico, dando precedência à tabela dedicada.
 */
export function mesclarDecisoesComFallback(itensTabela = [], fallbackDetalhes = null) {
  const mapa = new Map();
  const migrado = fallbackDetalhes?.migrado_tabela === true;
  if (!migrado && fallbackDetalhes && typeof fallbackDetalhes.itens === 'object' && fallbackDetalhes.itens) {
    for (const r of Object.values(fallbackDetalhes.itens)) {
      const cod = String(r?.codigo || '').trim();
      const key = cod.toUpperCase();
      if (!key) continue;
      mapa.set(key, {
        codigo: cod,
        grupo: String(r.grupo || 'Outros').trim(),
        descricao: String(r.descricao || '').trim(),
        decisao: r.decisao === 'ignorado' ? 'ignorado' : 'pendente',
        motivo: String(r.motivo || '').trim(),
        categoria_erro: String(r.categoria_erro || '').trim(),
        confirmacao_incerta: r.confirmacao_incerta === true,
        vinculo_fornecedor_pendente: r.vinculo_fornecedor_pendente === true,
        atualizado_em: String(r.atualizado_em || ''),
      });
    }
  }
  for (const r of (Array.isArray(itensTabela) ? itensTabela : [])) {
    const cod = String(r?.codigo || '').trim();
    const key = cod.toUpperCase();
    if (!key) continue;
    mapa.set(key, {
      codigo: cod,
      grupo: String(r.grupo || 'Outros').trim(),
      descricao: String(r.descricao || '').trim(),
      decisao: r.decisao === 'ignorado' ? 'ignorado' : 'pendente',
      motivo: String(r.motivo || '').trim(),
      categoria_erro: String(r.categoria_erro || '').trim(),
      confirmacao_incerta: r.confirmacao_incerta === true,
      vinculo_fornecedor_pendente: r.vinculo_fornecedor_pendente === true,
      atualizado_em: String(r.atualizado_em || ''),
    });
  }
  return [...mapa.values()];
}

/**
 * Gera UUID determinístico (formato v4 válido) a partir de uma chave textual,
 * usado para chavear o estado persistente por (empresa, obra) sem duplicar registros.
 */
export function gerarUuidDeterministico(chave) {
  const bytes = new TextEncoder().encode(String(chave || ''));
  let h1 = 0x6c62272e07bb0142n;
  let h2 = 0x62b821756295c58dn;
  const mask64 = (1n << 64n) - 1n;
  for (let i = 0; i < bytes.length; i++) {
    const b = BigInt(bytes[i]);
    h1 = ((h1 ^ b) * 0x100000001b3n) & mask64;
    h2 = ((h2 ^ (b + BigInt(i + 1))) * 0x100000001b3n) & mask64;
  }
  const hex = h1.toString(16).padStart(16, '0') + h2.toString(16).padStart(16, '0');
  const v4 = `${hex.slice(0, 8)}-${hex.slice(8, 12)}-4${hex.slice(13, 16)}-8${hex.slice(17, 20)}-${hex.slice(20, 32)}`;
  return v4;
}


