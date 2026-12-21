\set ON_ERROR_STOP on
-- Executado apenas após setup descartável.
BEGIN;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000011';
SET LOCAL test.session_id='00000000-0000-0000-0000-000000000098';
DO $test$
DECLARE t uuid:='00000000-0000-0000-0000-000000000011';s1 uuid:='00000000-0000-0000-0000-000000000098';s2 uuid:='00000000-0000-0000-0000-000000000096';s3 uuid:='00000000-0000-0000-0000-000000000097';e uuid:='00000000-0000-0000-0000-000000000001';r jsonb; negado boolean;
BEGIN
 r:=ew_acesso_interna.controlar_sessao_coordenada('validar');
 IF (r->>'autorizado')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'Sessão inicial';END IF;
 PERFORM set_config('test.session_id',s2::text,true);
 r:=ew_acesso_interna.controlar_sessao_coordenada('consultar');
 IF r->>'estado'<>'outro_dispositivo' OR (r->>'autorizado')::boolean IS DISTINCT FROM false THEN RAISE EXCEPTION 'Consulta substituiu sessão';END IF;
 r:=ew_acesso_interna.controlar_sessao_coordenada('assumir');
 IF r->>'estado'<>'substituida_anterior' THEN RAISE EXCEPTION 'Troca de dispositivo';END IF;
 PERFORM set_config('test.session_id',s1::text,true);
 r:=ew_acesso_interna.controlar_sessao_coordenada('validar');
 IF (r->>'autorizado')::boolean IS DISTINCT FROM false THEN RAISE EXCEPTION 'Sessão anterior ainda válida';END IF;
 PERFORM ew_acesso_interna.controlar_sessao_coordenada('sair');
 IF NOT EXISTS(SELECT 1 FROM public.ew_sessoes_unicas WHERE usuario_id=t AND sessao_auth_id=s2) THEN RAISE EXCEPTION 'Saída antiga removeu sessão atual';END IF;
 PERFORM set_config('test.session_id',s3::text,true);
 negado:=false;BEGIN PERFORM ew_acesso_interna.controlar_sessao_coordenada('assumir');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Sessão de autenticação expirada ou encerrada.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Sessão expirada aceita';END IF;
 PERFORM set_config('test.session_id',s2::text,true);
 UPDATE auth.users SET banned_until=now()+interval '1 day' WHERE id=t;
 negado:=false;BEGIN PERFORM ew_acesso_interna.controlar_sessao_coordenada('validar');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Sessão de autenticação expirada ou encerrada.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Identidade banida aceita';END IF;
 UPDATE auth.users SET banned_until=NULL WHERE id=t;
 UPDATE public.usuarios_empresas SET nivel_acesso=4 WHERE usuario_id=t AND empresa_id=e;
 negado:=false;BEGIN PERFORM ew_acesso_interna.controlar_sessao_coordenada('assumir');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Usuário sem acesso ativo.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Vínculo divergente aceito';END IF;
 UPDATE public.usuarios_empresas SET nivel_acesso=3 WHERE usuario_id=t AND empresa_id=e;
 PERFORM set_config('test.session_id','00000000-0000-0000-0000-000000000099',true);
 negado:=false;BEGIN PERFORM ew_acesso_interna.controlar_sessao_coordenada('assumir');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Sessão de autenticação expirada ou encerrada.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Sessão de outra identidade aceita';END IF;
 IF has_function_privilege('authenticated','ew_acesso_interna.controlar_sessao_coordenada(text)','EXECUTE') OR has_function_privilege('service_role','ew_acesso_interna.transicao_coordenada(uuid,uuid,uuid,text)','EXECUTE') THEN RAISE EXCEPTION 'Exposição indevida';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: troca de dispositivo, saída antiga, expiração, banimento, vínculo divergente e identidade' resultado;
