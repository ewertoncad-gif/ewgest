\set ON_ERROR_STOP on
\ir ../database/test_support/20261128_proposta_rh_funcoes.sql
BEGIN;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000099';
SET LOCAL test.perm='yes';
GRANT EXECUTE ON FUNCTION public.ew_rh_funcoes_listar(uuid),public.ew_rh_funcao_salvar(uuid,uuid,uuid,text,boolean),public.ew_rh_funcionario_cadastrar(uuid,uuid,uuid,jsonb) TO authenticated;
-- Run only with authenticated role, not owner.
SET LOCAL ROLE authenticated;
DO $test$ DECLARE e uuid:='00000000-0000-0000-0000-000000000001';b uuid:='00000000-0000-0000-0000-000000000002';g uuid:='00000000-0000-0000-0000-000000000101';f uuid:=gen_random_uuid();op uuid:=gen_random_uuid();j jsonb;r jsonb;denied boolean:=false;
BEGIN
 j:=jsonb_build_object('galpao_id',g,'codigo','RH-CI','nome','Funcionário sintético','data',(now() AT TIME ZONE 'America/Recife')::date);
 r:=public.ew_rh_funcao_salvar(e,f,NULL,'Serralheiro',true);
 IF (r->>'id')::uuid<>f THEN RAISE EXCEPTION 'ID';END IF;
 r:=public.ew_rh_funcao_salvar(e,f,NULL,'Serralheiro',true);
 IF r->>'repetido'<>'true' THEN RAISE EXCEPTION 'Repetição';END IF;
 BEGIN PERFORM public.ew_rh_funcao_salvar(e,gen_random_uuid(),NULL,'  SERRALHEIRO  ',true);EXCEPTION WHEN unique_violation THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Função duplicada';END IF;
 PERFORM public.ew_rh_funcionario_cadastrar(e,op,f,j);
 PERFORM public.ew_rh_funcao_salvar(e,gen_random_uuid(),f,'Serralheiro de obra',false);
 r:=public.ew_rh_funcionario_cadastrar(e,op,f,j);
 IF r->>'repetido'<>'true' THEN RAISE EXCEPTION 'Idempotência após inativação';END IF;
 denied:=false;BEGIN PERFORM public.ew_rh_funcionario_cadastrar(e,gen_random_uuid(),f,j||jsonb_build_object('codigo','RH-NOVO'));EXCEPTION WHEN raise_exception THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Função inativa aceita';END IF;
 denied:=false;BEGIN PERFORM public.ew_rh_funcoes_listar(b);EXCEPTION WHEN raise_exception THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Acesso cruzado';END IF;
END $test$;
RESET ROLE;
DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.funcionarios_industriais WHERE matricula='RH-CI' AND funcao='Serralheiro' AND funcao_id IS NOT NULL) THEN RAISE EXCEPTION 'Histórico alterado';END IF;
 IF has_table_privilege('authenticated','ew_financeiro_interna.rh_funcoes','INSERT,SELECT,UPDATE,DELETE') THEN RAISE EXCEPTION 'Acesso direto';END IF;
END $$;
ROLLBACK;
\echo PASS: catálogo RH, duplicidade, idempotência, inativação e histórico
