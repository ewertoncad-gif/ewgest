// EWGEST — Supabase Edge Function para integração direta e bidirecional com a API oficial do OMIE.
// Referência oficial: https://developer.omie.com.br/service-list/
// Proteções:
// - Credenciais OMIE jamais trafegam em respostas HTTP, logs ou frontend.
// - Suporta Supabase Secrets puros (secret_ref) ou armazenamento cifrado AES-256-GCM (OMIE_CREDENTIAL_KEY).
// - Trava rígida bloqueia qualquer faturamento, lançamento financeiro ou emissão de NF-e/NFS-e.
// - Modo padrão 'simulado' permite demonstração segura à diretoria da GVG sem tocar no OMIE real.

import { createClient } from 'npm:@supabase/supabase-js@2.119.0';
import {
  assertDbOk,
  calcularTotalCentavosOs,
  classificarErroOmie,
  coletarCatalogoProdutosOmiePaginado,
  conciliarCodigosObraNoCatalogo,
  ehAusenciaConfirmadaOmie,
  filtrarDecisoesProdutosAtivas,
  gerarUuidDeterministico,
  indexarCatalogoProdutosOmie,
  MAX_PAGINAS_CATALOGO_OMIE,
  mesclarDecisoesComFallback,
  montarPendenciasLotesFuturosObra,
  normalizarSecretRef,
  reconciliacaoCatalogoCobreLote,
  REGISTROS_POR_PAGINA_OMIE,
  validarSecretRefPorModo,
} from './guards.mjs';

const URL_BASE = Deno.env.get('SUPABASE_URL');
const SERVICE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
const ANON_KEY = Deno.env.get('SUPABASE_ANON_KEY');
if (!URL_BASE || !SERVICE_KEY || !ANON_KEY) {
  throw new Error('Supabase environment variables not configured');
}

const admin = createClient(URL_BASE, SERVICE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const OMIE_API_BASE = 'https://app.omie.com.br/api/v1';
const ALLOWED_ORIGINS = new Set(['https://ewgest.com.br', 'https://www.ewgest.com.br']);
const ALLOW_PREVIEW = Deno.env.get('OMIE_ALLOW_PREVIEW_ORIGINS') === 'true';
// Liberação controlada no endereço oficial: apenas a empresa e a mesma credencial de demonstração já autorizadas para consulta.
const DEMO_EMPRESA = Deno.env.get('OMIE_DEMO_EMPRESA_ID') || '';
const DEMO_SECRET_REF = 'GVG_HOMOLOG';
function demoAutorizada(empresaId: string, nivel: unknown, hasFlag: (key: string) => boolean) {
  return Boolean(DEMO_EMPRESA && empresaId === DEMO_EMPRESA && Number(nivel) === 1 && hasFlag('omie.configurar_credenciais'));
}

const BLOCKED_OMIE_METHODS = new Set([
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
  'ExcluirProjeto',
  'ExcluirProduto',
  'ExcluirProdutoFornecedor',
  'ExcluirOS',
  'ExcluirPedido',
  'ExcluirPedCompra',
]);

// Lock distribuído atômico no PostgreSQL via RPC ew_omie_adquirir_lock_distribuido
// (complementado pelo lock em memória local). Garante exclusão mútua real entre múltiplas instâncias da Edge Function
// e impede sobrescrita indevida em reenvios idempotentes.
const inFlightLocks = new Set<string>();
const LOCK_TTL_SEGUNDOS = 45;

async function adquirirLockDistribuido(
  empresaId: string,
  entidade: string,
  codigoIntegracao: string,
  ewgestId: string,
  userId: string,
  permitirAtualizacao = false
): Promise<{ existenteOmieId: number | null; preservadoSemSobrescrita: boolean; liberacao: (marcarErro?: string) => Promise<void> }> {
  const memKey = `${empresaId}:${entidade}:${codigoIntegracao}`;
  if (inFlightLocks.has(memKey)) {
    throw new Error('Operação idêntica já está em andamento nesta instância. Aguarde a conclusão para evitar duplicidade.');
  }
  inFlightLocks.add(memKey);
  try {
    const { data: lockRes, error: lockErr } = await admin.rpc('ew_omie_adquirir_lock_distribuido', {
      p_empresa_id: empresaId,
      p_entidade: entidade,
      p_codigo_integracao: codigoIntegracao,
      p_ewgest_id: ewgestId,
      p_user_id: userId,
      p_ttl_segundos: LOCK_TTL_SEGUNDOS,
      p_permitir_atualizacao: permitirAtualizacao,
    });
    if (lockErr) {
      throw new Error('Falha ao adquirir lock distribuído no banco de dados: ' + lockErr.message);
    }
    const adquirido = Boolean(lockRes?.adquirido);
    const existenteOmieId = Number(lockRes?.existente_omie_id || 0) || null;
    const statusAtual = String(lockRes?.status_atual || '');

    if (!adquirido) {
      if (statusAtual === 'sincronizado' && existenteOmieId && !permitirAtualizacao) {
        return {
          existenteOmieId,
          preservadoSemSobrescrita: true,
          liberacao: async () => { inFlightLocks.delete(memKey); },
        };
      }
      inFlightLocks.delete(memKey);
      throw new Error('Operação concorrente já em andamento em outra instância do servidor para esta chave de integração. Aguarde alguns segundos.');
    }

    return {
      existenteOmieId,
      preservadoSemSobrescrita: false,
      liberacao: async (marcarErro?: string) => {
        try {
          if (marcarErro) {
            await admin
              .from('ew_omie_vinculos')
              .update({
                status: 'erro',
                ultimo_erro: String(marcarErro).slice(0, 400),
                ultima_sync_em: new Date().toISOString(),
              })
              .eq('empresa_id', empresaId)
              .eq('entidade', entidade)
              .eq('codigo_integracao', codigoIntegracao)
              .eq('status', 'em_processamento');
          }
        } finally {
          inFlightLocks.delete(memKey);
        }
      },
    };
  } catch (err) {
    inFlightLocks.delete(memKey);
    throw err;
  }
}

async function comLockIdempotente<T>(chave: string, fn: () => Promise<T>): Promise<T> {
  if (inFlightLocks.has(chave)) {
    throw new Error('Operação idêntica já está em andamento no servidor. Aguarde a conclusão para evitar duplicidade.');
  }
  inFlightLocks.add(chave);
  try {
    return await fn();
  } finally {
    inFlightLocks.delete(chave);
  }
}

function resolveOrigin(origin: string | null): string {
  if (origin && ALLOWED_ORIGINS.has(origin)) return origin;
  if (ALLOW_PREVIEW && origin && /^https:\/\/[a-z0-9-]+\.ewgest\.pages\.dev$/i.test(origin)) return origin;
  return 'https://ewgest.com.br';
}

function cors(origin: string | null) {
  return {
    'Access-Control-Allow-Origin': resolveOrigin(origin),
    'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    Vary: 'Origin',
    'Cache-Control': 'no-store, private',
    'Content-Type': 'application/json; charset=utf-8',
    'X-Content-Type-Options': 'nosniff',
  };
}

function reply(status: number, payload: unknown, origin: string | null) {
  return new Response(JSON.stringify(payload), { status, headers: cors(origin) });
}

const onlyDigits = (v: unknown) => String(v ?? '').replace(/\D+/g, '');
const normText = (v: unknown) =>
  String(v ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
const maskKey = (v: string) => (v.length <= 6 ? '••••••' : `${v.slice(0, 4)}••••${v.slice(-3)}`);
const isUuid = (v: unknown) => typeof v === 'string' && /^[a-f0-9-]{36}$/i.test(v);

function codInt(entidade: string, id: string): string {
  const pref: Record<string, string> = {
    cliente: 'EWGEST-CLI',
    fornecedor: 'EWGEST-FORN',
    projeto: 'EWGEST-OBRA',
    pedido_compra: 'EWGEST-PC',
    ordem_servico: 'EWGEST-OS',
  };
  return `${pref[entidade] || 'EWGEST'}-${String(id).replace(/[^a-zA-Z0-9._-]+/g, '-')}`.slice(0, 60);
}

// --- Criptografia AES-256-GCM exclusivamente no backend ---
async function deriveAesKey(): Promise<CryptoKey> {
  const explicit = Deno.env.get('OMIE_CREDENTIAL_KEY') || '';
  const master = explicit.length >= 24 ? explicit : '';
  if (master.length < 24) {
    throw new Error('Configure OMIE_CREDENTIAL_KEY no servidor antes de trocar as credenciais.');
  }
  const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(master));
  return crypto.subtle.importKey('raw', hash, { name: 'AES-GCM' }, false, ['encrypt', 'decrypt']);
}

async function encryptCredentials(obj: Record<string, string>): Promise<string> {
  const key = await deriveAesKey();
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const plain = new TextEncoder().encode(JSON.stringify(obj));
  const cipher = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, plain));
  const combined = new Uint8Array(iv.length + cipher.length);
  combined.set(iv, 0);
  combined.set(cipher, iv.length);
  return 'v1:' + btoa(String.fromCharCode(...combined));
}

async function decryptCredentials(encoded: string): Promise<Record<string, string>> {
  if (!encoded || !encoded.startsWith('v1:')) throw new Error('Credenciais OMIE não configuradas.');
  const key = await deriveAesKey();
  const raw = Uint8Array.from(atob(encoded.slice(3)), c => c.charCodeAt(0));
  const iv = raw.slice(0, 12);
  const cipher = raw.slice(12);
  const plain = await crypto.subtle.decrypt({ name: 'AES-GCM', iv }, key, cipher);
  return JSON.parse(new TextDecoder().decode(plain));
}

async function resolveOmieCredentials(conn: Record<string, unknown>, modoOperacao: string): Promise<{ auth_tipo: string; app_key?: string; app_secret?: string; bearer_token?: string }> {
  const authTipo = String(conn.auth_tipo || 'app_key_secret');
  const secretRef = validarSecretRefPorModo(modoOperacao, authTipo, conn.secret_ref);

  if (authTipo === 'supabase_secret' || secretRef) {
    if (!secretRef) {
      throw new Error('secret_ref obrigatório para uso de Supabase Secrets.');
    }
    const suffix = `_${secretRef}`;
    const bearer = modoOperacao === 'homologacao' ? '' : Deno.env.get(`OMIE_BEARER_TOKEN${suffix}`) || '';
    if (bearer) return { auth_tipo: 'bearer_token', bearer_token: bearer };
    const appKey = Deno.env.get(`OMIE_APP_KEY${suffix}`) || '';
    const appSecret = Deno.env.get(`OMIE_APP_SECRET${suffix}`) || '';
    if (appKey && appSecret) return { auth_tipo: 'app_key_secret', app_key: appKey, app_secret: appSecret };
    throw new Error(`Segredos OMIE (${secretRef}) não encontrados nos Supabase Secrets.`);
  }

  const dec = await decryptCredentials(String(conn.credenciais_cifradas || ''));
  return {
    auth_tipo: authTipo,
    app_key: dec.app_key,
    app_secret: dec.app_secret,
    bearer_token: dec.bearer_token,
  };
}

// --- Autenticação, sessão única e autorização por empresa ---
async function authenticateCaller(req: Request, requestedEmpresaId: string | null) {
  const header = req.headers.get('authorization') || '';
  if (!header.startsWith('Bearer ')) throw new Error('Acesse sua conta novamente.');
  const token = header.slice(7);

  const { data: { user }, error } = await admin.auth.getUser(token);
  if (error || !user) throw new Error('Sessão inválida. Entre novamente.');

  let sid = '';
  try {
    const jwtPayload = JSON.parse(atob(token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')));
    sid = typeof jwtPayload.session_id === 'string' ? jwtPayload.session_id : '';
  } catch {
    throw new Error('Sessão inválida. Entre novamente.');
  }
  if (!isUuid(sid)) throw new Error('Sessão inválida. Entre novamente.');

  const { data: activeSession, error: sessErr } = await admin
    .from('ew_sessoes_unicas')
    .select('sessao_auth_id')
    .eq('usuario_id', user.id)
    .maybeSingle();
  if (sessErr || activeSession?.sessao_auth_id !== sid) {
    throw new Error('Sessão substituída por outro dispositivo. Entre novamente.');
  }

  let q = admin
    .from('usuarios_login')
    .select('usuario_id,empresa_id,login,nome,perfil,nivel_acesso,ativo,excluido_em')
    .eq('usuario_id', user.id)
    .eq('ativo', true)
    .is('excluido_em', null);
  if (requestedEmpresaId) q = q.eq('empresa_id', requestedEmpresaId);
  const { data: account, error: accErr } = await q.limit(1).maybeSingle();
  if (accErr || !account) throw new Error('Usuário sem acesso ativo à empresa selecionada.');

  const { data: member, error: memErr } = await admin
    .from('usuarios_empresas')
    .select('empresa_id,perfil,nivel_acesso')
    .eq('usuario_id', user.id)
    .eq('empresa_id', account.empresa_id)
    .maybeSingle();
  if (memErr || !member || member.nivel_acesso !== account.nivel_acesso || member.perfil !== account.perfil) {
    throw new Error('Vínculo de empresa não autorizado.');
  }

  const scoped = createClient(URL_BASE!, ANON_KEY!, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: header } },
  });
  const { data: grants, error: grantErr } = await scoped.rpc('ew_meu_nivel', { p_empresa_id: account.empresa_id });
  if (grantErr || !grants?.flags || typeof grants.flags !== 'object') {
    throw new Error('Não foi possível validar as permissões do nível de acesso.');
  }
  const flagsObj = grants.flags as Record<string, boolean>;
  const hasFlag = (key: string, fallbackKey?: string) => {
    if (Object.prototype.hasOwnProperty.call(flagsObj, key)) return flagsObj[key] === true;
    return fallbackKey ? flagsObj[fallbackKey] === true : false;
  };
  return { user, account, member, scoped, empresaId: account.empresa_id as string, hasFlag };
}

function translateOmieError(bodyOrErr: Record<string, unknown> | Error): string {
  const txt = bodyOrErr instanceof Error
    ? bodyOrErr.message
    : `${bodyOrErr.faultcode || ''} ${bodyOrErr.faultstring || bodyOrErr.message || ''}`;
  if (/n[aã]o existem registros/i.test(txt)) return 'Nenhum registro encontrado no OMIE para os filtros informados.';
  const cls = classificarErroOmie(bodyOrErr);
  return cls.mensagemSimples || txt.trim() || 'Erro na chamada à API do OMIE.';
}

async function callOmieApi(
  endpoint: string,
  call: string,
  param: Record<string, unknown>,
  creds: { auth_tipo: string; app_key?: string; app_secret?: string; bearer_token?: string },
) {
  if (BLOCKED_OMIE_METHODS.has(call) || /^(Faturar|Excluir|Lancar|Cancelar)/i.test(call)) {
    throw new Error(`Operação bloqueada por segurança no servidor: ${call}.`);
  }
  const headers: Record<string, string> = { 'Content-Type': 'application/json', Accept: 'application/json' };
  const payload: Record<string, unknown> = { call, param: [param] };
  if (creds.auth_tipo === 'bearer_token' && creds.bearer_token) {
    headers.Authorization = `Bearer ${creds.bearer_token}`;
  } else if (creds.app_key && creds.app_secret) {
    payload.app_key = creds.app_key;
    payload.app_secret = creds.app_secret;
  } else {
    throw new Error('Credenciais OMIE incompletas.');
  }

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 25000);
  const t0 = Date.now();
  try {
    const resp = await fetch(`${OMIE_API_BASE}${endpoint}`, {
      method: 'POST',
      headers,
      body: JSON.stringify(payload),
      signal: controller.signal,
    });
    const text = await resp.text();
    let json: Record<string, unknown> = {};
    try { json = text ? JSON.parse(text) : {}; } catch { json = { faultstring: text.slice(0, 300) }; }
    const latency = Date.now() - t0;
    // Em listagens/pesquisas, Client-5113 ("Não existem registros para a página") significa lista vazia válida
    const isListCall = /^(Listar|Pesquisar)/i.test(call);
    if (isListCall && /Client-5113/i.test(String(json.faultcode || '')) && /n[aã]o existem registros/i.test(String(json.faultstring || ''))) {
      return { data: { total_de_registros: 0, registros: 0 }, latency };
    }
    if (!resp.ok || json.faultcode || json.faultstring) {
      const apiErr = new Error(translateOmieError({ ...json, httpStatus: resp.status })) as Error & {
        faultcode?: string;
        faultstring?: string;
        httpStatus?: number;
        isTransient?: boolean;
      };
      apiErr.faultcode = String(json.faultcode || '');
      apiErr.faultstring = String(json.faultstring || json.message || '');
      apiErr.httpStatus = resp.status;
      apiErr.isTransient = resp.status === 408 || resp.status === 425 || resp.status === 429 || resp.status >= 502;
      throw apiErr;
    }
    return { data: json, latency };
  } catch (err) {
    if (err instanceof Error && (err.name === 'AbortError' || /AbortError|TimeoutError|timed out|fetch failed|network/i.test(err.message))) {
      const tErr = new Error(translateOmieError(err)) as Error & { isTimeout?: boolean; isTransient?: boolean };
      tErr.isTimeout = true;
      tErr.isTransient = true;
      throw tErr;
    }
    throw err;
  } finally {
    clearTimeout(timer);
  }
}

async function logSync(params: {
  operacaoId: string;
  empresaId: string;
  obraId: string | null;
  acao: string;
  direcao: 'diagnostico' | 'ewgest_para_omie' | 'omie_para_ewgest' | 'bidirecional';
  modo: string;
  status: 'sucesso' | 'parcial' | 'erro';
  processados?: number;
  criados?: number;
  atualizados?: number;
  duplicados?: number;
  erros?: number;
  mensagem: string;
  detalhes?: Record<string, unknown>;
  latenciaMs?: number;
  userId: string;
}) {
  assertDbOk(
    await admin.from('ew_omie_sync_historico').upsert(
      {
        operacao_id: params.operacaoId,
        empresa_id: params.empresaId,
        obra_id: params.obraId,
        acao: params.acao,
        direcao: params.direcao,
        modo_operacao: params.modo,
        status: params.status,
        total_processados: params.processados ?? 0,
        total_criados: params.criados ?? 0,
        total_atualizados: params.atualizados ?? 0,
        total_duplicados_ignorados: params.duplicados ?? 0,
        total_erros: params.erros ?? 0,
        mensagem: params.mensagem.slice(0, 500),
        detalhes: params.detalhes ?? {},
        latencia_ms: params.latenciaMs ?? null,
        executado_por: params.userId,
      },
      { onConflict: 'empresa_id,operacao_id', ignoreDuplicates: true },
    ),
    'gravar ew_omie_sync_historico',
  );
  assertDbOk(
    await admin
      .from('ew_omie_conexoes')
      .update({ ultima_sincronizacao_em: new Date().toISOString() })
      .eq('empresa_id', params.empresaId),
    'atualizar ultima_sincronizacao_em',
  );
}

const ACAO_ESTADO_PENDENCIAS = 'pendencias_produtos_estado';
const ACAO_CONCILIACAO_CATALOGO = 'catalogo_produtos_conciliacao';

interface DecisaoProdutoPersistida {
  codigo: string;
  grupo: string;
  descricao: string;
  decisao: 'pendente' | 'ignorado';
  motivo: string;
  categoria_erro: string;
  confirmacao_incerta: boolean;
  vinculo_fornecedor_pendente: boolean;
  atualizado_em: string;
}

interface MarcaConciliacaoCatalogo {
  catalogo_completo: boolean;
  conciliado_em: string;
  paginas_lidas: number;
  total_paginas: number;
  codigos_conciliados: string[];
  codigos_integracao_conciliados: string[];
}

function normalizarCodigoProduto(v: unknown): string {
  return String(v || '').trim().toUpperCase();
}

function tabelaPendenciasAusente(err: unknown): boolean {
  const msg = String((err as { message?: string; code?: string })?.message || err || '');
  const code = String((err as { code?: string })?.code || '');
  return code === '42P01' || /ew_omie_produtos_pendencias/i.test(msg) && /does not exist|n[aã]o existe|Could not find the table/i.test(msg);
}

async function carregarVinculosProdutosEmpresa(empresaId: string): Promise<Record<string, unknown>[]> {
  const { data, error } = await admin
    .from('ew_omie_vinculos')
    .select('ewgest_id,codigo_integracao,omie_id,nome_referencia,status,ultimo_erro,ultima_sync_em')
    .eq('empresa_id', empresaId)
    .eq('entidade', 'produto')
    .limit(5000);
  if (error) throw new Error('Falha ao consultar vínculos de produtos no Supabase: ' + error.message);
  return Array.isArray(data) ? data : [];
}

async function lerFallbackDecisoesObra(empresaId: string, obraId: string): Promise<{ opId: string; detalhes: Record<string, unknown> | null }> {
  const opId = gerarUuidDeterministico(`${empresaId}:${obraId}:${ACAO_ESTADO_PENDENCIAS}`);
  const { data: rowFb, error: errFb } = await admin
    .from('ew_omie_sync_historico')
    .select('detalhes')
    .eq('empresa_id', empresaId)
    .eq('operacao_id', opId)
    .maybeSingle();
  if (errFb) throw new Error('Falha ao consultar estado persistido de pendências: ' + errFb.message);
  return { opId, detalhes: (rowFb?.detalhes as Record<string, unknown> | null) || null };
}

async function carregarDecisoesProdutosObra(
  empresaId: string,
  obraId: string | null,
  codigosSincronizados?: Set<string>,
): Promise<DecisaoProdutoPersistida[]> {
  if (!obraId) return [];
  let lista: DecisaoProdutoPersistida[] = [];
  const { data: rowsTbl, error: errTbl } = await admin
    .from('ew_omie_produtos_pendencias')
    .select('codigo_produto,grupo,descricao,decisao,motivo,categoria_erro,confirmacao_incerta,vinculo_fornecedor_pendente,atualizado_em')
    .eq('empresa_id', empresaId)
    .eq('obra_id', obraId)
    .limit(5000);
  if (!errTbl && Array.isArray(rowsTbl)) {
    const itensTabela = rowsTbl.map((r: Record<string, unknown>) => ({
      codigo: String(r.codigo_produto || '').trim(),
      grupo: String(r.grupo || 'Outros').trim(),
      descricao: String(r.descricao || '').trim(),
      decisao: (r.decisao === 'ignorado' ? 'ignorado' : 'pendente') as 'pendente' | 'ignorado',
      motivo: String(r.motivo || '').trim(),
      categoria_erro: String(r.categoria_erro || '').trim(),
      confirmacao_incerta: r.confirmacao_incerta === true,
      vinculo_fornecedor_pendente: r.vinculo_fornecedor_pendente === true,
      atualizado_em: String(r.atualizado_em || ''),
    }));
    // Preserva e reaproveita decisões ainda não migradas do fallback ew_omie_sync_historico
    const { detalhes: fbDetalhes } = await lerFallbackDecisoesObra(empresaId, obraId);
    lista = mesclarDecisoesComFallback(itensTabela, fbDetalhes) as DecisaoProdutoPersistida[];
  } else if (errTbl && !tabelaPendenciasAusente(errTbl)) {
    throw new Error('Falha ao consultar pendências de produtos: ' + errTbl.message);
  } else {
    const { detalhes: fbDetalhes } = await lerFallbackDecisoesObra(empresaId, obraId);
    lista = mesclarDecisoesComFallback([], fbDetalhes) as DecisaoProdutoPersistida[];
  }
  return filtrarDecisoesProdutosAtivas(lista, codigosSincronizados) as DecisaoProdutoPersistida[];
}

async function salvarDecisoesProdutosObra(
  empresaId: string,
  obraId: string,
  modo: string,
  userId: string,
  atualizacoes: Array<{
    codigo: string;
    grupo?: string;
    descricao?: string;
    decisao: 'pendente' | 'ignorado' | 'remover';
    motivo?: string;
    categoria_erro?: string;
    confirmacao_incerta?: boolean;
    vinculo_fornecedor_pendente?: boolean;
  }>,
  codigosSincronizados?: Set<string>,
): Promise<DecisaoProdutoPersistida[]> {
  const existentes = await carregarDecisoesProdutosObra(empresaId, obraId, codigosSincronizados);
  const mapa = new Map<string, DecisaoProdutoPersistida>();
  for (const item of existentes) {
    mapa.set(normalizarCodigoProduto(item.codigo), item);
  }
  const agora = new Date().toISOString();
  const removerCodigos: string[] = [];
  const upsertMap = new Map<string, DecisaoProdutoPersistida>();

  for (const u of atualizacoes) {
    const cod = String(u.codigo || '').trim();
    const key = normalizarCodigoProduto(cod);
    if (!key) continue;
    const prev = mapa.get(key);
    const jaSinc = Boolean(codigosSincronizados && codigosSincronizados.has(key));
    const vincFornPend = u.decisao === 'remover'
      ? false
      : (u.vinculo_fornecedor_pendente === true
        ? true
        : (jaSinc && prev?.vinculo_fornecedor_pendente === true
          ? true
          : (u.vinculo_fornecedor_pendente === false ? false : Boolean(prev?.vinculo_fornecedor_pendente))));
    const removerPorSinc = Boolean(jaSinc && !vincFornPend);
    if (u.decisao === 'remover' || removerPorSinc) {
      mapa.delete(key);
      upsertMap.delete(key);
      removerCodigos.push(cod);
      continue;
    }
    const reg: DecisaoProdutoPersistida = {
      codigo: cod,
      grupo: String(u.grupo ?? prev?.grupo ?? 'Outros').trim().slice(0, 60),
      descricao: String(u.descricao ?? prev?.descricao ?? '').trim().slice(0, 160),
      decisao: u.decisao === 'ignorado' ? 'ignorado' : 'pendente',
      motivo: String(u.motivo ?? prev?.motivo ?? '').trim().slice(0, 260),
      categoria_erro: String(u.categoria_erro ?? prev?.categoria_erro ?? '').trim().slice(0, 40),
      confirmacao_incerta: u.confirmacao_incerta === true ? true : (u.confirmacao_incerta === false ? false : Boolean(prev?.confirmacao_incerta)),
      vinculo_fornecedor_pendente: vincFornPend,
      atualizado_em: agora,
    };
    mapa.set(key, reg);
    upsertMap.set(key, reg);
  }

  let salvouTabela = false;
  const { opId: opIdFb, detalhes: fbDetalhes } = await lerFallbackDecisoesObra(empresaId, obraId);
  const temFallbackNaoMigrado = Boolean(
    fbDetalhes
    && fbDetalhes.migrado_tabela !== true
    && fbDetalhes.itens
    && typeof fbDetalhes.itens === 'object'
    && Object.keys(fbDetalhes.itens as Record<string, unknown>).length > 0,
  );
  const upsertRows = temFallbackNaoMigrado ? [...mapa.values()] : [...upsertMap.values()];

  if (upsertRows.length || removerCodigos.length || temFallbackNaoMigrado) {
    const probe = await admin
      .from('ew_omie_produtos_pendencias')
      .select('codigo_produto')
      .eq('empresa_id', empresaId)
      .eq('obra_id', obraId)
      .limit(1);
    if (!probe.error) {
      if (upsertRows.length) {
        assertDbOk(
          await admin.from('ew_omie_produtos_pendencias').upsert(
            upsertRows.map(r => ({
              empresa_id: empresaId,
              obra_id: obraId,
              codigo_produto: r.codigo,
              grupo: r.grupo,
              descricao: r.descricao,
              decisao: r.decisao,
              motivo: r.motivo,
              categoria_erro: r.categoria_erro,
              confirmacao_incerta: r.confirmacao_incerta,
              vinculo_fornecedor_pendente: r.vinculo_fornecedor_pendente === true,
              atualizado_por: userId,
              atualizado_em: agora,
            })),
            { onConflict: 'empresa_id,obra_id,codigo_produto' },
          ),
          'salvar ew_omie_produtos_pendencias',
        );
      }
      if (removerCodigos.length) {
        await admin
          .from('ew_omie_produtos_pendencias')
          .delete()
          .eq('empresa_id', empresaId)
          .eq('obra_id', obraId)
          .in('codigo_produto', removerCodigos);
      }
      if (temFallbackNaoMigrado) {
        await admin
          .from('ew_omie_sync_historico')
          .update({ detalhes: { versao: 1, itens: {}, migrado_tabela: true, migrado_em: agora } })
          .eq('empresa_id', empresaId)
          .eq('operacao_id', opIdFb);
      }
      salvouTabela = true;
    } else if (!tabelaPendenciasAusente(probe.error)) {
      throw new Error('Falha ao gravar pendências de produtos: ' + probe.error.message);
    }
  }

  if (!salvouTabela) {
    const itensObj: Record<string, DecisaoProdutoPersistida> = {};
    let totalPendentes = 0;
    for (const [k, v] of mapa.entries()) {
      itensObj[k] = v;
      if (v.decisao === 'pendente') totalPendentes++;
    }
    const modoSeguro = ['simulado', 'homologacao', 'producao'].includes(modo) ? modo : 'homologacao';
    assertDbOk(
      await admin.from('ew_omie_sync_historico').upsert(
        {
          operacao_id: opIdFb,
          empresa_id: empresaId,
          obra_id: obraId,
          acao: ACAO_ESTADO_PENDENCIAS,
          direcao: 'ewgest_para_omie',
          modo_operacao: modoSeguro,
          status: totalPendentes > 0 ? 'parcial' : 'sucesso',
          total_processados: mapa.size,
          total_erros: totalPendentes,
          mensagem: totalPendentes > 0
            ? `${totalPendentes} produto(s) pendente(s) de transmissão para o OMIE.`
            : 'Sem pendências abertas de produtos.',
          detalhes: { versao: 1, itens: itensObj, migrado_tabela: false },
          executado_por: userId,
          executado_em: agora,
        },
        { onConflict: 'empresa_id,operacao_id' },
      ),
      'salvar estado pendencias produtos',
    );
  }

  return [...mapa.values()];
}

async function carregarMarcaConciliacaoCatalogo(empresaId: string, obraId: string): Promise<MarcaConciliacaoCatalogo | null> {
  const opId = gerarUuidDeterministico(`${empresaId}:${obraId}:${ACAO_CONCILIACAO_CATALOGO}`);
  const { data, error } = await admin
    .from('ew_omie_sync_historico')
    .select('detalhes')
    .eq('empresa_id', empresaId)
    .eq('operacao_id', opId)
    .maybeSingle();
  if (error || !data?.detalhes || typeof data.detalhes !== 'object') return null;
  return data.detalhes as MarcaConciliacaoCatalogo;
}

async function salvarMarcaConciliacaoCatalogo(
  empresaId: string,
  obraId: string,
  modo: string,
  userId: string,
  marca: MarcaConciliacaoCatalogo,
): Promise<void> {
  const opId = gerarUuidDeterministico(`${empresaId}:${obraId}:${ACAO_CONCILIACAO_CATALOGO}`);
  const modoSeguro = ['simulado', 'homologacao', 'producao'].includes(modo) ? modo : 'homologacao';
  await admin.from('ew_omie_sync_historico').upsert(
    {
      operacao_id: opId,
      empresa_id: empresaId,
      obra_id: obraId,
      acao: ACAO_CONCILIACAO_CATALOGO,
      direcao: 'omie_para_ewgest',
      modo_operacao: modoSeguro,
      status: marca.catalogo_completo ? 'sucesso' : 'parcial',
      total_processados: marca.codigos_conciliados.length,
      mensagem: marca.catalogo_completo
        ? `Catálogo OMIE conciliado (${marca.paginas_lidas}/${marca.total_paginas} página(s)).`
        : `Leitura parcial do catálogo OMIE (${marca.paginas_lidas}/${marca.total_paginas} página(s)).`,
      detalhes: marca,
      executado_por: userId,
      executado_em: marca.conciliado_em,
    },
    { onConflict: 'empresa_id,operacao_id' },
  );
}

async function listarCatalogoProdutosOmiePaginado(
  creds: { auth_tipo: string; app_key?: string; app_secret?: string; bearer_token?: string },
) {
  return await coletarCatalogoProdutosOmiePaginado(
    (metodo: string, param: Record<string, unknown>) => callOmieApi('/geral/produtos/', metodo, param, creds),
    { registrosPorPagina: REGISTROS_POR_PAGINA_OMIE, maxPaginas: MAX_PAGINAS_CATALOGO_OMIE },
  );
}

Deno.serve(async req => {
  const origin = req.headers.get('origin');
  if (origin && resolveOrigin(origin) !== origin) return reply(403, {error:'Origem não autorizada.'}, origin);
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors(origin) });
  if (req.method !== 'POST') return reply(405, { error: 'Método não permitido.' }, origin);

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return reply(400, { error: 'Corpo JSON inválido.' }, origin);
  }

  const acao = String(body.acao || '').trim();
  const empresaIdReq = isUuid(body.empresa_id) ? String(body.empresa_id) : null;
  const obraId = isUuid(body.obra_id) ? String(body.obra_id) : null;
  const operacaoId = isUuid(body.operacao_id) ? String(body.operacao_id) : crypto.randomUUID();

  let caller;
  try {
    caller = await authenticateCaller(req, empresaIdReq);
  } catch (e) {
    return reply(401, { error: e instanceof Error ? e.message : 'Não autenticado.' }, origin);
  }

  const { empresaId, user, scoped, hasFlag, account } = caller;
  const demoPermitida = demoAutorizada(empresaId, account.nivel_acesso, hasFlag);

  try {
    if (acao === 'status') {
      if (!hasFlag('omie.consultar', 'financeiro.consultar')) {
        return reply(403, { error: 'Sem permissão para consultar integração OMIE.' }, origin);
      }
      const { data, error } = await scoped.rpc('ew_omie_api_status_consultar', {
        p_empresa_id: empresaId,
        p_obra_id: obraId,
      });
      if (error) throw new Error(error.message);
      const produtosVinculados = await carregarVinculosProdutosEmpresa(empresaId);
      const codigosSinc = new Set(
        produtosVinculados
          .filter(v => v.status === 'sincronizado' && Number(v.omie_id) > 0)
          .flatMap(v => [normalizarCodigoProduto(v.ewgest_id), normalizarCodigoProduto(v.codigo_integracao)])
          .filter(Boolean),
      );
      const produtosPendencias = await carregarDecisoesProdutosObra(empresaId, obraId, codigosSinc);
      const historicoFiltrado = Array.isArray(data?.historico)
        ? data.historico.filter((h: Record<string, unknown>) => h?.acao !== ACAO_ESTADO_PENDENCIAS && h?.acao !== ACAO_CONCILIACAO_CATALOGO)
        : [];
      return reply(200, {
        ...data,
        historico: historicoFiltrado,
        produtos_vinculados: produtosVinculados,
        produtos_pendencias: produtosPendencias,
        demo_autorizada: demoPermitida,
      }, origin);
    }

    if (acao === 'salvar_decisoes_produtos') {
      if (!hasFlag('omie.sincronizar', 'omie.configurar')) {
        return reply(403, { error: 'Sem permissão para salvar decisões de pendências OMIE.' }, origin);
      }
      if (!obraId) return reply(400, { error: 'Selecione a obra.' }, origin);
      const obraRow = assertDbOk(
        await scoped.from('obras').select('id').eq('id', obraId).eq('empresa_id', empresaId).maybeSingle(),
        'validar obra para decisoes produtos',
      );
      if (!obraRow?.id) return reply(403, { error: 'Obra indisponível para esta empresa ou usuário.' }, origin);
      const decisoes = Array.isArray(body.decisoes) ? body.decisoes as Array<{
        codigo: string;
        grupo?: string;
        descricao?: string;
        decisao: 'pendente' | 'ignorado' | 'remover';
        motivo?: string;
        categoria_erro?: string;
        confirmacao_incerta?: boolean;
        vinculo_fornecedor_pendente?: boolean;
      }> : [];
      const connRow = assertDbOk(
        await admin.from('ew_omie_conexoes').select('modo_operacao').eq('empresa_id', empresaId).maybeSingle(),
        'consultar modo conexao decisoes',
      );
      const produtosVinculados = await carregarVinculosProdutosEmpresa(empresaId);
      const codigosSinc = new Set(
        produtosVinculados
          .filter(v => v.status === 'sincronizado' && Number(v.omie_id) > 0)
          .flatMap(v => [normalizarCodigoProduto(v.ewgest_id), normalizarCodigoProduto(v.codigo_integracao)])
          .filter(Boolean),
      );
      const produtosPendencias = await salvarDecisoesProdutosObra(
        empresaId,
        obraId,
        String(connRow?.modo_operacao || 'homologacao'),
        user.id,
        decisoes,
        codigosSinc,
      );
      return reply(200, { ok: true, produtos_pendencias: produtosPendencias }, origin);
    }

    if (acao === 'salvar_conexao') {
      if (!hasFlag('omie.configurar_credenciais')) {
        return reply(403, { error: 'Apenas usuários com permissão omie.configurar_credenciais (ADM) podem alterar a conexão OMIE.' }, origin);
      }
      const existente = assertDbOk(
        await admin
          .from('ew_omie_conexoes')
          .select('modo_operacao,auth_tipo,secret_ref,app_key_mascarada,credenciais_cifradas,permitir_escrita_omie')
          .eq('empresa_id', empresaId)
          .maybeSingle(),
        'consultar ew_omie_conexoes existente',
      );

      const k = String(body.app_key || '').trim();
      const s = String(body.app_secret || '').trim();
      const temNovasChaves = Boolean(k || s);
      if (temNovasChaves && (!k || !s)) {
        return reply(400, { error: 'Informe tanto a App Key quanto a App Secret do OMIE.' }, origin);
      }

      let authTipo = temNovasChaves
        ? 'app_key_secret'
        : (['app_key_secret', 'bearer_token', 'supabase_secret'].includes(String(body.auth_tipo || ''))
          ? String(body.auth_tipo)
          : String(existente?.auth_tipo || 'app_key_secret'));
      let secretRef = temNovasChaves
        ? ''
        : (body.secret_ref !== undefined ? normalizarSecretRef(body.secret_ref) : String(existente?.secret_ref || ''));
      if (secretRef && secretRef !== String(existente?.secret_ref || '')) {
        return reply(403,{error:'Referência de credencial não vinculada a esta empresa.'},origin);
      }
      let modo = temNovasChaves
        ? 'producao'
        : (['simulado', 'homologacao', 'producao'].includes(String(body.modo_operacao || ''))
          ? String(body.modo_operacao)
          : String(existente?.modo_operacao || (secretRef ? 'homologacao' : 'producao')));
      const permitirEscrita = modo !== 'simulado' && (body.permitir_escrita_omie === true || (body.permitir_escrita_omie == null && existente?.permitir_escrita_omie === true));

      if (authTipo === 'supabase_secret' && secretRef) {
        secretRef = validarSecretRefPorModo(modo, authTipo, secretRef);
        const suffix = `_${secretRef}`;
        const temBearer = modo === 'producao' && Boolean(Deno.env.get(`OMIE_BEARER_TOKEN${suffix}`));
        const temApp = Boolean(Deno.env.get(`OMIE_APP_KEY${suffix}`) && Deno.env.get(`OMIE_APP_SECRET${suffix}`));
        if (!temBearer && !temApp) {
          return reply(422, { error: `Credenciais OMIE (${secretRef}) não encontradas no servidor.` }, origin);
        }
      }

      let mascarada = String(existente?.app_key_mascarada || '');
      let cifrada = String(existente?.credenciais_cifradas || '');

      if (temNovasChaves) {
        mascarada = maskKey(k);
        cifrada = await encryptCredentials({ app_key: k, app_secret: s });
      } else if (authTipo === 'supabase_secret') {
        mascarada = secretRef ? `SECRET:${secretRef}` : mascarada;
        cifrada = '';
      } else if (!cifrada) {
        return reply(400, { error: 'Informe a App Key e a App Secret do seu aplicativo OMIE para conectar.' }, origin);
      }

      const registro = {
        empresa_id: empresaId,
        modo_operacao: modo,
        auth_tipo: authTipo,
        app_key_mascarada: mascarada,
        secret_ref: secretRef,
        credenciais_cifradas: cifrada,
        permitir_escrita_omie: permitirEscrita,
        bloquear_faturamento_fiscal: true,
        ativo: body.ativo !== false,
        atualizado_por: user.id,
        atualizado_em: new Date().toISOString(),
      };

      // Testa imediatamente as credenciais reais contra o OMIE para confirmar status Conectado/Desconectado
      let testeOk = false;
      let testeMsg = 'Conexão salva. Clique em "Testar conexão" para validar.';
      let testeLat = null as number | null;
      if (modo !== 'simulado') {
        try {
          const creds = await resolveOmieCredentials(registro, modo);
          const { latency } = await callOmieApi('/geral/clientes/', 'ListarClientes', { pagina: 1, registros_por_pagina: 1, apenas_importado_api: 'N' }, creds);
          testeOk = true;
          testeLat = latency;
          testeMsg = `Conectado ao OMIE (${latency} ms)`;
        } catch (err) {
          if (temNovasChaves) return reply(422, {error:'OMIE não confirmou as credenciais. Conexão anterior preservada.'}, origin);
          testeOk = false;
          testeMsg = `Credenciais salvas, mas o OMIE recusou a conexão: ${err instanceof Error ? err.message : String(err)}`;
        }
      }

      assertDbOk(
        await admin.from('ew_omie_conexoes').upsert({
          ...registro,
          ultimo_teste_em: new Date().toISOString(),
          ultimo_teste_ok: testeOk,
          ultimo_teste_mensagem: testeMsg,
          ultimo_teste_latencia_ms: testeLat,
        }),
        'salvar ew_omie_conexoes',
      );
      return reply(200, { ok: true, conectado: testeOk, latencia_ms: testeLat, mensagem: testeMsg }, origin);
    }

    // Todas as ações operacionais abaixo exigem permissão de sincronização
    if (!hasFlag('omie.sincronizar', 'omie.configurar')) {
      return reply(403, { error: 'Seu nível de acesso não possui permissão para sincronizar com a API OMIE.' }, origin);
    }

    // Isolamento estrito por empresa: valida propriedade de obra_id ANTES de qualquer chamada externa ao OMIE
    if (obraId) {
      const obraRow = assertDbOk(
        await scoped
          .from('obras')
          .select('id,empresa_id,arquivada_em')
          .eq('id', obraId)
          .eq('empresa_id', empresaId)
          .maybeSingle(),
        'validar propriedade da obra por empresa',
      );
      if (!obraRow || obraRow.arquivada_em) {
        return reply(403, { error: 'Obra não encontrada na empresa selecionada (acesso negado).' }, origin);
      }
    }

    const connRow = assertDbOk(
      await admin
        .from('ew_omie_conexoes')
        .select('*')
        .eq('empresa_id', empresaId)
        .maybeSingle(),
      'consultar ew_omie_conexoes',
    );

    if (connRow && connRow.ativo === false) {
      return reply(403, { error: 'Conexão OMIE desativada para esta empresa. Reative a configuração segura (ADM) para operar.' }, origin);
    }

    const modo = String(connRow?.modo_operacao || 'simulado');
    if (modo === 'simulado') {
      return reply(200, {
        ok: true,
        simulado: true,
        modo_operacao: 'simulado',
        mensagem: 'Empresa em modo simulado — utilize a simulação guiada ou configure Homologação/Produção no servidor.',
      }, origin);
    }

    // Operação real autorizada tanto em modo 'homologacao' (Aplicativo Teste) quanto 'producao' (Aplicativo Real),
    // conforme credenciais segregadas configuradas pelo ADM de cada empresa.
    // Travas permanentes de emissão fiscal (BLOCKED_FISCAL_CALLS) permanecem 100% ativas em todos os modos.
    if (!['homologacao', 'producao'].includes(modo)) {
      return reply(400, { error: 'Modo de operação OMIE inválido.' }, origin);
    }
    const acoesEscrita = new Set(['cadastrar_cliente_obra', 'cadastrar_obra_projeto', 'cadastrar_produtos_obra', 'enviar_pedido_venda', 'enviar_ordem_servico']);
    if (acoesEscrita.has(acao) && (connRow?.permitir_escrita_omie !== true || connRow?.ultimo_teste_ok !== true)) {
      return reply(403, { error: 'Envio de cadastros/pedidos ao OMIE está desativado para esta empresa. Habilite "Permitir envio ao OMIE" na configuração da conexão.' }, origin);
    }
    const creds = await resolveOmieCredentials(connRow || {}, modo);

    if (acao === 'testar_conexao') {
      try {
        const { latency } = await callOmieApi('/geral/clientes/', 'ListarClientes', { pagina: 1, registros_por_pagina: 1, apenas_importado_api: 'N' }, creds);
        const nomeEmp = modo === 'producao' ? 'OMIE Produção (sem emissão fiscal)' : 'OMIE Aplicativo Teste (Homologação)';
        const cnpjEmp = '';
        const msg = `Conexão OMIE validada (${latency} ms) — ${nomeEmp}`;
        assertDbOk(
          await admin.from('ew_omie_conexoes').update({
            ultimo_teste_em: new Date().toISOString(),
            ultimo_teste_ok: true,
            ultimo_teste_mensagem: msg,
            ultimo_teste_latencia_ms: latency,
            omie_empresa_nome: nomeEmp,
            omie_empresa_cnpj: cnpjEmp,
          }).eq('empresa_id', empresaId),
          'atualizar resultado testar_conexao',
        );
        await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'diagnostico', modo, status: 'sucesso', processados: 1, mensagem: msg, latenciaMs: latency, userId: user.id });
        return reply(200, { ok: true, mensagem: msg, latencia_ms: latency, omie_empresa_nome: nomeEmp, omie_empresa_cnpj: cnpjEmp }, origin);
      } catch (e) {
        const msg = e instanceof Error ? e.message : 'Falha no teste de conexão OMIE.';
        assertDbOk(
          await admin.from('ew_omie_conexoes').update({
            ultimo_teste_em: new Date().toISOString(),
            ultimo_teste_ok: false,
            ultimo_teste_mensagem: msg,
          }).eq('empresa_id', empresaId),
          'atualizar falha testar_conexao',
        );
        await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'diagnostico', modo, status: 'erro', erros: 1, mensagem: msg, userId: user.id });
        return reply(422, { ok: false, error: msg }, origin);
      }
    }

    if (acao === 'sincronizar_clientes_fornecedores') {
      const { data, latency } = await callOmieApi('/geral/clientes/', 'ListarClientes', {
        pagina: Number(body.pagina || 1),
        registros_por_pagina: 50,
        apenas_importado_api: 'N',
      }, creds);
      const lista = (Array.isArray(data.clientes_cadastro) ? data.clientes_cadastro : []) as Array<Record<string, unknown>>;
      const byDoc = new Map<string, Record<string, unknown>>();
      const byNome = new Map<string, Record<string, unknown>>();
      for (const c of lista) {
        const d = onlyDigits(c.cnpj_cpf);
        if (d) byDoc.set(d, c);
        if (c.razao_social) byNome.set(normText(c.razao_social), c);
      }

      // Usa exclusivamente tabelas existentes do EWGEST (ew_fornecedores, obras) + dados voláteis opcionais da sessão no body.
      // Política de privacidade (PR #238): nenhuma tabela de dados pessoais/fiscais de clientes/fornecedores é consultada ou persistida.
      const fornecedores = assertDbOk(
        await scoped.from('ew_fornecedores').select('id,nome').eq('empresa_id', empresaId),
        'consultar ew_fornecedores',
      ) as Array<{ id: string; nome: string }> || [];
      let obrasQ = scoped.from('obras').select('id,cliente').eq('empresa_id', empresaId).is('arquivada_em', null);
      if (obraId) obrasQ = obrasQ.eq('id', obraId);
      const obrasLista = assertDbOk(await obrasQ, 'consultar obras da empresa') as Array<{ id: string; cliente?: string }> || [];

      const obraDadosMem = (body.obra_dados && typeof body.obra_dados === 'object')
        ? (body.obra_dados as Record<string, unknown>)
        : null;
      const fornDadosMem = Array.isArray(body.fornecedores_dados)
        ? (body.fornecedores_dados as Array<Record<string, unknown>>)
        : [];

      let vinculados = 0;
      for (const ob of obrasLista) {
        const docMem = obraId === ob.id && obraDadosMem ? onlyDigits(obraDadosMem.cliente_cnpj_cpf) : '';
        const razaoMem = obraId === ob.id && obraDadosMem ? String(obraDadosMem.cliente_razao_social || '') : '';
        const match = (docMem && byDoc.get(docMem))
          || (razaoMem && byNome.get(normText(razaoMem)))
          || (ob.cliente ? byNome.get(normText(ob.cliente)) : undefined);
        if (!match) continue;
        assertDbOk(
          await admin.from('ew_omie_vinculos').upsert({
            empresa_id: empresaId,
            entidade: 'cliente',
            ewgest_id: String(ob.id),
            codigo_integracao: String(match.codigo_cliente_integracao || codInt('cliente', String(ob.id))),
            omie_id: Number(match.codigo_cliente_omie),
            documento_chave: onlyDigits(match.cnpj_cpf),
            nome_referencia: String(match.razao_social || match.nome_fantasia || ''),
            status: 'sincronizado',
            ultimo_erro: '',
            ultima_sync_em: new Date().toISOString(),
            atualizado_por: user.id,
          }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
          'upsert vinculo cliente',
        );
        vinculados++;
      }

      for (const f of fornecedores) {
        const fd = fornDadosMem.find(x => x.fornecedor_id === f.id || normText(x.fornecedor_nome) === normText(f.nome));
        const match = (fd && onlyDigits(fd.cnpj_cpf) && byDoc.get(onlyDigits(fd.cnpj_cpf))) || byNome.get(normText(fd?.razao_social || f.nome));
        if (!match) continue;
        assertDbOk(
          await admin.from('ew_omie_vinculos').upsert({
            empresa_id: empresaId,
            entidade: 'fornecedor',
            ewgest_id: String(f.id),
            codigo_integracao: String(match.codigo_cliente_integracao || codInt('fornecedor', String(f.id))),
            omie_id: Number(match.codigo_cliente_omie),
            documento_chave: onlyDigits(match.cnpj_cpf),
            nome_referencia: String(match.razao_social || match.nome_fantasia || f.nome),
            status: 'sincronizado',
            ultimo_erro: '',
            ultima_sync_em: new Date().toISOString(),
            atualizado_por: user.id,
          }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
          'upsert vinculo fornecedor',
        );
        vinculados++;
      }

      const msg = `Clientes e fornecedores consultados no OMIE (${lista.length} lido(s), ${vinculados} vínculo(s) conciliado(s)).`;
      await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'bidirecional', modo, status: 'sucesso', processados: lista.length, atualizados: vinculados, mensagem: msg, latenciaMs: latency, userId: user.id });
      return reply(200, { ok: true, mensagem: msg, total_lidos: lista.length, vinculados }, origin);
    }

    if (acao === 'importar_pedidos_compra') {
      const { data: projVinc } = obraId
        ? await admin.from('ew_omie_vinculos').select('omie_id').eq('empresa_id', empresaId).eq('entidade', 'projeto').eq('ewgest_id', obraId).maybeSingle()
        : { data: null };

      const { data, latency } = await callOmieApi('/produtos/pedidocompra/', 'PesquisarPedCompra', {
        nPagina: Number(body.pagina || 1),
        nRegsPorPagina: 50,
        lApenasImportadoApi: false,
      }, creds);

      const lista = (Array.isArray(data.pedidos_pesquisa) ? data.pedidos_pesquisa : []) as Array<Record<string, unknown>>;
      const projFiltro = projVinc?.omie_id ? Number(projVinc.omie_id) : null;
      let importados = 0, duplicados = 0;

      for (const raw of lista) {
        const cab = (raw.cabecalho_consulta || raw.cabecalho || {}) as Record<string, unknown>;
        const nCodPed = Number(cab.nCodPed || 0);
        if (!nCodPed) continue;
        const nCodProj = Number(cab.nCodProj || 0) || null;
        if (projFiltro && nCodProj && nCodProj !== projFiltro) continue;

        const { data: existe } = await admin
          .from('ew_omie_pedidos_compra_importados')
          .select('id')
          .eq('empresa_id', empresaId)
          .eq('omie_n_cod_ped', nCodPed)
          .maybeSingle();
        if (existe) {
          duplicados++;
          continue;
        }
        const itens = Array.isArray(raw.produtos_consulta) ? raw.produtos_consulta : [];
        const valorCent = Math.round(Number(cab.nValorTotal || 0) * 100);
        assertDbOk(
          await admin.from('ew_omie_pedidos_compra_importados').insert({
            empresa_id: empresaId,
            obra_id: obraId,
            omie_n_cod_ped: nCodPed,
            omie_c_cod_int_ped: String(cab.cCodIntPed || ''),
            numero_pedido: String(cab.cNumero || nCodPed),
            omie_n_cod_for: Number(cab.nCodFor || 0) || null,
            fornecedor_nome: String(cab.cNomeFornecedor || ''),
            fornecedor_cnpj: onlyDigits(cab.cCnpjFornecedor),
            omie_n_cod_proj: nCodProj,
            etapa: String(cab.cEtapa || ''),
            valor_total_centavos: valorCent,
            itens,
            situacao: obraId ? 'vinculado_obra' : 'importado',
            payload_resumo: cab,
            importado_por: user.id,
          }),
          'inserir ew_omie_pedidos_compra_importados',
        );
        importados++;
      }

      const msg = `Pedidos de compra consultados no OMIE: ${importados} importado(s) no espelho seguro, ${duplicados} duplicado(s) ignorado(s).`;
      await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'omie_para_ewgest', modo, status: 'sucesso', processados: lista.length, criados: importados, duplicados, mensagem: msg, latenciaMs: latency, userId: user.id });
      return reply(200, { ok: true, mensagem: msg, importados, duplicados }, origin);
    }

    // Sempre validar a obra na empresa com sessão do usuário e RLS.
    if (['cadastrar_cliente_obra','cadastrar_obra_projeto','cadastrar_produtos_obra','enviar_pedido_venda','enviar_ordem_servico'].includes(acao)) {
      if (!obraId) return reply(400, {error: 'Selecione a obra.'}, origin);
      const vinculada = assertDbOk(await scoped.from('obras').select('id').eq('id', obraId).eq('empresa_id', empresaId).maybeSingle(), 'validar obra da empresa');
      if (!vinculada?.id) return reply(403, {error: 'Obra indisponível para esta empresa ou usuário.'}, origin);
    }
    // Ações de escrita no OMIE exigem flag explícita permitir_escrita_omie = true
    if (connRow?.permitir_escrita_omie !== true) {
      return reply(403, {
        error: 'Conexão OMIE está em modo somente leitura. Habilite "Permitir envio ao OMIE" na configuração segura (ADM) após validar a conexão.',
      }, origin);
    }

    if (acao === 'cadastrar_cliente_obra') {
      if (!obraId) throw new Error('Informe obra_id.');
      const payload = body.payload as Record<string, unknown>;
      if (!payload || typeof payload !== 'object') throw new Error('Payload do cliente ausente.');
      const codInt = 'EWGEST-CLI-' + obraId;
      if (String(payload.codigo_cliente_integracao) !== codInt) throw new Error('Código de integração do cliente não corresponde à obra.');
      const existente = assertDbOk(await admin.from('ew_omie_vinculos').select('omie_id,documento_chave').eq('empresa_id',empresaId).eq('entidade','cliente').eq('codigo_integracao',codInt).maybeSingle(), 'verificar cliente já vinculado');
      if (Number(existente?.omie_id)>0) {
        if (onlyDigits(existente?.documento_chave) !== onlyDigits(payload.cnpj_cpf)) throw new Error('Cliente já vinculado com outro documento. Nenhum cadastro alterado.');
        return reply(200,{ok:true,omie_id:existente?.omie_id,mensagem:'Cliente de demonstração já vinculado, preservado sem sobrescrita.'},origin);
      }
      const { data, latency } = await callOmieApi('/geral/clientes/', 'UpsertClienteCpfCnpj', payload, creds);
      const omieId = Number(data.codigo_cliente_omie || 0);
      if (!omieId) throw new Error('OMIE não confirmou o ID do cliente.');
      assertDbOk(
        await admin.from('ew_omie_vinculos').upsert({
          empresa_id: empresaId,
          entidade: 'cliente',
          ewgest_id: obraId,
          codigo_integracao: String(data.codigo_cliente_integracao || payload.codigo_cliente_integracao),
          omie_id: omieId || null,
          documento_chave: onlyDigits(payload.cnpj_cpf),
          nome_referencia: String(payload.razao_social || ''),
          status: 'sincronizado',
          ultimo_erro: '',
          ultima_sync_em: new Date().toISOString(),
          atualizado_por: user.id,
        }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
        'upsert vinculo cliente obra',
      );
      const msg = `Cliente sincronizado no OMIE (ID ${omieId}).`;
      await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'ewgest_para_omie', modo, status: 'sucesso', processados: 1, atualizados: 1, mensagem: msg, latenciaMs: latency, userId: user.id });
      return reply(200, { ok: true, mensagem: msg, omie_id: omieId }, origin);
    }

    if (acao === 'cadastrar_obra_projeto') {
      if (!obraId) throw new Error('Informe obra_id.');
      const payload = { ...(body.payload as Record<string, unknown>) };
      if (!payload || typeof payload !== 'object') throw new Error('Payload do projeto ausente.');
      // OMIE aceita apenas 20 caracteres em codInt de projetos. O servidor deriva
      // a chave a partir da empresa e obra autenticadas, nunca do código livre do cliente.
      const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`projeto:${empresaId}:${obraId}`));
      const codigoCurto = 'EW' + Array.from(new Uint8Array(digest).slice(0, 9), b => b.toString(16).padStart(2, '0')).join('').toUpperCase();
      const vinculo = assertDbOk(await admin.from('ew_omie_vinculos').select('codigo_integracao,omie_id,status').eq('empresa_id', empresaId).eq('entidade', 'projeto').eq('ewgest_id', obraId).maybeSingle(), 'consultar chave do projeto da obra');
      let codIntProj = String(vinculo?.codigo_integracao || codigoCurto);
      if (codIntProj.length > 20) {
        // O código legado nunca poderia ser aceito pela API. Reaproveitar somente
        // a tentativa rejeitada, sem ID remoto; preservar os demais vínculos.
        if (vinculo?.omie_id || vinculo?.status !== 'erro' || codIntProj !== 'EWGEST-OBRA-' + obraId) {
          throw new Error('Vínculo de projeto legado exige conferência; nenhum projeto alterado.');
        }
        const anterior = codIntProj;
        codIntProj = codigoCurto;
        const corrigido = assertDbOk(await admin.from('ew_omie_vinculos').update({ codigo_integracao: codIntProj }).eq('empresa_id', empresaId).eq('entidade', 'projeto').eq('ewgest_id', obraId).eq('codigo_integracao', anterior).eq('status', 'erro').is('omie_id', null).select('codigo_integracao').maybeSingle(), 'corrigir chave rejeitada do projeto');
        if (!corrigido) throw new Error('Vínculo alterado por outra operação; tente novamente.');
      }
      const donoChave = assertDbOk(await admin.from('ew_omie_vinculos').select('ewgest_id').eq('empresa_id', empresaId).eq('entidade', 'projeto').eq('codigo_integracao', codIntProj).maybeSingle(), 'validar titularidade da chave do projeto');
      if (donoChave && String(donoChave.ewgest_id) !== obraId) throw new Error('Chave de integração já associada a outra obra.');
      payload.codInt = codIntProj;
      delete payload.codint;
      delete payload.codigo;
      const permitirAtualizacao = body.permitir_atualizacao === true || body.call === 'AlterarProjeto';

      const lock = await adquirirLockDistribuido(empresaId, 'projeto', codIntProj, obraId, user.id, permitirAtualizacao);
      let errMsgLock: string | undefined;
      try {
        if (lock.preservadoSemSobrescrita && lock.existenteOmieId) {
          const msg = `Projeto da obra já sincronizado no OMIE (ID ${lock.existenteOmieId}) preservado sem sobrescrita.`;
          await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'ewgest_para_omie', modo, status: 'sucesso', processados: 1, duplicados: 1, mensagem: msg, userId: user.id });
          return reply(200, { ok: true, mensagem: msg, omie_id: lock.existenteOmieId, reconciliado_idempotente: true, preservado_sem_sobrescrita: true }, origin);
        }

        let callName = permitirAtualizacao && lock.existenteOmieId ? 'AlterarProjeto' : 'IncluirProjeto';
        if (lock.existenteOmieId) payload.codigo = lock.existenteOmieId;
        let reconciliadoIdempotente = false;

        if (callName === 'IncluirProjeto') {
          try {
            const { data: consultaProj } = await callOmieApi('/geral/projetos/', 'ConsultarProjeto', { codInt: codIntProj }, creds);
            const omieProjRemoto = Number(consultaProj?.codigo || 0);
            if (omieProjRemoto > 0) {
              assertDbOk(
                await admin.from('ew_omie_vinculos').upsert({
                  empresa_id: empresaId, entidade: 'projeto', ewgest_id: obraId, codigo_integracao: codIntProj,
                  omie_id: omieProjRemoto, nome_referencia: String(consultaProj?.nome || payload.nome || ''),
                  status: 'sincronizado', ultimo_erro: '', ultima_sync_em: new Date().toISOString(), atualizado_por: user.id,
                }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
                'reconciliar vinculo projeto existente',
              );
              if (!permitirAtualizacao) {
                const msg = `Obra já existente no OMIE como Projeto (ID ${omieProjRemoto}) reconciliada e preservada sem sobrescrita.`;
                await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'ewgest_para_omie', modo, status: 'sucesso', processados: 1, duplicados: 1, mensagem: msg, userId: user.id });
                return reply(200, { ok: true, mensagem: msg, omie_id: omieProjRemoto, reconciliado_idempotente: true, preservado_sem_sobrescrita: true }, origin);
              }
              payload.codigo = omieProjRemoto;
              callName = 'AlterarProjeto';
              reconciliadoIdempotente = true;
            }
          } catch (errConsulta) {
            if (!ehAusenciaConfirmadaOmie(errConsulta)) {
              throw new Error('Não foi possível confirmar existência prévia do Projeto no OMIE (inclusão abortada para evitar duplicidade): ' + (errConsulta instanceof Error ? errConsulta.message : String(errConsulta)));
            }
          }
        }

        const { data, latency } = await callOmieApi('/geral/projetos/', callName, payload, creds);
        const omieId = Number(data.codigo || payload.codigo || 0);
        if (!omieId) throw new Error('OMIE não confirmou o ID do projeto.');
        assertDbOk(
          await admin.from('ew_omie_vinculos').upsert({
            empresa_id: empresaId,
            entidade: 'projeto',
            ewgest_id: obraId,
            codigo_integracao: codIntProj,
            omie_id: omieId || null,
            nome_referencia: String(payload.nome || ''),
            status: 'sincronizado',
            ultimo_erro: '',
            ultima_sync_em: new Date().toISOString(),
            atualizado_por: user.id,
          }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
          'upsert vinculo projeto',
        );
        const msg = reconciliadoIdempotente
          ? `Projeto da obra atualizado no OMIE (ID ${omieId}).`
          : `Obra sincronizada como Projeto no OMIE (ID ${omieId}).`;
        await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'ewgest_para_omie', modo, status: 'sucesso', processados: 1, criados: callName === 'IncluirProjeto' ? 1 : 0, atualizados: callName === 'AlterarProjeto' ? 1 : 0, duplicados: reconciliadoIdempotente ? 1 : 0, mensagem: msg, latenciaMs: latency, userId: user.id });
        return reply(200, { ok: true, mensagem: msg, omie_id: omieId, reconciliado_idempotente: reconciliadoIdempotente }, origin);
      } catch (e) {
        errMsgLock = e instanceof Error ? e.message : String(e);
        throw e;
      } finally {
        await lock.liberacao(errMsgLock);
      }
    }

    if (acao === 'enviar_ordem_servico') {
      if (!obraId) throw new Error('Informe obra_id.');
      const payload = { ...(body.payload as Record<string, unknown>) };
      const cab = { ...((payload?.Cabecalho || {}) as Record<string, unknown>) };
      payload.Cabecalho = cab;
      const codIntOs = String(cab.cCodIntOS || '').trim();
      if (!codIntOs) throw new Error('cCodIntOS obrigatório para controle anti-duplicidade.');
      // Garante etapa inicial sem faturamento/NFS-e
      cab.cEtapa = '10';
      const permitirAtualizacao = body.permitir_atualizacao === true || body.call === 'AlterarOS';

      const servs = Array.isArray(payload.ServicosPrestados) ? payload.ServicosPrestados : [];
      const firstServ = (servs[0] || {}) as Record<string, unknown>;
      // Soma integral de TODOS os itens de ServicosPrestados (nunca apenas o primeiro item)
      const valorCentTotalOs = calcularTotalCentavosOs(servs);

      const lock = await adquirirLockDistribuido(empresaId, 'ordem_servico', codIntOs, obraId, user.id, permitirAtualizacao);
      let errMsgLock: string | undefined;
      try {
        if (lock.preservadoSemSobrescrita && lock.existenteOmieId) {
          const msg = `Ordem de Serviço já sincronizada no OMIE (ID ${lock.existenteOmieId}) preservada sem sobrescrita (reenvio idempotente).`;
          await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'ewgest_para_omie', modo, status: 'sucesso', processados: 1, duplicados: 1, mensagem: msg, userId: user.id });
          return reply(200, { ok: true, mensagem: msg, omie_n_cod_os: lock.existenteOmieId, reconciliado_idempotente: true, preservado_sem_sobrescrita: true }, origin);
        }

        let callName = permitirAtualizacao && lock.existenteOmieId ? 'AlterarOS' : 'IncluirOS';
        if (lock.existenteOmieId) cab.nCodOS = lock.existenteOmieId;

        // Idempotência no servidor: protege contra timeout/abort no navegador após envio já recebido pelo OMIE.
        // Distingue ausência confirmada de timeout/erro de consulta; nunca sobrescreve sem permitirAtualizacao=true.
        let reconciliadoIdempotente = false;
        if (callName === 'IncluirOS') {
          const osLocal = assertDbOk(
            await admin
              .from('ew_omie_ordens_servico_envios')
              .select('omie_n_cod_os,omie_c_num_os')
              .eq('empresa_id', empresaId)
              .eq('c_cod_int_os', codIntOs)
              .maybeSingle(),
            'consultar ew_omie_ordens_servico_envios local',
          );
          if (Number(osLocal?.omie_n_cod_os || 0) > 0) {
            const omieExist = Number(osLocal!.omie_n_cod_os);
            const numExist = String(osLocal?.omie_c_num_os || '');
            assertDbOk(
              await admin.from('ew_omie_vinculos').upsert({
                empresa_id: empresaId, entidade: 'ordem_servico', ewgest_id: obraId, codigo_integracao: codIntOs,
                omie_id: omieExist, documento_chave: numExist, nome_referencia: `${numExist || codIntOs}`,
                status: 'sincronizado', ultimo_erro: '', ultima_sync_em: new Date().toISOString(), atualizado_por: user.id,
              }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
              'reconciliar vinculo OS local',
            );
            if (!permitirAtualizacao) {
              const msg = `Ordem de Serviço ${numExist || omieExist} já registrada localmente preservada sem sobrescrita.`;
              await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'ewgest_para_omie', modo, status: 'sucesso', processados: 1, duplicados: 1, mensagem: msg, userId: user.id });
              return reply(200, { ok: true, mensagem: msg, omie_n_cod_os: omieExist, omie_c_num_os: numExist, reconciliado_idempotente: true, preservado_sem_sobrescrita: true }, origin);
            }
            cab.nCodOS = omieExist;
            callName = 'AlterarOS';
            reconciliadoIdempotente = true;
          } else {
            try {
              const { data: consultaOs } = await callOmieApi('/servicos/os/', 'ConsultarOS', { cCodIntOS: codIntOs }, creds);
              const cabRemoto = (consultaOs?.Cabecalho || {}) as Record<string, unknown>;
              const omieOsRemoto = Number(cabRemoto.nCodOS || consultaOs?.nCodOS || 0);
              const numOsRemoto = String(cabRemoto.cNumOS || consultaOs?.cNumOS || '');
              if (omieOsRemoto > 0) {
                assertDbOk(
                  await admin.from('ew_omie_vinculos').upsert({
                    empresa_id: empresaId, entidade: 'ordem_servico', ewgest_id: obraId, codigo_integracao: codIntOs,
                    omie_id: omieOsRemoto, documento_chave: numOsRemoto, nome_referencia: `${numOsRemoto || codIntOs}`,
                    status: 'sincronizado', ultimo_erro: '', ultima_sync_em: new Date().toISOString(), atualizado_por: user.id,
                  }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
                  'reconciliar vinculo OS remota',
                );
                assertDbOk(
                  await admin.from('ew_omie_ordens_servico_envios').upsert({
                    empresa_id: empresaId, obra_id: obraId, c_cod_int_os: codIntOs,
                    omie_n_cod_os: omieOsRemoto, omie_c_num_os: numOsRemoto, etapa: String(cabRemoto.cEtapa || '10'),
                    valor_total_centavos: valorCentTotalOs, descricao_servico: String(firstServ.cDescServ || ''),
                    faturamento_bloqueado: true, status: 'enviada',
                    mensagem_retorno: 'OS já existente no OMIE reconciliada sem sobrescrita.',
                    payload_resumo: { cCodIntOS: codIntOs, nCodOS: omieOsRemoto, cNumOS: numOsRemoto, reconciliado_idempotente: true },
                    enviado_por: user.id, atualizado_em: new Date().toISOString(),
                  }, { onConflict: 'empresa_id,c_cod_int_os' }),
                  'reconciliar envio OS remota',
                );
                if (!permitirAtualizacao) {
                  const msg = `Ordem de Serviço ${numOsRemoto || omieOsRemoto} já existente no OMIE reconciliada e preservada sem sobrescrita.`;
                  await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'ewgest_para_omie', modo, status: 'sucesso', processados: 1, duplicados: 1, mensagem: msg, userId: user.id });
                  return reply(200, { ok: true, mensagem: msg, omie_n_cod_os: omieOsRemoto, omie_c_num_os: numOsRemoto, reconciliado_idempotente: true, preservado_sem_sobrescrita: true }, origin);
                }
                cab.nCodOS = omieOsRemoto;
                callName = 'AlterarOS';
                reconciliadoIdempotente = true;
              }
            } catch (errConsulta) {
              if (!ehAusenciaConfirmadaOmie(errConsulta)) {
                throw new Error('Não foi possível confirmar existência prévia da OS no OMIE (inclusão abortada para evitar duplicidade): ' + (errConsulta instanceof Error ? errConsulta.message : String(errConsulta)));
              }
            }
          }
        }

        const { data, latency } = await callOmieApi('/servicos/os/', callName, payload, creds);
        const omieOsId = Number(data.nCodOS || cab.nCodOS || 0);
        if (!omieOsId) throw new Error('OMIE não confirmou o ID da OS.');
        const numOs = String(data.cNumOS || '');

        assertDbOk(
          await admin.from('ew_omie_ordens_servico_envios').upsert({
            empresa_id: empresaId,
            obra_id: obraId,
            c_cod_int_os: codIntOs,
            omie_n_cod_os: omieOsId || null,
            omie_c_num_os: numOs,
            etapa: '10',
            valor_total_centavos: valorCentTotalOs,
            descricao_servico: String(firstServ.cDescServ || ''),
            faturamento_bloqueado: true,
            status: callName === 'AlterarOS' ? 'atualizada' : 'enviada',
            mensagem_retorno: String(data.cDescStatus || 'OS enviada em etapa inicial (sem faturamento).'),
            payload_resumo: { cCodIntOS: codIntOs, nCodOS: omieOsId, cNumOS: numOs, total_itens: servs.length, reconciliado_idempotente: reconciliadoIdempotente },
            enviado_por: user.id,
            atualizado_em: new Date().toISOString(),
          }, { onConflict: 'empresa_id,c_cod_int_os' }),
          'upsert ew_omie_ordens_servico_envios',
        );

        assertDbOk(
          await admin.from('ew_omie_vinculos').upsert({
            empresa_id: empresaId,
            entidade: 'ordem_servico',
            ewgest_id: obraId,
            codigo_integracao: codIntOs,
            omie_id: omieOsId || null,
            documento_chave: numOs,
            nome_referencia: `${numOs || codIntOs}`,
            status: 'sincronizado',
            ultimo_erro: '',
            ultima_sync_em: new Date().toISOString(),
            atualizado_por: user.id,
          }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
          'upsert vinculo ordem_servico',
        );

        const msg = reconciliadoIdempotente
          ? `Ordem de Serviço ${numOs || omieOsId} atualizada no OMIE (etapa inicial, sem faturamento/NFS-e).`
          : `Ordem de Serviço ${numOs || omieOsId} enviada ao OMIE em etapa inicial (sem faturamento/NFS-e).`;
        await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'ewgest_para_omie', modo, status: 'sucesso', processados: 1, criados: callName === 'IncluirOS' ? 1 : 0, atualizados: callName === 'AlterarOS' ? 1 : 0, duplicados: reconciliadoIdempotente ? 1 : 0, mensagem: msg, latenciaMs: latency, userId: user.id });
        return reply(200, { ok: true, mensagem: msg, omie_n_cod_os: omieOsId, omie_c_num_os: numOs, valor_total_centavos: valorCentTotalOs, reconciliado_idempotente: reconciliadoIdempotente }, origin);
      } catch (e) {
        errMsgLock = e instanceof Error ? e.message : String(e);
        throw e;
      } finally {
        await lock.liberacao(errMsgLock);
      }
    }

    if (acao === 'cadastrar_produtos_obra') {
      if (!obraId) throw new Error('Informe obra_id.');
      const itens = Array.isArray(body.itens) ? body.itens as Record<string, unknown>[] : [];
      if (!itens.length) throw new Error('Nenhum produto com NCM confirmado informado.');
      const itensLote = itens.slice(0, 200);
      const gruposPorCodigo = new Map<string, string>();
      const descPorCodigo = new Map<string, string>();
      const incertosSolicitados = new Set<string>(
        Array.isArray(body.codigos_incertos)
          ? (body.codigos_incertos as unknown[]).map(c => normalizarCodigoProduto(c)).filter(Boolean)
          : [],
      );
      for (const raw of itensLote) {
        const codKey = normalizarCodigoProduto(raw.codigo || raw.codigo_produto_integracao);
        if (codKey) {
          if (raw._grupo) gruposPorCodigo.set(codKey, String(raw._grupo));
          if (raw.descricao) descPorCodigo.set(codKey, String(raw.descricao));
          if (raw._confirmacao_incerta === true) incertosSolicitados.add(codKey);
        }
      }

      // Todos os códigos da obra (enviados no 1º lote) para conciliar antecipadamente
      // inclusive itens existentes após o 1º lote de 20 e persistir lotes futuros no servidor
      // (protegendo contra fechamento do navegador e preservando vínculos Produto × Fornecedor pendentes).
      const temTodosCodigosObra = Array.isArray(body.todos_codigos_obra) && body.todos_codigos_obra.length > 0;
      const todosCodigosObra: Array<{ codigo: string; codigo_integracao: string; grupo: string; descricao: string; requer_vinculo_fornecedor: boolean }> = [];
      const codigosObraVistos = new Set<string>();
      const requerFornecedorObraSet = new Set<string>();
      const addCodigoObra = (codigoRaw: unknown, codIntRaw: unknown, descRaw: unknown, grupoRaw?: unknown, requerFornRaw?: unknown) => {
        const codigo = String(codigoRaw || '').trim();
        const codigo_integracao = String(codIntRaw || '').trim();
        const key = normalizarCodigoProduto(codigo_integracao || codigo);
        if (!key || codigosObraVistos.has(key)) return;
        codigosObraVistos.add(key);
        const requerForn = requerFornRaw === true;
        if (requerForn && codigo) requerFornecedorObraSet.add(normalizarCodigoProduto(codigo));
        todosCodigosObra.push({
          codigo,
          codigo_integracao,
          grupo: String(grupoRaw || gruposPorCodigo.get(normalizarCodigoProduto(codigo)) || 'Outros').trim(),
          descricao: String(descRaw || codigo || '').trim(),
          requer_vinculo_fornecedor: requerForn,
        });
      };
      for (const raw of itensLote) {
        addCodigoObra(raw.codigo, raw.codigo_produto_integracao, raw.descricao, raw._grupo, false);
      }
      if (temTodosCodigosObra) {
        for (const c of (body.todos_codigos_obra as Array<Record<string, unknown>>).slice(0, 1000)) {
          addCodigoObra(c?.codigo, c?.codigo_integracao || c?.codigo_produto_integracao, c?.descricao, c?.grupo, c?.requer_vinculo_fornecedor === true);
        }
      }

      // O Omie aceita CFOP de entrada no vínculo Produto × Fornecedor, nunca em IncluirProduto.
      const compras: {codigo:string;cfop:string;fornecedor:string;ref:string}[] = [];
      if (body.incluir_fornecedores === true) {
        const {data:cfg,error} = await scoped.rpc('ew_omie_consultar',{p_empresa_id:empresaId,p_obra_id:obraId});
        if (error || !Array.isArray(cfg?.equivalencias)) throw Error('Não foi possível conferir os parâmetros fiscais da empresa.');
        for (const eq of cfg.equivalencias as Array<Record<string, unknown>>) {
          if (eq?.tipo !== 'tipologia_produto' || typeof eq?.chave_ewgest !== 'string' || !eq.chave_ewgest.startsWith('@FISCAL1:P:') || !eq?.observacao) continue;
          try {
            const rf = JSON.parse(String(eq.observacao));
            if (rf?.ativo === true && rf?.forn) {
              requerFornecedorObraSet.add(normalizarCodigoProduto(eq.chave_ewgest.slice('@FISCAL1:P:'.length)));
            }
          } catch { /* regra malformada ignorada na detecção antecipada */ }
        }
        for (const raw of itensLote) {
          const codigo = String(raw.codigo || '').trim();
          const eq = cfg.equivalencias.find((e: Record<string,unknown>) => e.tipo==='tipologia_produto' && e.chave_ewgest==='@FISCAL1:P:'+codigo.toUpperCase());
          if (!eq?.observacao) continue;
          const r = JSON.parse(eq.observacao);
          if (r.ativo !== true || !r.forn) continue;
          if (String(eq.ncm)!==String(raw.ncm) || !/^[123]\d{3}$/.test(r.cfop) || !String(r.ref||'').trim() || String(r.ref).length>60)
            throw Error('Recarregue a classificação fiscal de '+codigo+' antes do envio.');
          compras.push({codigo,cfop:r.cfop,fornecedor:r.forn,ref:r.ref});
          requerFornecedorObraSet.add(normalizarCodigoProduto(codigo));
        }
      }

      const permitirAtualizacao = body.permitir_atualizacao === true;
      const pacingMs = Math.max(0, Math.min(1000, Number(body.pacing_ms ?? 200) || 0));

      // 1. Aproveitar vínculos já sincronizados no Supabase (0 chamadas OMIE para itens já existentes)
      const vinculosLocais = await carregarVinculosProdutosEmpresa(empresaId);
      const vinculosPorCodInt = new Map<string, number>();
      const vinculosPorCodigo = new Map<string, number>();
      for (const v of vinculosLocais) {
        const omieId = Number(v.omie_id || 0);
        if (v.status !== 'sincronizado' || !Number.isSafeInteger(omieId) || omieId <= 0) continue;
        const ci = normalizarCodigoProduto(v.codigo_integracao);
        const ew = normalizarCodigoProduto(v.ewgest_id);
        if (ci) vinculosPorCodInt.set(ci, omieId);
        if (ew) vinculosPorCodigo.set(ew, omieId);
      }

      // Verificar quais itens do lote atual ainda não têm vínculo confirmado no Supabase
      const itensNaoVinculadosLote = itensLote.filter(raw => {
        const ci = normalizarCodigoProduto(raw.codigo_produto_integracao);
        const cd = normalizarCodigoProduto(raw.codigo);
        return !(vinculosPorCodInt.get(ci) || vinculosPorCodigo.get(cd));
      });

      // 2. Listagem paginada do catálogo OMIE (ListarProdutosResumido, 100/página) e conciliação no servidor.
      // Compatibilidade com IncluirProdutosPorLote (/geral/produtos/): embora o método exista na API OMIE,
      // seu retorno de lote (lote/cCodStatus/cDesStatus) não fornece o codigo_produto individual por item
      // nem isolamento granular de erros cadastrais necessários para gravar ew_omie_vinculos, vincular
      // IncluirProdutoFornecedor e prevenir duplicidades com segurança; por isso a inclusão efetiva de
      // itens inéditos utiliza IncluirProduto após a conciliação paginada do catálogo.
      let catalogoRemoto: Awaited<ReturnType<typeof listarCatalogoProdutosOmiePaginado>> = {
        ...indexarCatalogoProdutosOmie([]),
        completo: false,
        truncado: false,
        falhou: false,
        paginasLidas: 0,
        totalPaginas: 0,
        registrosPorPagina: REGISTROS_POR_PAGINA_OMIE,
        erro: null,
        erroInterrupcao: null,
      };
      let catalogoCompleto = false;
      let motivoInterrupcao = '';
      let categoriaInterrupcao = '';
      let interrompido = false;
      const reconciliadosNoCatalogoAgora = new Set<string>();

      if (itensNaoVinculadosLote.length > 0) {
        // Verifica marca de conciliação persistida no servidor (nunca confia isoladamente em flag do navegador)
        const marcaServidor = await carregarMarcaConciliacaoCatalogo(empresaId, obraId);
        const cobertoNoServidor = reconciliacaoCatalogoCobreLote(marcaServidor, itensNaoVinculadosLote);
        if (cobertoNoServidor) {
          catalogoCompleto = true;
        } else {
          catalogoRemoto = await listarCatalogoProdutosOmiePaginado(creds);
          catalogoCompleto = catalogoRemoto.completo === true;

          // Concilia e persiste no Supabase TODOS os produtos da obra encontrados no catálogo
          // (inclusive itens após o 1º lote de 20), evitando perda do catálogo entre chamadas.
          const encontradosObra = conciliarCodigosObraNoCatalogo(catalogoRemoto, todosCodigosObra);
          if (encontradosObra.length > 0) {
            const agoraSync = new Date().toISOString();
            const novosVinculos = encontradosObra.filter(e => {
              const kInt = normalizarCodigoProduto(e.codigo_integracao);
              const kCod = normalizarCodigoProduto(e.codigo);
              return !(vinculosPorCodInt.get(kInt) || vinculosPorCodigo.get(kCod));
            });
            if (novosVinculos.length > 0) {
              assertDbOk(
                await admin.from('ew_omie_vinculos').upsert(
                  novosVinculos.map(e => ({
                    empresa_id: empresaId,
                    entidade: 'produto',
                    ewgest_id: e.codigo || e.codigo_integracao,
                    codigo_integracao: e.codigo_integracao,
                    omie_id: e.omie_id,
                    nome_referencia: e.descricao,
                    status: 'sincronizado',
                    ultimo_erro: '',
                    ultima_sync_em: agoraSync,
                    atualizado_por: user.id,
                  })),
                  { onConflict: 'empresa_id,entidade,codigo_integracao' },
                ),
                'reconciliar vinculos obra no catalogo omie',
              );
            }
            for (const e of encontradosObra) {
              const kInt = normalizarCodigoProduto(e.codigo_integracao);
              const kCod = normalizarCodigoProduto(e.codigo);
              if (kInt) {
                vinculosPorCodInt.set(kInt, e.omie_id);
                reconciliadosNoCatalogoAgora.add(kInt);
              }
              if (kCod) {
                vinculosPorCodigo.set(kCod, e.omie_id);
                reconciliadosNoCatalogoAgora.add(kCod);
              }
            }
          }

          if (catalogoCompleto) {
            try {
              await salvarMarcaConciliacaoCatalogo(empresaId, obraId, modo, user.id, {
                catalogo_completo: true,
                conciliado_em: new Date().toISOString(),
                paginas_lidas: catalogoRemoto.paginasLidas,
                total_paginas: catalogoRemoto.totalPaginas,
                codigos_conciliados: todosCodigosObra.map(x => normalizarCodigoProduto(x.codigo)).filter(Boolean),
                codigos_integracao_conciliados: todosCodigosObra.map(x => normalizarCodigoProduto(x.codigo_integracao)).filter(Boolean),
              });
            } catch {
              // Não bloqueia envio se a gravação da marca auxiliar falhar
            }
          }

          if (catalogoRemoto.erroInterrupcao) {
            const cls = classificarErroOmie(catalogoRemoto.erroInterrupcao);
            interrompido = true;
            motivoInterrupcao = cls.mensagemSimples;
            categoriaInterrupcao = cls.categoria;
          }
        }
      }

      let criados = 0;
      let atualizados = 0;
      let reconciliados = 0;
      let chamadasEscrita = 0;
      const resultados: Record<string, unknown>[] = [];
      const rejeitados: Record<string, unknown>[] = [];
      const incertos: Record<string, unknown>[] = [];
      const restantes: Record<string, unknown>[] = [];

      for (let idx = 0; idx < itensLote.length; idx++) {
        const raw = itensLote[idx];
        const codigo = String(raw.codigo || raw.codigo_produto_integracao || '').trim();
        const codKey = normalizarCodigoProduto(codigo);
        const grupo = String(raw._grupo || gruposPorCodigo.get(codKey) || 'Outros');
        const descricao = String(raw.descricao || descPorCodigo.get(codKey) || codigo);

        if (interrompido) {
          restantes.push({ codigo, grupo, descricao, motivo: motivoInterrupcao || 'Envio interrompido antes deste produto.' });
          continue;
        }

        const payload: Record<string, unknown> = { ...raw };
        delete payload._grupo;
        delete payload._confirmacao_incerta;
        const codIntProd = String(payload.codigo_produto_integracao || '').trim();
        const codIntKey = normalizarCodigoProduto(codIntProd);
        const ncm = String(payload.ncm || '').replace(/\D+/g, '');
        if (!codIntProd) {
          rejeitados.push({ codigo, grupo, descricao, motivo: 'Código de integração obrigatório não informado.', categoria_erro: 'erro_cadastral' });
          continue;
        }
        if (!/^\d{8}$/.test(ncm)) {
          rejeitados.push({ codigo, grupo, descricao, motivo: `NCM fiscal não confirmado (8 dígitos) para o produto ${codigo}.`, categoria_erro: 'erro_cadastral' });
          continue;
        }
        payload.ncm = ncm;

        // 2a. Checagem rápida em memória nos vínculos já sincronizados (Supabase ou catálogo conciliado agora)
        const omieIdLocal = vinculosPorCodInt.get(codIntKey) || vinculosPorCodigo.get(codKey) || 0;
        if (omieIdLocal > 0 && !permitirAtualizacao) {
          reconciliados++;
          const origemRec = (reconciliadosNoCatalogoAgora.has(codIntKey) || reconciliadosNoCatalogoAgora.has(codKey))
            ? 'catalogo_omie'
            : 'supabase';
          resultados.push({ codigo, grupo, omie_id: omieIdLocal, call: 'Preservado', origem_reconciliacao: origemRec, reconciliado_idempotente: true, preservado_sem_sobrescrita: true });
          continue;
        }
        if (omieIdLocal > 0 && permitirAtualizacao) {
          payload.codigo_produto = omieIdLocal;
        }

        const lock = await adquirirLockDistribuido(empresaId, 'produto', codIntProd, codigo || codIntProd, user.id, permitirAtualizacao);
        let errMsgLock: string | undefined;
        try {
          if (lock.preservadoSemSobrescrita && lock.existenteOmieId) {
            reconciliados++;
            resultados.push({ codigo, grupo, omie_id: lock.existenteOmieId, call: 'Preservado', origem_reconciliacao: 'lock', reconciliado_idempotente: true, preservado_sem_sobrescrita: true });
            continue;
          }
          let callName = (permitirAtualizacao && (payload.codigo_produto || lock.existenteOmieId)) ? 'AlterarProduto' : 'IncluirProduto';
          if (lock.existenteOmieId) payload.codigo_produto = lock.existenteOmieId;
          let reconciliado = false;

          // 2b. Reconciliação pontual via ConsultarProduto SOMENTE quando:
          // - o item teve confirmação incerta anterior, OU
          // - o catálogo paginado não pôde ser lido integralmente (incompleto/truncado/falha).
          const precisaVerificacaoPontual = callName === 'IncluirProduto' && (incertosSolicitados.has(codKey) || !catalogoCompleto);
          if (precisaVerificacaoPontual) {
            try {
              const { data: prodRemoto } = await callOmieApi('/geral/produtos/', 'ConsultarProduto', { codigo_produto_integracao: codIntProd }, creds);
              const omieProdRemoto = Number(prodRemoto?.codigo_produto || 0);
              if (omieProdRemoto > 0) {
                assertDbOk(
                  await admin.from('ew_omie_vinculos').upsert({
                    empresa_id: empresaId, entidade: 'produto', ewgest_id: codigo || codIntProd,
                    codigo_integracao: codIntProd, omie_id: omieProdRemoto, nome_referencia: String(prodRemoto?.descricao || descricao),
                    status: 'sincronizado', ultimo_erro: '', ultima_sync_em: new Date().toISOString(), atualizado_por: user.id,
                  }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
                  'reconciliar vinculo produto pontual',
                );
                vinculosPorCodInt.set(codIntKey, omieProdRemoto);
                vinculosPorCodigo.set(codKey, omieProdRemoto);
                if (!permitirAtualizacao) {
                  reconciliados++;
                  resultados.push({ codigo, grupo, omie_id: omieProdRemoto, call: 'Preservado', origem_reconciliacao: incertosSolicitados.has(codKey) ? 'reconciliacao_incerta' : 'catalogo_incompleto_consulta', reconciliado_idempotente: true, preservado_sem_sobrescrita: true });
                  continue;
                }
                payload.codigo_produto = omieProdRemoto;
                callName = 'AlterarProduto';
                reconciliado = true;
              }
            } catch (errConsulta) {
              if (!ehAusenciaConfirmadaOmie(errConsulta)) {
                const clsCons = classificarErroOmie(errConsulta);
                errMsgLock = clsCons.mensagemSimples;
                if (clsCons.interromperLote) {
                  interrompido = true;
                  motivoInterrupcao = clsCons.mensagemSimples;
                  categoriaInterrupcao = clsCons.categoria;
                }
                incertos.push({ codigo, grupo, descricao, motivo: clsCons.mensagemSimples, categoria_erro: clsCons.categoria, confirmacao_incerta: true });
                continue;
              }
            }
          }

          if (chamadasEscrita > 0 && pacingMs > 0) {
            await new Promise(resolve => setTimeout(resolve, pacingMs));
          }
          chamadasEscrita++;

          const { data } = await callOmieApi('/geral/produtos/', callName, payload, creds);
          const omieProdId = Number(data.codigo_produto || payload.codigo_produto || 0);
          if (!omieProdId) {
            rejeitados.push({ codigo, grupo, descricao, motivo: 'OMIE não confirmou o identificador do produto.', categoria_erro: 'erro_cadastral' });
            errMsgLock = 'OMIE não confirmou o ID do produto.';
            continue;
          }
          if (callName === 'IncluirProduto') criados++; else atualizados++;
          if (reconciliado) reconciliados++;
          assertDbOk(
            await admin.from('ew_omie_vinculos').upsert({
              empresa_id: empresaId,
              entidade: 'produto',
              ewgest_id: codigo || codIntProd,
              codigo_integracao: codIntProd,
              omie_id: omieProdId || null,
              nome_referencia: descricao,
              status: 'sincronizado',
              ultimo_erro: '',
              ultima_sync_em: new Date().toISOString(),
              atualizado_por: user.id,
            }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
            'upsert vinculo produto',
          );
          vinculosPorCodInt.set(codIntKey, omieProdId);
          vinculosPorCodigo.set(codKey, omieProdId);
          resultados.push({ codigo, grupo, omie_id: omieProdId, call: callName, reconciliado_idempotente: reconciliado });
        } catch (e) {
          const cls = classificarErroOmie(e);
          errMsgLock = cls.mensagemSimples;
          if (cls.categoria === 'duplicidade_produto') {
            // Reconciliação pontual se o produto já existia no OMIE (evita duplicidade e preserva)
            try {
              const { data: prodExist } = await callOmieApi('/geral/produtos/', 'ConsultarProduto', { codigo_produto_integracao: codIntProd }, creds);
              const omieExistId = Number(prodExist?.codigo_produto || 0);
              if (omieExistId > 0) {
                assertDbOk(
                  await admin.from('ew_omie_vinculos').upsert({
                    empresa_id: empresaId, entidade: 'produto', ewgest_id: codigo || codIntProd,
                    codigo_integracao: codIntProd, omie_id: omieExistId, nome_referencia: String(prodExist?.descricao || descricao),
                    status: 'sincronizado', ultimo_erro: '', ultima_sync_em: new Date().toISOString(), atualizado_por: user.id,
                  }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
                  'reconciliar produto duplicado',
                );
                vinculosPorCodInt.set(codIntKey, omieExistId);
                vinculosPorCodigo.set(codKey, omieExistId);
                reconciliados++;
                errMsgLock = undefined;
                resultados.push({ codigo, grupo, omie_id: omieExistId, call: 'Preservado', origem_reconciliacao: 'duplicidade', reconciliado_idempotente: true, preservado_sem_sobrescrita: true });
                continue;
              }
            } catch { /* fallback para rejeitado/incerto abaixo */ }
            rejeitados.push({ codigo, grupo, descricao, motivo: cls.mensagemSimples, categoria_erro: 'erro_cadastral' });
          } else if (cls.interromperLote) {
            interrompido = true;
            motivoInterrupcao = cls.mensagemSimples;
            categoriaInterrupcao = cls.categoria;
            if (cls.confirmacaoIncerta) {
              incertos.push({ codigo, grupo, descricao, motivo: cls.mensagemSimples, categoria_erro: cls.categoria, confirmacao_incerta: true });
            } else {
              restantes.push({ codigo, grupo, descricao, motivo: cls.mensagemSimples, categoria_erro: cls.categoria });
            }
          } else {
            rejeitados.push({ codigo, grupo, descricao, motivo: cls.mensagemSimples, categoria_erro: cls.categoria });
          }
        } finally {
          await lock.liberacao(errMsgLock);
        }
      }

      // 3. Vínculos Produto × Fornecedor (CFOP de entrada) para produtos confirmados,
      // preservando pendências de vínculo de forma independente do cadastro do produto.
      let vinculados = 0;
      let vinculosReconciliados = 0;
      const vinculosPendentes: Array<{
        codigo: string;
        grupo: string;
        descricao: string;
        motivo: string;
        categoria_erro: string;
        vinculo_fornecedor_pendente: true;
      }> = [];
      const confirmadosPorCod = new Map(resultados.map(p => [normalizarCodigoProduto(p.codigo), Number(p.omie_id)]));
      for (const c of compras) {
        const codKey = normalizarCodigoProduto(c.codigo);
        const nCodProd = Number(confirmadosPorCod.get(codKey) || 0);
        if (!Number.isSafeInteger(nCodProd) || nCodProd <= 0) continue;
        const grupo = String(gruposPorCodigo.get(codKey) || 'Outros');
        const descricao = String(descPorCodigo.get(codKey) || c.codigo);
        if (interrompido) {
          vinculosPendentes.push({
            codigo: c.codigo,
            grupo,
            descricao,
            motivo: motivoInterrupcao || 'Produto confirmado no OMIE; vínculo Produto × Fornecedor aguardando retomada.',
            categoria_erro: categoriaInterrupcao || 'vinculo_fornecedor',
            vinculo_fornecedor_pendente: true,
          });
          continue;
        }
        const f = assertDbOk(await scoped.from('ew_fornecedores').select('id').eq('empresa_id',empresaId).eq('id',c.fornecedor).eq('ativo',true).maybeSingle(),'conferir fornecedor');
        if (!f?.id) {
          vinculosPendentes.push({
            codigo: c.codigo,
            grupo,
            descricao,
            motivo: `Produto confirmado no OMIE. Confira o fornecedor ativo de ${c.codigo} para concluir apenas o vínculo Produto × Fornecedor.`,
            categoria_erro: 'vinculo_fornecedor',
            vinculo_fornecedor_pendente: true,
          });
          continue;
        }
        const v = assertDbOk(await admin.from('ew_omie_vinculos').select('omie_id').eq('empresa_id',empresaId).eq('entidade','fornecedor').eq('ewgest_id',f.id).eq('status','sincronizado').maybeSingle(),'conferir vínculo');
        const nCodForn = Number(v?.omie_id);
        if (!Number.isSafeInteger(nCodForn) || nCodForn <= 0) {
          vinculosPendentes.push({
            codigo: c.codigo,
            grupo,
            descricao,
            motivo: `Produto confirmado no OMIE. Sincronize os fornecedores no OMIE e clique em "Enviar pendências" para concluir apenas o vínculo Produto × Fornecedor de ${c.codigo}.`,
            categoria_erro: 'vinculo_fornecedor',
            vinculo_fornecedor_pendente: true,
          });
          continue;
        }
        const param = { nCodProd, nCodForn, cCodigo: c.ref, cCFOP: c.cfop };
        try {
          const { data } = await callOmieApi('/estoque/produtofornecedor/', 'IncluirProdutoFornecedor', param, creds);
          if (Number(data.nCodProd) !== nCodProd || Number(data.nCodForn) !== nCodForn || !/^0+$/.test(String(data.cCodStatus ?? ''))) {
            vinculosPendentes.push({
              codigo: c.codigo,
              grupo,
              descricao,
              motivo: `Produto confirmado no OMIE, mas o vínculo Produto × Fornecedor de ${c.codigo} ficou sem confirmação. Retome o envio para concluir apenas o vínculo.`,
              categoria_erro: 'vinculo_fornecedor',
              vinculo_fornecedor_pendente: true,
            });
            continue;
          }
          vinculados++;
        } catch (errVinc) {
          const det = `${(errVinc as {faultcode?:string;faultstring?:string})?.faultcode || ''} ${(errVinc as {faultstring?:string})?.faultstring || ''} ${errVinc instanceof Error ? errVinc.message : String(errVinc)}`;
          const jaVinculado = /j[aá]\s+(cadastrad|vinculad|exist)|duplicad/i.test(det) && !/outro\s+produto/i.test(det);
          if (!jaVinculado) {
            const clsV = classificarErroOmie(errVinc);
            if (clsV.interromperLote) {
              interrompido = true;
              motivoInterrupcao = clsV.mensagemSimples;
              categoriaInterrupcao = clsV.categoria;
            }
            vinculosPendentes.push({
              codigo: c.codigo,
              grupo,
              descricao,
              motivo: `Produto confirmado no OMIE; vínculo Produto × Fornecedor pendente: ${clsV.mensagemSimples}`,
              categoria_erro: clsV.interromperLote ? clsV.categoria : 'vinculo_fornecedor',
              vinculo_fornecedor_pendente: true,
            });
            continue;
          }
          if (permitirAtualizacao) {
            const { data } = await callOmieApi('/estoque/produtofornecedor/', 'AlterarProdutoFornecedor', param, creds);
            if (Number(data.nCodProd) !== nCodProd || Number(data.nCodForn) !== nCodForn || !/^0+$/.test(String(data.cCodStatus ?? ''))) {
              vinculosPendentes.push({
                codigo: c.codigo,
                grupo,
                descricao,
                motivo: `Produto confirmado no OMIE; atualização do vínculo Produto × Fornecedor sem confirmação para ${c.codigo}.`,
                categoria_erro: 'vinculo_fornecedor',
                vinculo_fornecedor_pendente: true,
              });
              continue;
            }
          }
          vinculados++;
          vinculosReconciliados++;
        }
      }

      // 4. Persistência automática das pendências no servidor (garante registro mesmo se a tela fechar)
      const atualizacoesPend: Array<{
        codigo: string;
        grupo?: string;
        descricao?: string;
        decisao: 'pendente' | 'ignorado' | 'remover';
        motivo?: string;
        categoria_erro?: string;
        confirmacao_incerta?: boolean;
        vinculo_fornecedor_pendente?: boolean;
      }> = [];
      const vinculosPendentesCodSet = new Set(vinculosPendentes.map(v => normalizarCodigoProduto(v.codigo)));
      const codigosConfirmadosCompletosSet = new Set<string>();
      for (const r of resultados) {
        const cod = String(r.codigo || '').trim();
        const k = normalizarCodigoProduto(cod);
        if (cod && !vinculosPendentesCodSet.has(k)) {
          codigosConfirmadosCompletosSet.add(k);
          atualizacoesPend.push({ codigo: cod, decisao: 'remover' });
        }
      }
      for (const vp of vinculosPendentes) {
        atualizacoesPend.push({
          codigo: vp.codigo,
          grupo: vp.grupo,
          descricao: vp.descricao,
          decisao: 'pendente',
          motivo: vp.motivo,
          categoria_erro: vp.categoria_erro,
          confirmacao_incerta: false,
          vinculo_fornecedor_pendente: true,
        });
      }
      for (const r of rejeitados) {
        atualizacoesPend.push({
          codigo: String(r.codigo || ''),
          grupo: String(r.grupo || 'Outros'),
          descricao: String(r.descricao || ''),
          decisao: 'pendente',
          motivo: String(r.motivo || ''),
          categoria_erro: String(r.categoria_erro || 'erro_cadastral'),
          confirmacao_incerta: false,
          vinculo_fornecedor_pendente: false,
        });
      }
      for (const r of incertos) {
        atualizacoesPend.push({
          codigo: String(r.codigo || ''),
          grupo: String(r.grupo || 'Outros'),
          descricao: String(r.descricao || ''),
          decisao: 'pendente',
          motivo: String(r.motivo || ''),
          categoria_erro: String(r.categoria_erro || 'indisponivel_timeout'),
          confirmacao_incerta: true,
          vinculo_fornecedor_pendente: false,
        });
      }
      for (const r of restantes) {
        atualizacoesPend.push({
          codigo: String(r.codigo || ''),
          grupo: String(r.grupo || 'Outros'),
          descricao: String(r.descricao || ''),
          decisao: 'pendente',
          motivo: String(r.motivo || ''),
          categoria_erro: String(r.categoria_erro || categoriaInterrupcao || ''),
          confirmacao_incerta: false,
          vinculo_fornecedor_pendente: false,
        });
      }

      // Persiste imediatamente no servidor as pendências dos lotes futuros (evita perda ao fechar
      // o navegador) e marca independentemente vinculo_fornecedor_pendente para produtos já
      // encontrados no catálogo OMIE que ainda dependem de IncluirProdutoFornecedor.
      let reconciliadosFuturos: Array<{ codigo: string; omie_id: number; grupo: string; descricao: string; vinculo_fornecedor_pendente: boolean }> = [];
      if (temTodosCodigosObra) {
        const futuros = montarPendenciasLotesFuturosObra({
          itensLote,
          todosCodigosObra,
          vinculosPorCodigo,
          vinculosPorCodInt,
          requerFornecedorSet: requerFornecedorObraSet,
          motivoLotePendente: interrompido
            ? (motivoInterrupcao || 'Transmissão interrompida antes deste lote.')
            : 'Aguardando processamento dos próximos lotes da transmissão.',
        });
        reconciliadosFuturos = futuros.reconciliadosFuturos;
        for (const af of futuros.atualizacoes) {
          atualizacoesPend.push(af as typeof atualizacoesPend[number]);
          if (af.decisao === 'remover') {
            codigosConfirmadosCompletosSet.add(normalizarCodigoProduto(af.codigo));
          }
        }
      }

      let produtosPendencias: DecisaoProdutoPersistida[] = [];
      try {
        produtosPendencias = await salvarDecisoesProdutosObra(empresaId, obraId, modo, user.id, atualizacoesPend, codigosConfirmadosCompletosSet);
      } catch {
        // Não descarta produtos já confirmados no OMIE se o log auxiliar de pendências falhar
      }

      const parcial = interrompido || rejeitados.length > 0 || incertos.length > 0 || restantes.length > 0 || vinculosPendentes.length > 0;
      const statusSync: 'sucesso' | 'parcial' | 'erro' = !parcial ? 'sucesso' : (resultados.length > 0 ? 'parcial' : 'erro');
      const msg = interrompido
        ? `Transmissão interrompida: ${criados + atualizados} enviado(s), ${reconciliados} já existente(s), ${rejeitados.length} rejeitado(s), ${restantes.length + incertos.length + vinculosPendentes.length} restante(s). ${motivoInterrupcao}`
        : `Produtos sincronizados no OMIE: ${criados} criado(s), ${atualizados} atualizado(s)${reconciliados ? ` (${reconciliados} reconciliado(s) sem duplicidade)` : ''}${vinculados ? ` · ${vinculados} vínculo(s) fiscal(is)` : ''}${vinculosPendentes.length ? ` · ${vinculosPendentes.length} vínculo(s) de fornecedor pendente(s)` : ''}${rejeitados.length ? ` · ${rejeitados.length} rejeitado(s)` : ''}.`;
      await logSync({
        operacaoId,
        empresaId,
        obraId,
        acao,
        direcao: 'ewgest_para_omie',
        modo,
        status: statusSync,
        processados: resultados.length,
        criados,
        atualizados,
        duplicados: reconciliados + vinculosReconciliados,
        erros: rejeitados.length + incertos.length + vinculosPendentes.length,
        mensagem: msg,
        detalhes: {
          interrompido,
          categoria_interrupcao: categoriaInterrupcao,
          catalogo_completo: catalogoCompleto,
          restantes: restantes.length,
          incertos: incertos.length,
          vinculos_pendentes: vinculosPendentes.length,
        },
        userId: user.id,
      });
      return reply(200, {
        ok: true,
        parcial,
        interrompido,
        motivo_interrupcao: motivoInterrupcao,
        categoria_interrupcao: categoriaInterrupcao,
        catalogo_conciliado: catalogoCompleto,
        catalogo_completo: catalogoCompleto,
        mensagem: msg,
        criados,
        atualizados,
        reconciliados,
        resultados,
        rejeitados,
        incertos,
        restantes,
        vinculados,
        vinculos_reconciliados: vinculosReconciliados,
        vinculos_pendentes: vinculosPendentes,
        reconciliados_futuros: reconciliadosFuturos,
        produtos_pendencias: produtosPendencias,
      }, origin);
    }

    if (acao === 'enviar_pedido_venda') {
      if (!obraId) throw new Error('Informe obra_id.');
      const payload = { ...(body.payload as Record<string, unknown>) };
      const cab = { ...((payload?.cabecalho || {}) as Record<string, unknown>) };
      payload.cabecalho = cab;
      const codIntPv = String(cab.codigo_pedido_integracao || '').trim();
      if (!codIntPv) throw new Error('codigo_pedido_integracao obrigatório para controle anti-duplicidade.');
      // Resolve os IDs apenas de produtos já sincronizados nessa empresa, sem aceitar código fiscal presumido.
      const itensPv = Array.isArray(payload.det) ? payload.det as Record<string, unknown>[] : [];
      if (!itensPv.length) throw new Error('Pedido sem itens.');
      for (const item of itensPv) {
        const produto = item.produto as Record<string, unknown>;
        const codigo = String(produto?.codigo || '').trim();
        if (!codigo) throw new Error('Produto sem código.');
        const codInt = ('EWGEST-PROD-' + codigo.replace(/[^a-zA-Z0-9._-]+/g,'-').replace(/^-+|-+$/g,'')).slice(0,60);
        const vincProduto = assertDbOk(await admin.from('ew_omie_vinculos').select('omie_id,status').eq('empresa_id',empresaId).eq('entidade','produto').eq('codigo_integracao',codInt).maybeSingle(),'confirmar produto sincronizado');
        if (!Number(vincProduto?.omie_id) || vincProduto?.status !== 'sincronizado') throw new Error('Produto '+codigo+' ainda não está vinculado ao OMIE. Cadastre-o antes do pedido.');
        produto.codigo_produto = Number(vincProduto?.omie_id);
      }
      // Trava permanente: pedido em etapa inicial, sem faturar NF-e
      cab.etapa = '10';
      const permitirAtualizacao = body.permitir_atualizacao === true || body.call === 'AlterarPedido';
      const lock = await adquirirLockDistribuido(empresaId, 'pedido_venda', codIntPv, obraId, user.id, permitirAtualizacao);
      let errMsgLock: string | undefined;
      try {
        // Se já existe vínculo sincronizado e não houve pedido explícito de atualização, preserva sem sobrescrever!
        if (lock.preservadoSemSobrescrita && lock.existenteOmieId) {
          const msg = `Pedido de Venda já sincronizado no OMIE (ID ${lock.existenteOmieId}) preservado sem sobrescrita (reenvio idempotente).`;
          await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'ewgest_para_omie', modo, status: 'sucesso', processados: 1, duplicados: 1, mensagem: msg, userId: user.id });
          return reply(200, { ok: true, mensagem: msg, omie_codigo_pedido: lock.existenteOmieId, reconciliado_idempotente: true, preservado_sem_sobrescrita: true }, origin);
        }
        let callName = permitirAtualizacao && lock.existenteOmieId ? 'AlterarPedido' : 'IncluirPedido';
        if (lock.existenteOmieId) cab.codigo_pedido = lock.existenteOmieId;
        let reconciliadoIdempotente = false;
        if (callName === 'IncluirPedido') {
          try {
            const { data: pvRemoto } = await callOmieApi('/produtos/pedido/', 'ConsultarPedido', { codigo_pedido_integracao: codIntPv }, creds);
            const pvCab = (pvRemoto?.pedido_venda_produto?.cabecalho || {}) as Record<string, unknown>;
            const omiePvRemoto = Number(pvCab.codigo_pedido || pvRemoto?.codigo_pedido || 0);
            if (omiePvRemoto > 0) {
              assertDbOk(
                await admin.from('ew_omie_vinculos').upsert({
                  empresa_id: empresaId, entidade: 'pedido_venda', ewgest_id: obraId, codigo_integracao: codIntPv,
                  omie_id: omiePvRemoto, documento_chave: String(pvCab.numero_pedido || ''),
                  nome_referencia: String(pvCab.numero_pedido || codIntPv), status: 'sincronizado',
                  ultimo_erro: '', ultima_sync_em: new Date().toISOString(), atualizado_por: user.id,
                }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
                'reconciliar vinculo pedido_venda existente',
              );
              if (!permitirAtualizacao) {
                const msg = `Pedido de Venda já existente no OMIE (ID ${omiePvRemoto}) reconciliado e preservado sem sobrescrita.`;
                await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'ewgest_para_omie', modo, status: 'sucesso', processados: 1, duplicados: 1, mensagem: msg, userId: user.id });
                return reply(200, { ok: true, mensagem: msg, omie_codigo_pedido: omiePvRemoto, numero_pedido: String(pvCab.numero_pedido || ''), reconciliado_idempotente: true, preservado_sem_sobrescrita: true }, origin);
              }
              cab.codigo_pedido = omiePvRemoto;
              callName = 'AlterarPedido';
              reconciliadoIdempotente = true;
            }
          } catch (errConsulta) {
            if (!ehAusenciaConfirmadaOmie(errConsulta)) {
              throw new Error('Não foi possível confirmar existência prévia do Pedido de Venda no OMIE (inclusão abortada para evitar duplicidade): ' + (errConsulta instanceof Error ? errConsulta.message : String(errConsulta)));
            }
          }
        }
        const { data, latency } = await callOmieApi('/produtos/pedido/', callName, payload, creds);
        const omiePvId = Number(data.codigo_pedido || cab.codigo_pedido || 0);
        if (!omiePvId) throw new Error('OMIE não confirmou o ID do pedido.');
        const numPv = String(data.numero_pedido || '');
        assertDbOk(
          await admin.from('ew_omie_vinculos').upsert({
            empresa_id: empresaId,
            entidade: 'pedido_venda',
            ewgest_id: obraId,
            codigo_integracao: codIntPv,
            omie_id: omiePvId || null,
            documento_chave: numPv,
            nome_referencia: `${numPv || codIntPv}`,
            status: 'sincronizado',
            ultimo_erro: '',
            ultima_sync_em: new Date().toISOString(),
            atualizado_por: user.id,
          }, { onConflict: 'empresa_id,entidade,codigo_integracao' }),
          'upsert vinculo pedido_venda',
        );
        const msg = reconciliadoIdempotente
          ? `Pedido de Venda ${numPv || omiePvId} atualizado no OMIE (etapa 10, sem NF-e).`
          : `Pedido de Venda ${numPv || omiePvId} enviado ao OMIE em etapa inicial (10, sem NF-e).`;
        await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'ewgest_para_omie', modo, status: 'sucesso', processados: 1, criados: callName === 'IncluirPedido' ? 1 : 0, atualizados: callName === 'AlterarPedido' ? 1 : 0, duplicados: reconciliadoIdempotente ? 1 : 0, mensagem: msg, latenciaMs: latency, userId: user.id });
        return reply(200, { ok: true, mensagem: msg, omie_codigo_pedido: omiePvId, numero_pedido: numPv, reconciliado_idempotente: reconciliadoIdempotente }, origin);
      } catch (e) {
        errMsgLock = e instanceof Error ? e.message : String(e);
        throw e;
      } finally {
        await lock.liberacao(errMsgLock);
      }
    }

    if (acao === 'consultar_situacao_faturamentos') {
      if (!obraId) throw new Error('Informe obra_id.');
      const { data: vincs } = await admin
        .from('ew_omie_vinculos')
        .select('entidade,codigo_integracao,omie_id,documento_chave')
        .eq('empresa_id', empresaId)
        .eq('ewgest_id', obraId)
        .in('entidade', ['ordem_servico', 'pedido_venda']);
      const ordens: Record<string, unknown>[] = [];
      const pedidos: Record<string, unknown>[] = [];
      const divergencias: string[] = [];
      for (const v of (vincs || [])) {
        if (v.entidade === 'ordem_servico') {
          try {
            const { data: osRes } = await callOmieApi('/servicos/os/', 'ConsultarOS', { cCodIntOS: v.codigo_integracao }, creds);
            const cab = (osRes?.Cabecalho || {}) as Record<string, unknown>;
            ordens.push({ codigo_integracao: v.codigo_integracao, omie_id: cab.nCodOS || v.omie_id, numero: cab.cNumOS || v.documento_chave, etapa: cab.cEtapa || '', cancelada: Boolean(osRes?.InfoCadastro?.cCancelada === 'S') });
            if (osRes?.InfoCadastro?.cCancelada === 'S') divergencias.push(`OS ${cab.cNumOS || v.codigo_integracao} consta cancelada no OMIE.`);
          } catch {
            divergencias.push(`OS ${v.codigo_integracao} não localizada no OMIE.`);
          }
        } else if (v.entidade === 'pedido_venda') {
          try {
            const { data: pvRes } = await callOmieApi('/produtos/pedido/', 'ConsultarPedido', { codigo_pedido_integracao: v.codigo_integracao }, creds);
            const cab = (pvRes?.pedido_venda_produto?.cabecalho || {}) as Record<string, unknown>;
            pedidos.push({ codigo_integracao: v.codigo_integracao, omie_id: cab.codigo_pedido || v.omie_id, numero: cab.numero_pedido || v.documento_chave, etapa: cab.etapa || '' });
          } catch {
            divergencias.push(`Pedido de Venda ${v.codigo_integracao} não localizado no OMIE.`);
          }
        }
      }
      const msg = `Retorno OMIE consultado: ${pedidos.length} Pedido(s) de Venda, ${ordens.length} OS(s), ${divergencias.length} divergência(s).`;
      await logSync({ operacaoId, empresaId, obraId, acao, direcao: 'omie_para_ewgest', modo, status: 'sucesso', processados: pedidos.length + ordens.length, mensagem: msg, userId: user.id });
      return reply(200, { ok: true, mensagem: msg, pedidos_venda: pedidos, ordens_servico: ordens, divergencias }, origin);
    }

    return reply(400, { error: 'Ação desconhecida: ' + acao }, origin);
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'Erro interno na integração OMIE.';
    return reply(422, { ok: false, error: msg }, origin);
  }
});
