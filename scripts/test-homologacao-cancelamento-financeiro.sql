-- Fixture descartável: autorização simulada; função de cancelamento real.
\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA auth TO authenticated;

CREATE TABLE public.usuarios_empresas(usuario_id uuid,empresa_id uuid);
CREATE TABLE public.test_permissoes(usuario_id uuid,empresa_id uuid,chave text);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('test.uid',true),'')::uuid$$;
CREATE FUNCTION public.ew_pode(e uuid,k text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$SELECT EXISTS(SELECT 1 FROM public.test_permissoes WHERE usuario_id=auth.uid() AND empresa_id=e AND chave=k) AND current_setting('test.session',true)='yes'$$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$BEGIN IF current_setting('test.session',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'Sessão inválida'; END IF; END$$;
CREATE FUNCTION public.ew_exigir_permissao(k text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$BEGIN IF NOT EXISTS(SELECT 1 FROM public.test_permissoes WHERE usuario_id=auth.uid() AND chave=k) THEN RAISE EXCEPTION 'PERMISSAO_NEGADA: %',k;END IF;END$$;
CREATE TABLE public.ew_obra_faturamentos(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,obra_id uuid NOT NULL,categoria text NOT NULL,status text NOT NULL DEFAULT 'emitido',valor_total numeric(14,2),observacoes text NOT NULL DEFAULT '',cancelado_por uuid,cancelado_em timestamptz);
CREATE TABLE public.ew_obra_faturamentos_itens(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,faturamento_id uuid NOT NULL,quantidade numeric(14,6));
ALTER TABLE public.ew_obra_faturamentos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_obra_faturamentos_itens ENABLE ROW LEVEL SECURITY;
\ir ../database/test_support/20261128_proposta_homologacao_cancelamento_financeiro.sql
INSERT INTO public.usuarios_empresas VALUES('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000010');
INSERT INTO public.test_permissoes VALUES('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000010','financeiro.consultar');
INSERT INTO public.ew_obra_faturamentos(id,empresa_id,obra_id,categoria,valor_total) VALUES
 ('00000000-0000-0000-0000-000000000100','00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000101','fabricacao',103.50),
 ('00000000-0000-0000-0000-000000000200','00000000-0000-0000-0000-000000000020','00000000-0000-0000-0000-000000000201','fabricacao',200);
INSERT INTO public.ew_obra_faturamentos_itens VALUES(gen_random_uuid(),'00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000100',0.75),(gen_random_uuid(),'00000000-0000-0000-0000-000000000020','00000000-0000-0000-0000-000000000200',1);
SET test.uid='00000000-0000-0000-0000-000000000001';
SET test.session='yes';
SET LOCAL ROLE authenticated;
DO $test$
DECLARE denied boolean:=false;
BEGIN
 IF (SELECT count(*) FROM public.ew_obra_faturamentos)<>1 OR (SELECT count(*) FROM public.ew_obra_faturamentos_itens)<>1 THEN RAISE EXCEPTION 'Isolamento de leitura falhou';END IF;
 IF has_table_privilege('authenticated','public.ew_obra_faturamentos','UPDATE') OR has_table_privilege('authenticated','public.ew_obra_faturamentos','TRUNCATE') OR has_function_privilege('anon','public.ew_cancelar_faturamento_financeiro(uuid,uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'Privilégio excessivo';END IF;
 BEGIN PERFORM public.ew_cancelar_faturamento_financeiro('00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000100','Teste cancelamento');EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'PERMISSAO_NEGADA:%' THEN RAISE;END IF;denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Cancelou sem flag';END IF;
END;$test$;
RESET ROLE;
INSERT INTO public.test_permissoes VALUES('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000010','financeiro.cancelar_faturamento');
SET LOCAL ROLE authenticated;
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000010'; f uuid:='00000000-0000-0000-0000-000000000100'; denied boolean;
BEGIN
 denied:=false;BEGIN PERFORM public.ew_cancelar_faturamento_financeiro(e,'00000000-0000-0000-0000-000000000200','Teste cancelamento');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Faturamento não encontrado.' THEN RAISE;END IF;denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Cancelamento entre empresas';END IF;
 denied:=false;BEGIN PERFORM public.ew_cancelar_faturamento_financeiro(e,f,'x');EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'Informe motivo%' THEN RAISE;END IF;denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Motivo inválido aceito';END IF;
 PERFORM set_config('test.session','no',true);
 denied:=false;BEGIN PERFORM public.ew_cancelar_faturamento_financeiro(e,f,'Teste cancelamento');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Sessão inválida' THEN RAISE;END IF;denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Sessão inválida aceita';END IF;
 PERFORM set_config('test.session','yes',true);
 PERFORM public.ew_cancelar_faturamento_financeiro(e,f,'Teste cancelamento');
 IF NOT EXISTS(SELECT 1 FROM public.ew_obra_faturamentos WHERE id=f AND status='cancelado' AND cancelado_por=auth.uid() AND cancelado_em IS NOT NULL AND valor_total=103.50 AND observacoes LIKE '%Teste cancelamento') THEN RAISE EXCEPTION 'Histórico de cancelamento incorreto';END IF;
 IF (SELECT quantidade FROM public.ew_obra_faturamentos_itens WHERE faturamento_id=f)<>0.75 THEN RAISE EXCEPTION 'Item histórico alterado';END IF;
 denied:=false;BEGIN PERFORM public.ew_cancelar_faturamento_financeiro(e,f,'Teste repetição');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Faturamento não pode ser cancelado.' THEN RAISE;END IF;denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Cancelamento duplicado aceito';END IF;
END;$test$;
RESET ROLE;
ROLLBACK;
SELECT 'PASS: cancelamento real com autorização sintética, isolamento, consulta e histórico' AS resultado;
