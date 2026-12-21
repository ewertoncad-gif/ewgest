-- Fixture descartável: helpers financeiros vigentes e matriz sintética observada em homologação.
-- Não usa credenciais, usuários ou identificadores de empresas reais. Não altera níveis no Supabase.
\set ON_ERROR_STOP on
BEGIN;
CREATE SCHEMA auth;
CREATE SCHEMA ew_financeiro_interna;
CREATE TABLE public.test_flags(nivel integer,chave text,PRIMARY KEY(nivel,chave));
INSERT INTO public.test_flags SELECT n,k FROM (VALUES
 ('financeiro.consultar',ARRAY[1,2,5,6]),('relatorios.financeiros',ARRAY[1,2,5,6]),
 ('financeiro.faturar',ARRAY[1,2,5]),('financeiro.cancelar_faturamento',ARRAY[1,5]),
 ('financeiro.despesas',ARRAY[1,2,5]),('financeiro.cancelar_despesas',ARRAY[1,5]),
 ('compras.consultar_valores',ARRAY[1,2,5]),('estoque.consultar',ARRAY[1,2,3,4,6,7]),
 ('romaneios.cancelar',ARRAY[1,2])
) f(k,ns) CROSS JOIN LATERAL unnest(ns) n;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$BEGIN IF current_setting('test.session',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'Sessão inválida';END IF;END$$;
CREATE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$SELECT $1='00000000-0000-0000-0000-000000000001'::uuid AND EXISTS(SELECT 1 FROM public.test_flags WHERE nivel=nullif(current_setting('test.nivel',true),'')::integer AND chave=$2)$$;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.exigir(p_empresa uuid, p_tipo text DEFAULT NULL::text, p_cancelar boolean DEFAULT false, p_origem text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa,'financeiro.consultar') OR NOT public.ew_pode(p_empresa,'relatorios.financeiros') THEN RAISE EXCEPTION 'Sem acesso ao financeiro empresarial.';END IF;
 IF p_origem='NOTA_ESTOQUE' AND NOT public.ew_pode(p_empresa,'compras.consultar_valores') THEN RAISE EXCEPTION 'Sem acesso aos valores de compras.';END IF;
 IF p_tipo IS NOT NULL AND (p_tipo NOT IN ('PAGAR','RECEBER') OR NOT public.ew_pode(p_empresa,
  CASE WHEN p_tipo='PAGAR' AND p_cancelar THEN 'financeiro.cancelar_despesas'
   WHEN p_tipo='RECEBER' AND p_cancelar THEN 'financeiro.cancelar_faturamento'
   WHEN p_tipo='PAGAR' THEN 'financeiro.despesas' ELSE 'financeiro.faturar' END)) THEN RAISE EXCEPTION 'Sem permissão para esta operação financeira.';END IF;
END $function$;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.exigir_resultado(p_empresa uuid, p_gravar boolean DEFAULT false, p_estornar boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM ew_financeiro_interna.exigir(p_empresa);
 IF NOT public.ew_pode(p_empresa,'estoque.consultar') OR NOT public.ew_pode(p_empresa,'compras.consultar_valores') THEN RAISE EXCEPTION 'Sem acesso aos custos de resultado.';END IF;
 IF p_gravar AND NOT (public.ew_pode(p_empresa,'financeiro.despesas') AND public.ew_pode(p_empresa,'financeiro.faturar')) THEN RAISE EXCEPTION 'Sem permissão para classificar resultado.';END IF;
 IF p_estornar AND NOT public.ew_pode(p_empresa,'financeiro.cancelar_despesas') THEN RAISE EXCEPTION 'Sem permissão para estornar reconhecimento.';END IF;
END $function$;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000099';
SET LOCAL test.session='yes';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';n int;op text;permitido boolean;esperado boolean;
BEGIN
 FOR n IN 1..8 LOOP
  PERFORM set_config('test.nivel',n::text,true);
  FOREACH op IN ARRAY ARRAY['consulta','pagar','receber','cancelar_pagar','cancelar_receber','nota_estoque','dre','dre_gravar','dre_estornar'] LOOP
   esperado:=CASE op WHEN 'consulta' THEN n IN (1,2,5,6)
    WHEN 'pagar' THEN n IN (1,2,5) WHEN 'receber' THEN n IN (1,2,5)
    WHEN 'cancelar_pagar' THEN n IN (1,5) WHEN 'cancelar_receber' THEN n IN (1,5)
    WHEN 'nota_estoque' THEN n IN (1,2,5) WHEN 'dre' THEN n IN (1,2)
    WHEN 'dre_gravar' THEN n IN (1,2) WHEN 'dre_estornar' THEN n=1 END;
   permitido:=true;
   BEGIN
    CASE op WHEN 'consulta' THEN PERFORM ew_financeiro_interna.exigir(e);
    WHEN 'pagar' THEN PERFORM ew_financeiro_interna.exigir(e,'PAGAR',false);
    WHEN 'receber' THEN PERFORM ew_financeiro_interna.exigir(e,'RECEBER',false);
    WHEN 'cancelar_pagar' THEN PERFORM ew_financeiro_interna.exigir(e,'PAGAR',true);
    WHEN 'cancelar_receber' THEN PERFORM ew_financeiro_interna.exigir(e,'RECEBER',true);
    WHEN 'nota_estoque' THEN PERFORM ew_financeiro_interna.exigir(e,NULL,false,'NOTA_ESTOQUE');
    WHEN 'dre' THEN PERFORM ew_financeiro_interna.exigir_resultado(e);
    WHEN 'dre_gravar' THEN PERFORM ew_financeiro_interna.exigir_resultado(e,true,false);
    WHEN 'dre_estornar' THEN PERFORM ew_financeiro_interna.exigir_resultado(e,false,true);END CASE;
   EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE 'Sem acesso%' AND SQLERRM NOT LIKE 'Sem permissão%' THEN RAISE;END IF;permitido:=false;
   END;
   IF permitido IS DISTINCT FROM esperado THEN RAISE EXCEPTION 'Nível %, operação %, esperado %, obtido %',n,op,esperado,permitido;END IF;
  END LOOP;
 END LOOP;
 PERFORM set_config('test.nivel','1',true);
 permitido:=true;BEGIN PERFORM ew_financeiro_interna.exigir_resultado(gen_random_uuid());EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'Sem acesso%' THEN RAISE;END IF;permitido:=false;END;
 IF permitido THEN RAISE EXCEPTION 'Consulta cruzada permitida';END IF;
 PERFORM set_config('test.session','no',true);
 permitido:=true;BEGIN PERFORM ew_financeiro_interna.exigir_resultado(e);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Sessão inválida' THEN RAISE;END IF;permitido:=false;END;
 IF permitido THEN RAISE EXCEPTION 'Sessão inválida permitida';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: 72 combinações de nível/operação, empresa e sessão sintéticas' resultado;
