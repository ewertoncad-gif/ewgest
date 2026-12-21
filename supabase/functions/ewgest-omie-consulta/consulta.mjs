// Consulta real e exclusivamente leitura no aplicativo OMIE de demonstração.
// Nenhum dado cadastral, credencial ou erro bruto é retornado ou persistido.
const ORIGINS = new Set(['https://ewgest.com.br', 'https://www.ewgest.com.br']);
const URL_OMIE = 'https://app.omie.com.br/api/v1/geral/clientes/';
const uuid = v => typeof v === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);

export function createHandler({ getEnv, authorize, fetchImpl = fetch }) {
  return async req => {
    const origin = req.headers.get('origin');
    const allowPreview = String(getEnv('OMIE_ALLOW_PREVIEW_ORIGINS') || '').toLowerCase() === 'true';
    const isPreviewOrigin = allowPreview && typeof origin === 'string' && /^https:\/\/[a-z0-9-]+\.ewgest\.pages\.dev$/i.test(origin);
    const allowed = ORIGINS.has(origin) || isPreviewOrigin;
    const headers = {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store, private',
      'X-Content-Type-Options': 'nosniff',
      'Vary': 'Origin',
      ...(allowed ? {'Access-Control-Allow-Origin': origin,
        'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
        'Access-Control-Allow-Methods': 'POST, OPTIONS'} : {}),
    };
    const reply = (status, body) => new Response(JSON.stringify(body), {status, headers});
    if (origin && !allowed) return reply(403, {error: 'Origem não autorizada.'});
    if (req.method === 'OPTIONS') return new Response(null, {status: 204, headers});
    if (req.method !== 'POST') return reply(405, {error: 'Método não permitido.'});
    const header = req.headers.get('authorization') || '';
    if (!header.startsWith('Bearer ') || header.length < 15) return reply(401, {error: 'Entre novamente no EWGEST.'});
    let body;
    try { body = await req.json(); } catch { return reply(400, {error: 'Requisição inválida.'}); }
    if (!body || !uuid(body.empresa_id) || Object.keys(body).length !== 1) return reply(400, {error: 'Consulta inválida.'});
    const empresa = getEnv('OMIE_DEMO_EMPRESA_ID');
    if (!uuid(empresa)) return reply(503, {error: 'Consulta de demonstração ainda não configurada.'});
    if (empresa !== body.empresa_id) return reply(403, {error: 'Consulta não habilitada para esta empresa.'});
    try {
      if (!await authorize(header, empresa)) return reply(403, {error: 'Consulta exclusiva do administrador autorizado da empresa.'});
    } catch { return reply(403, {error: 'Não foi possível verificar a autorização.'}); }
    const appKey = getEnv('OMIE_APP_KEY_GVG_HOMOLOG');
    const appSecret = getEnv('OMIE_APP_SECRET_GVG_HOMOLOG');
    if (!appKey || !appSecret) return reply(503, {error: 'Credenciais do OMIE de demonstração ainda não configuradas.'});
    const started = Date.now();
    try {
      const resp = await fetchImpl(URL_OMIE, {
        method: 'POST', redirect: 'error',
        headers: {'Content-Type': 'application/json', Accept: 'application/json'},
        body: JSON.stringify({call: 'ListarClientes', app_key: appKey, app_secret: appSecret,
          param: [{pagina: 1, registros_por_pagina: 50, apenas_importado_api: 'N'}]}),
        signal: AbortSignal.timeout(20000),
      });
      let data = null;
      try { data = await resp.json(); } catch { data = null; }
      // Regra oficial da API OMIE: quando o aplicativo teste está vazio (0 clientes),
      // ListarClientes retorna HTTP 500 com faultcode Client-5113 ("Não existem registros para a página").
      if (data && /Client-5113/i.test(String(data.faultcode || '')) && /n[aã]o existem registros/i.test(String(data.faultstring || ''))) {
        return reply(200, {ok: true, consulta_real: true, modo: 'somente_leitura', total_registros: 0,
          registros_retornados: 0, latencia_ms: Date.now() - started});
      }
      if (!resp.ok) return reply(502, {error: 'O OMIE recusou a consulta. Verifique as credenciais e tente novamente.'});
      if (!data || data.faultcode || data.faultstring ||
          !Number.isSafeInteger(data.total_de_registros) || data.total_de_registros < 0 ||
          !Number.isSafeInteger(data.registros) || data.registros < 0 ||
          data.registros > data.total_de_registros ||
          !Array.isArray(data.clientes_cadastro) || data.clientes_cadastro.length !== data.registros) {
        return reply(502, {error: 'Resposta inesperada do OMIE.'});
      }
      return reply(200, {ok: true, consulta_real: true, modo: 'somente_leitura', total_registros: data.total_de_registros,
        registros_retornados: data.registros, latencia_ms: Date.now() - started});
    } catch { return reply(502, {error: 'Não foi possível consultar o OMIE de demonstração.'}); }
  };
}

/** Usa somente o contexto autenticado do usuário. A RPC existente ew_meu_nivel
 * verifica sessão atual, conta ativa e vínculo por empresa; nenhum privilégio administrativo de banco é necessário. */
export async function authorizeTrialCaller(scoped, header, empresa) {
  const {data: {user}, error} = await scoped.auth.getUser(header.slice(7));
  if (error || !user) return false;
  const {data: grants, error: ge} = await scoped.rpc('ew_meu_nivel', {p_empresa_id: empresa});
  if (ge || !grants || Number(grants.nivel) !== 1 || !grants.flags || typeof grants.flags !== 'object') return false;
  return Object.hasOwn(grants.flags, 'omie.configurar_credenciais') ?
    grants.flags['omie.configurar_credenciais'] === true : grants.flags['niveis.gerenciar'] === true;
}
