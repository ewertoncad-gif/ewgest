-- EWGEST — Integração direta e bidirecional com a API oficial do OMIE (proposta versionada; NÃO aplicada em produção).
-- Complementa database/proposals/20261221_integracao_omie_equivalencias.sql preservando integralmente
-- toda a camada de planilhas e todas as tabelas operacionais existentes do EWGEST.

BEGIN;

-- 1. Novas permissões granulares para API direta e credenciais (AGENTS.md §6.1)
INSERT INTO public.ew_permissoes_catalogo(chave, grupo, descricao, ordem) VALUES
 ('omie.sincronizar',            'Integrações', 'Executar testes de conexão e sincronizações bidirecionais com a API oficial do OMIE', 40),
 ('omie.configurar_credenciais', 'Integrações', 'Configurar credenciais e modo de conexão da API OMIE por empresa (restrito ao ADM)', 50)
ON CONFLICT (chave) DO NOTHING;

-- Provisiona valores iniciais sem sobrescrever escolhas anteriores:
-- Nível 01 protegido (true); Nível 02 pode sincronizar (não altera credenciais por padrão);
-- Nível 08 desmarcado por padrão.
INSERT INTO public.ew_niveis_permissoes(empresa_id, nivel, chave, permitido)
SELECT n.empresa_id, n.nivel, c.chave,
 (n.nivel = 1)
 OR (n.nivel = 2 AND c.chave = 'omie.sincronizar')
FROM public.ew_niveis_acesso n
CROSS JOIN public.ew_permissoes_catalogo c
WHERE c.chave IN ('omie.sincronizar', 'omie.configurar_credenciais')
ON CONFLICT (empresa_id, nivel, chave) DO NOTHING;

-- 2. Configuração segura de conexão com a API do OMIE por empresa
-- Credenciais cifradas em repouso (AES-256-GCM no backend) ou referenciadas via Supabase Secrets (secret_ref).
-- JAMAIS expor credenciais_cifradas em RPCs de leitura ou no frontend.
CREATE TABLE IF NOT EXISTS public.ew_omie_conexoes (
 empresa_id uuid PRIMARY KEY REFERENCES public.empresas(id) ON DELETE CASCADE,
 modo_operacao text NOT NULL DEFAULT 'simulado' CHECK (modo_operacao IN ('simulado', 'homologacao', 'producao')),
 auth_tipo text NOT NULL DEFAULT 'app_key_secret' CHECK (auth_tipo IN ('app_key_secret', 'bearer_token', 'supabase_secret')),
 app_key_mascarada text NOT NULL DEFAULT '',
 secret_ref text NOT NULL DEFAULT '',
 credenciais_cifradas text NOT NULL DEFAULT '',
 ativo boolean NOT NULL DEFAULT true,
 permitir_escrita_omie boolean NOT NULL DEFAULT false,
 bloquear_faturamento_fiscal boolean NOT NULL DEFAULT true CHECK (bloquear_faturamento_fiscal = true),
 ultimo_teste_em timestamptz,
 ultimo_teste_ok boolean,
 ultimo_teste_mensagem text NOT NULL DEFAULT '',
 ultimo_teste_latencia_ms integer,
 omie_empresa_nome text NOT NULL DEFAULT '',
 omie_empresa_cnpj text NOT NULL DEFAULT '',
 ultima_sincronizacao_em timestamptz,
 atualizado_por uuid,
 atualizado_em timestamptz NOT NULL DEFAULT now()
);

-- 3. Tabela universal de vínculos / equivalências de IDs EWGEST ↔ OMIE (controle estrito de duplicidade e lock distribuído)
CREATE TABLE IF NOT EXISTS public.ew_omie_vinculos (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE CASCADE,
 entidade text NOT NULL CHECK (entidade IN ('cliente', 'fornecedor', 'projeto', 'produto', 'pedido_venda', 'pedido_compra', 'ordem_servico')),
 ewgest_id text NOT NULL DEFAULT '',
 codigo_integracao text NOT NULL CHECK (char_length(btrim(codigo_integracao)) BETWEEN 1 AND 80),
 omie_id bigint,
 documento_chave text NOT NULL DEFAULT '',
 nome_referencia text NOT NULL DEFAULT '',
 payload_hash text NOT NULL DEFAULT '',
 status text NOT NULL DEFAULT 'sincronizado' CHECK (status IN ('sincronizado', 'pendente', 'em_processamento', 'erro')),
 ultimo_erro text NOT NULL DEFAULT '',
 ultima_sync_em timestamptz NOT NULL DEFAULT now(),
 atualizado_por uuid,
 UNIQUE (empresa_id, entidade, codigo_integracao)
);

-- Compatibilidade idempotente caso a tabela já exista de revisão anterior
ALTER TABLE public.ew_omie_vinculos DROP CONSTRAINT IF EXISTS ew_omie_vinculos_entidade_check;
ALTER TABLE public.ew_omie_vinculos ADD CONSTRAINT ew_omie_vinculos_entidade_check
 CHECK (entidade IN ('cliente', 'fornecedor', 'projeto', 'produto', 'pedido_venda', 'pedido_compra', 'ordem_servico'));
ALTER TABLE public.ew_omie_vinculos DROP CONSTRAINT IF EXISTS ew_omie_vinculos_status_check;
ALTER TABLE public.ew_omie_vinculos ADD CONSTRAINT ew_omie_vinculos_status_check
 CHECK (status IN ('sincronizado', 'pendente', 'em_processamento', 'erro'));

CREATE UNIQUE INDEX IF NOT EXISTS uq_ew_omie_vinculos_omie_id
 ON public.ew_omie_vinculos(empresa_id, entidade, omie_id)
 WHERE omie_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_ew_omie_vinculos_ewgest
 ON public.ew_omie_vinculos(empresa_id, entidade, ewgest_id);

-- 4. Espelho controlado de Pedidos de Compra consultados/importados do OMIE por obra
-- Isolado de estoque físico e de despesas financeiras (não altera saldo nem lança títulos).
CREATE TABLE IF NOT EXISTS public.ew_omie_pedidos_compra_importados (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE CASCADE,
 obra_id uuid REFERENCES public.obras(id) ON DELETE SET NULL,
 omie_n_cod_ped bigint NOT NULL,
 omie_c_cod_int_ped text NOT NULL DEFAULT '',
 numero_pedido text NOT NULL DEFAULT '',
 omie_n_cod_for bigint,
 fornecedor_nome text NOT NULL DEFAULT '',
 fornecedor_cnpj text NOT NULL DEFAULT '',
 omie_n_cod_proj bigint,
 data_previsao date,
 etapa text NOT NULL DEFAULT '',
 valor_total_centavos bigint NOT NULL DEFAULT 0,
 itens jsonb NOT NULL DEFAULT '[]'::jsonb,
 situacao text NOT NULL DEFAULT 'importado' CHECK (situacao IN ('importado', 'vinculado_obra', 'arquivado')),
 payload_resumo jsonb NOT NULL DEFAULT '{}'::jsonb,
 importado_por uuid NOT NULL,
 importado_em timestamptz NOT NULL DEFAULT now(),
 atualizado_em timestamptz NOT NULL DEFAULT now(),
 UNIQUE (empresa_id, omie_n_cod_ped)
);

CREATE INDEX IF NOT EXISTS idx_ew_omie_pc_obra
 ON public.ew_omie_pedidos_compra_importados(empresa_id, obra_id, importado_em DESC);

-- 5. Controle de Ordens de Serviço enviadas ao OMIE por obra (etapa inicial sem faturamento/NFS-e)
CREATE TABLE IF NOT EXISTS public.ew_omie_ordens_servico_envios (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE CASCADE,
 obra_id uuid NOT NULL REFERENCES public.obras(id) ON DELETE CASCADE,
 c_cod_int_os text NOT NULL CHECK (char_length(btrim(c_cod_int_os)) BETWEEN 3 AND 60),
 omie_n_cod_os bigint,
 omie_c_num_os text NOT NULL DEFAULT '',
 etapa text NOT NULL DEFAULT '10',
 valor_total_centavos bigint NOT NULL DEFAULT 0,
 descricao_servico text NOT NULL DEFAULT '',
 faturamento_bloqueado boolean NOT NULL DEFAULT true CHECK (faturamento_bloqueado = true),
 status text NOT NULL DEFAULT 'enviada' CHECK (status IN ('simulada', 'enviada', 'atualizada', 'erro')),
 mensagem_retorno text NOT NULL DEFAULT '',
 payload_resumo jsonb NOT NULL DEFAULT '{}'::jsonb,
 enviado_por uuid NOT NULL,
 enviado_em timestamptz NOT NULL DEFAULT now(),
 atualizado_em timestamptz NOT NULL DEFAULT now(),
 UNIQUE (empresa_id, c_cod_int_os)
);

CREATE INDEX IF NOT EXISTS idx_ew_omie_os_obra
 ON public.ew_omie_ordens_servico_envios(empresa_id, obra_id, enviado_em DESC);

-- 6. Histórico imutável de sincronizações e tratamento de erros
CREATE TABLE IF NOT EXISTS public.ew_omie_sync_historico (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 operacao_id uuid NOT NULL,
 empresa_id uuid NOT NULL REFERENCES public.empresas(id) ON DELETE CASCADE,
 obra_id uuid REFERENCES public.obras(id) ON DELETE SET NULL,
 acao text NOT NULL,
 direcao text NOT NULL CHECK (direcao IN ('diagnostico', 'ewgest_para_omie', 'omie_para_ewgest', 'bidirecional')),
 modo_operacao text NOT NULL CHECK (modo_operacao IN ('simulado', 'homologacao', 'producao')),
 status text NOT NULL CHECK (status IN ('sucesso', 'parcial', 'erro')),
 total_processados integer NOT NULL DEFAULT 0,
 total_criados integer NOT NULL DEFAULT 0,
 total_atualizados integer NOT NULL DEFAULT 0,
 total_duplicados_ignorados integer NOT NULL DEFAULT 0,
 total_erros integer NOT NULL DEFAULT 0,
 mensagem text NOT NULL DEFAULT '',
 detalhes jsonb NOT NULL DEFAULT '{}'::jsonb,
 latencia_ms integer,
 executado_por uuid NOT NULL,
 executado_em timestamptz NOT NULL DEFAULT now(),
 UNIQUE (empresa_id, operacao_id)
);

CREATE INDEX IF NOT EXISTS idx_ew_omie_sync_hist_empresa
 ON public.ew_omie_sync_historico(empresa_id, executado_em DESC);

-- 7. RLS e privilégio mínimo (acesso direto bloqueado para clientes; leitura segura via RPC / Edge Function)
ALTER TABLE public.ew_omie_conexoes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_omie_vinculos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_omie_pedidos_compra_importados ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_omie_ordens_servico_envios ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_omie_sync_historico ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
 public.ew_omie_conexoes,
 public.ew_omie_vinculos,
 public.ew_omie_pedidos_compra_importados,
 public.ew_omie_ordens_servico_envios,
 public.ew_omie_sync_historico
FROM PUBLIC, anon, authenticated;

-- Privilégio mínimo explícito para service_role (usado pela Edge Function ewgest-omie; sem DELETE/TRUNCATE)
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
  GRANT USAGE ON SCHEMA public TO service_role;
  GRANT SELECT, INSERT, UPDATE ON TABLE
   public.ew_omie_conexoes,
   public.ew_omie_vinculos,
   public.ew_omie_pedidos_compra_importados,
   public.ew_omie_ordens_servico_envios,
   public.ew_omie_sync_historico
  TO service_role;
 END IF;
END $$;

-- 8. RPC somente leitura do painel API OMIE (NUNCA expõe credenciais_cifradas)
CREATE OR REPLACE FUNCTION public.ew_omie_api_status_consultar(
 p_empresa_id uuid,
 p_obra_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $fn$
DECLARE
 v_conn jsonb;
 v_vinculos jsonb;
 v_pedidos jsonb;
 v_os jsonb;
 v_hist jsonb;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT coalesce(public.ew_pode(p_empresa_id, 'omie.consultar'), false) THEN
  RAISE EXCEPTION 'PERMISSAO_NEGADA: omie.consultar' USING ERRCODE = '42501';
 END IF;

 IF p_obra_id IS NOT NULL AND NOT EXISTS (
  SELECT 1 FROM public.obras o WHERE o.id = p_obra_id AND o.empresa_id = p_empresa_id
 ) THEN
  RAISE EXCEPTION 'Obra não encontrada na empresa selecionada.' USING ERRCODE = '42501';
 END IF;

 -- Seleciona apenas metadados não sensíveis (exclui explicitamente credenciais_cifradas)
 SELECT jsonb_build_object(
  'configurada', (c.credenciais_cifradas <> '' OR c.secret_ref <> ''),
  'modo_operacao', c.modo_operacao,
  'auth_tipo', c.auth_tipo,
  'app_key_mascarada', c.app_key_mascarada,
  'secret_ref', c.secret_ref,
  'ativo', c.ativo,
  'permitir_escrita_omie', c.permitir_escrita_omie,
  'bloquear_faturamento_fiscal', c.bloquear_faturamento_fiscal,
  'ultimo_teste_em', c.ultimo_teste_em,
  'ultimo_teste_ok', c.ultimo_teste_ok,
  'ultimo_teste_mensagem', c.ultimo_teste_mensagem,
  'ultimo_teste_latencia_ms', c.ultimo_teste_latencia_ms,
  'omie_empresa_nome', c.omie_empresa_nome,
  'omie_empresa_cnpj', c.omie_empresa_cnpj,
  'ultima_sincronizacao_em', c.ultima_sincronizacao_em
 ) INTO v_conn
 FROM public.ew_omie_conexoes c
 WHERE c.empresa_id = p_empresa_id;

 SELECT coalesce(jsonb_agg(to_jsonb(v) ORDER BY v.ultima_sync_em DESC), '[]'::jsonb) INTO v_vinculos
 FROM (
  SELECT id, entidade, ewgest_id, codigo_integracao, omie_id, documento_chave, nome_referencia, status, ultimo_erro, ultima_sync_em
  FROM public.ew_omie_vinculos
  WHERE empresa_id = p_empresa_id
  ORDER BY ultima_sync_em DESC
  LIMIT 100
 ) v;

 SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.importado_em DESC), '[]'::jsonb) INTO v_pedidos
 FROM (
  SELECT id, obra_id, omie_n_cod_ped, omie_c_cod_int_ped, numero_pedido, fornecedor_nome, fornecedor_cnpj,
         omie_n_cod_proj, data_previsao, etapa, valor_total_centavos, itens, situacao, importado_em
  FROM public.ew_omie_pedidos_compra_importados
  WHERE empresa_id = p_empresa_id
    AND (p_obra_id IS NULL OR obra_id = p_obra_id OR obra_id IS NULL)
  ORDER BY importado_em DESC
  LIMIT 50
 ) p;

 SELECT coalesce(jsonb_agg(to_jsonb(o) ORDER BY o.enviado_em DESC), '[]'::jsonb) INTO v_os
 FROM (
  SELECT id, obra_id, c_cod_int_os, omie_n_cod_os, omie_c_num_os, etapa, valor_total_centavos,
         descricao_servico, faturamento_bloqueado, status, mensagem_retorno, enviado_em
  FROM public.ew_omie_ordens_servico_envios
  WHERE empresa_id = p_empresa_id
    AND (p_obra_id IS NULL OR obra_id = p_obra_id)
  ORDER BY enviado_em DESC
  LIMIT 50
 ) o;

 SELECT coalesce(jsonb_agg(to_jsonb(h) ORDER BY h.executado_em DESC), '[]'::jsonb) INTO v_hist
 FROM (
  SELECT id, operacao_id, obra_id, acao, direcao, modo_operacao, status,
         total_processados, total_criados, total_atualizados, total_duplicados_ignorados, total_erros,
         mensagem, detalhes, latencia_ms, executado_em
  FROM public.ew_omie_sync_historico
  WHERE empresa_id = p_empresa_id
  ORDER BY executado_em DESC
  LIMIT 30
 ) h;

 RETURN jsonb_build_object(
  'conexao', coalesce(v_conn, jsonb_build_object(
   'configurada', false,
   'modo_operacao', 'simulado',
   'auth_tipo', 'app_key_secret',
   'app_key_mascarada', '',
   'bloquear_faturamento_fiscal', true,
   'permitir_escrita_omie', false
  )),
  'vinculos', v_vinculos,
  'pedidos_compra', v_pedidos,
  'ordens_servico', v_os,
  'historico', v_hist
 );
END;
$fn$;

REVOKE ALL ON FUNCTION public.ew_omie_api_status_consultar(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_omie_api_status_consultar(uuid, uuid) TO authenticated;

-- 9. Lock distribuído atômico no PostgreSQL (exclusão mútua real entre isolates da Edge Function).
-- Usa INSERT ... ON CONFLICT DO UPDATE ... WHERE para garantir atomicidade no nível do banco:
-- - Se o vínculo já está sincronizado com omie_id, retorna adquirido=false e existente_omie_id (preserva sem sobrescrever).
-- - Se outra instância está em_processamento dentro do TTL, retorna adquirido=false e status_atual='em_processamento'.
-- - Caso contrário, marca atomicamente status='em_processamento' e retorna adquirido=true.
CREATE OR REPLACE FUNCTION public.ew_omie_adquirir_lock_distribuido(
 p_empresa_id uuid,
 p_entidade text,
 p_codigo_integracao text,
 p_ewgest_id text DEFAULT '',
 p_user_id uuid DEFAULT NULL,
 p_ttl_segundos integer DEFAULT 45,
 p_permitir_atualizacao boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $fn$
DECLARE
 v_ttl integer := LEAST(GREATEST(COALESCE(p_ttl_segundos, 45), 5), 300);
 v_row public.ew_omie_vinculos%ROWTYPE;
 v_atual public.ew_omie_vinculos%ROWTYPE;
BEGIN
 IF p_empresa_id IS NULL OR NULLIF(btrim(COALESCE(p_codigo_integracao, '')), '') IS NULL THEN
  RAISE EXCEPTION 'empresa_id e codigo_integracao são obrigatórios.' USING ERRCODE = '22023';
 END IF;

 INSERT INTO public.ew_omie_vinculos(
  empresa_id, entidade, ewgest_id, codigo_integracao, status, ultima_sync_em, atualizado_por
 ) VALUES (
  p_empresa_id, p_entidade, COALESCE(p_ewgest_id, ''), btrim(p_codigo_integracao), 'em_processamento', now(), p_user_id
 )
 ON CONFLICT (empresa_id, entidade, codigo_integracao) DO UPDATE SET
  ewgest_id = COALESCE(NULLIF(EXCLUDED.ewgest_id, ''), public.ew_omie_vinculos.ewgest_id),
  status = 'em_processamento',
  ultima_sync_em = now(),
  atualizado_por = COALESCE(EXCLUDED.atualizado_por, public.ew_omie_vinculos.atualizado_por)
 WHERE (
  public.ew_omie_vinculos.status <> 'em_processamento'
  OR public.ew_omie_vinculos.ultima_sync_em < now() - make_interval(secs => v_ttl)
 )
 AND (
  p_permitir_atualizacao = true
  OR public.ew_omie_vinculos.status <> 'sincronizado'
  OR public.ew_omie_vinculos.omie_id IS NULL
 )
 RETURNING * INTO v_row;

 IF v_row.id IS NOT NULL THEN
  RETURN jsonb_build_object(
   'adquirido', true,
   'existente_omie_id', v_row.omie_id,
   'status_atual', v_row.status
  );
 END IF;

 SELECT * INTO v_atual
 FROM public.ew_omie_vinculos
 WHERE empresa_id = p_empresa_id
   AND entidade = p_entidade
   AND codigo_integracao = btrim(p_codigo_integracao);

 RETURN jsonb_build_object(
  'adquirido', false,
  'existente_omie_id', v_atual.omie_id,
  'status_atual', COALESCE(v_atual.status, 'desconhecido')
 );
END;
$fn$;

REVOKE ALL ON FUNCTION public.ew_omie_adquirir_lock_distribuido(uuid, text, text, text, uuid, integer, boolean) FROM PUBLIC, anon, authenticated;
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
  GRANT EXECUTE ON FUNCTION public.ew_omie_adquirir_lock_distribuido(uuid, text, text, text, uuid, integer, boolean) TO service_role;
 END IF;
END $$;

COMMIT;
