-- PostgreSQL descartável. Não executar em Supabase.
\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE TABLE public.empresas(id uuid PRIMARY KEY);
\ir ../database/test_support/20261128_proposta_homologacao_base_financeira.sql
DO $test$
DECLARE e uuid:=gen_random_uuid(); e2 uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); t uuid:=gen_random_uuid(); o uuid:=gen_random_uuid(); op uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); negado boolean;
BEGIN
 INSERT INTO public.empresas VALUES(e),(e2);
 INSERT INTO ew_financeiro_interna.titulos(id,empresa_id,operacao_id,dados_operacao,tipo,origem_tipo,origem_id,descricao,contraparte,numero_documento,categoria,centro_custo,competencia,vencimento,valor_centavos,criado_por)
 VALUES(t,e,op,'{}','RECEBER','FATURAMENTO_OBRA',o,'Fatura teste','Cliente','001','fabricacao','GERAL',current_date,current_date,10350,u);
 INSERT INTO ew_financeiro_interna.baixas(id,empresa_id,titulo_id,operacao_id,valor_centavos,data_baixa,meio,observacoes,criado_por)
 VALUES(b,e,t,gen_random_uuid(),3500,current_date,'PIX','',u);
 IF (SELECT valor_centavos FROM ew_financeiro_interna.titulos WHERE id=t)-(SELECT sum(valor_centavos) FROM ew_financeiro_interna.baixas WHERE titulo_id=t AND estornado_em IS NULL)<>6850 THEN RAISE EXCEPTION 'Saldo incorreto';END IF;
 negado:=false;BEGIN
 INSERT INTO ew_financeiro_interna.baixas(empresa_id,titulo_id,operacao_id,valor_centavos,data_baixa,meio,observacoes,criado_por) VALUES(e2,t,gen_random_uuid(),100,current_date,'PIX','',u);
 EXCEPTION WHEN foreign_key_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Baixa de outra empresa aceita';END IF;
 negado:=false;BEGIN
 INSERT INTO ew_financeiro_interna.titulos(empresa_id,operacao_id,dados_operacao,tipo,origem_tipo,origem_id,descricao,contraparte,numero_documento,categoria,centro_custo,competencia,vencimento,valor_centavos,criado_por)
 VALUES(e,gen_random_uuid(),'{}','RECEBER','FATURAMENTO_OBRA',o,'Fatura teste','Cliente','001','fabricacao','GERAL',current_date,current_date,10350,u);
 EXCEPTION WHEN unique_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Origem ativa duplicada aceita';END IF;
 negado:=false;BEGIN
 UPDATE ew_financeiro_interna.baixas SET estornado_em=now(),estornado_por=u,estorno_operacao_id=gen_random_uuid() WHERE id=b;
 EXCEPTION WHEN check_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Estorno sem motivo aceito';END IF;
 negado:=false;BEGIN
 UPDATE ew_financeiro_interna.titulos SET cancelado_em=now(),cancelado_por=u,cancelamento_operacao_id=gen_random_uuid() WHERE id=t;
 EXCEPTION WHEN check_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Cancelamento sem motivo aceito';END IF;
 -- Simula persistência do estado, não substitui RPC ou validação de saldo.
 UPDATE ew_financeiro_interna.baixas SET estornado_em=now(),estornado_por=u,estorno_motivo='Teste estorno',estorno_operacao_id=gen_random_uuid() WHERE id=b;
 IF (SELECT valor_centavos FROM ew_financeiro_interna.baixas WHERE id=b)<>3500 OR (SELECT coalesce(sum(valor_centavos),0) FROM ew_financeiro_interna.baixas WHERE titulo_id=t AND estornado_em IS NULL)<>0 THEN RAISE EXCEPTION 'Histórico ou saldo de baixa incorreto';END IF;
 IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='ew_financeiro_interna' AND c.relkind='r' AND NOT c.relrowsecurity) THEN RAISE EXCEPTION 'RLS ausente';END IF;
 IF EXISTS(SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role']) r WHERE has_schema_privilege(r,'ew_financeiro_interna','USAGE') OR has_table_privilege(r,'ew_financeiro_interna.titulos','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') OR has_table_privilege(r,'ew_financeiro_interna.baixas','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')) THEN RAISE EXCEPTION 'Acesso direto indevido';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: base privada, centavos, vínculo empresarial, origem única e motivo obrigatório' resultado;
