\set ON_ERROR_STOP on
BEGIN;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000099';
SET LOCAL test.perm='yes';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';g uuid:='00000000-0000-0000-0000-000000000101';f uuid:='00000000-0000-0000-0000-000000000201';t uuid:='00000000-0000-0000-0000-000000000301';t2 uuid:='00000000-0000-0000-0000-000000000302';v uuid:=gen_random_uuid();o uuid:=gen_random_uuid();a uuid:=gen_random_uuid();l uuid:=gen_random_uuid();rid uuid;dia date:=(now() AT TIME ZONE 'America/Recife')::date;mes date:=date_trunc('month',dia)::date;fim date:=(mes+interval '1 month - 1 day')::date;antes jsonb;negado boolean;r jsonb;
BEGIN
 IF (SELECT quantidade FROM ew_financeiro_interna.titulos_manuais_suspeitos WHERE empresa_id=e) IS DISTINCT FROM 2::bigint THEN RAISE EXCEPTION 'Diagnóstico não encontrou documento repetido';END IF;
 UPDATE ew_financeiro_interna.titulos SET vencimento=vencimento+1 WHERE id=t2;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos_manuais_suspeitos WHERE empresa_id=e) THEN RAISE EXCEPTION 'Parcelas distintas confundidas';END IF;
 antes:=public.ew_dre_consultar(e,mes,fim);
 PERFORM ew_financeiro_interna.vinculo_industrial_criar(e,v,'FOLHA',f,t,'Conferência sintética');
 INSERT INTO public.obras VALUES(o,e,'Obra sintética','A');
 INSERT INTO public.esquadrias VALUES(a,e,o,'EA',1000,1000);
 INSERT INTO public.liberacoes_corte VALUES(l,a,NULL,'AFOGADOS',1,'completo',dia);
 r:=public.ew_rateio_industrial_criar(e,t,l,1,gen_random_uuid(),10000,'Rateio sintético');rid:=(r->>'id')::uuid;
 negado:=false;BEGIN PERFORM public.ew_industrial_estornar_folha(e,gen_random_uuid(),f,'Estorno sintético');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Estorne o vínculo industrial antes de alterar a folha' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Folha vinculada estornada';END IF;
 negado:=false;BEGIN PERFORM public.ew_dre_classificar_titulo(e,t,gen_random_uuid(),1,'CUSTO_INDIRETO','Revisão sintética');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Estorne o vínculo industrial antes de revisar a classificação' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Reclassificação vinculada aceita';END IF;
 negado:=false;BEGIN UPDATE ew_financeiro_interna.titulos SET cancelado_em=now() WHERE id=t;EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Estorne o vínculo industrial antes de alterar o título' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Cancelamento vinculado aceito';END IF;
 negado:=false;BEGIN PERFORM ew_financeiro_interna.vinculo_industrial_estornar(e,gen_random_uuid(),v,'Estorno sintético');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Estorne primeiro os rateios e apropriações ativos' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Vínculo estornado com rateio ativo';END IF;
 -- Emular divergência legada exclusivamente na fixture, antes da guarda (sem alterar dados reais).
 ALTER TABLE ew_financeiro_interna.folhas_industriais DISABLE TRIGGER guardar_origem_folha_vinculada;
 UPDATE ew_financeiro_interna.folhas_industriais SET salarios=salarios+1 WHERE empresa_id=e AND id=f;
 ALTER TABLE ew_financeiro_interna.folhas_industriais ENABLE TRIGGER guardar_origem_folha_vinculada;
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_origem_pendente WHERE empresa_id=e AND id=rid AND estado='DIVERGENTE') THEN RAISE EXCEPTION 'Rateio divergente não sinalizado';END IF;
 negado:=false;BEGIN PERFORM public.ew_rateio_industrial_criar(e,t,l,1,gen_random_uuid(),100,'Rateio sintético');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Origem industrial divergente; revise a conciliação' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Novo rateio divergente aceito';END IF;
 PERFORM public.ew_rateio_industrial_estornar(e,rid,gen_random_uuid(),'Estorno sintético');
 PERFORM ew_financeiro_interna.vinculo_industrial_estornar(e,gen_random_uuid(),v,'Estorno sintético');
 PERFORM public.ew_industrial_estornar_folha(e,gen_random_uuid(),f,'Estorno sintético');
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_origem_pendente WHERE empresa_id=e) OR (public.ew_dre_consultar(e,mes,fim)->'classes') IS DISTINCT FROM antes->'classes' THEN RAISE EXCEPTION 'Estorno duplicou DRE';END IF;
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_industriais_estado WHERE empresa_id=e AND id=v AND estado='ESTORNADO') THEN RAISE EXCEPTION 'Histórico perdido';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: diagnóstico de títulos, guardas de origem, divergência legada e estornos encadeados sem duplicar DRE' resultado;
