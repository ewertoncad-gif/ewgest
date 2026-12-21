\set ON_ERROR_STOP on
BEGIN;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000010';
SET LOCAL test.session='yes';
SET LOCAL test.nivel='1';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';g uuid:='00000000-0000-0000-0000-000000000101';g2 uuid:='00000000-0000-0000-0000-000000000102';f uuid:='00000000-0000-0000-0000-000000000201';x uuid:='00000000-0000-0000-0000-000000000301';ativo uuid:=gen_random_uuid();ent uuid:=gen_random_uuid();op uuid:=gen_random_uuid();dia date:=(now() AT TIME ZONE 'America/Recife')::date;mes date:=(date_trunc('month',dia)-interval '2 months')::date;r jsonb;negado boolean;
BEGIN
 PERFORM public.ew_industrial_cadastrar(e,ativo,'ATIVO',jsonb_build_object('galpao_id',g,'data',mes,'codigo','AT-1','nome','Ativo sintético','valor',1101,'residual',100,'vida',3));
 negado:=false;BEGIN PERFORM public.ew_industrial_depreciar(e,gen_random_uuid(),ativo,(mes+interval '1 month')::date);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Registre as competências anteriores primeiro.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Lacuna de competência aceita';END IF;
 r:=public.ew_industrial_depreciar(e,op,ativo,mes);
 IF (r->>'valor_centavos')::int<>334 THEN RAISE EXCEPTION 'Primeira parcela';END IF;
 r:=public.ew_industrial_depreciar(e,op,ativo,mes);
 IF (r->>'repetido')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'Depreciação duplicada';END IF;
 PERFORM public.ew_industrial_movimentar(e,gen_random_uuid(),'ATIVO',ativo,'TRANSFERENCIA',(mes+interval '1 month')::date,g2,'Transferência teste');
 r:=public.ew_industrial_depreciar(e,gen_random_uuid(),ativo,(mes+interval '1 month')::date);
 IF (r->>'valor_centavos')::int<>333 THEN RAISE EXCEPTION 'Segunda parcela';END IF;
 r:=public.ew_industrial_depreciar(e,gen_random_uuid(),ativo,(mes+interval '2 months')::date);
 IF (r->>'valor_centavos')::int<>334 OR (SELECT sum(valor_centavos) FROM ew_financeiro_interna.depreciacoes_industriais WHERE empresa_id=e AND ativo_id=ativo)<>1001 THEN RAISE EXCEPTION 'Conservação centavos';END IF;
 negado:=false;BEGIN PERFORM public.ew_industrial_movimentar(e,gen_random_uuid(),'ATIVO',ativo,'TRANSFERENCIA',(mes+interval '2 months')::date,g,'Transferência retroativa');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Competência já depreciada; não é permitido alterar seu local histórico.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Local histórico alterado';END IF;
 PERFORM public.ew_ferramenta_entregar(e,ent,f,ARRAY[x],'Entrega sintética');
 PERFORM public.ew_industrial_movimentar(e,gen_random_uuid(),'FUNCIONARIO',f,'DESLIGAMENTO',dia,NULL,'Desligamento teste');
 r:=public.ew_rh_consultar(e,dia,dia);
 IF (r->'funcionarios'->0->>'ferramentas_pendentes')::int IS DISTINCT FROM 1 OR r->'funcionarios'->0->>'desligado_em' IS NULL THEN RAISE EXCEPTION 'Pendência perdida no desligamento';END IF;
 negado:=false;BEGIN PERFORM public.ew_ferramenta_entregar(e,gen_random_uuid(),f,ARRAY[x],'Nova entrega');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Funcionário indisponível.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Entrega após desligamento';END IF;
 PERFORM public.ew_ferramenta_devolver(e,gen_random_uuid(),ent,jsonb_build_array(jsonb_build_object('id',x,'condicao','Bom estado','estado_retorno','BOM')));
 r:=public.ew_rh_consultar(e,dia,dia);
 IF (r->'funcionarios'->0->>'ferramentas_pendentes')::int IS DISTINCT FROM 0 OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=e AND id=ent) THEN RAISE EXCEPTION 'Devolução posterior ou histórico';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: depreciação integral em centavos, transferência histórica, desligamento e devolução posterior' resultado;
