\set ON_ERROR_STOP on
BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000099';
SET LOCAL test.perm='yes';
SET LOCAL statement_timeout='30s';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';mes date:=date_trunc('month',now() AT TIME ZONE 'America/Recife')::date;fullr jsonb;p jsonb;ids uuid[]:='{}';fullids uuid[];hist uuid[]:='{}';fullhist uuid[];v uuid[];i integer;negado boolean;
BEGIN
 fullr:=public.ew_manutencao_conciliar_consultar(e,mes);
 SELECT array_agg((x->>'id')::uuid ORDER BY (x->>'criado_em')::timestamptz DESC,(x->>'id')::uuid DESC) INTO fullids FROM jsonb_array_elements(fullr->'ocorrencias')x;
 SELECT coalesce(array_agg((x->>'id')::uuid ORDER BY x->>'id'),'{}') INTO fullhist FROM jsonb_array_elements(fullr->'historico')x;
 IF cardinality(fullids)<>10000 THEN RAISE EXCEPTION 'Amostra';END IF;
 FOR i IN 0..49 LOOP
  p:=ew_financeiro_interna.manutencao_consultar_pagina(e,mes,200,i*200);
  IF (p->'paginacao'->>'total_ocorrencias')::int<>10000 OR p->'total_centavos' IS DISTINCT FROM fullr->'total_centavos' OR p->'conciliado_centavos' IS DISTINCT FROM fullr->'conciliado_centavos' OR p->'pendente_centavos' IS DISTINCT FROM fullr->'pendente_centavos' OR jsonb_array_length(p->'ocorrencias')<>200 OR p->'titulos' IS DISTINCT FROM fullr->'titulos' THEN RAISE EXCEPTION 'Página % não concilia',i;END IF;
  SELECT array_agg((x->>'id')::uuid ORDER BY n) INTO v FROM jsonb_array_elements(p->'ocorrencias') WITH ORDINALITY j(x,n);
  ids:=ids||v;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(p->'historico')x WHERE NOT ((x->>'ocorrencia_id')::uuid=ANY(v))) THEN RAISE EXCEPTION 'Histórico fora da página';END IF;
  SELECT coalesce(array_agg((x->>'id')::uuid),'{}') INTO v FROM jsonb_array_elements(p->'historico')x;
  hist:=hist||v;
 END LOOP;
 IF ids IS DISTINCT FROM fullids OR (SELECT array_agg(x ORDER BY x::text) FROM unnest(hist)x) IS DISTINCT FROM fullhist THEN RAISE EXCEPTION 'Perda ou duplicidade nas páginas';END IF;
 p:=ew_financeiro_interna.manutencao_consultar_pagina(e,mes,50,10000);
 IF jsonb_array_length(p->'ocorrencias')<>0 OR (p->'paginacao'->>'total_ocorrencias')::int<>10000 OR p->'total_centavos' IS DISTINCT FROM fullr->'total_centavos' THEN RAISE EXCEPTION 'Última página';END IF;
 negado:=false;BEGIN PERFORM ew_financeiro_interna.manutencao_consultar_pagina(e,mes,201,0);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM='Paginação inválida';END;
 IF NOT negado THEN RAISE EXCEPTION 'Limite inválido';END IF;
 negado:=false;BEGIN PERFORM ew_financeiro_interna.manutencao_consultar_pagina('00000000-0000-0000-0000-000000000002',mes,50,0);EXCEPTION WHEN OTHERS THEN negado:=SQLERRM LIKE 'Sem acesso%';END;
 IF NOT negado THEN RAISE EXCEPTION 'Empresa cruzada';END IF;
 IF has_function_privilege('authenticated','ew_financeiro_interna.manutencao_consultar_pagina(uuid,date,integer,integer)','EXECUTE') THEN RAISE EXCEPTION 'ACL';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: 50 páginas, 10 mil IDs na ordem, histórico e totais integrais, ACL e empresa' resultado;
