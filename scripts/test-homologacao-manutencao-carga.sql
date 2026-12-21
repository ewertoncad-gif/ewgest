\set ON_ERROR_STOP on
BEGIN;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000099';
SET LOCAL test.perm='yes';
SET LOCAL statement_timeout='30s';
-- Registros sintéticos adicionais sem vínculos: mede consulta mensal completa, não produção.
INSERT INTO ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,id,item_id,estado,motivo,custo_centavos,local_id,criado_por)
SELECT '00000000-0000-0000-0000-000000000001',gen_random_uuid(),'60000000-0000-0000-0000-000000000004','DISPONIVEL','Carga sintética',1,'00000000-0000-0000-0000-000000000101',auth.uid() FROM generate_series(1,1000);
ANALYZE ew_financeiro_interna.ferramentas_ocorrencias;
\timing on
EXPLAIN (ANALYZE,BUFFERS) SELECT public.ew_manutencao_conciliar_consultar('00000000-0000-0000-0000-000000000001',date_trunc('month',now() AT TIME ZONE 'America/Recife')::date);
DO $test$
DECLARE r jsonb;
BEGIN
 r:=public.ew_manutencao_conciliar_consultar('00000000-0000-0000-0000-000000000001',date_trunc('month',now() AT TIME ZONE 'America/Recife')::date);
 IF jsonb_array_length(r->'ocorrencias')<>1001 OR (r->>'total_centavos')::int<>1800 THEN RAISE EXCEPTION 'Carga: totais divergentes';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: consulta mensal 1001 ocorrências sintéticas, integridade dos totais' resultado;
