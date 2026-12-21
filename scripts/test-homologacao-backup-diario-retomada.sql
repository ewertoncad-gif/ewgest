\set ON_ERROR_STOP on
SET test.uid='00000000-0000-0000-0000-000000000010';
SET test.session_id='00000000-0000-0000-0000-000000000099';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';t uuid:='00000000-0000-0000-0000-000000000011';op uuid:='30000000-0000-0000-0000-000000000001';negado boolean;
BEGIN
 IF (SELECT count(*) FROM ew_acesso_interna.recuperacoes_auth_eventos)<>4 OR NOT EXISTS(SELECT 1 FROM ew_acesso_interna.recuperacoes_auth WHERE operacao_id=op AND estado='AUTH_INCERTO' AND revisao=3) THEN RAISE EXCEPTION 'Estado não restaurado';END IF;
 IF has_table_privilege('authenticated','ew_acesso_interna.recuperacoes_auth_eventos','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('service_role','ew_acesso_interna.recuperacao_avancar(uuid,uuid,integer,text)','EXECUTE') OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='ew_acesso_interna.recuperacoes_auth'::regclass) THEN RAISE EXCEPTION 'ACL/RLS não preservada';END IF;
 negado:=false;BEGIN PERFORM ew_acesso_interna.recuperacao_avancar(e,op,3,'AUTH_OBSERVADO');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Estado Auth não confirmado' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Confirmação falsa após restauração';END IF;
 -- Estado observado exclusivamente sintético. Não executa API do Auth.
 UPDATE auth.users SET banned_until=now()+interval '1 day' WHERE id=t;
 IF ew_acesso_interna.recuperacao_avancar(e,op,3,'AUTH_OBSERVADO')<>'CONCLUIDO' THEN RAISE EXCEPTION 'Recuperação não concluída';END IF;
 IF ew_acesso_interna.recuperacao_reservar(e,op,t,'desativar')<>'CONCLUIDO' THEN RAISE EXCEPTION 'Repetição histórica';END IF;
 IF (SELECT count(*) FROM ew_acesso_interna.recuperacoes_auth_eventos)<>5 OR (SELECT count(*) FROM ew_acesso_interna.operacoes_usuario)<>1 OR EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND ativo) OR EXISTS(SELECT 1 FROM public.ew_sessoes_unicas WHERE usuario_id=t) THEN RAISE EXCEPTION 'Efeito duplicado ou sessão residual';END IF;
END;$test$;
SELECT 'PASS: retomada após restauração, histórico, bloqueio e ACL preservados' resultado;
