\set ON_ERROR_STOP on
BEGIN;
-- Grants temporários exclusivamente no PostgreSQL descartável.
CREATE OR REPLACE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT $1='00000000-0000-0000-0000-000000000001' AND auth.uid()='00000000-0000-0000-0000-000000000099' AND CASE
 WHEN $2 IN ('financeiro.consultar','relatorios.financeiros') THEN current_setting('test.nivel',true) IN ('1','2','5','6')
 WHEN $2 IN ('financeiro.despesas','compras.consultar','compras.consultar_valores') THEN current_setting('test.nivel',true) IN ('1','2','5')
 WHEN $2='estoque.consultar' THEN current_setting('test.nivel',true) IN ('1','2','3','4','6','7')
 ELSE false END AND $2 IS DISTINCT FROM current_setting('test.revogar',true)
$$;
INSERT INTO public.ew_fornecedores(id,empresa_id,nome) VALUES('70000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','Fornecedor A');
GRANT EXECUTE ON FUNCTION public.ew_fin_empresa_consultar_piloto(uuid,date,date),public.ew_manutencao_conciliar_pagina(uuid,date,integer,integer),public.ew_fin_empresa_criar_titulo_documental(uuid,uuid,jsonb) TO authenticated;
DO $$ DECLARE r text;f text;BEGIN
 FOREACH r IN ARRAY ARRAY['anon','service_role'] LOOP
 FOREACH f IN ARRAY ARRAY['public.ew_fin_empresa_consultar_piloto(uuid,date,date)','public.ew_manutencao_conciliar_pagina(uuid,date,integer,integer)','public.ew_fin_empresa_criar_titulo_documental(uuid,uuid,jsonb)'] LOOP
 IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION 'ACL indevida % %',r,f;END IF;
 END LOOP;END LOOP;
 IF has_schema_privilege('authenticated','ew_financeiro_interna','USAGE') OR has_table_privilege('authenticated','ew_financeiro_interna.titulos','SELECT') THEN RAISE EXCEPTION 'Acesso privado indevido';END IF;
END $$;
SET LOCAL ROLE authenticated;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000099';
SET LOCAL test.revogar='';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';m date:=date_trunc('month',now() AT TIME ZONE 'America/Recife')::date;n int;r jsonb;d jsonb;op uuid:=gen_random_uuid();ok boolean;
BEGIN
 d:=jsonb_build_object('tipo','PAGAR','origem_tipo','MANUAL','descricao','Documento sintético','contraparte','Fornecedor A','categoria','Manutenção','numero_documento','API-1','competencia',current_date,'vencimento',current_date+1,'valor_centavos',5000,'identidade_documental',jsonb_build_object('fornecedor_id','70000000-0000-0000-0000-000000000001','tipo','NF','serie','1','parcela',1,'chave_nfe',repeat('3',44)));
 FOR n IN 1..8 LOOP
 PERFORM set_config('test.nivel',n::text,true);
 ok:=true;BEGIN r:=public.ew_fin_empresa_consultar_piloto(e,m,m);EXCEPTION WHEN insufficient_privilege THEN ok:=false;END;
 IF ok IS DISTINCT FROM (n IN (1,2,5,6)) THEN RAISE EXCEPTION 'Consulta nível %',n;END IF;
 IF ok AND ((r?'identidade_documental') IS DISTINCT FROM (n IN (1,2,5)) OR (r?'manutencao_paginada_versao') IS DISTINCT FROM (n IN (1,2))) THEN RAISE EXCEPTION 'Capacidade nível %',n;END IF;
 ok:=true;BEGIN r:=public.ew_manutencao_conciliar_pagina(e,m,50,0);EXCEPTION WHEN insufficient_privilege THEN ok:=false;END;
 IF ok IS DISTINCT FROM (n IN (1,2)) THEN RAISE EXCEPTION 'Manutenção nível %',n;END IF;
 IF ok AND ((r->'paginacao'->>'total_ocorrencias')::int<>10000 OR jsonb_array_length(r->'ocorrencias')<>50) THEN RAISE EXCEPTION 'Página inconsistente';END IF;
 ok:=true;BEGIN r:=public.ew_fin_empresa_criar_titulo_documental(e,op,d);EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Sem acesso à identificação documental' THEN RAISE;END IF;ok:=false;END;
 IF ok IS DISTINCT FROM (n IN (1,2,5)) THEN RAISE EXCEPTION 'Documento nível %',n;END IF;
 IF ok AND r->>'identidade_confirmada' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Documento não confirmado';END IF;
 END LOOP;
 PERFORM set_config('test.nivel','1',true);
 PERFORM set_config('test.revogar','compras.consultar_valores',true);
 r:=public.ew_fin_empresa_consultar_piloto(e,m,m);
 IF r?'identidade_documental' OR r?'manutencao_paginada_versao' THEN RAISE EXCEPTION 'Revogação ignorada';END IF;
 ok:=true;BEGIN PERFORM public.ew_manutencao_conciliar_pagina(e,m,50,0);EXCEPTION WHEN insufficient_privilege THEN ok:=false;END;
 IF ok THEN RAISE EXCEPTION 'Paginação após revogação';END IF;
 PERFORM set_config('test.revogar','',true);
 ok:=true;BEGIN PERFORM public.ew_fin_empresa_consultar_piloto(gen_random_uuid(),m,m);EXCEPTION WHEN insufficient_privilege THEN ok:=false;END;
 IF ok THEN RAISE EXCEPTION 'Empresa cruzada';END IF;
 PERFORM set_config('test.uid','',true);
 ok:=true;BEGIN PERFORM public.ew_fin_empresa_consultar_piloto(e,m,m);EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Sessão inválida' THEN RAISE;END IF;ok:=false;END;
 IF ok THEN RAISE EXCEPTION 'Sessão ausente';END IF;
END $test$;
RESET ROLE;
ROLLBACK;
SELECT 'PASS: ACL e oito níveis sob papel authenticated em fixture';
