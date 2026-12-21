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
\ir ../database/test_support/20261128_proposta_homologacao_cadastro_login.sql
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

\ir ../database/test_support/20261128_proposta_homologacao_edicao_usuario_atomica.sql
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
\ir ../database/test_support/20261128_proposta_homologacao_transicoes_usuario_atomicas.sql
CREATE FUNCTION public.test_falha_transicao() RETURNS trigger LANGUAGE plpgsql AS $f$
BEGIN IF current_setting('test.fail',true)='yes' THEN RAISE EXCEPTION 'falha sintética';END IF;RETURN NEW;END;$f$;
CREATE TRIGGER test_falha_transicao BEFORE INSERT ON public.usuarios_empresas FOR EACH ROW EXECUTE FUNCTION public.test_falha_transicao();
CREATE TRIGGER test_falha_cadastro BEFORE UPDATE ON public.usuarios_login FOR EACH ROW EXECUTE FUNCTION public.test_falha_transicao();
SET LOCAL test.uid='00000000-0000-0000-0000-000000000010';
SET LOCAL test.session_id='00000000-0000-0000-0000-000000000099';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';a uuid:='00000000-0000-0000-0000-000000000010';t uuid:='00000000-0000-0000-0000-000000000011';g uuid:='00000000-0000-0000-0000-000000000012';o uuid:='00000000-0000-0000-0000-000000000013';n uuid:='00000000-0000-0000-0000-000000000014';d timestamptz;negado boolean;
BEGIN
 PERFORM set_config('test.fail','yes',true);
 negado:=false;BEGIN PERFORM ew_acesso_interna.transicao_usuario_atomica(e,n,'criar','novo teste','Novo Teste',4);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'falha sintética' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado OR EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=n) OR EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=n) THEN RAISE EXCEPTION 'Criação parcial';END IF;
 PERFORM set_config('test.fail','no',true);
 IF ew_acesso_interna.transicao_usuario_atomica(e,n,'criar','novo teste','Novo Teste',4)<>'APLICADO' OR ew_acesso_interna.transicao_usuario_atomica(e,n,'criar','novo teste','Novo Teste',4)<>'JA_APLICADO' THEN RAISE EXCEPTION 'Criação/repetição';END IF;
 IF (SELECT count(*) FROM public.usuarios_empresas WHERE usuario_id=n)<>1 THEN RAISE EXCEPTION 'Vínculo duplicado';END IF;
 PERFORM set_config('test.fail','yes',true);
 negado:=false;BEGIN PERFORM ew_acesso_interna.transicao_usuario_atomica(e,t,'desativar');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'falha sintética' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado OR NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND ativo) OR NOT EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=t) OR NOT EXISTS(SELECT 1 FROM public.ew_sessoes_unicas WHERE usuario_id=t) THEN RAISE EXCEPTION 'Desativação parcial';END IF;
 PERFORM set_config('test.fail','no',true);
 IF ew_acesso_interna.transicao_usuario_atomica(e,t,'desativar')<>'APLICADO' OR ew_acesso_interna.transicao_usuario_atomica(e,t,'desativar')<>'JA_APLICADO' THEN RAISE EXCEPTION 'Desativação/repetição';END IF;
 IF EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=t) OR EXISTS(SELECT 1 FROM public.ew_sessoes_unicas WHERE usuario_id=t) OR EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND ativo) THEN RAISE EXCEPTION 'Desativação inconsistente';END IF;
 PERFORM set_config('test.fail','yes',true);
 negado:=false;BEGIN PERFORM ew_acesso_interna.transicao_usuario_atomica(e,t,'reativar');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'falha sintética' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado OR EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=t) OR EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND ativo) THEN RAISE EXCEPTION 'Reativação parcial';END IF;
 PERFORM set_config('test.fail','no',true);
 IF ew_acesso_interna.transicao_usuario_atomica(e,t,'reativar')<>'APLICADO' OR ew_acesso_interna.transicao_usuario_atomica(e,t,'reativar')<>'JA_APLICADO' THEN RAISE EXCEPTION 'Reativação/repetição';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_login l JOIN public.usuarios_empresas m USING(empresa_id,usuario_id) WHERE l.usuario_id=t AND l.ativo AND l.perfil=m.perfil AND l.nivel_acesso=m.nivel_acesso) OR EXISTS(SELECT 1 FROM public.ew_sessoes_unicas WHERE usuario_id=t) THEN RAISE EXCEPTION 'Reativação inconsistente';END IF;
 PERFORM set_config('test.fail','yes',true);
 negado:=false;BEGIN PERFORM ew_acesso_interna.transicao_usuario_atomica(e,t,'excluir');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'falha sintética' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado OR NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND ativo AND excluido_em IS NULL) OR NOT EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=t) THEN RAISE EXCEPTION 'Exclusão parcial';END IF;
 PERFORM set_config('test.fail','no',true);
 IF ew_acesso_interna.transicao_usuario_atomica(e,t,'excluir')<>'APLICADO' THEN RAISE EXCEPTION 'Exclusão';END IF;
 SELECT excluido_em INTO d FROM public.usuarios_login WHERE usuario_id=t;
 IF ew_acesso_interna.transicao_usuario_atomica(e,t,'excluir')<>'JA_APLICADO' OR d IS NULL OR NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=t AND NOT ativo AND excluido_em=d AND excluido_por=a) OR NOT EXISTS(SELECT 1 FROM auth.users WHERE id=t) THEN RAISE EXCEPTION 'Histórico perdido';END IF;
 negado:=false;BEGIN PERFORM ew_acesso_interna.transicao_usuario_atomica(e,t,'reativar');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Cadastro excluído ou divergente' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Reativação de excluído';END IF;
 negado:=false;BEGIN PERFORM ew_acesso_interna.transicao_usuario_atomica(e,o,'desativar');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Usuário não disponível nesta empresa' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Acesso cruzado';END IF;
 PERFORM set_config('test.uid',g::text,true);
 negado:=false;BEGIN PERFORM ew_acesso_interna.transicao_usuario_atomica(e,a,'desativar');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Nível protegido' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Gerente desativou ADM';END IF;
 IF has_function_privilege('authenticated','ew_acesso_interna.transicao_usuario_atomica(uuid,uuid,text,text,text,integer)','EXECUTE') OR has_function_privilege('service_role','ew_acesso_interna.transicao_usuario_atomica(uuid,uuid,text,text,text,integer)','EXECUTE') OR (SELECT count(*) FROM public.ew_niveis_permissoes)<>2 THEN RAISE EXCEPTION 'ACL ou flags alteradas';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: transições atômicas, repetição, rollback, sessão, histórico e proteção de acesso' resultado;
