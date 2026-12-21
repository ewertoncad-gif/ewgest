\set ON_ERROR_STOP on
BEGIN;
\ir ../deps196/database/test_support/20261128_proposta_homologacao_diario_recuperacao_auth.sql
\ir ../database/test_support/20261128_proposta_homologacao_diario_sessoes_integrados.sql
SET LOCAL test.uid='00000000-0000-0000-0000-000000000010';
SET LOCAL test.session_id='00000000-0000-0000-0000-000000000099';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';a uuid:='00000000-0000-0000-0000-000000000010';t uuid:='00000000-0000-0000-0000-000000000011';op uuid:=gen_random_uuid();negado boolean;
BEGIN
 IF ew_acesso_interna.recuperacao_reservar_coordenada(e,op,t,'desativar')<>'RESERVADO' THEN RAISE EXCEPTION 'Reserva';END IF;
 IF ew_acesso_interna.recuperacao_avancar_coordenada(e,op,0,'INICIAR')<>'BANCO_PENDENTE' THEN RAISE EXCEPTION 'Ordem';END IF;
 UPDATE public.ew_niveis_permissoes SET permitido=false WHERE empresa_id=e AND nivel=1 AND chave='usuarios.gerenciar';
 negado:=false;BEGIN PERFORM ew_acesso_interna.recuperacao_avancar_coordenada(e,op,1,'BANCO_APLICADO');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Administração não autorizada' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado OR (SELECT revisao FROM ew_acesso_interna.recuperacoes_auth WHERE operacao_id=op)<>1 OR NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND ativo) THEN RAISE EXCEPTION 'Flag retirada não impediu operação';END IF;
 UPDATE public.ew_niveis_permissoes SET permitido=true WHERE empresa_id=e AND nivel=1 AND chave='usuarios.gerenciar';
 UPDATE auth.sessions SET not_after=now()-interval '1 day' WHERE user_id=a;
 negado:=false;BEGIN PERFORM ew_acesso_interna.recuperacao_avancar_coordenada(e,op,1,'BANCO_APLICADO');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Sessão de autenticação expirada ou encerrada.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado OR (SELECT revisao FROM ew_acesso_interna.recuperacoes_auth WHERE operacao_id=op)<>1 THEN RAISE EXCEPTION 'Sessão expirada permitiu operação';END IF;
 UPDATE auth.sessions SET not_after=NULL WHERE user_id=a;
 IF ew_acesso_interna.recuperacao_avancar_coordenada(e,op,1,'BANCO_APLICADO')<>'AUTH_PENDENTE' THEN RAISE EXCEPTION 'Desativação local';END IF;
 IF EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND ativo) OR EXISTS(SELECT 1 FROM public.ew_sessoes_unicas WHERE usuario_id=t) THEN RAISE EXCEPTION 'Desativação incompleta';END IF;
 IF ew_acesso_interna.recuperacao_avancar_coordenada(e,op,2,'AUTH_INICIADO')<>'AUTH_INCERTO' THEN RAISE EXCEPTION 'Incerteza não registrada';END IF;
 PERFORM set_config('test.uid',t::text,true);
 PERFORM set_config('test.session_id','00000000-0000-0000-0000-000000000098',true);
 negado:=false;BEGIN PERFORM ew_acesso_interna.controlar_sessao_coordenada('assumir');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Usuário sem acesso ativo.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Auth incerto permitiu sessão';END IF;
 PERFORM set_config('test.uid',a::text,true);
 PERFORM set_config('test.session_id','00000000-0000-0000-0000-000000000099',true);
 UPDATE auth.users SET banned_until=now()+interval '1 day' WHERE id=t;
 IF ew_acesso_interna.recuperacao_avancar_coordenada(e,op,3,'AUTH_OBSERVADO')<>'CONCLUIDO' THEN RAISE EXCEPTION 'Confirmação';END IF;
 IF (SELECT count(*) FROM ew_acesso_interna.recuperacoes_auth_eventos WHERE operacao_id=op)<>5 OR has_function_privilege('authenticated','ew_acesso_interna.recuperacao_avancar_coordenada(uuid,uuid,integer,text)','EXECUTE') THEN RAISE EXCEPTION 'Trilha ou ACL divergente';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: diário e sessão coordenados, revogação de flag, sessão administrativa expirada e Auth incerto sem acesso local' resultado;
