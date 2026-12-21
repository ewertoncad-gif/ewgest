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
CREATE FUNCTION public.test_falha_vinculo() RETURNS trigger LANGUAGE plpgsql AS $f$BEGIN IF NEW.nivel_acesso=5 THEN RAISE EXCEPTION 'falha sintética vínculo';END IF;RETURN NEW;END;$f$;
CREATE TRIGGER test_falha_vinculo BEFORE UPDATE ON public.usuarios_empresas FOR EACH ROW EXECUTE FUNCTION public.test_falha_vinculo();
SET LOCAL test.uid='00000000-0000-0000-0000-000000000010';
SET LOCAL test.session_id='00000000-0000-0000-0000-000000000099';
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';a uuid:='00000000-0000-0000-0000-000000000010';t uuid:='00000000-0000-0000-0000-000000000011';g uuid:='00000000-0000-0000-0000-000000000012';o uuid:='00000000-0000-0000-0000-000000000013';negado boolean;hist timestamptz;
BEGIN
 SELECT criado_em INTO hist FROM public.usuarios_login WHERE usuario_id=t;
 PERFORM ew_acesso_interna.editar_usuario_atomico(e,t,'novo tecnico','Novo Tecnico',4);
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_login l JOIN public.usuarios_empresas m USING(empresa_id,usuario_id) WHERE l.usuario_id=t AND l.nivel_acesso=4 AND m.nivel_acesso=4 AND l.perfil=m.perfil AND l.login='novo tecnico' AND l.criado_em=hist) THEN RAISE EXCEPTION 'Edição não alinhada';END IF;
 negado:=false;BEGIN PERFORM ew_acesso_interna.editar_usuario_atomico(e,t,'falha teste','Falha Teste',5);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'falha sintética vínculo' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado OR NOT EXISTS(SELECT 1 FROM public.usuarios_login l JOIN public.usuarios_empresas m USING(empresa_id,usuario_id) WHERE l.usuario_id=t AND l.nivel_acesso=4 AND m.nivel_acesso=4 AND l.login='novo tecnico') THEN RAISE EXCEPTION 'Rollback não preservou cadastro e vínculo';END IF;
 negado:=false;BEGIN PERFORM ew_acesso_interna.editar_usuario_atomico(e,t,'ADMIN TESTE','Novo Tecnico',4);EXCEPTION WHEN unique_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Duplicidade não bloqueada';END IF;
 negado:=false;BEGIN PERFORM ew_acesso_interna.editar_usuario_atomico(e,o,'outra empresa','Outra Empresa',8);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Usuário não disponível nesta empresa' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Acesso cruzado';END IF;
 PERFORM set_config('test.uid',g::text,true);
 negado:=false;BEGIN PERFORM ew_acesso_interna.editar_usuario_atomico(e,a,'admin teste','Admin Teste',1);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Nível protegido' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Gerente alterou ADM';END IF;
 PERFORM set_config('test.session_id','00000000-0000-0000-0000-000000000098',true);
 negado:=false;BEGIN PERFORM ew_acesso_interna.editar_usuario_atomico(e,t,'novo tecnico','Novo Tecnico',4);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Administração de usuários não autorizada' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Sessão inválida permitida';END IF;
 IF has_schema_privilege('authenticated','ew_acesso_interna','USAGE') OR has_function_privilege('authenticated','ew_acesso_interna.editar_usuario_atomico(uuid,uuid,text,text,integer)','EXECUTE') OR has_function_privilege('anon','ew_acesso_interna.editar_usuario_atomico(uuid,uuid,text,text,integer)','EXECUTE') OR has_function_privilege('service_role','ew_acesso_interna.editar_usuario_atomico(uuid,uuid,text,text,integer)','EXECUTE') THEN RAISE EXCEPTION 'Função privada exposta';END IF;
 IF (SELECT count(*) FROM public.ew_niveis_permissoes)<>2 THEN RAISE EXCEPTION 'Flags alteradas';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: edição atômica, rollback de falha de vínculo, duplicidade, empresa, nível, sessão e ACL privada' resultado;
