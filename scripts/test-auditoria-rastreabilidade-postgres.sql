\set ON_ERROR_STOP on
\ir test-auditoria-compras-postgres.sql
\ir ../database/proposals/20261128_auditoria_rastreabilidade_v462987.sql
-- A fixture precedente já gravou um histórico legado e contém mais de 50 esquadrias divergentes.
UPDATE ew_auditoria_interna.historico SET consultado_em=clock_timestamp()-interval '2 minutes';
SET ROLE authenticated;
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.session='ok';
SET test.flags='all';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; op uuid:=gen_random_uuid(); r jsonb; x jsonb; n integer:=0;
BEGIN
 PERFORM public.ew_auditoria_registrar(e,op);
 r:=public.ew_auditoria_historico(e);
 IF jsonb_array_length(r->'historico')<>2 THEN RAISE EXCEPTION 'Histórico incompleto'; END IF;
 FOR x IN SELECT * FROM jsonb_array_elements(r->'historico'->0->'verificacoes') LOOP
  IF x->>'chave'='esquadrias_obra' THEN
   IF x->>'evidencia_completa'<>'false' OR x ? 'referencias' THEN RAISE EXCEPTION 'Truncamento incorreto'; END IF;
  ELSIF x->>'chave' IN ('pedido_solicitacao','pedido_cotacao','recebimento_pedido','cotacao_solicitacao','quantidades_limites') THEN
   IF (x->>'evidencia_completa')::boolean IS DISTINCT FROM true OR jsonb_array_length(x->'referencias')<>1 THEN RAISE EXCEPTION 'Referência ausente: %',x; END IF;
   n:=n+1;
  ELSIF x->>'chave'='insumo_saldo_negativo' AND x ? 'referencias' THEN RAISE EXCEPTION 'Agrupamento instável'; END IF;
 END LOOP;
 IF n<>5 THEN RAISE EXCEPTION 'Cobertura insuficiente'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(r->'historico'->1->'verificacoes') z WHERE z ? 'referencias') THEN RAISE EXCEPTION 'Histórico antigo alterado'; END IF;
 PERFORM set_config('test.flags','auditoria.consultar,obras.consultar',false);
 r:=public.ew_auditoria_historico(e);
 IF jsonb_array_length(r->'historico'->0->'verificacoes')<>1 THEN RAISE EXCEPTION 'Evidência não filtrada'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF has_function_privilege('authenticated','ew_auditoria_interna.capturar(uuid)','EXECUTE') OR has_function_privilege('anon','ew_auditoria_interna.capturar(uuid)','EXECUTE') THEN RAISE EXCEPTION 'Captura exposta'; END IF;
END $$;
