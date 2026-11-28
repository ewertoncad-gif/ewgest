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
-- Demonstra que o guard recusa uma base preenchida sem apagar ou inventar datas.
SAVEPOINT antes_legado;
INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,login,nome) VALUES('00000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000001','consulta','legado','Legado');
SAVEPOINT preenchido;
\set ON_ERROR_STOP off
\ir ../database/test_support/20261128_proposta_homologacao_cadastro_login.sql
\set erro_guard :ERROR
ROLLBACK TO SAVEPOINT preenchido;
\set ON_ERROR_STOP on
\if :erro_guard
\else
 \echo 'ERRO: guard permitiu cadastro preenchido'
 SELECT 1/0;
\endif
DO $preservado$
BEGIN
 IF (SELECT count(*) FROM public.usuarios_login WHERE login='legado' AND nome='Legado' AND nivel_acesso=8)<>1 THEN RAISE EXCEPTION 'Cadastro legado não preservado';END IF;
 IF EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='usuarios_login' AND column_name IN ('login_chave','excluido_por','criado_em','atualizado_em')) THEN RAISE EXCEPTION 'Alteração parcial em cadastro preenchido';END IF;
END;$preservado$;
ROLLBACK TO SAVEPOINT antes_legado;
\ir ../database/test_support/20261128_proposta_homologacao_cadastro_login.sql
DO $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001';e2 uuid:='00000000-0000-0000-0000-000000000002';u uuid:='00000000-0000-0000-0000-000000000010';v uuid:='00000000-0000-0000-0000-000000000011';a uuid:='00000000-0000-0000-0000-000000000012';l text;nm text;pr text;negado boolean; n int;
BEGIN
 INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,login,nome,nivel_acesso) VALUES(u,e,'administrador','Teste  Login','Pessoa Teste',1);
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=u AND login_chave='teste login' AND criado_em IS NOT NULL AND atualizado_em IS NOT NULL AND nivel_acesso=1) THEN RAISE EXCEPTION 'Normalização ou valores padrão inválidos';END IF;
 FOREACH l IN ARRAY ARRAY['teste login','TESTE   LOGIN'] LOOP
  negado:=false;BEGIN INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,login,nome) VALUES(v,e2,'consulta',l,'Pessoa Dois');EXCEPTION WHEN unique_violation THEN negado:=true;END;
  IF NOT negado THEN RAISE EXCEPTION 'Login duplicado permitido';END IF;
 END LOOP;
 FOREACH l IN ARRAY ARRAY[NULL::text,'ab',' login','login ',E'login\tcontrol',repeat('a',101)] LOOP
  negado:=false;BEGIN INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,login,nome) VALUES(v,e,'consulta',l,'Pessoa Dois');EXCEPTION WHEN check_violation OR not_null_violation THEN negado:=true;END;
  IF NOT negado THEN RAISE EXCEPTION 'Login inválido permitido';END IF;
 END LOOP;
 FOREACH nm IN ARRAY ARRAY[NULL::text,'A',repeat('a',101)] LOOP
  negado:=false;BEGIN INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,login,nome) VALUES(v,e,'consulta','distinto',nm);EXCEPTION WHEN check_violation OR not_null_violation THEN negado:=true;END;
  IF NOT negado THEN RAISE EXCEPTION 'Nome inválido permitido';END IF;
 END LOOP;
 negado:=false;BEGIN INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,login,nome) VALUES(v,e,'perfil_invalido','distinto','Pessoa Dois');EXCEPTION WHEN check_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Perfil inválido permitido';END IF;
 negado:=false;BEGIN INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,login,nome) VALUES(u,e2,'consulta','distinto','Pessoa Dois');EXCEPTION WHEN unique_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Usuário duplicado permitido';END IF;
 INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,login,nome) VALUES(v,e2,'consulta','distinto','Pessoa Dois');
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=v AND nivel_acesso=8) THEN RAISE EXCEPTION 'Nível padrão alterado';END IF;
 -- Colisão por edição deve preservar o cadastro existente e seus metadados.
 negado:=false;BEGIN UPDATE public.usuarios_login SET login='TESTE   LOGIN' WHERE usuario_id=v;EXCEPTION WHEN unique_violation THEN negado:=true;END;
 IF NOT negado OR NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=v AND login='distinto' AND login_chave='distinto' AND nivel_acesso=8) THEN RAISE EXCEPTION 'Edição duplicada alterou cadastro';END IF;
 UPDATE public.usuarios_login SET login='Outro  Login',atualizado_em=criado_em+interval '1 second' WHERE usuario_id=v;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=v AND login_chave='outro login' AND atualizado_em=criado_em+interval '1 second' AND nivel_acesso=8) THEN RAISE EXCEPTION 'Edição perdeu normalização ou histórico';END IF;
 UPDATE public.usuarios_login SET login='distinto',atualizado_em=criado_em+interval '2 seconds' WHERE usuario_id=v;

 negado:=false;BEGIN UPDATE public.usuarios_login SET excluido_por=gen_random_uuid() WHERE usuario_id=v;EXCEPTION WHEN foreign_key_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Autoria inexistente permitida';END IF;
 UPDATE public.usuarios_login SET ativo=false,excluido_em=now(),excluido_por=a WHERE usuario_id=v;
 negado:=false;BEGIN DELETE FROM auth.users WHERE id=v;EXCEPTION WHEN foreign_key_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Exclusão física de usuário vinculado permitida';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=v AND empresa_id=e2 AND NOT ativo AND excluido_em IS NOT NULL AND excluido_por=a AND login_chave='distinto' AND nivel_acesso=8) THEN RAISE EXCEPTION 'Histórico da exclusão lógica não preservado';END IF;
 negado:=false;BEGIN INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,login,nome) VALUES(a,e,'consulta','DISTINTO','Pessoa Tres');EXCEPTION WHEN unique_violation THEN negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Login de cadastro excluído reutilizado';END IF;
 IF NOT has_table_privilege('authenticated','public.usuarios_login','SELECT') OR has_table_privilege('authenticated','public.usuarios_login','INSERT,UPDATE,DELETE,TRUNCATE') OR has_table_privilege('anon','public.usuarios_login','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') THEN RAISE EXCEPTION 'ACL alterada';END IF;
 IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.usuarios_login'::regclass) THEN RAISE EXCEPTION 'RLS alterada';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: cadastro, normalização, duplicidade, autoria, exclusão lógica, níveis e ACL/RLS' resultado;
