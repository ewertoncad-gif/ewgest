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
