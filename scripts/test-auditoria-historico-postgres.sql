\set ON_ERROR_STOP on
\ir test-central-auditoria-postgres.sql
\ir ../database/proposals/20261128_auditoria_historico_v462982.sql
SET ROLE authenticated;
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.session='ok';
SET test.flags='all';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; e2 uuid:='00000000-0000-0000-0000-000000000002'; op uuid:='00000000-0000-0000-0000-000000000077'; r jsonb; negado boolean;
BEGIN
 r:=public.ew_auditoria_registrar(e,op);
 IF (r->>'repetida')::boolean OR r->>'operacao_id'<>op::text THEN RAISE EXCEPTION 'Registro inválido'; END IF;
 r:=public.ew_auditoria_registrar(e,op);
 IF (r->>'repetida')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'Idempotência'; END IF;
 r:=public.ew_auditoria_historico(e);
 IF jsonb_array_length(r->'historico')<>1 OR jsonb_array_length(r->'historico'->0->'verificacoes')<>20 THEN RAISE EXCEPTION 'Histórico inválido'; END IF;
 negado:=false; BEGIN PERFORM public.ew_auditoria_historico(e2); EXCEPTION WHEN insufficient_privilege THEN negado:=true; END; IF NOT negado THEN RAISE EXCEPTION 'Empresa alheia'; END IF;
 PERFORM set_config('test.flags','auditoria.consultar,obras.consultar',false);
 r:=public.ew_auditoria_historico(e);
 IF r->>'escopo'<>'proprio' OR jsonb_array_length(r->'historico'->0->'verificacoes')<>1 OR r->'historico'->0->'verificacoes'->0->>'chave'<>'esquadrias_obra' THEN RAISE EXCEPTION 'Permissões revogadas ignoradas'; END IF;
 PERFORM set_config('test.uid','00000000-0000-0000-0000-000000000098',false);
 r:=public.ew_auditoria_historico(e); IF jsonb_array_length(r->'historico')<>0 THEN RAISE EXCEPTION 'Histórico de outro usuário'; END IF;
 negado:=false; BEGIN PERFORM public.ew_auditoria_registrar(e,op); EXCEPTION WHEN insufficient_privilege THEN negado:=true; END; IF NOT negado THEN RAISE EXCEPTION 'Operação de outro usuário'; END IF;
 PERFORM set_config('test.flags','auditoria.consultar,obras.consultar,usuarios.gerenciar',false);
 r:=public.ew_auditoria_historico(e); IF r->>'escopo'<>'empresa' OR jsonb_array_length(r->'historico')<>1 OR jsonb_array_length(r->'historico'->0->'verificacoes')<>1 THEN RAISE EXCEPTION 'Histórico gestor inválido'; END IF;
 PERFORM set_config('test.session','expired',false);
 negado:=false; BEGIN PERFORM public.ew_auditoria_historico(e); EXCEPTION WHEN insufficient_privilege THEN negado:=true; END; IF NOT negado THEN RAISE EXCEPTION 'Sessão inválida'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM ew_auditoria_interna.historico)<>1 OR has_table_privilege('authenticated','ew_auditoria_interna.historico','SELECT') OR has_table_privilege('authenticated','ew_auditoria_interna.historico','INSERT') OR has_function_privilege('anon','public.ew_auditoria_registrar(uuid,uuid)','EXECUTE') OR has_function_privilege('anon','public.ew_auditoria_historico(uuid)','EXECUTE') THEN RAISE EXCEPTION 'Acesso indevido ou duplicidade'; END IF;
END $$;
