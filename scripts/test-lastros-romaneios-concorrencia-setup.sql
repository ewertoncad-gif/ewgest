-- PostgreSQL descartável, sem conexão com Supabase. Funções de autorização sintéticas.
\set ON_ERROR_STOP on
BEGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT '00000000-0000-0000-0000-000000000001'::uuid$$;
CREATE TABLE public.usuarios_empresas(empresa_id uuid,usuario_id uuid);
CREATE FUNCTION public.ew_exigir_permissao(k text) RETURNS void LANGUAGE plpgsql AS $$BEGIN IF current_setting('test.perm',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'Sem permissão';END IF;END$$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$BEGIN IF current_setting('test.session',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'Sessão inválida';END IF;END$$;
CREATE FUNCTION public.ew_pode(e uuid,k text) RETURNS boolean LANGUAGE sql STABLE AS $$SELECT e='00000000-0000-0000-0000-000000000010'::uuid AND current_setting('test.perm',true)='yes'$$;
CREATE TABLE public.romaneios(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,numero text,status text,cancelado_em timestamptz,cancelado_por uuid,motivo_cancelamento text);
CREATE TABLE public.esquadrias(id uuid PRIMARY KEY);
CREATE TABLE public.saidas_producao(id uuid PRIMARY KEY,esquadria_id uuid,tipo text,quantidade integer,composicao_revisao_id uuid,componente_id text,equivalente_expedido numeric,cancelado_em timestamptz,cancelado_por uuid);
CREATE TABLE public.romaneios_itens(romaneio_id uuid,esquadria_id uuid,natureza text,saida_producao_id uuid,tipo_saida text,quantidade integer,composicao_revisao_id uuid,componente_id text,equivalente_expedido numeric);
CREATE TABLE public.ew_obra_faturamentos(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,status text,valor_total numeric);
CREATE TABLE public.ew_obra_faturamentos_itens(faturamento_id uuid,esquadria_id uuid,quantidade numeric);
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid,obra_id uuid,variacao_id uuid,comprimento_mm integer,unidade text,quantidade_delta numeric,origem text,operacao_id uuid,observacao text,usuario_id uuid,local_estoque text,estorno_de_id uuid);
CREATE TABLE public.ew_romaneios_materiais_saidas(id uuid PRIMARY KEY,romaneio_id uuid,movimento_id uuid,estorno_movimento_id uuid);
INSERT INTO public.usuarios_empresas VALUES('00000000-0000-0000-0000-000000000010',auth.uid());
SET LOCAL test.perm='yes';
SET LOCAL test.session='yes';
ALTER TABLE public.esquadrias ADD COLUMN empresa_id uuid, ADD COLUMN obra_id uuid, ADD COLUMN quantidade integer, ADD COLUMN largura_mm numeric, ADD COLUMN altura_mm numeric;
ALTER TABLE public.ew_obra_faturamentos ADD COLUMN categoria text;
ALTER TABLE public.ew_obra_faturamentos_itens ADD COLUMN empresa_id uuid, ADD COLUMN area_m2 numeric;
CREATE TABLE public.esquadrias_saida_config(esquadria_id uuid PRIMARY KEY,folhas_por_unidade integer);
\ir ../database/test_support/20261128_proposta_guard_romaneio_lastro_alternativo.sql

-- Dois romaneios de 4 m²; faturamento ativo de 4 m².
INSERT INTO public.esquadrias VALUES('00000000-0000-0000-0000-000000000100','00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000020',8,1000,1000);
INSERT INTO public.romaneios(id,empresa_id,obra_id,numero,status) VALUES
 ('00000000-0000-0000-0000-000000000101','00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000020','RM001','emitido'),
 ('00000000-0000-0000-0000-000000000102','00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000020','RM002','emitido');
INSERT INTO public.saidas_producao(id,esquadria_id,tipo,quantidade,equivalente_expedido) VALUES
 ('00000000-0000-0000-0000-000000000201','00000000-0000-0000-0000-000000000100','completo',4,4),
 ('00000000-0000-0000-0000-000000000202','00000000-0000-0000-0000-000000000100','completo',4,4);
INSERT INTO public.romaneios_itens VALUES
 ('00000000-0000-0000-0000-000000000101','00000000-0000-0000-0000-000000000100','esquadria','00000000-0000-0000-0000-000000000201','completo',4,NULL,NULL,4),
 ('00000000-0000-0000-0000-000000000102','00000000-0000-0000-0000-000000000100','esquadria','00000000-0000-0000-0000-000000000202','completo',4,NULL,NULL,4);
INSERT INTO public.ew_obra_faturamentos VALUES('00000000-0000-0000-0000-000000000301','00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000020','emitido',400,'fabricacao');
INSERT INTO public.ew_obra_faturamentos_itens VALUES('00000000-0000-0000-0000-000000000301','00000000-0000-0000-0000-000000000100',4,'00000000-0000-0000-0000-000000000010',4);
COMMIT;
