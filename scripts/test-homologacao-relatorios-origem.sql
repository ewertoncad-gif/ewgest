\set ON_ERROR_STOP on
BEGIN;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000099';
SET LOCAL test.perm='yes';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';f uuid:='00000000-0000-0000-0000-000000000201';t uuid:='00000000-0000-0000-0000-000000000301';v uuid:=gen_random_uuid();o uuid:=gen_random_uuid();a uuid:=gen_random_uuid();l uuid:=gen_random_uuid();rid uuid;dia date:=(now() AT TIME ZONE 'America/Recife')::date;mes date:=date_trunc('month',dia)::date;fim date:=(mes+interval '1 month - 1 day')::date;antes jsonb;r jsonb;d jsonb;negado boolean;
BEGIN
 PERFORM ew_financeiro_interna.vinculo_industrial_criar(e,v,'FOLHA',f,t,'Conferência sintética');
 INSERT INTO public.obras VALUES(o,e,'Obra sintética','A');
 INSERT INTO public.esquadrias VALUES(a,e,o,'EA',1000,1000);
 INSERT INTO public.liberacoes_corte VALUES(l,a,NULL,'AFOGADOS',1,'completo',dia);
 r:=public.ew_rateio_industrial_criar(e,t,l,1,gen_random_uuid(),10000,'Rateio sintético');rid:=(r->>'id')::uuid;
 antes:=public.ew_dre_consultar(e,mes,fim);
 r:=public.ew_rentabilidade_obra_consultar(e,mes,fim);
 IF (r->>'resultado_provisorio')::boolean IS DISTINCT FROM true OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'obras') j WHERE j->>'id'=o::text AND (j->>'industrial')::int=10000) THEN RAISE EXCEPTION 'Rateio inicialmente válido %',r;END IF;
 -- Simulação de dado legado incompatível exclusivamente na fixture.
 ALTER TABLE ew_financeiro_interna.folhas_industriais DISABLE TRIGGER guardar_origem_folha_vinculada;
 UPDATE ew_financeiro_interna.folhas_industriais SET salarios=salarios+1 WHERE empresa_id=e AND id=f;
 ALTER TABLE ew_financeiro_interna.folhas_industriais ENABLE TRIGGER guardar_origem_folha_vinculada;
 r:=public.ew_rateio_industrial_consultar(e,mes,fim);
 IF (r->>'rateado_centavos')::int IS DISTINCT FROM 0 OR (r->>'origens_divergentes_centavos')::int IS DISTINCT FROM 10000 OR (r->>'rateios_pendentes')::int IS DISTINCT FROM 1 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'rateios') j WHERE j->>'id'=rid::text AND (j->>'valido')::boolean=false) THEN RAISE EXCEPTION 'Rateio divergente tratado incorretamente %',r;END IF;
 r:=public.ew_rentabilidade_obra_consultar(e,mes,fim);
 IF (r->>'resultado_provisorio')::boolean IS DISTINCT FROM true OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'obras') j WHERE j->>'id'=o::text AND (j->>'industrial')::int=0) OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'divergencias_por_obra') j WHERE j->>'obra_id'=o::text AND (j->>'valor_centavos')::int=10000) THEN RAISE EXCEPTION 'Rentabilidade não sinalizada %',r;END IF;
 d:=ew_financeiro_interna.dre_conciliacao_industrial(e,mes,fim);
 IF d->'dre_registrado'->'classes' IS DISTINCT FROM antes->'classes' OR (d->>'resultado_provisorio')::boolean IS DISTINCT FROM true OR (d->>'origens_divergentes_centavos')::int IS DISTINCT FROM 10000 THEN RAISE EXCEPTION 'DRE ocultou custo ou pendência %',d;END IF;
 IF (SELECT sum(valor_centavos) FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=e AND estornado_em IS NULL)<>10000 THEN RAISE EXCEPTION 'Histórico alterado';END IF;
 PERFORM public.ew_rateio_industrial_estornar(e,rid,gen_random_uuid(),'Estorno sintético');
 r:=public.ew_rentabilidade_obra_consultar(e,mes,fim);
 IF (r->>'origens_divergentes_centavos')::int IS DISTINCT FROM 0 OR (r->>'rateios_pendentes')::int IS DISTINCT FROM 0 OR (r->>'industrial_sem_rateio_bruto')::int IS DISTINCT FROM 30000 OR (r->>'vinculos_divergentes')::int IS DISTINCT FROM 1 OR (r->>'resultado_provisorio')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'Saldo após estorno %',r;END IF;
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_industriais_estado WHERE empresa_id=e AND id=v AND estado='DIVERGENTE') THEN RAISE EXCEPTION 'Origem ainda divergente foi ocultada';END IF;
 IF (public.ew_dre_consultar(e,mes,fim)->'classes') IS DISTINCT FROM antes->'classes' THEN RAISE EXCEPTION 'DRE mudou';END IF;
 SET LOCAL test.perm='no';
 negado:=false;BEGIN PERFORM ew_financeiro_interna.dre_conciliacao_industrial(e,mes,fim);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem acesso%';END;
 IF NOT negado THEN RAISE EXCEPTION 'Acesso indevido';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: rateio divergente separado da rentabilidade, DRE preservado, pendência por obra e estorno' resultado;
