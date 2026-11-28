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
\ir ../database/test_support/20261128_proposta_homologacao_identidade_documental.sql
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';e2 uuid:=gen_random_uuid();f uuid:=gen_random_uuid();f2 uuid:=gen_random_uuid();f3 uuid:=gen_random_uuid();op uuid:=gen_random_uuid();id1 uuid;id2 uuid;d jsonb;r jsonb;negado boolean;
BEGIN
 INSERT INTO public.empresas VALUES(e),(e2);
 INSERT INTO public.ew_fornecedores(id,empresa_id,nome) VALUES(f,e,'Fornecedor A'),(f2,e,'Fornecedor B'),(f3,e2,'Fornecedor A');
 d:=jsonb_build_object('tipo','PAGAR','origem_tipo','MANUAL','descricao','Documento sintético','contraparte','Fornecedor A','categoria','Manutenção','numero_documento','nf-001','competencia',current_date,'vencimento',current_date+1,'valor_centavos',5000,'identidade_documental',jsonb_build_object('fornecedor_id',f,'tipo','NF','serie','1','parcela',1));
 r:=public.ew_fin_empresa_criar_titulo(e,op,d);id1:=(r->>'id')::uuid;
 r:=public.ew_fin_empresa_criar_titulo(e,op,d);
 IF NOT (r->>'repetido')::boolean THEN RAISE EXCEPTION 'Idempotência';END IF;
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),d||jsonb_build_object('numero_documento',' NF-001 ','valor_centavos',5001,'vencimento',current_date+2));EXCEPTION WHEN unique_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Documento duplicado com valor ou vencimento diferente';END IF;
 r:=public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),jsonb_set(d,'{identidade_documental,parcela}','2'));id2:=(r->>'id')::uuid;
 PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),jsonb_set(d,'{identidade_documental,serie}','"2"'));
 PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),jsonb_set(d||jsonb_build_object('contraparte','Fornecedor B'),'{identidade_documental,fornecedor_id}',to_jsonb(f2)));
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),jsonb_set(d,'{identidade_documental,fornecedor_id}',to_jsonb(f3)));EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Fornecedor não corresponde à empresa ou à contraparte' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Fornecedor cruzado';END IF;
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),jsonb_set(d,'{identidade_documental,parcela}','1.5'));EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Identidade documental inválida' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Parcela fracionária';END IF;
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),jsonb_set(d,'{identidade_documental}',(d->'identidade_documental')-'serie'));EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Identidade documental incompleta ou incompatível' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Identidade incompleta';END IF;
 PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),d-'identidade_documental');
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos_documentais_cobertura WHERE empresa_id=e AND total_ativos=5 AND identificados=4 AND sem_identidade=1) THEN RAISE EXCEPTION 'Cobertura incorreta';END IF;
 negado:=false;BEGIN UPDATE ew_financeiro_interna.titulos SET documento_parcela=3 WHERE id=id2;EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Identidade documental imutável; revise pelo fluxo de cancelamento' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Identidade alterada';END IF;
 PERFORM public.ew_fin_empresa_cancelar_titulo(e,id1,gen_random_uuid(),'Cancelamento sintético');
 PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),d);
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos WHERE id=id1 AND cancelado_em IS NOT NULL AND documento_parcela=1) THEN RAISE EXCEPTION 'Histórico cancelado perdido';END IF;
 IF (SELECT count(*) FROM ew_financeiro_interna.titulos WHERE empresa_id=e)<>6 THEN RAISE EXCEPTION 'Total títulos';END IF;
 PERFORM set_config('test.write','no',true);
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),jsonb_set(d,'{identidade_documental,parcela}','3'));EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem permissão%';END;
 IF NOT negado THEN RAISE EXCEPTION 'Escrita sem permissão';END IF;
 IF has_table_privilege('authenticated','ew_financeiro_interna.titulos_documentais_cobertura','SELECT') OR has_function_privilege('service_role','ew_financeiro_interna.titulo_identidade_documental()','EXECUTE') THEN RAISE EXCEPTION 'Exposição de dados';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: identidade documental por fornecedor, série e parcela, duplicidade, cancelamento e autorização' resultado;
