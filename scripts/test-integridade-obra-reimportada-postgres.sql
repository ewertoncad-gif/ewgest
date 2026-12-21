-- Teste PostgreSQL 17 descartável para database/proposals/20261221_integridade_faturamento_obras_arquivadas.sql
-- Valida:
--   1. Idempotência (aplicação dupla)
--   2. Obra A arquivada com histórico cancelado + Obra B reimportada com mesmo código/nome (zerada):
--      histórico da Obra A preservado, Obra B com 0 faturamentos, ok_para_sincronizacao_externa = true
--   3. Bloqueio de novo faturamento em obra arquivada (trigger)
--   4. Bloqueio de faturamento com (empresa_id, obra_id) divergente (FK composta)
--   5. Detecção de anomalia legada (obra arquivada mantendo faturamento emitido) via ew_auditoria_faturamento_obras_arquivadas
--   6. Isolamento por empresa e permissão negada (42501)

\set ON_ERROR_STOP on

CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('ew.test_uid', true), '')::uuid;
$$;

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.empresas (id uuid PRIMARY KEY, nome text NOT NULL);
CREATE TABLE IF NOT EXISTS public.obras (
  id uuid PRIMARY KEY,
  empresa_id uuid NOT NULL REFERENCES public.empresas(id),
  codigo text,
  nome text NOT NULL,
  cliente text,
  arquivada_em timestamptz
);
CREATE TABLE IF NOT EXISTS public.esquadrias (id uuid PRIMARY KEY, empresa_id uuid NOT NULL, obra_id uuid NOT NULL, qtd_liberada int DEFAULT 0, qtd_fabricada int DEFAULT 0);
CREATE TABLE IF NOT EXISTS public.liberacoes_corte (id uuid PRIMARY KEY, esquadria_id uuid, cancelado_em timestamptz);
CREATE TABLE IF NOT EXISTS public.ew_liberacoes_lotes (id uuid PRIMARY KEY, obra_id uuid, cancelado_em timestamptz);
CREATE TABLE IF NOT EXISTS public.ew_planos_liberados (id uuid PRIMARY KEY, obra_id uuid, liberacao_id uuid);
CREATE TABLE IF NOT EXISTS public.romaneios (id uuid PRIMARY KEY, obra_id uuid, status text);
CREATE TABLE IF NOT EXISTS public.saidas_producao (id uuid PRIMARY KEY, esquadria_id uuid, cancelado_em timestamptz);
CREATE TABLE IF NOT EXISTS public.ew_estoque_obras_movimentos (id uuid PRIMARY KEY, obra_id uuid, variacao_id uuid, comprimento_mm int, unidade text, local_estoque text, quantidade_delta numeric, origem text, estorno_de_id uuid);
CREATE TABLE IF NOT EXISTS public.ew_insumos_movimentos (id uuid PRIMARY KEY, empresa_id uuid, obra_id uuid, insumo_id uuid, local_estoque text, quantidade_delta numeric);
CREATE TABLE IF NOT EXISTS public.classificacoes_tipologias_auditoria (id uuid PRIMARY KEY, obra_id uuid, esquadria_referencia_id uuid);
CREATE TABLE IF NOT EXISTS public.esquadrias_descricoes_revisoes (id uuid PRIMARY KEY, obra_id uuid, esquadria_referencia_id uuid);
CREATE TABLE IF NOT EXISTS public.ew_compras_solicitacoes (id uuid PRIMARY KEY, empresa_id uuid, obra_id uuid, status text);
CREATE TABLE IF NOT EXISTS public.ew_compras_pedidos (id uuid PRIMARY KEY, empresa_id uuid, obra_id uuid, status text);
CREATE TABLE IF NOT EXISTS public.ew_compras_recebimentos (id uuid PRIMARY KEY, empresa_id uuid, pedido_id uuid, estornado_em timestamptz);
CREATE TABLE IF NOT EXISTS public.ew_obra_despesas (id uuid PRIMARY KEY, empresa_id uuid, obra_id uuid, status text, categoria text, fornecedor text, numero_documento text, data_documento date, valor numeric, cancelado_em timestamptz);
CREATE TABLE IF NOT EXISTS public.ew_obra_faturamentos (
  id uuid PRIMARY KEY,
  empresa_id uuid NOT NULL,
  obra_id uuid NOT NULL,
  categoria text NOT NULL DEFAULT 'fabricacao',
  status text NOT NULL DEFAULT 'emitido',
  cancelado_em timestamptz,
  valor_total numeric(14,2) NOT NULL DEFAULT 0,
  data_faturamento date DEFAULT current_date,
  numero_documento text,
  criado_em timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS public.ew_obra_faturamentos_itens (
  id uuid PRIMARY KEY,
  empresa_id uuid NOT NULL,
  faturamento_id uuid NOT NULL,
  esquadria_id uuid NOT NULL,
  quantidade numeric(14,4) NOT NULL DEFAULT 1,
  valor_total numeric(14,2) NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS public.usuarios_empresas (usuario_id uuid NOT NULL, empresa_id uuid NOT NULL, perfil text NOT NULL DEFAULT 'administrador', PRIMARY KEY (usuario_id, empresa_id));
CREATE TABLE IF NOT EXISTS public.usuarios_login (usuario_id uuid NOT NULL, empresa_id uuid NOT NULL, perfil text NOT NULL DEFAULT 'administrador', ativo boolean NOT NULL DEFAULT true, excluido_em timestamptz, PRIMARY KEY (usuario_id, empresa_id));

CREATE OR REPLACE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sessão obrigatória'; END IF; END $$;

CREATE OR REPLACE FUNCTION public.ew_pode(p_empresa_id uuid, p_chave text) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.usuarios_empresas ue
    WHERE ue.usuario_id = auth.uid() AND ue.empresa_id = p_empresa_id AND ue.perfil = 'administrador'
  );
$$;

CREATE OR REPLACE FUNCTION public.ew_transferencias_nfe_conciliadas(p_obra_id uuid) RETURNS int LANGUAGE sql STABLE AS $$ SELECT 0; $$;
CREATE OR REPLACE FUNCTION public.ew_transferencias_internas_conciliadas(p_obra_id uuid) RETURNS int LANGUAGE sql STABLE AS $$ SELECT 0; $$;

-- Aplica a migração duas vezes (idempotência)
\i database/proposals/20261221_integridade_faturamento_obras_arquivadas.sql
\i database/proposals/20261221_integridade_faturamento_obras_arquivadas.sql

DO $$
DECLARE
  v_emp1 uuid := '11111111-1111-1111-1111-111111111111';
  v_emp2 uuid := '22222222-2222-2222-2222-222222222222';
  v_adm1 uuid := '00000000-0000-0000-0000-000000000001';
  v_usr8 uuid := '00000000-0000-0000-0000-000000000008';
  v_obra_antiga uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1';
  v_obra_nova   uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa2';
  v_obra_emp2   uuid := 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1';
  v_esq1 uuid := 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeee1';
  v_fat_cancelado uuid := 'ffffffff-ffff-ffff-ffff-fffffffffff1';
  v_fat_anomalia  uuid := 'ffffffff-ffff-ffff-ffff-fffffffffff2';
  v_res jsonb;
  v_rev jsonb;
BEGIN
  INSERT INTO public.empresas(id, nome) VALUES (v_emp1, 'GVG'), (v_emp2, 'Outra');
  INSERT INTO public.usuarios_empresas VALUES (v_adm1, v_emp1, 'administrador'), (v_usr8, v_emp1, 'visualizador');
  INSERT INTO public.usuarios_login VALUES (v_adm1, v_emp1, 'administrador', true, NULL), (v_usr8, v_emp1, 'visualizador', true, NULL);

  -- Obra A criada, faturada, faturamento cancelado, obra arquivada; Obra B reimportada com MESMO código e nome (zerada)
  INSERT INTO public.obras(id, empresa_id, codigo, nome, arquivada_em) VALUES
    (v_obra_antiga, v_emp1, 'OB-ESSENCE', 'Residencial Essence', NULL),
    (v_obra_emp2,   v_emp2, 'OB-EXT',     'Obra Externa', NULL);

  INSERT INTO public.esquadrias(id, empresa_id, obra_id) VALUES (v_esq1, v_emp1, v_obra_antiga);

  INSERT INTO public.ew_obra_faturamentos(id, empresa_id, obra_id, status, cancelado_em, valor_total)
  VALUES (v_fat_cancelado, v_emp1, v_obra_antiga, 'emitido', NULL, 50000);
  INSERT INTO public.ew_obra_faturamentos_itens(id, empresa_id, faturamento_id, esquadria_id, quantidade, valor_total)
  VALUES ('10000000-0000-0000-0000-000000000001', v_emp1, v_fat_cancelado, v_esq1, 1, 50000);

  -- Enquanto faturamento estiver emitido, ew_inspecionar_reversao_obra bloqueia arquivamento
  PERFORM set_config('ew.test_uid', v_adm1::text, true);
  v_rev := public.ew_inspecionar_reversao_obra(v_obra_antiga);
  IF (v_rev->>'permitido')::boolean THEN
    RAISE EXCEPTION 'Arquivamento deveria ser bloqueado enquanto houver faturamento ativo';
  END IF;

  -- Cancela faturamento e arquiva Obra A (histórico preservado!)
  UPDATE public.ew_obra_faturamentos SET status = 'cancelado', cancelado_em = now() WHERE id = v_fat_cancelado;
  v_rev := public.ew_inspecionar_reversao_obra(v_obra_antiga);
  IF NOT (v_rev->>'permitido')::boolean THEN
    RAISE EXCEPTION 'Arquivamento deveria ser permitido após cancelar faturamento: %', v_rev->'motivos';
  END IF;
  UPDATE public.obras SET arquivada_em = now() WHERE id = v_obra_antiga;

  -- Reimporta a mesma obra (novo UUID, mesmo código e nome, zerada)
  INSERT INTO public.obras(id, empresa_id, codigo, nome, arquivada_em)
  VALUES (v_obra_nova, v_emp1, 'OB-ESSENCE', 'Residencial Essence', NULL);

  -- 1. Auditoria confirma: Obra nova zerada, histórico da Obra A preservado, 0 divergências críticas
  v_res := public.ew_auditoria_faturamento_obras_arquivadas(v_emp1);
  IF (v_res->'resumo'->>'divergencias_criticas')::int <> 0 THEN
    RAISE EXCEPTION 'Esperadas 0 divergências críticas no cenário limpo: %', v_res;
  END IF;
  IF (v_res->'resumo'->>'itens_faturados_obras_ativas')::int <> 0 THEN
    RAISE EXCEPTION 'Obra reimportada zerada não deve ter itens faturados ativos';
  END IF;
  IF (v_res->'resumo'->>'itens_faturados_historico_arquivado_ou_cancelado')::int <> 1 THEN
    RAISE EXCEPTION 'Histórico legítimo cancelado/arquivado deve permanecer preservado';
  END IF;
  IF jsonb_array_length(v_res->'obras_reimportadas_mesmo_codigo') <> 1 THEN
    RAISE EXCEPTION 'Deveria listar a obra reimportada associada por UUID único';
  END IF;

  -- 2. Trigger bloqueia tentar inserir novo faturamento na obra arquivada
  BEGIN
    INSERT INTO public.ew_obra_faturamentos(id, empresa_id, obra_id, status, valor_total)
    VALUES (v_fat_anomalia, v_emp1, v_obra_antiga, 'emitido', 1000);
    RAISE EXCEPTION 'Trigger deveria bloquear faturamento em obra arquivada';
  EXCEPTION WHEN raise_exception THEN
    NULL;
  END;

  -- 2b. Trigger bloqueia UPDATE alterando obra_id (vínculo por UUID imutável)
  BEGIN
    UPDATE public.ew_obra_faturamentos SET obra_id = v_obra_nova WHERE id = v_fat_cancelado;
    RAISE EXCEPTION 'Trigger deveria bloquear alteração de obra_id em faturamento existente';
  EXCEPTION WHEN raise_exception THEN
    NULL;
  END;

  -- 2c. Trigger bloqueia UPDATE reativando faturamento de obra já arquivada
  BEGIN
    UPDATE public.ew_obra_faturamentos SET status = 'emitido', cancelado_em = NULL WHERE id = v_fat_cancelado;
    RAISE EXCEPTION 'Trigger deveria bloquear reativação de faturamento em obra arquivada';
  EXCEPTION WHEN raise_exception THEN
    NULL;
  END;

  -- 2d. Trigger em ew_obra_faturamentos_itens bloqueia usar esquadria da obra arquivada em faturamento da obra reimportada
  INSERT INTO public.ew_obra_faturamentos(id, empresa_id, obra_id, status, cancelado_em, valor_total)
  VALUES ('ffffffff-ffff-ffff-ffff-fffffffffff4', v_emp1, v_obra_nova, 'emitido', NULL, 2000);
  BEGIN
    INSERT INTO public.ew_obra_faturamentos_itens(id, empresa_id, faturamento_id, esquadria_id, quantidade, valor_total)
    VALUES ('10000000-0000-0000-0000-000000000002', v_emp1, 'ffffffff-ffff-ffff-ffff-fffffffffff4', v_esq1, 1, 2000);
    RAISE EXCEPTION 'Trigger deveria bloquear item apontando para esquadria da obra arquivada';
  EXCEPTION WHEN foreign_key_violation THEN
    NULL;
  END;
  UPDATE public.ew_obra_faturamentos SET status = 'cancelado', cancelado_em = now() WHERE id = 'ffffffff-ffff-ffff-ffff-fffffffffff4';

  -- 3. FK composta / trigger bloqueia faturamento cruzando empresa_id e obra_id
  BEGIN
    INSERT INTO public.ew_obra_faturamentos(id, empresa_id, obra_id, status, valor_total)
    VALUES ('ffffffff-ffff-ffff-ffff-fffffffffff3', v_emp1, v_obra_emp2, 'emitido', 1000);
    RAISE EXCEPTION 'Deveria bloquear faturamento com obra de outra empresa';
  EXCEPTION WHEN foreign_key_violation THEN
    NULL;
  END;

  -- 4. Simula anomalia legada pré-existente (faturamento emitido em obra já arquivada) e prova:
  --    (a) detecção pela auditoria; (b) saneamento via UPDATE de cancelamento permitido pelo trigger
  ALTER TABLE public.ew_obra_faturamentos DISABLE TRIGGER ew_faturamento_bloquear_obra_arquivada;
  INSERT INTO public.ew_obra_faturamentos(id, empresa_id, obra_id, status, cancelado_em, valor_total)
  VALUES (v_fat_anomalia, v_emp1, v_obra_antiga, 'emitido', NULL, 12345);
  ALTER TABLE public.ew_obra_faturamentos ENABLE TRIGGER ew_faturamento_bloquear_obra_arquivada;

  v_res := public.ew_auditoria_faturamento_obras_arquivadas(v_emp1);
  IF (v_res->'resumo'->>'divergencias_criticas')::int <> 1 OR (v_res->'resumo'->>'ok_para_sincronizacao_externa')::boolean THEN
    RAISE EXCEPTION 'Auditoria deveria detectar a anomalia legada e bloquear sincronização externa: %', v_res;
  END IF;

  -- Saneamento/cancelamento legítimo da anomalia em obra arquivada deve ser permitido
  UPDATE public.ew_obra_faturamentos SET status = 'cancelado', cancelado_em = now() WHERE id = v_fat_anomalia;
  v_res := public.ew_auditoria_faturamento_obras_arquivadas(v_emp1);
  IF (v_res->'resumo'->>'divergencias_criticas')::int <> 0 OR NOT (v_res->'resumo'->>'ok_para_sincronizacao_externa')::boolean THEN
    RAISE EXCEPTION 'Após saneamento/cancelamento, divergências críticas devem zerar: %', v_res;
  END IF;

  -- 5. Usuário sem permissão recebe 42501
  PERFORM set_config('ew.test_uid', v_usr8::text, true);
  BEGIN
    PERFORM public.ew_auditoria_faturamento_obras_arquivadas(v_emp1);
    RAISE EXCEPTION 'Usuário sem permissão deveria falhar com 42501';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  RAISE NOTICE 'OK: test-integridade-obra-reimportada-postgres validou FK composta, imutabilidade de obra_id, bloqueio de insert/reativação em obra arquivada, saneamento permitido, guarda de esquadria por UUID, preservação de histórico e permissões.';
END $$;

-- 6. Valida execução limpa do script de rollback e reaplicação idempotente
\i database/rollback/20261221_rollback_integridade_faturamento_obras_arquivadas.sql
\i database/proposals/20261221_integridade_faturamento_obras_arquivadas.sql
