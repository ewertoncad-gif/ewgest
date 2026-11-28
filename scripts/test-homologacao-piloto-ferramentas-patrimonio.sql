\set ON_ERROR_STOP on
\ir ../database/test_support/20261128_proposta_ferramentas_patrimonio.sql
BEGIN;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000099';
SET LOCAL test.perm='yes';
GRANT EXECUTE ON FUNCTION public.ew_ferramentas_patrimonio_consultar(uuid),public.ew_ferramenta_patrimonio_vincular(uuid,uuid,uuid,uuid,date,date,bigint,bigint,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ew_industrial_depreciar(uuid,uuid,uuid,date) TO authenticated;
SET LOCAL ROLE authenticated;
DO $test$ DECLARE e uuid:='00000000-0000-0000-0000-000000000001';b uuid:='00000000-0000-0000-0000-000000000002';f uuid:='60000000-0000-0000-0000-000000000004';op uuid:=gen_random_uuid();d date:=(now() AT TIME ZONE 'America/Recife')::date;m date:=date_trunc('month',d)::date;j jsonb;denied boolean:=false;
BEGIN
 j:=public.ew_ferramenta_patrimonio_vincular(e,op,f,NULL,d,m,120000,0,12);
 IF (j->>'ativo_id')::uuid<>op THEN RAISE EXCEPTION 'Ativo não vinculado';END IF;
 j:=public.ew_ferramenta_patrimonio_vincular(e,op,f,NULL,d,m,120000,0,12);
 IF j->>'repetido'<>'true' THEN RAISE EXCEPTION 'Idempotência';END IF;
 BEGIN PERFORM public.ew_ferramenta_patrimonio_vincular(e,gen_random_uuid(),f,NULL,d,m,120000,0,12);EXCEPTION WHEN raise_exception THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Duplo patrimônio';END IF;
 j:=public.ew_industrial_depreciar(e,gen_random_uuid(),op,m);
 IF (j->>'valor_centavos')::bigint<>10000 THEN RAISE EXCEPTION 'Depreciação incorreta';END IF;
 j:=public.ew_ferramentas_patrimonio_consultar(e);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(j->'ativos') a WHERE a->>'id'=op::text AND a->>'item_id'=f::text AND (a->>'depreciado_centavos')::bigint=10000) THEN RAISE EXCEPTION 'Consulta não usa depreciação existente';END IF;
 denied:=false;BEGIN PERFORM public.ew_ferramentas_patrimonio_consultar(b);EXCEPTION WHEN raise_exception THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Isolamento falhou';END IF;
END $test$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM ew_financeiro_interna.ferramentas_patrimonio)<>1 OR (SELECT count(*) FROM ew_financeiro_interna.ativos_industriais WHERE codigo='M1')<>1 THEN RAISE EXCEPTION 'Patrimônio duplicado';END IF;
 IF has_table_privilege('authenticated','ew_financeiro_interna.ferramentas_patrimonio','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'ACL patrimônio';END IF;
END $$;
ROLLBACK;
\echo PASS: vínculo de ferramenta ao patrimônio, depreciação única e isolamento
