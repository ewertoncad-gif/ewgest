\set ON_ERROR_STOP on
BEGIN;
-- Ensaio exclusivo da fixture, com autorização sintética ampla para testar invariantes.
SET LOCAL test.uid='00000000-0000-0000-0000-000000000099';
SET LOCAL test.perm='yes';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';g uuid:='00000000-0000-0000-0000-000000000101';m date:=(now() AT TIME ZONE 'America/Recife')::date;op uuid:=gen_random_uuid();t uuid;baixa uuid;h uuid:=gen_random_uuid();eh uuid:=gen_random_uuid();r jsonb;antes jsonb;depois jsonb;
BEGIN
 antes:=public.ew_fin_empresa_consultar(e,m,m);
 r:=public.ew_fin_empresa_criar_titulo(e,op,jsonb_build_object('tipo','PAGAR','origem_tipo','MANUAL','descricao','Ensaio operacional integrado','contraparte','Fornecedor sintético','numero_documento','PILOTO-001','categoria','Energia','competencia',m,'vencimento',m,'valor_centavos',12345));
 t:=(r->>'id')::uuid;
 r:=public.ew_fin_empresa_baixar(e,t,gen_random_uuid(),2345,m,'Pix','Ensaio sintético');
 baixa:=(r->>'id')::uuid;
 IF (r->>'saldo_centavos')::bigint<>10000 THEN RAISE EXCEPTION 'Saldo após baixa parcial';END IF;
 depois:=public.ew_fin_empresa_consultar(e,m,m);
 IF (depois->>'saidas_centavos')::bigint-(antes->>'saidas_centavos')::bigint<>2345 THEN RAISE EXCEPTION 'Caixa não conciliado';END IF;
 PERFORM public.ew_fin_empresa_estornar_baixa(e,baixa,gen_random_uuid(),'Estorno sintético de baixa');
 PERFORM public.ew_fin_empresa_cancelar_titulo(e,t,gen_random_uuid(),'Cancelamento sintético de título');
 depois:=public.ew_fin_empresa_consultar(e,m,m);
 IF (depois->>'saidas_centavos')::bigint IS DISTINCT FROM (antes->>'saidas_centavos')::bigint THEN RAISE EXCEPTION 'Caixa não restaurado';END IF;
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.baixas WHERE id=baixa AND estornado_em IS NOT NULL) OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos WHERE id=t AND cancelado_em IS NOT NULL) THEN RAISE EXCEPTION 'Histórico financeiro perdido';END IF;
 PERFORM public.ew_industrial_registrar_horas(e,h,g,m,480,'Jornada sintética RH');
 r:=public.ew_industrial_registrar_horas(e,h,g,m,480,'Jornada sintética RH');
 IF r->>'repetido' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Horas duplicadas';END IF;
 PERFORM public.ew_industrial_estornar_horas(e,eh,h,'Estorno sintético RH');
 r:=public.ew_industrial_estornar_horas(e,eh,h,'Estorno sintético RH');
 IF r->>'repetido' IS DISTINCT FROM 'true' OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.horas_industriais WHERE empresa_id=e AND operacao_id=h AND minutos=480 AND estornado_em IS NOT NULL) THEN RAISE EXCEPTION 'Histórico RH perdido';END IF;
END $test$;
ROLLBACK;
SELECT 'PASS: baixa parcial, caixa, estorno, cancelamento e histórico RH na mesma fixture';
