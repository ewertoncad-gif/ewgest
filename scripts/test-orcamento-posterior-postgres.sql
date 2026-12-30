-- ============================================================================
-- EWGEST v46.30.18 — Validação em PostgreSQL 17 descartável:
--   1. Obras importadas sem orçamento (sem linha em ew_obra_orcamento) permitem
--      recebimentos físicos e registro de despesas pelas 5 RPCs atualizadas.
--   2. ew_cadastrar_orcamento_obra_posterior valida permissões (ADM + obras.importar),
--      isolamento multiempresa, soma de 100% dos níveis e rateio determinístico
--      de precificação por m², gravando orçamento + níveis + precificação sem
--      alterar estoque físico nem despesas já registradas.
--   3. Idempotência por operacao_id e bloqueio contra sobrescrita de orçamento já existente.
--   4. Rollback completo remove a nova RPC e restaura as 5 RPCs anteriores sem perda de dados.
-- ============================================================================

\set ON_ERROR_STOP on

CREATE SCHEMA IF NOT EXISTS auth;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$
  SELECT nullif(current_setting('ew.test_uid', true), '')::uuid;
$$;

CREATE TABLE public.usuarios_empresas (
  empresa_id uuid NOT NULL,
  usuario_id uuid NOT NULL,
  perfil text NOT NULL
);

CREATE OR REPLACE FUNCTION public.ew_pode(p_empresa_id uuid, p_chave text)
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  SELECT coalesce(current_setting('ew.test_perm_' || p_chave, true), 'true') = 'true';
$$;

CREATE OR REPLACE FUNCTION public.ew_exigir_permissao(p_chave text)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
  IF coalesce(current_setting('ew.test_perm_' || p_chave, true), 'true') <> 'true' THEN
    RAISE EXCEPTION 'PERMISSAO_NEGADA: %', p_chave USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.ew_exigir_sessao_atual()
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.';
  END IF;
END;
$$;

CREATE TABLE public.obras (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  codigo text NOT NULL,
  nome text NOT NULL,
  arquivada_em timestamptz
);

CREATE TABLE public.tipologias (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  codigo text NOT NULL
);

CREATE TABLE public.esquadrias (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL REFERENCES public.obras(id),
  codigo text NOT NULL,
  descricao text,
  rotulo_tipologia_relatorio text,
  largura_mm numeric NOT NULL,
  altura_mm numeric NOT NULL,
  quantidade integer NOT NULL
);

CREATE TABLE public.ew_estoques_locais (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  excluido_em timestamptz
);

CREATE TABLE public.ew_fornecedores (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  nome text NOT NULL,
  ativo boolean NOT NULL DEFAULT true
);

CREATE TABLE public.ew_locais_fisicos (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  nome text NOT NULL,
  ativo boolean NOT NULL DEFAULT true
);

CREATE TABLE public.ew_unidades_medida (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  codigo text NOT NULL,
  ativo boolean NOT NULL DEFAULT true
);

CREATE TABLE public.ew_perfis (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  codigo text NOT NULL,
  descricao text NOT NULL
);

CREATE TABLE public.ew_acessorios (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  codigo text NOT NULL,
  descricao text NOT NULL,
  unidade_item text NOT NULL DEFAULT 'PC'
);

CREATE TABLE public.ew_materiais_variacoes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  tipo text NOT NULL,
  perfil_id uuid,
  acessorio_id uuid,
  ativo boolean NOT NULL DEFAULT true
);

CREATE TABLE public.ew_cem_obras_materiais (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  variacao_id uuid NOT NULL
);

CREATE TABLE public.ew_obra_orcamento (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  valor_total numeric(14,2) NOT NULL,
  aluminio numeric(14,2) NOT NULL DEFAULT 0,
  acessorios numeric(14,2) NOT NULL DEFAULT 0,
  vidros numeric(14,2) NOT NULL DEFAULT 0,
  outros numeric(14,2) NOT NULL DEFAULT 0,
  fabricacao numeric(14,2) NOT NULL DEFAULT 0,
  instalacao numeric(14,2) NOT NULL DEFAULT 0,
  criado_por uuid,
  UNIQUE (empresa_id, obra_id)
);

CREATE TABLE public.ew_niveis_orcamento_catalogo (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  nome text NOT NULL,
  categoria_base text NOT NULL,
  UNIQUE (empresa_id, nome)
);

CREATE TABLE public.ew_empresas_faturamento_catalogo (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  nome text NOT NULL,
  UNIQUE (empresa_id, nome)
);

CREATE TABLE public.ew_obra_orcamento_niveis (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  linha integer NOT NULL,
  nivel_id uuid NOT NULL,
  empresa_faturamento_id uuid NOT NULL,
  nivel_nome text NOT NULL,
  empresa_faturamento_nome text NOT NULL,
  categoria_base text NOT NULL,
  valor numeric(14,2) NOT NULL,
  percentual numeric(10,5) NOT NULL,
  faturar boolean NOT NULL
);

CREATE TABLE public.ew_obra_faturamentos (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  status text NOT NULL
);

CREATE TABLE public.ew_obra_despesas (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  categoria text NOT NULL,
  valor numeric(14,2) NOT NULL,
  origem text NOT NULL,
  fornecedor text,
  numero_documento text,
  data_documento date,
  chave_nfe text,
  status text NOT NULL,
  observacoes text,
  criado_por uuid,
  aprovado_por uuid,
  aprovado_em timestamptz,
  operacao_id uuid
);

CREATE TABLE public.ew_obra_despesas_itens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  despesa_id uuid NOT NULL REFERENCES public.ew_obra_despesas(id),
  empresa_id uuid NOT NULL,
  codigo_fornecedor text,
  descricao text,
  unidade text,
  quantidade numeric,
  valor_unitario numeric,
  valor_total numeric,
  perfil_id uuid,
  acessorio_id uuid
);

CREATE TABLE public.ew_estoque_obras_movimentos (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  variacao_id uuid NOT NULL,
  comprimento_mm integer,
  unidade text NOT NULL,
  quantidade_delta numeric NOT NULL,
  origem text NOT NULL,
  operacao_id uuid NOT NULL,
  observacao text,
  usuario_id uuid,
  local_estoque text
);

CREATE TABLE public.ew_nfe_recebimentos (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  despesa_item_id uuid NOT NULL,
  variacao_id uuid NOT NULL,
  comprimento_mm integer,
  unidade text NOT NULL,
  quantidade numeric NOT NULL,
  local_estoque text,
  movimento_id uuid NOT NULL,
  usuario_id uuid
);

CREATE TABLE public.ew_insumos_catalogo (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  categoria text NOT NULL,
  descricao text NOT NULL,
  unidade text NOT NULL,
  ativo boolean NOT NULL DEFAULT true,
  criado_por uuid,
  UNIQUE (empresa_id, categoria, descricao, unidade)
);

CREATE TABLE public.ew_insumos_movimentos (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  insumo_id uuid NOT NULL,
  local_estoque text NOT NULL,
  quantidade_delta numeric NOT NULL,
  origem text NOT NULL,
  despesa_item_id uuid NOT NULL,
  operacao_id uuid NOT NULL,
  observacao text,
  usuario_id uuid
);

CREATE TABLE public.ew_precificacao_revisoes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  versao integer NOT NULL,
  estado text NOT NULL DEFAULT 'aprovada',
  operacao_id uuid NOT NULL,
  operacao_hash text NOT NULL,
  fabricacao_original_centavos bigint NOT NULL,
  instalacao_original_centavos bigint NOT NULL,
  fabricacao_distribuida_centavos bigint NOT NULL,
  instalacao_distribuida_centavos bigint NOT NULL,
  percentual_fabricacao_bp integer NOT NULL,
  area_total_m2 numeric NOT NULL,
  motivo text,
  aprovado_por uuid
);

CREATE TABLE public.ew_precificacao_categorias (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  nome text NOT NULL,
  criado_por uuid
);
CREATE UNIQUE INDEX idx_prec_cat_emp_nome ON public.ew_precificacao_categorias (empresa_id, lower(btrim(nome)));

CREATE TABLE public.ew_precificacao_revisoes_categorias (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  revisao_id uuid NOT NULL REFERENCES public.ew_precificacao_revisoes(id),
  categoria_id uuid NOT NULL,
  categoria_nome_snapshot text NOT NULL,
  preco_base_m2_centavos bigint NOT NULL,
  area_m2 numeric NOT NULL,
  fabricacao_centavos bigint NOT NULL,
  instalacao_centavos bigint NOT NULL
);

CREATE TABLE public.ew_precificacao_revisoes_itens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  revisao_id uuid NOT NULL REFERENCES public.ew_precificacao_revisoes(id),
  indice_importacao integer NOT NULL,
  esquadria_id uuid NOT NULL,
  tipologia_id uuid,
  categoria_id uuid NOT NULL,
  categoria_nome_snapshot text NOT NULL,
  codigo_snapshot text,
  descricao_snapshot text,
  referencia_tipologia_snapshot text,
  linha_snapshot text,
  largura_mm numeric NOT NULL,
  altura_mm numeric NOT NULL,
  quantidade integer NOT NULL,
  area_m2 numeric NOT NULL,
  fabricacao_centavos bigint NOT NULL,
  instalacao_centavos bigint NOT NULL
);

CREATE TABLE public.ew_precificacao_tipologias_padrao (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  empresa_id uuid NOT NULL,
  tipologia_id uuid NOT NULL,
  categoria_id uuid NOT NULL,
  alterado_por uuid,
  atualizado_em timestamptz DEFAULT now(),
  UNIQUE (empresa_id, tipologia_id)
);

-- Aplicar a migração v46.30.18
\i database/proposals/20261230_orcamento_posterior_v463018.sql

-- Dados sintéticos para testes
DO $$
DECLARE
  v_emp_a uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  v_emp_b uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  v_adm_a uuid := '11111111-1111-4111-8111-111111111111';
  v_alm_a uuid := '22222222-2222-4222-8222-222222222222';
  v_adm_b uuid := '33333333-3333-4333-8333-333333333333';
  v_obra_1 uuid := '10000000-0000-4000-8000-000000000001';
  v_obra_2 uuid := '10000000-0000-4000-8000-000000000002';
  v_obra_3 uuid := '10000000-0000-4000-8000-000000000003';
  v_esq_1 uuid := '20000000-0000-4000-8000-000000000001';
  v_esq_2 uuid := '20000000-0000-4000-8000-000000000002';
  v_tip_1 uuid := '30000000-0000-4000-8000-000000000001';
  v_perf_1 uuid := '40000000-0000-4000-8000-000000000001';
  v_var_1 uuid := '50000000-0000-4000-8000-000000000001';
  v_op_orc uuid := '60000000-0000-4000-8000-000000000001';
  v_res jsonb;
  v_err text;
  v_mov_before integer;
  v_desp_before integer;
BEGIN
  INSERT INTO public.usuarios_empresas VALUES
    (v_emp_a, v_adm_a, 'administrador'),
    (v_emp_a, v_alm_a, 'almoxarife'),
    (v_emp_b, v_adm_b, 'administrador');

  INSERT INTO public.obras (id, empresa_id, codigo, nome) VALUES
    (v_obra_1, v_emp_a, 'OBRA-SEM-ORC-01', 'Obra Sem Orçamento Com Esquadrias'),
    (v_obra_2, v_emp_a, 'OBRA-SEM-ORC-02', 'Obra Sem Orçamento Só Alumínio'),
    (v_obra_3, v_emp_a, 'OBRA-SEM-ORC-03', 'Obra Para Teste Rollback');

  INSERT INTO public.ew_estoques_locais (empresa_id, obra_id) VALUES
    (v_emp_a, v_obra_1),
    (v_emp_a, v_obra_2),
    (v_emp_a, v_obra_3);

  INSERT INTO public.tipologias (id, empresa_id, codigo) VALUES (v_tip_1, v_emp_a, 'EA01');
  INSERT INTO public.esquadrias (id, empresa_id, obra_id, codigo, descricao, largura_mm, altura_mm, quantidade) VALUES
    (v_esq_1, v_emp_a, v_obra_1, 'EA01', 'JANELA 2 FOLHAS', 1200, 1000, 2),
    (v_esq_2, v_emp_a, v_obra_1, 'EA02', 'PORTA CORRER', 2000, 2100, 1);

  INSERT INTO public.ew_fornecedores (empresa_id, nome) VALUES (v_emp_a, 'FORNECEDOR TESTE');
  INSERT INTO public.ew_locais_fisicos (empresa_id, nome) VALUES (v_emp_a, 'GALPAO 1');
  INSERT INTO public.ew_unidades_medida (empresa_id, codigo) VALUES (v_emp_a, 'M2'), (v_emp_a, 'PC');
  INSERT INTO public.ew_perfis (id, empresa_id, codigo, descricao) VALUES (v_perf_1, v_emp_a, 'CG1016', 'MARCO SUPERIOR');
  INSERT INTO public.ew_materiais_variacoes (id, empresa_id, tipo, perfil_id) VALUES (v_var_1, v_emp_a, 'perfil', v_perf_1);
  INSERT INTO public.ew_cem_obras_materiais (empresa_id, obra_id, variacao_id) VALUES (v_emp_a, v_obra_1, v_var_1);

  -- Confirmar ausência de linha em ew_obra_orcamento (sem R$ 0,00 fictício)
  ASSERT NOT EXISTS (SELECT 1 FROM public.ew_obra_orcamento WHERE obra_id = v_obra_1),
    'Obra importada com Cadastrar depois não pode ter linha fictícia em ew_obra_orcamento';

  -- 1) Testar as 5 RPCs de recebimento e despesa EM OBRA SEM ORÇAMENTO
  PERFORM set_config('ew.test_uid', v_adm_a::text, true);

  v_res := public.ew_receber_materiais_almox(
    v_emp_a, v_obra_1, 'aluminio', 1200.00, 'FORNECEDOR TESTE', 'NF-ALU-01',
    DATE '2026-12-30', 'Recebimento antes do orçamento', 'GALPAO 1',
    jsonb_build_array(jsonb_build_object('variacao_id', v_var_1, 'quantidade', 10, 'comprimento_mm', 6000, 'valor_total', 1200.00)),
    gen_random_uuid()
  );
  ASSERT (v_res ->> 'itens_recebidos')::integer = 1, 'ew_receber_materiais_almox deve funcionar sem orçamento';

  v_res := public.ew_insumos_receber(
    v_emp_a, v_obra_1, 'vidros', 850.50, 'FORNECEDOR TESTE', 'NF-VID-01',
    DATE '2026-12-30', 'Vidro recebido antes do orçamento', gen_random_uuid(),
    jsonb_build_array(jsonb_build_object('descricao', 'VIDRO TEMPERADO 8MM', 'unidade', 'M2', 'quantidade', 5, 'valor_total', 850.50)),
    'GALPAO 1'
  );
  ASSERT (v_res ->> 'estoque_fisico')::boolean IS TRUE, 'ew_insumos_receber deve funcionar sem orçamento';

  v_res := public.ew_registrar_despesa_financeira(
    v_emp_a, v_obra_1, 'aluminio', 400.00, 'FORNECEDOR TESTE', 'NF-FIN-01',
    DATE '2026-12-30', 'manual', NULL, '[]'::jsonb, 'Despesa direta antes do orçamento', gen_random_uuid()
  );
  ASSERT (v_res ->> 'valor')::numeric = 400.00, 'ew_registrar_despesa_financeira deve funcionar sem orçamento';

  -- Como almoxarife: ew_receber_despesa_com_itens_almox e ew_submeter_nfe_almox
  PERFORM set_config('ew.test_uid', v_alm_a::text, true);

  v_res := public.ew_receber_despesa_com_itens_almox(
    v_emp_a, v_obra_1, 'outros', 300.00, 'FORNECEDOR TESTE', 'NF-OUT-01',
    DATE '2026-12-30', 'Insumo almox sem orçamento', gen_random_uuid(),
    jsonb_build_array(jsonb_build_object('descricao', 'SILICONE NEUTRO', 'unidade', 'PC', 'quantidade', 10, 'valor_total', 300.00))
  );
  ASSERT (v_res ->> 'itens_recebidos')::integer = 1, 'ew_receber_despesa_com_itens_almox deve funcionar sem orçamento';

  v_res := public.ew_submeter_nfe_almox(
    v_emp_a, v_obra_1, 'aluminio', 500.00, 'FORNECEDOR TESTE', 'NF-XML-01',
    DATE '2026-12-30', repeat('1', 44),
    jsonb_build_array(jsonb_build_object('codigo', 'CG1016', 'descricao', 'PERFIL', 'unidade', 'UN', 'quantidade', 2, 'valor_unitario', 250, 'valor_total', 500)),
    'XML sem orçamento', gen_random_uuid()
  );
  ASSERT v_res ->> 'status' = 'pendente', 'ew_submeter_nfe_almox deve funcionar sem orçamento';

  -- 2) Segurança no cadastro posterior: almoxarife, outra empresa e sem permissão devem ser bloqueados
  BEGIN
    PERFORM public.ew_cadastrar_orcamento_obra_posterior(
      v_emp_a, v_obra_1,
      jsonb_build_object('valor_total', 10000, 'niveis', jsonb_build_array(
        jsonb_build_object('nivel', 'ALUMINIO', 'empresa_faturamento', 'EW', 'categoria_base', 'aluminio', 'valor', 10000, 'faturar', false)
      )),
      NULL, v_op_orc
    );
    RAISE EXCEPTION 'Almoxarife não deveria cadastrar orçamento posterior';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT;
    ASSERT v_err LIKE '%Somente ADM%', 'Esperado bloqueio de ADM, veio: ' || v_err;
  END;

  PERFORM set_config('ew.test_uid', v_adm_b::text, true);
  BEGIN
    PERFORM public.ew_cadastrar_orcamento_obra_posterior(
      v_emp_a, v_obra_1,
      jsonb_build_object('valor_total', 10000, 'niveis', jsonb_build_array(
        jsonb_build_object('nivel', 'ALUMINIO', 'empresa_faturamento', 'EW', 'categoria_base', 'aluminio', 'valor', 10000, 'faturar', false)
      )),
      NULL, v_op_orc
    );
    RAISE EXCEPTION 'Outra empresa não deveria cadastrar orçamento posterior';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT;
    ASSERT v_err LIKE '%Somente ADM%', 'Esperado isolamento multiempresa, veio: ' || v_err;
  END;

  PERFORM set_config('ew.test_uid', v_adm_a::text, true);
  PERFORM set_config('ew.test_perm_obras.importar', 'false', true);
  BEGIN
    PERFORM public.ew_cadastrar_orcamento_obra_posterior(
      v_emp_a, v_obra_1,
      jsonb_build_object('valor_total', 10000, 'niveis', jsonb_build_array(
        jsonb_build_object('nivel', 'ALUMINIO', 'empresa_faturamento', 'EW', 'categoria_base', 'aluminio', 'valor', 10000, 'faturar', false)
      )),
      NULL, v_op_orc
    );
    RAISE EXCEPTION 'Sem permissão obras.importar deveria falhar';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT;
    ASSERT v_err LIKE '%PERMISSAO_NEGADA%', 'Esperado PERMISSAO_NEGADA, veio: ' || v_err;
  END;
  PERFORM set_config('ew.test_perm_obras.importar', 'true', true);

  -- 3) Cadastro posterior completo (com níveis + precificação determinística por m²) preservando estoque e despesas anteriores
  SELECT count(*) INTO v_mov_before FROM public.ew_estoque_obras_movimentos WHERE obra_id = v_obra_1;
  SELECT count(*) INTO v_desp_before FROM public.ew_obra_despesas WHERE obra_id = v_obra_1;

  -- Áreas: esq_1 = 1.2 * 1.0 * 2 = 2.4 m²; esq_2 = 2.0 * 2.1 * 1 = 4.2 m²; total = 6.6 m²
  -- Com preço base igual (100000 centavos/m²), pesos são 24 e 42 (proporção 4/11 e 7/11).
  -- Fabricação = 660000 centavos (6600.00): esq_1 = 240000, esq_2 = 420000.
  -- Instalação = 330000 centavos (3300.00): esq_1 = 120000, esq_2 = 210000.
  -- Total fab+inst = 990000 centavos; percentual_fabricacao_bp = round(660000 * 10000 / 990000) = 6667.
  v_res := public.ew_cadastrar_orcamento_obra_posterior(
    v_emp_a,
    v_obra_1,
    jsonb_build_object(
      'valor_total', 15000.00,
      'niveis', jsonb_build_array(
        jsonb_build_object('nivel', 'ALUMINIO', 'empresa_faturamento', 'EW ESQUADRIAS', 'categoria_base', 'aluminio', 'valor', 5100.00, 'faturar', false),
        jsonb_build_object('nivel', 'FABRICACAO', 'empresa_faturamento', 'EW ESQUADRIAS', 'categoria_base', 'fabricacao', 'valor', 6600.00, 'faturar', true),
        jsonb_build_object('nivel', 'INSTALACAO', 'empresa_faturamento', 'EW ESQUADRIAS', 'categoria_base', 'instalacao', 'valor', 3300.00, 'faturar', true)
      )
    ),
    jsonb_build_object(
      'versao', 1,
      'percentual_fabricacao_bp', 6667,
      'percentual_ajustado', false,
      'fabricacao_original_centavos', 660000,
      'instalacao_original_centavos', 330000,
      'fabricacao_distribuida_centavos', 660000,
      'instalacao_distribuida_centavos', 330000,
      'categorias', jsonb_build_array(
        jsonb_build_object('id_local', 'c1', 'nome', 'PADRAO', 'preco_base_m2_centavos', 100000, 'area_m2', 6.6, 'fabricacao_centavos', 660000, 'instalacao_centavos', 330000)
      ),
      'itens', jsonb_build_array(
        jsonb_build_object('indice_importacao', 0, 'esquadria_id', v_esq_1, 'codigo', 'EA01', 'descricao', 'JANELA 2 FOLHAS', 'referencia_tipologia', 'EA01', 'largura_mm', 1200, 'altura_mm', 1000, 'quantidade', 2, 'area_m2', 2.4, 'categoria_id_local', 'c1', 'fabricacao_centavos', 240000, 'instalacao_centavos', 120000, 'definir_padrao_tipologia', true),
        jsonb_build_object('indice_importacao', 1, 'esquadria_id', v_esq_2, 'codigo', 'EA02', 'descricao', 'PORTA CORRER', 'referencia_tipologia', 'EA02', 'largura_mm', 2000, 'altura_mm', 2100, 'quantidade', 1, 'area_m2', 4.2, 'categoria_id_local', 'c1', 'fabricacao_centavos', 420000, 'instalacao_centavos', 210000, 'definir_padrao_tipologia', false)
      )
    ),
    v_op_orc
  );
  ASSERT (v_res ->> 'orcamento_gravado')::boolean IS TRUE, 'Orçamento deve ser gravado';
  ASSERT (v_res ->> 'precificacao_gravada')::boolean IS TRUE, 'Precificação deve ser gravada';
  ASSERT (v_res ->> 'estoque_fisico_alterado')::boolean IS FALSE, 'Estoque físico não pode ser alterado';
  ASSERT (SELECT count(*) FROM public.ew_estoque_obras_movimentos WHERE obra_id = v_obra_1) = v_mov_before,
    'Movimentos de estoque anteriores devem ser preservados integralmente';
  ASSERT (SELECT count(*) FROM public.ew_obra_despesas WHERE obra_id = v_obra_1) = v_desp_before,
    'Despesas anteriores devem ser preservadas integralmente';
  ASSERT (SELECT count(*) FROM public.ew_obra_orcamento_niveis WHERE obra_id = v_obra_1) = 3,
    'Devem existir 3 níveis gravados';
  ASSERT (SELECT count(*) FROM public.ew_precificacao_revisoes_itens WHERE obra_id = v_obra_1) = 2,
    'Devem existir 2 itens de precificação gravados';

  -- 4) Idempotência com mesmo operacao_id + payload
  v_res := public.ew_cadastrar_orcamento_obra_posterior(
    v_emp_a,
    v_obra_1,
    jsonb_build_object(
      'valor_total', 15000.00,
      'niveis', jsonb_build_array(
        jsonb_build_object('nivel', 'ALUMINIO', 'empresa_faturamento', 'EW ESQUADRIAS', 'categoria_base', 'aluminio', 'valor', 5100.00, 'faturar', false),
        jsonb_build_object('nivel', 'FABRICACAO', 'empresa_faturamento', 'EW ESQUADRIAS', 'categoria_base', 'fabricacao', 'valor', 6600.00, 'faturar', true),
        jsonb_build_object('nivel', 'INSTALACAO', 'empresa_faturamento', 'EW ESQUADRIAS', 'categoria_base', 'instalacao', 'valor', 3300.00, 'faturar', true)
      )
    ),
    jsonb_build_object(
      'versao', 1,
      'percentual_fabricacao_bp', 6667,
      'percentual_ajustado', false,
      'fabricacao_original_centavos', 660000,
      'instalacao_original_centavos', 330000,
      'fabricacao_distribuida_centavos', 660000,
      'instalacao_distribuida_centavos', 330000,
      'categorias', jsonb_build_array(
        jsonb_build_object('id_local', 'c1', 'nome', 'PADRAO', 'preco_base_m2_centavos', 100000, 'area_m2', 6.6, 'fabricacao_centavos', 660000, 'instalacao_centavos', 330000)
      ),
      'itens', jsonb_build_array(
        jsonb_build_object('indice_importacao', 0, 'esquadria_id', v_esq_1, 'codigo', 'EA01', 'descricao', 'JANELA 2 FOLHAS', 'referencia_tipologia', 'EA01', 'largura_mm', 1200, 'altura_mm', 1000, 'quantidade', 2, 'area_m2', 2.4, 'categoria_id_local', 'c1', 'fabricacao_centavos', 240000, 'instalacao_centavos', 120000, 'definir_padrao_tipologia', true),
        jsonb_build_object('indice_importacao', 1, 'esquadria_id', v_esq_2, 'codigo', 'EA02', 'descricao', 'PORTA CORRER', 'referencia_tipologia', 'EA02', 'largura_mm', 2000, 'altura_mm', 2100, 'quantidade', 1, 'area_m2', 4.2, 'categoria_id_local', 'c1', 'fabricacao_centavos', 420000, 'instalacao_centavos', 210000, 'definir_padrao_tipologia', false)
      )
    ),
    v_op_orc
  );
  ASSERT (v_res ->> 'ja_registrado')::boolean IS TRUE, 'Reenvio idêntico deve retornar ja_registrado=true';

  -- 5) Bloqueio contra sobrescrita de orçamento já cadastrado
  BEGIN
    PERFORM public.ew_cadastrar_orcamento_obra_posterior(
      v_emp_a, v_obra_1,
      jsonb_build_object('valor_total', 20000.00, 'niveis', jsonb_build_array(
        jsonb_build_object('nivel', 'ALUMINIO', 'empresa_faturamento', 'EW ESQUADRIAS', 'categoria_base', 'aluminio', 'valor', 20000.00, 'faturar', false)
      )),
      NULL, gen_random_uuid()
    );
    RAISE EXCEPTION 'Não deveria sobrescrever orçamento já cadastrado';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT;
    ASSERT v_err LIKE '%já possui orçamento cadastrado%', 'Esperado bloqueio de sobrescrita, veio: ' || v_err;
  END;

  -- 6) Cadastro posterior sem fabricação/instalação (p_precificacao = NULL)
  v_res := public.ew_cadastrar_orcamento_obra_posterior(
    v_emp_a, v_obra_2,
    jsonb_build_object('valor_total', 8000.00, 'niveis', jsonb_build_array(
      jsonb_build_object('nivel', 'ALUMINIO', 'empresa_faturamento', 'EW ESQUADRIAS', 'categoria_base', 'aluminio', 'valor', 8000.00, 'faturar', false)
    )),
    NULL, gen_random_uuid()
  );
  ASSERT (v_res ->> 'orcamento_gravado')::boolean IS TRUE AND (v_res ->> 'precificacao_gravada')::boolean IS FALSE,
    'Obra sem fabricação/instalação deve gravar orçamento com precificacao_gravada=false';
END $$;

-- 7) Validar rollback completo sem perda de dados
\i database/proposals/20261230_orcamento_posterior_v463018_rollback.sql

DO $$
DECLARE
  v_emp_a uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  v_adm_a uuid := '11111111-1111-4111-8111-111111111111';
  v_obra_3 uuid := '10000000-0000-4000-8000-000000000003';
  v_err text;
BEGIN
  ASSERT NOT EXISTS (
    SELECT 1 FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'ew_cadastrar_orcamento_obra_posterior'
  ), 'Rollback deve remover ew_cadastrar_orcamento_obra_posterior';

  ASSERT (SELECT count(*) FROM public.ew_obra_orcamento) = 2,
    'Rollback não pode apagar orçamentos já gravados';
  ASSERT (SELECT count(*) FROM public.ew_obra_despesas) = 5,
    'Rollback não pode apagar despesas já gravadas';

  -- Confirmar que após o rollback as RPCs voltaram a exigir ew_obra_orcamento para obra sem orçamento
  PERFORM set_config('ew.test_uid', v_adm_a::text, true);
  BEGIN
    PERFORM public.ew_registrar_despesa_financeira(
      v_emp_a, v_obra_3, 'aluminio', 100.00, 'FORNECEDOR TESTE', 'NF-RB-01',
      DATE '2026-12-30', 'manual', NULL, '[]'::jsonb, 'Teste pós rollback', gen_random_uuid()
    );
    RAISE EXCEPTION 'Após rollback, obra sem orçamento deveria voltar a ser bloqueada em ew_registrar_despesa_financeira';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT;
    ASSERT v_err LIKE '%orçamento%', 'Esperado comportamento pré-v46.30.18 após rollback, veio: ' || v_err;
  END;
END $$;

SELECT 'OK v46.30.18 PostgreSQL 17: migração, 5 RPCs liberadas sem orçamento, cadastro posterior, idempotência, isolamento e rollback validados.' AS resultado;
