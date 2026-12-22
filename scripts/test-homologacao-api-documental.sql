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
\ir ../deps212/database/test_support/20261128_proposta_homologacao_nfe_compras_financeiro.sql
\ir ../database/test_support/20261128_proposta_homologacao_api_documental.sql
CREATE OR REPLACE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $perm$
 SELECT $1='00000000-0000-0000-0000-000000000001' AND CASE
 WHEN $2 IN ('financeiro.consultar','relatorios.financeiros') THEN current_setting('test.nivel',true) IN ('1','2','5','6')
 WHEN $2 IN ('financeiro.despesas','compras.consultar','compras.consultar_valores') THEN current_setting('test.nivel',true) IN ('1','2','5')
 WHEN $2='estoque.consultar' THEN current_setting('test.nivel',true) IN ('1','2','3','4','6','7')
 ELSE false END AND $2 IS DISTINCT FROM current_setting('test.revogar',true)
$perm$;
-- Revogação simulada; nenhum cadastro real ou flag é alterado.
SET test.revogar='';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';d jsonb;r jsonb;op uuid:=gen_random_uuid();n integer;negado boolean;id uuid;
BEGIN
 d:=jsonb_build_object('tipo','PAGAR','origem_tipo','MANUAL','descricao','Documento sintético','contraparte','Fornecedor A','categoria','Manutenção','numero_documento','API-1','competencia',current_date,'vencimento',current_date+1,'valor_centavos',5000,'identidade_documental',jsonb_build_object('fornecedor_id','70000000-0000-0000-0000-000000000001','tipo','NF','serie','1','parcela',1,'chave_nfe',repeat('3',44)));
 FOR n IN 1..8 LOOP
  PERFORM set_config('test.nivel',n::text,true);
  IF ew_financeiro_interna.documental_permitido(e) IS DISTINCT FROM (n IN (1,2,5)) THEN RAISE EXCEPTION 'Matriz documental nível %',n;END IF;
  IF n IN (1,2,5,6) THEN
   r:=ew_financeiro_interna.fin_consulta_documental(e,current_date,current_date);
   IF (r ? 'identidade_documental') IS DISTINCT FROM (n IN (1,2,5)) THEN RAISE EXCEPTION 'Capacidade nível %',n;END IF;
  ELSE
   negado:=false;BEGIN PERFORM ew_financeiro_interna.fin_consulta_documental(e,current_date,current_date);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Sem acesso ao financeiro empresarial.' THEN RAISE;END IF;negado:=true;END;
   IF NOT negado THEN RAISE EXCEPTION 'Consulta indevida nível %',n;END IF;
  END IF;
  IF n IN (1,2,5) THEN
   r:=public.ew_fin_empresa_criar_titulo_documental(e,op,d);
   IF (r->>'identidade_confirmada')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'Confirmação';END IF;
   id:=(r->>'id')::uuid;
  ELSE
   negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo_documental(e,gen_random_uuid(),d);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Sem acesso à identificação documental' THEN RAISE;END IF;negado:=true;END;
   IF NOT negado THEN RAISE EXCEPTION 'Gravação indevida nível %',n;END IF;
  END IF;
 END LOOP;
 PERFORM set_config('test.nivel','5',true);
 PERFORM set_config('test.revogar','compras.consultar_valores',true);
 IF ew_financeiro_interna.documental_permitido(e) OR ew_financeiro_interna.fin_consulta_documental(e,current_date,current_date)?'identidade_documental' THEN RAISE EXCEPTION 'Flag revogada ignorada';END IF;
 PERFORM set_config('test.revogar','',true);
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo_documental(e,gen_random_uuid(),d-'identidade_documental');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Identidade documental obrigatória' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Identidade ausente';END IF;
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo_documental(e,gen_random_uuid(),d);EXCEPTION WHEN unique_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Duplicidade';END IF;
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo_documental(gen_random_uuid(),gen_random_uuid(),d);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Sem acesso à identificação documental' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Empresa cruzada';END IF;
 PERFORM set_config('test.uid','',true);
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo_documental(e,gen_random_uuid(),d);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Sessão inválida' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Sessão ausente';END IF;
 IF (SELECT count(*) FROM ew_financeiro_interna.titulos WHERE empresa_id=e AND documento_chave_nfe=repeat('3',44))<>1 OR has_function_privilege('authenticated','public.ew_fin_empresa_criar_titulo_documental(uuid,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'Histórico ou ACL';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: oito níveis, capacidade, revogação, sessão, isolamento, identidade e idempotência' resultado;

