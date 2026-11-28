\set ON_ERROR_STOP on
BEGIN;
-- Banco descartável. Fontes documentais mínimas, sem dados reais.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sessão inválida';END IF;END $$;
CREATE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT $1='00000000-0000-0000-0000-000000000001' AND CASE
  WHEN $2='compras.consultar_valores' THEN current_setting('test.compra',true)='yes'
  WHEN $2 IN ('financeiro.consultar','relatorios.financeiros') THEN true
  ELSE current_setting('test.write',true)='yes' END $$;
CREATE TABLE public.empresas(id uuid PRIMARY KEY);
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid,nome text,cliente text);
CREATE TABLE public.ew_obra_faturamentos(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,categoria text,data_faturamento date,numero_documento text,valor_total numeric,status text,cancelado_em timestamptz);
CREATE TABLE public.ew_obra_despesas(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,categoria text,data_documento date,fornecedor text,numero_documento text,valor numeric,status text,cancelado_em timestamptz);
CREATE TABLE public.ew_compras_notas_empresa(id uuid PRIMARY KEY,empresa_id uuid,fornecedor_id uuid,data_documento date,numero_documento text,valor_centavos bigint,status text,cancelado_em timestamptz);
CREATE TABLE public.ew_fornecedores(id uuid PRIMARY KEY,empresa_id uuid,nome text);
CREATE TABLE public.ew_locais_fisicos(id uuid PRIMARY KEY,empresa_id uuid,nome text,ativo boolean);
\ir ../deps192/database/test_support/20261128_proposta_homologacao_base_financeira.sql
\ir ../deps192/database/test_support/20261128_proposta_homologacao_origens_baixas.sql
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.compra='yes';
SET test.write='yes';
ALTER TABLE public.ew_fornecedores ADD COLUMN ativo boolean NOT NULL DEFAULT true;
\ir ../deps210/database/test_support/20261128_proposta_homologacao_identidade_documental.sql
INSERT INTO public.empresas VALUES('00000000-0000-0000-0000-000000000001');
INSERT INTO public.ew_fornecedores(id,empresa_id,nome) VALUES('70000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','Fornecedor A');
ALTER TABLE public.ew_compras_notas_empresa ADD COLUMN chave_nfe text;
ALTER TABLE public.ew_obra_despesas ADD COLUMN chave_nfe text;
INSERT INTO public.obras VALUES('80000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','Obra sintética','Cliente sintético');
INSERT INTO public.ew_compras_notas_empresa(id,empresa_id,fornecedor_id,data_documento,numero_documento,valor_centavos,status,chave_nfe) VALUES('80000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000001',current_date,'NF-001',10000,'ATIVA',repeat('1',44)),('80000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000001',current_date,'NF-LEGADO',5000,'ATIVA',repeat('2',44));
INSERT INTO public.ew_obra_despesas(id,empresa_id,obra_id,categoria,data_documento,fornecedor,numero_documento,valor,status,chave_nfe) VALUES('80000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000001','80000000-0000-0000-0000-000000000001','aluminio',current_date,'Fornecedor A','NF-001',100,'aprovada',repeat('1',44));
-- Simula título automático anterior à proposta, usando a RPC vigente.
SELECT public.ew_fin_empresa_criar_titulo('00000000-0000-0000-0000-000000000001',gen_random_uuid(),jsonb_build_object('tipo','PAGAR','origem_tipo','NOTA_ESTOQUE','origem_id','80000000-0000-0000-0000-000000000004','valor_centavos',5000,'vencimento',current_date+1));
\ir ../database/test_support/20261128_proposta_homologacao_nfe_compras_financeiro.sql
COMMIT;
