\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE TABLE public.empresas(id uuid PRIMARY KEY);
CREATE TABLE public.usuarios_login(usuario_id uuid PRIMARY KEY,empresa_id uuid,perfil text,ativo boolean,excluido_em timestamptz,nivel_acesso smallint CONSTRAINT usuarios_login_nivel_acesso_check CHECK(nivel_acesso BETWEEN 1 AND 8));
CREATE TABLE public.usuarios_empresas(usuario_id uuid,empresa_id uuid,perfil text,nivel_acesso smallint CONSTRAINT usuarios_empresas_nivel_acesso_check CHECK(nivel_acesso BETWEEN 1 AND 8),PRIMARY KEY(empresa_id,usuario_id));
CREATE TABLE public.ew_niveis_acesso(empresa_id uuid REFERENCES public.empresas(id),nivel smallint CONSTRAINT ew_niveis_acesso_nivel_check CHECK(nivel BETWEEN 1 AND 8),nome text NOT NULL CHECK(length(btrim(nome)) BETWEEN 2 AND 80),PRIMARY KEY(empresa_id,nivel));
CREATE TABLE public.ew_permissoes_catalogo(chave text PRIMARY KEY,grupo text,descricao text,ordem smallint);
CREATE TABLE public.ew_niveis_permissoes(empresa_id uuid,nivel smallint,chave text REFERENCES public.ew_permissoes_catalogo(chave),permitido boolean NOT NULL DEFAULT false,PRIMARY KEY(empresa_id,nivel,chave),FOREIGN KEY(empresa_id,nivel) REFERENCES public.ew_niveis_acesso(empresa_id,nivel));
CREATE TABLE public.ew_niveis_auditoria(id uuid DEFAULT gen_random_uuid() PRIMARY KEY,empresa_id uuid,nivel smallint,usuario_id uuid,antes jsonb,depois jsonb);
CREATE FUNCTION public.ew_sessao_eh_atual() RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT auth.uid() IS NOT NULL $$;
CREATE FUNCTION public.ew_pode(e uuid,k text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$ SELECT EXISTS(SELECT 1 FROM public.usuarios_login l JOIN public.usuarios_empresas u USING(usuario_id,empresa_id) JOIN public.ew_niveis_permissoes p ON p.empresa_id=e AND p.nivel=l.nivel_acesso AND p.chave=k AND p.permitido WHERE l.usuario_id=auth.uid() AND l.empresa_id=e AND l.ativo AND l.excluido_em IS NULL AND l.nivel_acesso=u.nivel_acesso AND l.perfil=u.perfil) $$;
CREATE FUNCTION public.ew_exigir_permissao(k text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF NOT EXISTS(SELECT 1 FROM public.usuarios_login l WHERE l.usuario_id=auth.uid() AND public.ew_pode(l.empresa_id,k)) THEN RAISE EXCEPTION 'PERMISSAO_NEGADA' USING ERRCODE='42501';END IF;END $$;
INSERT INTO empresas VALUES ('00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000002');
INSERT INTO ew_niveis_acesso SELECT id,n,'Original '||n FROM empresas CROSS JOIN generate_series(1,8) n;
INSERT INTO ew_permissoes_catalogo VALUES ('niveis.gerenciar','Admin','Gerenciar níveis',1),('usuarios.gerenciar','Admin','Gerenciar usuários',2),('rh.consultar','RH','Consultar RH',3);
INSERT INTO ew_niveis_permissoes SELECT e.empresa_id,e.nivel,c.chave,(e.nivel=1 OR (e.nivel=8 AND c.chave='rh.consultar')) FROM ew_niveis_acesso e CROSS JOIN ew_permissoes_catalogo c;
CREATE TEMP TABLE antes AS SELECT * FROM ew_niveis_permissoes;
INSERT INTO usuarios_login VALUES ('00000000-0000-0000-0000-000000000099','00000000-0000-0000-0000-000000000001','administrador',true,NULL,1),('00000000-0000-0000-0000-000000000098','00000000-0000-0000-0000-000000000001','consulta',true,NULL,8);
INSERT INTO usuarios_empresas SELECT usuario_id,empresa_id,perfil,nivel_acesso FROM usuarios_login;
\ir ../database/proposals/20261128_dez_niveis_nomes_candidato.sql
DO $$ BEGIN
 IF (SELECT count(*) FROM ew_niveis_acesso)<>20 OR EXISTS(SELECT 1 FROM ew_niveis_permissoes WHERE nivel IN (9,10) AND permitido) OR EXISTS(SELECT * FROM antes EXCEPT SELECT * FROM ew_niveis_permissoes) THEN RAISE EXCEPTION 'níveis ou flags divergentes';END IF;
END $$;
SELECT set_config('test.uid','00000000-0000-0000-0000-000000000099',false);
SET ROLE authenticated;
DO $$ DECLARE e uuid:='00000000-0000-0000-0000-000000000001';b uuid:='00000000-0000-0000-0000-000000000002'; denied boolean:=false;j jsonb;
BEGIN
 j:=public.ew_listar_niveis(e);IF jsonb_array_length(j->'niveis')<>10 THEN RAISE EXCEPTION 'matriz incompleta';END IF;
 IF (public.ew_renomear_nivel(e,1::smallint,'Diretoria')->>'nome')<>'Diretoria' THEN RAISE EXCEPTION 'nome ADM';END IF;
 PERFORM public.ew_renomear_nivel(e,8::smallint,'Recursos Humanos');
 PERFORM public.ew_renomear_nivel(e,8::smallint,'Recursos Humanos');
 BEGIN PERFORM public.ew_renomear_nivel(b,8::smallint,'Invasão');EXCEPTION WHEN insufficient_privilege THEN denied:=true;END;IF NOT denied THEN RAISE EXCEPTION 'empresa cruzada';END IF;
 PERFORM public.ew_salvar_nivel(e,9::smallint,ARRAY['rh.consultar']);
 PERFORM public.ew_salvar_nivel(e,9::smallint,ARRAY[]::text[]);
END $$;
RESET ROLE;
SELECT set_config('test.uid','00000000-0000-0000-0000-000000000098',false);
SET ROLE authenticated;
DO $$ DECLARE denied boolean:=false;BEGIN
 BEGIN PERFORM public.ew_renomear_nivel('00000000-0000-0000-0000-000000000001',8::smallint,'Invasão');EXCEPTION WHEN insufficient_privilege THEN denied:=true;END;IF NOT denied THEN RAISE EXCEPTION 'RH renomeou sem permissão';END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM ew_niveis_nomes_auditoria)<>2 OR EXISTS(SELECT * FROM antes EXCEPT SELECT * FROM ew_niveis_permissoes) OR EXISTS(SELECT 1 FROM ew_niveis_permissoes WHERE nivel IN(9,10) AND permitido) THEN RAISE EXCEPTION 'histórico ou flags divergentes';END IF;
 IF has_function_privilege('anon','public.ew_renomear_nivel(uuid,smallint,text)','EXECUTE') OR has_table_privilege('authenticated','public.ew_niveis_nomes_auditoria','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'ACL indevida';END IF;
END $$;
UPDATE usuarios_login SET nivel_acesso=10 WHERE usuario_id='00000000-0000-0000-0000-000000000098';
UPDATE usuarios_empresas SET nivel_acesso=10 WHERE usuario_id='00000000-0000-0000-0000-000000000098';
SET ROLE authenticated;
DO $$ BEGIN IF public.ew_pode('00000000-0000-0000-0000-000000000001','rh.consultar') THEN RAISE EXCEPTION 'reserva concedeu acesso';END IF;END $$;
RESET ROLE;
\echo PASS: dez níveis, nomes auditados, flags originais preservadas, reserva sem acesso, isolamento
