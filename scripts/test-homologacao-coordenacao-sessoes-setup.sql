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
CREATE TABLE auth.sessions(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES auth.users(id),not_after timestamptz);
ALTER TABLE public.ew_sessoes_unicas ADD COLUMN assumida_em timestamptz NOT NULL DEFAULT now(),ADD COLUMN ultima_verificacao_em timestamptz NOT NULL DEFAULT now();
INSERT INTO auth.sessions VALUES
('00000000-0000-0000-0000-000000000099','00000000-0000-0000-0000-000000000010',NULL),
('00000000-0000-0000-0000-000000000098','00000000-0000-0000-0000-000000000011',NULL),
('00000000-0000-0000-0000-000000000097','00000000-0000-0000-0000-000000000011',now()-interval '1 day'),
('00000000-0000-0000-0000-000000000096','00000000-0000-0000-0000-000000000011',NULL);
UPDATE public.ew_sessoes_unicas SET sessao_auth_id='00000000-0000-0000-0000-000000000098' WHERE usuario_id='00000000-0000-0000-0000-000000000011';
\ir ../database/test_support/20261128_proposta_homologacao_coordenacao_sessoes.sql
COMMIT;
