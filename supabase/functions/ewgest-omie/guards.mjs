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

