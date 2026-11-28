\set ON_ERROR_STOP on
-- Exclusivamente PostgreSQL descartável. Nenhuma conexão ao Supabase.
BEGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE anon NOLOGIN;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE TABLE public.empresas(id uuid PRIMARY KEY);
CREATE TABLE public.usuarios_login(
 usuario_id uuid PRIMARY KEY REFERENCES auth.users(id),
 empresa_id uuid NOT NULL REFERENCES public.empresas(id),
 perfil text NOT NULL,ativo boolean NOT NULL DEFAULT true,
 excluido_em timestamptz,nome text,login text,
 nivel_acesso smallint NOT NULL DEFAULT 8 CHECK(nivel_acesso BETWEEN 1 AND 8)
);
ALTER TABLE public.usuarios_login ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.usuarios_login TO authenticated;
INSERT INTO public.empresas VALUES('00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000002');
INSERT INTO auth.users SELECT ('00000000-0000-0000-0000-0000000000'||lpad(n::text,2,'0'))::uuid FROM generate_series(10,29) n;
CREATE ROLE service_role NOLOGIN;
\ir ../deps195/database/test_support/20261128_proposta_homologacao_cadastro_login.sql
CREATE TABLE public.usuarios_empresas(empresa_id uuid,usuario_id uuid,perfil text NOT NULL,nivel_acesso integer NOT NULL,PRIMARY KEY(empresa_id,usuario_id));
CREATE TABLE public.ew_sessoes_unicas(usuario_id uuid PRIMARY KEY,sessao_auth_id uuid NOT NULL);
CREATE TABLE public.ew_niveis_permissoes(empresa_id uuid,nivel integer,chave text,permitido boolean,PRIMARY KEY(empresa_id,nivel,chave));
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('test.uid',true),'')::uuid$$;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$SELECT jsonb_build_object('session_id',nullif(current_setting('test.session_id',true),''))$$;
CREATE OR REPLACE FUNCTION public.ew_sessao_eh_atual()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select (select auth.uid()) is not null
 and nullif((select auth.jwt())->>'session_id','') is not null
 and exists (
  select 1 from public.ew_sessoes_unicas s where s.usuario_id=(select auth.uid())
    and s.sessao_auth_id=((select auth.jwt())->>'session_id')::uuid
 );
$function$;
CREATE OR REPLACE FUNCTION public.ew_pode(p_empresa_id uuid, p_chave text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT EXISTS(
 SELECT 1 FROM public.usuarios_login ul
 JOIN public.usuarios_empresas ue ON ue.usuario_id=ul.usuario_id AND ue.empresa_id=ul.empresa_id
 JOIN public.ew_niveis_permissoes np ON np.empresa_id=ue.empresa_id
  AND np.nivel=ue.nivel_acesso AND np.chave=p_chave AND np.permitido
 WHERE ul.usuario_id=(SELECT auth.uid()) AND ul.empresa_id=p_empresa_id
  AND ul.ativo AND ul.excluido_em IS NULL AND ue.perfil=ul.perfil
  AND ue.nivel_acesso=ul.nivel_acesso
  AND public.ew_sessao_eh_atual()
 );
$function$;

\ir ../deps195/database/test_support/20261128_proposta_homologacao_edicao_usuario_atomica.sql
INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,login,nome,nivel_acesso) VALUES
('00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000001','administrador','admin teste','Admin Teste',1),
('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000001','tecnico','tecnico teste','Tecnico Teste',3),
('00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000001','gerenciador','gerente teste','Gerente Teste',2),
('00000000-0000-0000-0000-000000000013','00000000-0000-0000-0000-000000000002','consulta','outra empresa','Outra Empresa',8);
INSERT INTO public.usuarios_empresas SELECT empresa_id,usuario_id,perfil,nivel_acesso FROM public.usuarios_login;
INSERT INTO public.ew_sessoes_unicas SELECT usuario_id,'00000000-0000-0000-0000-000000000099'::uuid FROM public.usuarios_login;
INSERT INTO public.ew_niveis_permissoes VALUES
('00000000-0000-0000-0000-000000000001',1,'usuarios.gerenciar',true),
('00000000-0000-0000-0000-000000000001',2,'usuarios.gerenciar',true);
\ir ../deps195/database/test_support/20261128_proposta_homologacao_transicoes_usuario_atomicas.sql
\ir ../deps195/database/test_support/20261128_proposta_homologacao_idempotencia_usuario.sql
ALTER TABLE auth.users ADD COLUMN banned_until timestamptz, ADD COLUMN deleted_at timestamptz;
\ir ../database/test_support/20261128_proposta_homologacao_diario_recuperacao_auth.sql
CREATE FUNCTION public.test_falha_diario() RETURNS trigger LANGUAGE plpgsql AS $f$
BEGIN
 IF current_setting('test.fail_diario',true)='yes' AND NEW.evento='BANCO_APLICADO' THEN RAISE EXCEPTION 'falha sintética diário';END IF;
 RETURN NEW;
END;$f$;
CREATE TRIGGER test_falha_diario BEFORE INSERT ON ew_acesso_interna.recuperacoes_auth_eventos FOR EACH ROW EXECUTE FUNCTION public.test_falha_diario();
SET LOCAL test.uid='00000000-0000-0000-0000-000000000010';
SET LOCAL test.session_id='00000000-0000-0000-0000-000000000099';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';t uuid:='00000000-0000-0000-0000-000000000011';op1 uuid:=gen_random_uuid();op2 uuid:=gen_random_uuid();negado boolean;
BEGIN
 IF ew_acesso_interna.recuperacao_reservar(e,op1,t,'desativar')<>'RESERVADO' THEN RAISE EXCEPTION 'Reserva inicial';END IF;
 IF ew_acesso_interna.recuperacao_reservar(e,op1,t,'desativar')<>'RESERVADO' THEN RAISE EXCEPTION 'Reserva duplicada';END IF;
 negado:=false;BEGIN PERFORM ew_acesso_interna.recuperacao_reservar(e,op2,t,'reativar');EXCEPTION WHEN unique_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Operação conflitante aceita';END IF;
 IF ew_acesso_interna.recuperacao_avancar(e,op1,0,'INICIAR')<>'BANCO_PENDENTE' THEN RAISE EXCEPTION 'Ordem local';END IF;
 negado:=false;BEGIN PERFORM ew_acesso_interna.recuperacao_avancar(e,op1,0,'INICIAR');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Revisão divergente' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Revisão antiga aceita';END IF;
 PERFORM set_config('test.fail_diario','yes',true);
 negado:=false;BEGIN PERFORM ew_acesso_interna.recuperacao_avancar(e,op1,1,'BANCO_APLICADO');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'falha sintética diário' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado OR NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND ativo) OR NOT EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=t) OR NOT EXISTS(SELECT 1 FROM public.ew_sessoes_unicas WHERE usuario_id=t) OR EXISTS(SELECT 1 FROM ew_acesso_interna.operacoes_usuario WHERE operacao_id=op1) OR (SELECT revisao FROM ew_acesso_interna.recuperacoes_auth WHERE operacao_id=op1)<>1 THEN RAISE EXCEPTION 'Falha do diário não reverteu efeito local';END IF;
 PERFORM set_config('test.fail_diario','no',true);
 IF ew_acesso_interna.recuperacao_avancar(e,op1,1,'BANCO_APLICADO')<>'AUTH_PENDENTE' THEN RAISE EXCEPTION 'Retorno local incorreto';END IF;
 IF EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND ativo) OR EXISTS(SELECT 1 FROM public.ew_sessoes_unicas WHERE usuario_id=t) THEN RAISE EXCEPTION 'Efeito local não confirmado';END IF;
 IF ew_acesso_interna.recuperacao_avancar(e,op1,2,'AUTH_INICIADO')<>'AUTH_INCERTO' THEN RAISE EXCEPTION 'Incerteza não registrada';END IF;
 negado:=false;BEGIN PERFORM ew_acesso_interna.recuperacao_avancar(e,op1,3,'AUTH_OBSERVADO');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Estado Auth não confirmado' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado OR (SELECT revisao FROM ew_acesso_interna.recuperacoes_auth WHERE operacao_id=op1)<>3 THEN RAISE EXCEPTION 'Confirmação sem evidência';END IF;
 -- Somente simulação do estado observado; não chama Auth.
 UPDATE auth.users SET banned_until=now()+interval '1 day' WHERE id=t;
 IF ew_acesso_interna.recuperacao_avancar(e,op1,3,'AUTH_OBSERVADO')<>'CONCLUIDO' THEN RAISE EXCEPTION 'Conclusão';END IF;
 IF ew_acesso_interna.recuperacao_reservar(e,op2,t,'reativar')<>'RESERVADO' THEN RAISE EXCEPTION 'Reserva reativação';END IF;
 IF ew_acesso_interna.recuperacao_avancar(e,op2,0,'INICIAR')<>'AUTH_PENDENTE' THEN RAISE EXCEPTION 'Ordem reativação';END IF;
 IF ew_acesso_interna.recuperacao_avancar(e,op2,1,'AUTH_INICIADO')<>'AUTH_INCERTO' THEN RAISE EXCEPTION 'Incerteza reativação';END IF;
 IF EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND ativo) THEN RAISE EXCEPTION 'Reativação prematura';END IF;
 UPDATE auth.users SET banned_until=NULL WHERE id=t;
 IF ew_acesso_interna.recuperacao_avancar(e,op2,2,'AUTH_OBSERVADO')<>'BANCO_PENDENTE' THEN RAISE EXCEPTION 'Auth não observado';END IF;
 IF ew_acesso_interna.recuperacao_avancar(e,op2,3,'BANCO_APLICADO')<>'CONCLUIDO' THEN RAISE EXCEPTION 'Retorno reativação';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND ativo) THEN RAISE EXCEPTION 'Reativação incompleta';END IF;
 IF ew_acesso_interna.recuperacao_reservar(e,op1,t,'desativar')<>'CONCLUIDO' THEN RAISE EXCEPTION 'Resultado histórico ausente';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND ativo) THEN RAISE EXCEPTION 'Repetição tardia alterou usuário';END IF;
 IF (SELECT count(*) FROM ew_acesso_interna.recuperacoes_auth_eventos)<>10 THEN RAISE EXCEPTION 'Histórico incompleto';END IF;
 IF has_table_privilege('authenticated','ew_acesso_interna.recuperacoes_auth_eventos','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('service_role','ew_acesso_interna.recuperacao_avancar(uuid,uuid,integer,text)','EXECUTE') THEN RAISE EXCEPTION 'Exposição indevida';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: diário privado, revisão, exclusividade, Auth observado, ordem e histórico' resultado;
