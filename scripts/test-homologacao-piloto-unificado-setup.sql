\set ON_ERROR_STOP on
BEGIN;
-- Banco descartável com estrutura mínima das fontes de relatório.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA auth;
CREATE SCHEMA ew_compras_interna;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sessão inválida';END IF;END $$;
CREATE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT $1='00000000-0000-0000-0000-000000000001' AND current_setting('test.perm',true)='yes' $$;
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid,nome text,codigo text,cliente text);
CREATE TABLE public.esquadrias(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,codigo text,largura_mm numeric,altura_mm numeric);
CREATE TABLE public.ew_obra_faturamentos(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,categoria text,valor_total numeric,status text,cancelado_em timestamptz,data_faturamento date,criado_em timestamptz,numero_documento text);
CREATE TABLE public.ew_obra_faturamentos_itens(faturamento_id uuid,empresa_id uuid,esquadria_id uuid,quantidade numeric,valor_total numeric,area_m2 numeric);
CREATE TABLE public.romaneios(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,status text,cancelado_em timestamptz,data_saida date,criado_em timestamptz);
CREATE TABLE public.romaneios_itens(romaneio_id uuid,natureza text,esquadria_id uuid,fabrica text,area_m2 numeric);
CREATE TABLE public.liberacoes_corte(id uuid PRIMARY KEY,esquadria_id uuid,cancelado_em timestamptz,fabrica text,quantidade int,tipo_componente text,data_liberacao date);
CREATE TABLE public.ew_liberacoes_lotes(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,cancelado_em timestamptz,fabrica text);
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,origem text,quantidade_delta numeric,liberacao_id uuid,lote_id uuid,local_estoque text,estorno_de_id uuid,criado_em timestamptz);
CREATE TABLE public.ew_estornos_parcelas(empresa_id uuid,movimento_original_id uuid,movimento_estorno_id uuid,quantidade numeric);
CREATE TABLE ew_compras_interna.custo_consumos_integrados(empresa_id uuid,movimento_id uuid,operacao_custo uuid,quantidade numeric,estornado_em timestamptz);
CREATE TABLE ew_compras_interna.custo_eventos(empresa_id uuid,lote_id uuid,operacao_id uuid,quantidade numeric,destino_tipo text,destino_id uuid,destino_galpao text,custo_centavos bigint,estornado_em timestamptz);
CREATE TABLE ew_compras_interna.custo_lotes(empresa_id uuid,lote_id uuid,fonte text,item_fiscal_id uuid,movimento_id uuid,quantidade numeric,custo_centavos bigint,categoria text,cancelado_em timestamptz);
CREATE TABLE ew_compras_interna.lotes_aquisicao_evidencias(empresa_id uuid,fonte text,item_fiscal_id uuid,movimento_id uuid,quantidade numeric,custo_centavos bigint,categoria text);
ALTER TABLE public.ew_estoque_obras_movimentos ADD COLUMN variacao_id uuid, ADD COLUMN comprimento_mm integer, ADD COLUMN unidade text;
CREATE TABLE public.ew_materiais_variacoes(id uuid PRIMARY KEY,empresa_id uuid,tipo text,perfil_id uuid);
CREATE TABLE public.ew_perfis(id uuid PRIMARY KEY,empresa_id uuid,peso_kg_m numeric);
CREATE TABLE public.empresas(id uuid PRIMARY KEY);
INSERT INTO public.empresas VALUES('00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000002');
CREATE TABLE public.ew_obra_despesas(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,categoria text,data_documento date,fornecedor text,numero_documento text,valor numeric,status text,cancelado_em timestamptz,chave_nfe text);
CREATE TABLE public.ew_compras_notas_empresa(id uuid PRIMARY KEY,empresa_id uuid,fornecedor_id uuid,data_documento date,numero_documento text,valor_centavos bigint,status text,cancelado_em timestamptz,chave_nfe text);
CREATE TABLE public.ew_fornecedores(id uuid PRIMARY KEY,empresa_id uuid,nome text,ativo boolean NOT NULL DEFAULT true);
CREATE TABLE public.ew_locais_fisicos(empresa_id uuid,id uuid,nome text,ativo boolean,PRIMARY KEY(empresa_id,id));
\ir ../deps192/database/test_support/20261128_proposta_homologacao_base_financeira.sql
\ir ../deps192/database/test_support/20261128_proposta_homologacao_origens_baixas.sql
\ir ../deps192/database/test_support/20261128_proposta_homologacao_dre_custos.sql
\ir ../deps192/database/test_support/20261128_proposta_homologacao_rateio_rentabilidade_fechamento.sql
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.perm='yes';

\ir ../deps200/database/test_support/20261128_proposta_homologacao_rh_ferramentas_base.sql
\ir ../deps200/database/test_support/20261128_proposta_homologacao_rh_ferramentas_consultas.sql
\ir ../deps201/database/test_support/20261128_proposta_homologacao_rh_ferramentas_operacoes.sql
\ir ../deps202/database/test_support/20261128_proposta_homologacao_ativos_movimentos.sql
\ir ../deps203/database/test_support/20261128_proposta_homologacao_conferencia_industrial.sql
\ir ../deps204/database/test_support/20261128_proposta_homologacao_vinculos_custos_industriais.sql

INSERT INTO public.ew_locais_fisicos VALUES('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000101','AFOGADOS',true);
SELECT public.ew_industrial_cadastrar('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000201','FOLHA',jsonb_build_object('galpao_id','00000000-0000-0000-0000-000000000101','data',date_trunc('month',now() AT TIME ZONE 'America/Recife')::date,'salarios',10000,'encargos',3000,'beneficios',2000,'referencia','Folha sintética'));
INSERT INTO ew_financeiro_interna.titulos(id,empresa_id,tipo,origem_tipo,competencia,categoria,centro_custo,valor_centavos,descricao,galpao_id,contraparte,numero_documento,vencimento,operacao_id,dados_operacao,criado_por)
SELECT t,'00000000-0000-0000-0000-000000000001','PAGAR','MANUAL',date_trunc('month',now() AT TIME ZONE 'America/Recife')::date,'Salários','AFOGADOS',15000,'Título sintético','00000000-0000-0000-0000-000000000101','Fornecedor sintético','DOC-1',date_trunc('month',now() AT TIME ZONE 'America/Recife')::date+10,gen_random_uuid(),'{}'::jsonb,auth.uid() FROM unnest(ARRAY['00000000-0000-0000-0000-000000000301'::uuid,'00000000-0000-0000-0000-000000000302'::uuid])t;
SELECT public.ew_dre_classificar_titulo('00000000-0000-0000-0000-000000000001',id,gen_random_uuid(),0,'CUSTO_MAO_OBRA','Folha sintética') FROM ew_financeiro_interna.titulos;
\ir ../deps205/database/test_support/20261128_proposta_homologacao_guardas_origens_industriais.sql
\ir ../deps206/database/test_support/20261128_proposta_homologacao_relatorios_origem_divergente.sql
\ir ../deps208/database/test_support/20261128_proposta_homologacao_manutencao_vigente.sql
\ir ../deps208/database/test_support/20261128_proposta_homologacao_manutencao_autoridade_unica.sql

\ir ../deps209/database/test_support/20261128_proposta_homologacao_manutencao_estornos_mensais.sql
INSERT INTO public.obras(id,empresa_id,nome,codigo) VALUES('60000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','Obra sintética','M');
INSERT INTO public.esquadrias VALUES('60000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001','60000000-0000-0000-0000-000000000001','EA',1000,1000);
INSERT INTO public.liberacoes_corte VALUES('60000000-0000-0000-0000-000000000003','60000000-0000-0000-0000-000000000002',NULL,'AFOGADOS',1,'completo',(now() AT TIME ZONE 'America/Recife')::date);
SELECT public.ew_ferramenta_cadastrar('00000000-0000-0000-0000-000000000001','60000000-0000-0000-0000-000000000004','M1','Furadeira','MAQUINA','00000000-0000-0000-0000-000000000101');
SELECT public.ew_ferramenta_ocorrencia('00000000-0000-0000-0000-000000000001',gen_random_uuid(),'60000000-0000-0000-0000-000000000004','MANUTENCAO_PREVENTIVA','Manutenção sintética',0);
SELECT public.ew_ferramenta_ocorrencia('00000000-0000-0000-0000-000000000001','60000000-0000-0000-0000-000000000005','60000000-0000-0000-0000-000000000004','DISPONIVEL','Encerramento sintético',800);
INSERT INTO ew_financeiro_interna.titulos(id,empresa_id,tipo,origem_tipo,competencia,categoria,centro_custo,valor_centavos,descricao,galpao_id,contraparte,numero_documento,vencimento,operacao_id,dados_operacao,criado_por) VALUES('60000000-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000001','PAGAR','MANUAL',date_trunc('month',now() AT TIME ZONE 'America/Recife')::date,'Manutenção','AFOGADOS',1000,'Título sintético','00000000-0000-0000-0000-000000000101','Fornecedor sintético','MAN-1',date_trunc('month',now() AT TIME ZONE 'America/Recife')::date+10,gen_random_uuid(),'{}'::jsonb,auth.uid());
SELECT public.ew_dre_classificar_titulo('00000000-0000-0000-0000-000000000001','60000000-0000-0000-0000-000000000006',gen_random_uuid(),0,'CUSTO_INDIRETO','Classificação sintética');
SELECT public.ew_manutencao_conciliar('00000000-0000-0000-0000-000000000001','60000000-0000-0000-0000-000000000007','60000000-0000-0000-0000-000000000005','60000000-0000-0000-0000-000000000006','Conciliação sintética');
COMMIT;

-- Apenas fixture; 10.000 ocorrências positivas na empresa A no mês consultado,
-- mais 1.000 no mês anterior e 1.000 na empresa B para testar isolamento.
BEGIN;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000099';
SET LOCAL test.perm='yes';
CREATE TEMP TABLE carga_locais(empresa_id uuid,local_id uuid,item_id uuid,n integer) ON COMMIT DROP;
INSERT INTO carga_locais SELECT '00000000-0000-0000-0000-000000000001',gen_random_uuid(),gen_random_uuid(),n FROM generate_series(1,9)n;
INSERT INTO carga_locais VALUES('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000101','60000000-0000-0000-0000-000000000004',0);
INSERT INTO carga_locais VALUES('00000000-0000-0000-0000-000000000002',gen_random_uuid(),gen_random_uuid(),0);
INSERT INTO public.ew_locais_fisicos SELECT empresa_id,local_id,'Fábrica teste '||n,true FROM carga_locais WHERE item_id<>'60000000-0000-0000-0000-000000000004';
INSERT INTO ew_financeiro_interna.ferramentas(empresa_id,id,codigo,nome,tipo,local_id,criado_por)
 SELECT empresa_id,item_id,'CARGA-'||n,'Ferramenta sintética','MAQUINA',local_id,auth.uid() FROM carga_locais WHERE item_id<>'60000000-0000-0000-0000-000000000004';
INSERT INTO ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,id,item_id,estado,motivo,custo_centavos,local_id,criado_por)
 SELECT l.empresa_id,gen_random_uuid(),l.item_id,'DISPONIVEL','Carga sintética',1,l.local_id,auth.uid()
 FROM carga_locais l CROSS JOIN LATERAL generate_series(1,CASE WHEN l.empresa_id='00000000-0000-0000-0000-000000000001' AND l.n=0 THEN 999 ELSE 1000 END) n;
INSERT INTO ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,id,item_id,estado,motivo,custo_centavos,local_id,criado_por,criado_em)
 SELECT l.empresa_id,gen_random_uuid(),l.item_id,'DISPONIVEL','Carga mês anterior',2,l.local_id,auth.uid(),(date_trunc('month',now() AT TIME ZONE 'America/Recife')-interval '1 day') AT TIME ZONE 'America/Recife'
 FROM carga_locais l CROSS JOIN generate_series(1,1000) n WHERE l.empresa_id='00000000-0000-0000-0000-000000000001' AND l.n=0;
-- Dois atores sintéticos, cada qual autorizado em apenas uma empresa.
CREATE OR REPLACE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT current_setting('test.perm',true)='yes' AND (($1='00000000-0000-0000-0000-000000000001' AND auth.uid()='00000000-0000-0000-0000-000000000099') OR ($1='00000000-0000-0000-0000-000000000002' AND auth.uid()='00000000-0000-0000-0000-000000000098'))
$$;
ANALYZE ew_financeiro_interna.ferramentas_ocorrencias;
ANALYZE ew_financeiro_interna.ferramentas;
COMMIT;
\ir ../database/test_support/20261128_proposta_homologacao_manutencao_paginada.sql

\ir ../deps210/database/test_support/20261128_proposta_homologacao_identidade_documental.sql
\ir ../deps212/database/test_support/20261128_proposta_homologacao_nfe_compras_financeiro.sql
\ir ../database/test_support/20261128_proposta_homologacao_api_documental.sql
\ir ../database/test_support/20261128_proposta_homologacao_capacidades_paginacao.sql
\ir ../database/test_support/20261128_proposta_fronteira_piloto.sql
