-- Teste PostgreSQL 17 descartável para database/proposals/20261221_integracao_omie_equivalencias.sql
-- Valida: ausência total de tabelas/colunas de dados sensíveis, permissões (AGENTS.md §6.1),
-- isolamento por empresa, idempotência, ordem_servico no log e recusa de obra arquivada.

\set ON_ERROR_STOP on

CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('ew.test_uid', true), '')::uuid;
$$;

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon;
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.empresas (id uuid PRIMARY KEY, nome text NOT NULL);
CREATE TABLE IF NOT EXISTS public.obras (id uuid PRIMARY KEY, empresa_id uuid NOT NULL REFERENCES public.empresas(id), nome text NOT NULL, arquivada_em timestamptz);
CREATE TABLE IF NOT EXISTS public.ew_permissoes_catalogo (chave text PRIMARY KEY, grupo text NOT NULL, descricao text NOT NULL, ordem integer NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS public.ew_niveis_acesso (empresa_id uuid NOT NULL, nivel smallint NOT NULL, PRIMARY KEY (empresa_id, nivel));
CREATE TABLE IF NOT EXISTS public.ew_niveis_permissoes (empresa_id uuid NOT NULL, nivel smallint NOT NULL, chave text NOT NULL, permitido boolean NOT NULL DEFAULT false, PRIMARY KEY (empresa_id, nivel, chave));
CREATE TABLE IF NOT EXISTS public.usuarios_empresas (usuario_id uuid NOT NULL, empresa_id uuid NOT NULL, nivel smallint NOT NULL DEFAULT 8, PRIMARY KEY (usuario_id, empresa_id));

INSERT INTO public.empresas(id, nome) VALUES
  ('11111111-1111-1111-1111-111111111111', 'GVG Esquadrias'),
  ('22222222-2222-2222-2222-222222222222', 'Outra Empresa Ltda')
ON CONFLICT DO NOTHING;

INSERT INTO public.obras(id, empresa_id, nome, arquivada_em) VALUES
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '11111111-1111-1111-1111-111111111111', 'Residencial Essence', NULL),
  ('cccccccc-cccc-cccc-cccc-cccccccccccc', '11111111-1111-1111-1111-111111111111', 'Obra Arquivada', now()),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '22222222-2222-2222-2222-222222222222', 'Obra Externa', NULL)
ON CONFLICT DO NOTHING;

INSERT INTO public.ew_niveis_acesso(empresa_id, nivel)
SELECT e.id, n.lvl FROM public.empresas e CROSS JOIN generate_series(1, 8) AS n(lvl)
ON CONFLICT DO NOTHING;

INSERT INTO public.usuarios_empresas(usuario_id, empresa_id, nivel) VALUES
  ('00000000-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111', 1),
  ('00000000-0000-0000-0000-000000000008', '11111111-1111-1111-1111-111111111111', 8),
  ('00000000-0000-0000-0000-000000000002', '22222222-2222-2222-2222-222222222222', 1)
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sessão obrigatória'; END IF;
END $$;

CREATE OR REPLACE FUNCTION public.ew_pode(p_empresa_id uuid, p_chave text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.usuarios_empresas ue
    JOIN public.ew_niveis_permissoes np
      ON np.empresa_id = ue.empresa_id AND np.nivel = ue.nivel AND np.chave = p_chave
    WHERE ue.usuario_id = auth.uid()
      AND ue.empresa_id = p_empresa_id
      AND np.permitido = true
  );
$$;

-- Aplica a migração duas vezes para provar idempotência
\i database/proposals/20261221_integracao_omie_equivalencias.sql
\i database/proposals/20261221_integracao_omie_equivalencias.sql

DO $$
DECLARE
  v_cnt integer;
  v_res jsonb;
  v_err text;
BEGIN
  -- 1. Garante ausência TOTAL de tabelas/colunas de dados sensíveis
  IF to_regclass('public.ew_omie_obras_dados') IS NOT NULL THEN
    RAISE EXCEPTION 'ew_omie_obras_dados não deve existir (dados sensíveis proibidos no Supabase)';
  END IF;
  IF to_regclass('public.ew_omie_fornecedores_dados') IS NOT NULL THEN
    RAISE EXCEPTION 'ew_omie_fornecedores_dados não deve existir (dados sensíveis proibidos no Supabase)';
  END IF;
  SELECT count(*) INTO v_cnt FROM information_schema.columns
  WHERE table_schema = 'public' AND table_name = 'ew_omie_config_empresa'
    AND column_name IN ('conta_corrente_padrao', 'cnpj_cpf', 'email', 'telefone', 'endereco');
  IF v_cnt <> 0 THEN RAISE EXCEPTION 'Coluna sensível encontrada em ew_omie_config_empresa'; END IF;

  -- 2. Verifica catálogo e distribuição inicial (nível 01 = true, nível 08 = false)
  SELECT count(*) INTO v_cnt FROM public.ew_permissoes_catalogo WHERE chave IN ('omie.consultar', 'omie.configurar', 'omie.exportar');
  IF v_cnt <> 3 THEN RAISE EXCEPTION 'Esperadas 3 flags OMIE no catálogo, encontradas %', v_cnt; END IF;

  SELECT count(*) INTO v_cnt FROM public.ew_niveis_permissoes
  WHERE empresa_id = '11111111-1111-1111-1111-111111111111' AND nivel = 1 AND chave LIKE 'omie.%' AND permitido = true;
  IF v_cnt <> 3 THEN RAISE EXCEPTION 'Nível 01 deve receber todas as 3 flags OMIE como true'; END IF;

  SELECT count(*) INTO v_cnt FROM public.ew_niveis_permissoes
  WHERE empresa_id = '11111111-1111-1111-1111-111111111111' AND nivel = 8 AND chave LIKE 'omie.%' AND permitido = true;
  IF v_cnt <> 0 THEN RAISE EXCEPTION 'Nível 08 deve iniciar com todas as flags OMIE desmarcadas'; END IF;

  -- 3. Nível 08 deve ter acesso negado
  PERFORM set_config('ew.test_uid', '00000000-0000-0000-0000-000000000008', true);
  BEGIN
    PERFORM public.ew_omie_consultar('11111111-1111-1111-1111-111111111111', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
    RAISE EXCEPTION 'Nível 08 não deveria conseguir consultar OMIE';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  -- 4. Isolamento entre empresas (ADM da empresa 2 não acessa empresa 1)
  PERFORM set_config('ew.test_uid', '00000000-0000-0000-0000-000000000002', true);
  BEGIN
    PERFORM public.ew_omie_consultar('11111111-1111-1111-1111-111111111111', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
    RAISE EXCEPTION 'Empresa 2 não deveria consultar dados OMIE da Empresa 1';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  -- 5. ADM empresa 1 salva config técnica (sem dados sensíveis), equivalências e log de ordem_servico
  PERFORM set_config('ew.test_uid', '00000000-0000-0000-0000-000000000001', true);
  v_res := public.ew_omie_salvar_config_empresa(
    '11111111-1111-1111-1111-111111111111',
    '{"local_estoque_padrao":"PADRAO","categoria_venda_padrao":"Venda de Esquadrias","categoria_servico_padrao":"Clientes - Serviços Prestados","codigo_servico_lc116_padrao":"07.02","codigo_servico_municipal_padrao":"0702","ncm_esquadria_padrao":"76101000"}'::jsonb
  );
  IF v_res->>'codigo_servico_lc116_padrao' <> '07.02' THEN
    RAISE EXCEPTION 'Configuração técnica não foi persistida corretamente';
  END IF;

  v_res := public.ew_omie_salvar_equivalencias(
    '11111111-1111-1111-1111-111111111111',
    '[{"tipo":"tipologia_produto","chave_ewgest":"EA2","valor_omie":"Janela EA2","codigo_omie":"ESQ-EA2","ncm":"76101000","unidade_omie":"UN"}]'::jsonb
  );
  IF jsonb_array_length(v_res->'equivalencias') <> 1 THEN
    RAISE EXCEPTION 'Equivalência técnica não foi salva corretamente';
  END IF;

  SELECT count(*) INTO v_cnt FROM information_schema.columns
  WHERE table_schema = 'public' AND table_name = 'ew_omie_exportacoes_log'
    AND column_name = 'valor_total_centavos';
  IF v_cnt <> 0 THEN RAISE EXCEPTION 'valor_total_centavos não deve ser armazenado em ew_omie_exportacoes_log'; END IF;

  -- Log de exportação ordem_servico (Omie_Ordens_Servico_v1_3_2.xlsx) com idempotência e sem valor financeiro
  v_res := public.ew_omie_registrar_exportacao(
    '11111111-1111-1111-1111-111111111111',
    'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
    '99999999-9999-9999-9999-999999999999',
    'ordem_servico',
    'modelo_oficial',
    'Omie_Ordens_Servico_v1_3_2_ESSENCE.xlsx',
    2,
    'hash1234',
    '{"linhas":2}'::jsonb
  );
  PERFORM public.ew_omie_registrar_exportacao(
    '11111111-1111-1111-1111-111111111111',
    'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
    '99999999-9999-9999-9999-999999999999',
    'ordem_servico',
    'modelo_oficial',
    'Omie_Ordens_Servico_v1_3_2_ESSENCE.xlsx',
    2,
    'hash1234',
    '{"linhas":2}'::jsonb
  );
  SELECT count(*) INTO v_cnt FROM public.ew_omie_exportacoes_log WHERE operacao_id = '99999999-9999-9999-9999-999999999999';
  IF v_cnt <> 1 THEN RAISE EXCEPTION 'Idempotência do log falhou'; END IF;

  -- 6. Obra arquivada não pode registrar exportação
  BEGIN
    PERFORM public.ew_omie_registrar_exportacao(
      '11111111-1111-1111-1111-111111111111',
      'cccccccc-cccc-cccc-cccc-cccccccccccc',
      '88888888-8888-8888-8888-888888888888',
      'ordem_servico',
      'modelo_oficial',
      'x.xlsx',
      1, 'h', '{}'::jsonb
    );
    RAISE EXCEPTION 'Obra arquivada não deveria aceitar log de exportação';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  RAISE NOTICE 'OK: test-omie-equivalencias-postgres validou zero dados sensíveis no Supabase, permissões, isolamento, ordem_servico e idempotência.';
END $$;
