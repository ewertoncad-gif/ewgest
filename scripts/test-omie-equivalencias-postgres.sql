-- EWGEST — Validação PostgreSQL 17 da proposta 20261221_integracao_omie_equivalencias.sql
-- Testa: idempotência, provisionamento de permissões 01–08 sem alterar escolhas anteriores,
-- isolamento por empresa (42501), permissão negada (42501), CRUD atômico e log de exportação idempotente.

\set ON_ERROR_STOP on

CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT nullif(current_setting('app.test_uid', true), '')::uuid;
$$;

CREATE ROLE authenticated NOLOGIN;
CREATE ROLE anon NOLOGIN;

CREATE TABLE public.empresas (id uuid PRIMARY KEY, nome text NOT NULL);
CREATE TABLE public.obras (id uuid PRIMARY KEY, empresa_id uuid NOT NULL REFERENCES public.empresas(id), nome text NOT NULL);
CREATE TABLE public.ew_fornecedores (id uuid PRIMARY KEY, empresa_id uuid NOT NULL REFERENCES public.empresas(id), nome text NOT NULL);
CREATE TABLE public.ew_permissoes_catalogo (chave text PRIMARY KEY, grupo text NOT NULL, descricao text NOT NULL, ordem integer NOT NULL DEFAULT 10);
CREATE TABLE public.ew_niveis_acesso (empresa_id uuid NOT NULL, nivel smallint NOT NULL, nome text NOT NULL, PRIMARY KEY (empresa_id, nivel));
CREATE TABLE public.ew_niveis_permissoes (empresa_id uuid NOT NULL, nivel smallint NOT NULL, chave text NOT NULL, permitido boolean NOT NULL DEFAULT false, PRIMARY KEY (empresa_id, nivel, chave));

CREATE OR REPLACE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sessão inválida' USING ERRCODE = '42501'; END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.ew_pode(p_empresa_id uuid, p_chave text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT coalesce(current_setting('app.test_empresa', true) = p_empresa_id::text, false)
     AND coalesce(current_setting('app.test_flag_' || replace(p_chave, '.', '_'), true) = 'true', false);
$$;

INSERT INTO public.empresas VALUES
 ('11111111-1111-1111-1111-111111111111', 'GVG ESQUADRIAS'),
 ('22222222-2222-2222-2222-222222222222', 'EMPRESA B');
INSERT INTO public.obras VALUES
 ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '11111111-1111-1111-1111-111111111111', 'Residencial Essence'),
 ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '22222222-2222-2222-2222-222222222222', 'Obra Empresa B');
INSERT INTO public.ew_fornecedores VALUES
 ('ffffffff-ffff-ffff-ffff-ffffffffffff', '11111111-1111-1111-1111-111111111111', 'PerfilSul'),
 ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', '22222222-2222-2222-2222-222222222222', 'Fornecedor B');

INSERT INTO public.ew_niveis_acesso(empresa_id, nivel, nome)
SELECT e.id, n, 'Nivel ' || n
FROM public.empresas e, generate_series(1, 8) AS n;

-- Simula escolha prévia já salva no nível 02 que NÃO pode ser sobrescrita pela migração
INSERT INTO public.ew_niveis_permissoes VALUES
 ('11111111-1111-1111-1111-111111111111', 2, 'omie.configurar', false);

-- Aplica a migração duas vezes para provar idempotência
\i database/proposals/20261221_integracao_omie_equivalencias.sql
\i database/proposals/20261221_integracao_omie_equivalencias.sql

DO $$
DECLARE
  v_res jsonb;
  v_err text;
  v_emp_a uuid := '11111111-1111-1111-1111-111111111111';
  v_emp_b uuid := '22222222-2222-2222-2222-222222222222';
  v_obra_a uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_obra_b uuid := 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  v_forn_a uuid := 'ffffffff-ffff-ffff-ffff-ffffffffffff';
  v_forn_b uuid := 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee';
  v_op uuid := '99999999-9999-9999-9999-999999999999';
BEGIN
  -- 1. Provisionamento de permissões 01–08
  IF (SELECT count(*) FROM public.ew_permissoes_catalogo WHERE chave LIKE 'omie.%') <> 3 THEN
    RAISE EXCEPTION 'Esperadas 3 flags omie.* no catálogo';
  END IF;
  IF EXISTS (SELECT 1 FROM public.ew_niveis_permissoes WHERE nivel = 1 AND chave LIKE 'omie.%' AND NOT permitido) THEN
    RAISE EXCEPTION 'Nível 01 deve ter todas as flags omie.* habilitadas';
  END IF;
  IF EXISTS (SELECT 1 FROM public.ew_niveis_permissoes WHERE nivel = 8 AND chave LIKE 'omie.%' AND permitido) THEN
    RAISE EXCEPTION 'Nível 08 deve iniciar desmarcado';
  END IF;
  IF (SELECT permitido FROM public.ew_niveis_permissoes WHERE empresa_id = v_emp_a AND nivel = 2 AND chave = 'omie.configurar') <> false THEN
    RAISE EXCEPTION 'Escolha prévia do nível 02 foi sobrescrita indevidamente';
  END IF;

  -- 2. Permissão negada (usuário sem omie.consultar)
  PERFORM set_config('app.test_uid', '10000000-0000-0000-0000-000000000001', true);
  PERFORM set_config('app.test_empresa', v_emp_a::text, true);
  PERFORM set_config('app.test_flag_omie_consultar', 'false', true);
  PERFORM set_config('app.test_flag_omie_configurar', 'false', true);
  PERFORM set_config('app.test_flag_omie_exportar', 'false', true);

  BEGIN
    PERFORM public.ew_omie_consultar(v_emp_a, v_obra_a);
    RAISE EXCEPTION 'Consulta sem permissão deveria falhar';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
  END;

  -- 3. Fluxo completo permitido na Empresa A
  PERFORM set_config('app.test_flag_omie_consultar', 'true', true);
  PERFORM set_config('app.test_flag_omie_configurar', 'true', true);
  PERFORM set_config('app.test_flag_omie_exportar', 'true', true);

  v_res := public.ew_omie_salvar_config_empresa(v_emp_a, jsonb_build_object(
    'conta_corrente_padrao', 'Banco Itaú',
    'local_estoque_padrao', 'PADRAO',
    'categoria_venda_padrao', 'Venda de Esquadrias',
    'parcelas_padrao', 3
  ));
  IF v_res->>'conta_corrente_padrao' <> 'Banco Itaú' THEN
    RAISE EXCEPTION 'Configuração da empresa não foi salva';
  END IF;

  v_res := public.ew_omie_salvar_mapeamento_obra(
    v_emp_a, v_obra_a,
    jsonb_build_object('cliente_cnpj_cpf', '12.345.678/0001-99', 'cliente_razao_social', 'Construtora Alpha'),
    jsonb_build_array(jsonb_build_object('fornecedor_id', v_forn_a, 'cnpj_cpf', '98.765.432/0001-10', 'razao_social', 'PerfilSul SA')),
    jsonb_build_array(jsonb_build_object('tipo', 'categoria_despesa', 'chave_ewgest', 'aluminio', 'valor_omie', 'Perfis de Alumínio'))
  );
  IF v_res->'obra_dados'->>'cliente_cnpj_cpf' <> '12.345.678/0001-99' THEN
    RAISE EXCEPTION 'Dados da obra não persistidos';
  END IF;

  -- 4. Isolamento por empresa: bloquear obra ou fornecedor de outra empresa
  BEGIN
    PERFORM public.ew_omie_consultar(v_emp_a, v_obra_b);
    RAISE EXCEPTION 'Obra de outra empresa deveria ser bloqueada';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
  END;

  BEGIN
    PERFORM public.ew_omie_salvar_mapeamento_obra(
      v_emp_a, v_obra_a, '{}'::jsonb,
      jsonb_build_array(jsonb_build_object('fornecedor_id', v_forn_b, 'cnpj_cpf', '11111111000111')),
      '[]'::jsonb
    );
    RAISE EXCEPTION 'Fornecedor de outra empresa deveria ser bloqueado';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
  END;

  -- 5. Log de exportação idempotente
  v_res := public.ew_omie_registrar_exportacao(v_emp_a, v_obra_a, v_op, 'pedido_venda', 'modelo_oficial', 'OMIE_OB2026.xlsx', 4, 400000, 'hash123', '{"aba":"Omie_Pedido_Venda"}'::jsonb);
  IF (v_res->>'repetido')::boolean <> false THEN RAISE EXCEPTION 'Primeira gravação não deveria ser repetida'; END IF;
  v_res := public.ew_omie_registrar_exportacao(v_emp_a, v_obra_a, v_op, 'pedido_venda', 'modelo_oficial', 'OMIE_OB2026.xlsx', 4, 400000, 'hash123', '{"aba":"Omie_Pedido_Venda"}'::jsonb);
  IF (v_res->>'repetido')::boolean <> true THEN RAISE EXCEPTION 'Segunda gravação com mesmo operacao_id deveria ser idempotente'; END IF;
END $$;

\echo 'OK: test-omie-equivalencias-postgres validado com sucesso.'
