\set ON_ERROR_STOP on
BEGIN;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000099';
SET LOCAL test.compra='yes';
SET LOCAL test.write='yes';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';d jsonb;n jsonb;x jsonb;r jsonb;id1 uuid;id2 uuid;negado boolean;
BEGIN
 d:=jsonb_build_object('tipo','PAGAR','origem_tipo','MANUAL','descricao','Nota sintética','contraparte','Fornecedor A','categoria','Manutenção','numero_documento','NF-001','competencia',current_date,'vencimento',current_date+1,'valor_centavos',5000,'identidade_documental',jsonb_build_object('fornecedor_id','70000000-0000-0000-0000-000000000001','tipo','NF','serie','1','parcela',1,'chave_nfe',repeat('1',44)));
 n:=jsonb_build_object('tipo','PAGAR','origem_tipo','NOTA_ESTOQUE','origem_id','80000000-0000-0000-0000-000000000002','valor_centavos',10000,'vencimento',current_date+1);
 x:=jsonb_build_object('tipo','PAGAR','origem_tipo','DESPESA_OBRA','origem_id','80000000-0000-0000-0000-000000000003','valor_centavos',10000,'vencimento',current_date+1);
 r:=public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),d);id1:=(r->>'id')::uuid;
 r:=public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),jsonb_set(d,'{identidade_documental,parcela}','2'));id2:=(r->>'id')::uuid;
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),n);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'NF-e já possui programação financeira incompatível' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Programação integral após parcelas';END IF;
 PERFORM public.ew_fin_empresa_cancelar_titulo(e,id1,gen_random_uuid(),'Cancelamento sintético');
 PERFORM public.ew_fin_empresa_cancelar_titulo(e,id2,gen_random_uuid(),'Cancelamento sintético');
 r:=public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),n);
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos WHERE id=(r->>'id')::uuid AND documento_chave_nfe=repeat('1',44)) THEN RAISE EXCEPTION 'Snapshot NF-e ausente';END IF;
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),x);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'NF-e já possui programação financeira incompatível' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Compra e despesa duplicadas';END IF;
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),d);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'NF-e já possui programação financeira incompatível' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Parcela após integral';END IF;
 negado:=false;BEGIN PERFORM public.ew_fin_empresa_criar_titulo(e,gen_random_uuid(),jsonb_set(d||jsonb_build_object('numero_documento','NF-LEGADO'),'{identidade_documental,chave_nfe}',to_jsonb(repeat('2',44))));EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'NF-e com programação legada; revise antes de criar novo título' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Legado ignorado';END IF;
 IF (SELECT count(*) FROM public.ew_compras_notas_empresa WHERE empresa_id=e AND status='ATIVA')<>2 OR (SELECT count(*) FROM public.ew_obra_despesas WHERE empresa_id=e AND status='aprovada')<>1 OR (SELECT count(*) FROM ew_financeiro_interna.titulos WHERE empresa_id=e AND cancelado_em IS NOT NULL)<>2 THEN RAISE EXCEPTION 'Histórico físico ou financeiro modificado';END IF;
 IF has_table_privilege('authenticated','ew_financeiro_interna.documentos_nfe_travas','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'ACL';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: parcelas, compra, despesa, título legado e histórico físico preservado' resultado;
