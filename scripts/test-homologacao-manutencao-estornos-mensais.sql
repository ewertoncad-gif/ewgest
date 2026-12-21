\set ON_ERROR_STOP on
BEGIN;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000099';
SET LOCAL test.perm='yes';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';o uuid:='60000000-0000-0000-0000-000000000005';t uuid:='60000000-0000-0000-0000-000000000006';v uuid:='60000000-0000-0000-0000-000000000007';l uuid:='60000000-0000-0000-0000-000000000003';mes date:=date_trunc('month',now() AT TIME ZONE 'America/Recife')::date;fim date:=(mes+interval '1 month - 1 day')::date;r jsonb;negado boolean;rid uuid;
BEGIN
 r:=public.ew_manutencao_conciliar_consultar(e,mes);
 IF (r->>'conciliado_centavos')::int IS DISTINCT FROM 800 THEN RAISE EXCEPTION 'Conciliação inicial';END IF;
 UPDATE ew_financeiro_interna.ferramentas_ocorrencias SET custo_centavos=801 WHERE empresa_id=e AND id=o;
 r:=public.ew_manutencao_conciliar_consultar(e,mes);
 IF (r->>'conciliado_centavos')::int IS DISTINCT FROM 0 OR (r->>'pendente_centavos')::int IS DISTINCT FROM 801 THEN RAISE EXCEPTION 'Consulta mensal não sinaliza revisão';END IF;
 r:=public.ew_rateio_industrial_consultar(e,mes,fim);
 IF (r->>'vinculos_divergentes')::int IS DISTINCT FROM 1 OR (r->>'origens_divergentes_centavos')::int IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'Vínculo sem rateio ocultado';END IF;
 UPDATE ew_financeiro_interna.ferramentas_ocorrencias SET custo_centavos=800 WHERE empresa_id=e AND id=o;
 r:=public.ew_rateio_industrial_criar(e,t,l,1,gen_random_uuid(),800,'Rateio sintético');rid:=(r->>'id')::uuid;
 negado:=false;BEGIN PERFORM public.ew_manutencao_estornar_conciliacao(e,gen_random_uuid(),v,'Estorno sintético');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Estorne primeiro os rateios e apropriações de manutenção' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Estorno sem lastro';END IF;
 PERFORM public.ew_rateio_industrial_estornar(e,rid,gen_random_uuid(),'Estorno sintético');
 PERFORM public.ew_manutencao_estornar_conciliacao(e,gen_random_uuid(),v,'Estorno sintético');
 negado:=false;BEGIN PERFORM public.ew_rateio_industrial_criar(e,t,l,1,gen_random_uuid(),800,'Rateio sintético');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Título de manutenção desvinculado; reconcilie antes de ratear' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Rateio após desvínculo';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: manutenção mensal divergente sem rateio, estornos em ordem e reconciliação obrigatória' resultado;
