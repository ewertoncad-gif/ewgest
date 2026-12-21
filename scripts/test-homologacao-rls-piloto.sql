-- Fixture exclusiva de PostgreSQL descartável. Não aplicar ao Supabase.
\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE anon NOLOGIN;
CREATE SCHEMA auth;
CREATE TABLE public.usuarios_empresas(empresa_id uuid,usuario_id uuid,perfil text,nivel_acesso integer,PRIMARY KEY(empresa_id,usuario_id));
CREATE TABLE public.usuarios_login(empresa_id uuid,usuario_id uuid,perfil text,nivel_acesso integer,ativo boolean NOT NULL,excluido_em timestamptz,PRIMARY KEY(empresa_id,usuario_id));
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
REVOKE ALL ON FUNCTION public.ew_pode(uuid,text),public.ew_sessao_eh_atual() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ew_pode(uuid,text),public.ew_sessao_eh_atual() TO authenticated;
GRANT USAGE ON SCHEMA auth TO authenticated;
GRANT SELECT ON public.usuarios_empresas TO authenticated;
INSERT INTO public.ew_niveis_permissoes SELECT '00000000-0000-0000-0000-000000000001'::uuid,n,k,true FROM (VALUES
 ('obras.consultar',ARRAY[1,2,3,4,5,6,7]),('obras.importar',ARRAY[1,2,3]),('obras.estornar',ARRAY[1,2]),
 ('estoque.consultar',ARRAY[1,2,3,4,6,7]),('estoque.baixar',ARRAY[1,2,4]),('estoque.receber',ARRAY[1,2,4]),
 ('estoque.transferir_obras',ARRAY[1,2,4]),('estoque.transferir_galpoes',ARRAY[1,2,4]),('estoque.estornar',ARRAY[1,2]),
 ('relatorios.operacionais',ARRAY[1,2,3,4,5,6,7]),('financeiro.consultar',ARRAY[1,2,5,6]),
 ('relatorios.financeiros',ARRAY[1,2,5,6]),('financeiro.despesas',ARRAY[1,2,5]),('financeiro.faturar',ARRAY[1,2,5])
) f(k,ns) CROSS JOIN LATERAL unnest(ns) n;
INSERT INTO public.usuarios_empresas SELECT '00000000-0000-0000-0000-000000000001'::uuid,('00000000-0000-0000-0000-00000000000'||n)::uuid,CASE n WHEN 1 THEN 'administrador' WHEN 2 THEN 'gerenciador' WHEN 3 THEN 'supervisor' ELSE 'consulta' END,n FROM generate_series(1,8) n;
INSERT INTO public.usuarios_login SELECT empresa_id,usuario_id,perfil,nivel_acesso,true,NULL FROM public.usuarios_empresas;
INSERT INTO public.ew_sessoes_unicas SELECT usuario_id,'00000000-0000-0000-0000-000000000099'::uuid FROM public.usuarios_empresas;
CREATE TABLE public.esquadrias(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,usuario_id uuid,valor integer NOT NULL DEFAULT 1);
ALTER TABLE public.esquadrias ENABLE ROW LEVEL SECURITY;
INSERT INTO public.esquadrias(id,empresa_id) VALUES('00000000-0000-0000-0000-000000000101','00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000102','00000000-0000-0000-0000-000000000002');
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,usuario_id uuid,valor integer NOT NULL DEFAULT 1);
ALTER TABLE public.ew_estoque_obras_movimentos ENABLE ROW LEVEL SECURITY;
INSERT INTO public.ew_estoque_obras_movimentos(id,empresa_id) VALUES('00000000-0000-0000-0000-000000000101','00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000102','00000000-0000-0000-0000-000000000002');
CREATE TABLE public.ew_obra_despesas(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,usuario_id uuid,valor integer NOT NULL DEFAULT 1);
ALTER TABLE public.ew_obra_despesas ENABLE ROW LEVEL SECURITY;
INSERT INTO public.ew_obra_despesas(id,empresa_id) VALUES('00000000-0000-0000-0000-000000000101','00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000102','00000000-0000-0000-0000-000000000002');
CREATE TABLE public.ew_obra_faturamentos(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,usuario_id uuid,valor integer NOT NULL DEFAULT 1);
ALTER TABLE public.ew_obra_faturamentos ENABLE ROW LEVEL SECURITY;
INSERT INTO public.ew_obra_faturamentos(id,empresa_id) VALUES('00000000-0000-0000-0000-000000000101','00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000102','00000000-0000-0000-0000-000000000002');
CREATE TABLE public.ew_obra_faturamentos_itens(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,usuario_id uuid,valor integer NOT NULL DEFAULT 1);
ALTER TABLE public.ew_obra_faturamentos_itens ENABLE ROW LEVEL SECURITY;
INSERT INTO public.ew_obra_faturamentos_itens(id,empresa_id) VALUES('00000000-0000-0000-0000-000000000101','00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000102','00000000-0000-0000-0000-000000000002');
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,usuario_id uuid,valor integer NOT NULL DEFAULT 1);
ALTER TABLE public.obras ENABLE ROW LEVEL SECURITY;
INSERT INTO public.obras(id,empresa_id) VALUES('00000000-0000-0000-0000-000000000101','00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000102','00000000-0000-0000-0000-000000000002');
-- Políticas vigentes extraídas do catálogo; grants abaixo são deliberadamente mínimos
-- e NÃO representam uma migração ou a matriz ACL real.
CREATE POLICY "Cadastrar esquadrias" ON public."esquadrias" AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK ((EXISTS ( SELECT 1
   FROM usuarios_empresas ue
  WHERE ((ue.empresa_id = esquadrias.empresa_id) AND (ue.usuario_id = ( SELECT auth.uid() AS uid)) AND (ue.perfil = ANY (ARRAY['administrador'::text, 'gerenciador'::text, 'supervisor'::text]))))));
CREATE POLICY "Consultar esquadrias da empresa" ON public."esquadrias" AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM usuarios_empresas ue
  WHERE ((ue.empresa_id = esquadrias.empresa_id) AND (ue.usuario_id = ( SELECT auth.uid() AS uid))))));
CREATE POLICY "Editar esquadrias" ON public."esquadrias" AS PERMISSIVE FOR UPDATE TO authenticated USING ((EXISTS ( SELECT 1
   FROM usuarios_empresas ue
  WHERE ((ue.empresa_id = esquadrias.empresa_id) AND (ue.usuario_id = ( SELECT auth.uid() AS uid)) AND (ue.perfil = ANY (ARRAY['administrador'::text, 'gerenciador'::text, 'supervisor'::text])))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM usuarios_empresas ue
  WHERE ((ue.empresa_id = esquadrias.empresa_id) AND (ue.usuario_id = ( SELECT auth.uid() AS uid)) AND (ue.perfil = ANY (ARRAY['administrador'::text, 'gerenciador'::text, 'supervisor'::text]))))));
CREATE POLICY "ew_nivel_insert_restrito" ON public."esquadrias" AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK (ew_pode(empresa_id, 'obras.importar'::text));
CREATE POLICY "ew_nivel_select_restrito" ON public."esquadrias" AS RESTRICTIVE FOR SELECT TO authenticated USING (ew_pode(empresa_id, 'obras.consultar'::text));
CREATE POLICY "ew_nivel_update_restrito" ON public."esquadrias" AS RESTRICTIVE FOR UPDATE TO authenticated USING (ew_pode(empresa_id, 'obras.importar'::text)) WITH CHECK (ew_pode(empresa_id, 'obras.importar'::text));
CREATE POLICY "Registrar movimentos de estoque por ADM ou supervisor" ON public."ew_estoque_obras_movimentos" AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (((usuario_id = ( SELECT auth.uid() AS uid)) AND (EXISTS ( SELECT 1
   FROM usuarios_empresas ue
  WHERE ((ue.empresa_id = ew_estoque_obras_movimentos.empresa_id) AND (ue.usuario_id = ( SELECT auth.uid() AS uid)) AND (ue.perfil = ANY (ARRAY['administrador'::text, 'gerenciador'::text, 'supervisor'::text])))))));
CREATE POLICY "Visualizar movimentos do estoque por empresa" ON public."ew_estoque_obras_movimentos" AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM usuarios_empresas ue
  WHERE ((ue.empresa_id = ew_estoque_obras_movimentos.empresa_id) AND (ue.usuario_id = ( SELECT auth.uid() AS uid))))));
CREATE POLICY "ew_nivel_insert_restrito" ON public."ew_estoque_obras_movimentos" AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK ((ew_pode(empresa_id, 'estoque.baixar'::text) OR ew_pode(empresa_id, 'estoque.receber'::text) OR ew_pode(empresa_id, 'estoque.transferir_obras'::text) OR ew_pode(empresa_id, 'estoque.transferir_galpoes'::text) OR ew_pode(empresa_id, 'estoque.estornar'::text)));
CREATE POLICY "ew_nivel_select_restrito" ON public."ew_estoque_obras_movimentos" AS RESTRICTIVE FOR SELECT TO authenticated USING ((ew_pode(empresa_id, 'estoque.consultar'::text) OR ew_pode(empresa_id, 'relatorios.operacionais'::text)));
CREATE POLICY "ew_flags_insert" ON public."ew_obra_despesas" AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (ew_pode(empresa_id, 'financeiro.despesas'::text));
CREATE POLICY "ew_flags_read" ON public."ew_obra_despesas" AS PERMISSIVE FOR SELECT TO authenticated USING ((ew_pode(empresa_id, 'financeiro.consultar'::text) OR ew_pode(empresa_id, 'relatorios.financeiros'::text)));
CREATE POLICY "ew_flags_update" ON public."ew_obra_despesas" AS PERMISSIVE FOR UPDATE TO authenticated USING (ew_pode(empresa_id, 'financeiro.despesas'::text)) WITH CHECK (ew_pode(empresa_id, 'financeiro.despesas'::text));
CREATE POLICY "ew_flags_insert" ON public."ew_obra_faturamentos" AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (ew_pode(empresa_id, 'financeiro.faturar'::text));
CREATE POLICY "ew_flags_read" ON public."ew_obra_faturamentos" AS PERMISSIVE FOR SELECT TO authenticated USING ((ew_pode(empresa_id, 'financeiro.consultar'::text) OR ew_pode(empresa_id, 'relatorios.financeiros'::text)));
CREATE POLICY "ew_flags_update" ON public."ew_obra_faturamentos" AS PERMISSIVE FOR UPDATE TO authenticated USING (ew_pode(empresa_id, 'financeiro.faturar'::text)) WITH CHECK (ew_pode(empresa_id, 'financeiro.faturar'::text));
CREATE POLICY "ew_flags_insert" ON public."ew_obra_faturamentos_itens" AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (ew_pode(empresa_id, 'financeiro.faturar'::text));
CREATE POLICY "ew_flags_read" ON public."ew_obra_faturamentos_itens" AS PERMISSIVE FOR SELECT TO authenticated USING ((ew_pode(empresa_id, 'financeiro.consultar'::text) OR ew_pode(empresa_id, 'relatorios.financeiros'::text)));
CREATE POLICY "Cadastrar obras" ON public."obras" AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK ((EXISTS ( SELECT 1
   FROM usuarios_empresas ue
  WHERE ((ue.empresa_id = obras.empresa_id) AND (ue.usuario_id = ( SELECT auth.uid() AS uid)) AND (ue.perfil = ANY (ARRAY['administrador'::text, 'gerenciador'::text, 'supervisor'::text]))))));
CREATE POLICY "Consultar obras da empresa" ON public."obras" AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM usuarios_empresas ue
  WHERE ((ue.empresa_id = obras.empresa_id) AND (ue.usuario_id = ( SELECT auth.uid() AS uid))))));
CREATE POLICY "Editar obras" ON public."obras" AS PERMISSIVE FOR UPDATE TO authenticated USING ((EXISTS ( SELECT 1
   FROM usuarios_empresas ue
  WHERE ((ue.empresa_id = obras.empresa_id) AND (ue.usuario_id = ( SELECT auth.uid() AS uid)) AND (ue.perfil = ANY (ARRAY['administrador'::text, 'gerenciador'::text, 'supervisor'::text])))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM usuarios_empresas ue
  WHERE ((ue.empresa_id = obras.empresa_id) AND (ue.usuario_id = ( SELECT auth.uid() AS uid)) AND (ue.perfil = ANY (ARRAY['administrador'::text, 'gerenciador'::text, 'supervisor'::text]))))));
CREATE POLICY "ew_nivel_insert_restrito" ON public."obras" AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK (ew_pode(empresa_id, 'obras.importar'::text));
CREATE POLICY "ew_nivel_select_restrito" ON public."obras" AS RESTRICTIVE FOR SELECT TO authenticated USING (ew_pode(empresa_id, 'obras.consultar'::text));
CREATE POLICY "ew_nivel_update_restrito" ON public."obras" AS RESTRICTIVE FOR UPDATE TO authenticated USING ((ew_pode(empresa_id, 'obras.importar'::text) OR ew_pode(empresa_id, 'obras.estornar'::text))) WITH CHECK ((ew_pode(empresa_id, 'obras.importar'::text) OR ew_pode(empresa_id, 'obras.estornar'::text)));
GRANT SELECT ON public.esquadrias,public.ew_estoque_obras_movimentos,public.ew_obra_despesas,public.ew_obra_faturamentos,public.ew_obra_faturamentos_itens,public.obras TO authenticated;
GRANT INSERT,UPDATE ON public.obras,public.esquadrias,public.ew_obra_despesas TO authenticated;
SET LOCAL ROLE authenticated;
SET LOCAL test.session_id='00000000-0000-0000-0000-000000000099';
DO $test$
DECLARE n int;t text;esperado boolean;qtd bigint;permitido boolean;e uuid:='00000000-0000-0000-0000-000000000001';outra uuid:='00000000-0000-0000-0000-000000000002';id1 uuid:='00000000-0000-0000-0000-000000000101';
BEGIN
 FOR n IN 1..8 LOOP
  PERFORM set_config('test.uid','00000000-0000-0000-0000-00000000000'||n,true);
  FOREACH t IN ARRAY ARRAY['obras','esquadrias','ew_estoque_obras_movimentos','ew_obra_despesas','ew_obra_faturamentos','ew_obra_faturamentos_itens'] LOOP
   esperado:=CASE WHEN t IN ('obras','esquadrias','ew_estoque_obras_movimentos') THEN n IN (1,2,3,4,5,6,7) ELSE n IN (1,2,5,6) END;
   EXECUTE format('SELECT count(*) FROM public.%I WHERE id=$1',t) INTO qtd USING id1;
   IF qtd<>(CASE WHEN esperado THEN 1 ELSE 0 END) THEN RAISE EXCEPTION 'Consulta nível %, tabela %',n,t;END IF;
   EXECUTE format('SELECT count(*) FROM public.%I WHERE empresa_id=$1',t) INTO qtd USING outra;
   IF qtd<>0 THEN RAISE EXCEPTION 'Isolamento nível %, tabela %',n,t;END IF;
   esperado:=CASE WHEN t IN ('obras','esquadrias') THEN n IN (1,2,3) WHEN t='ew_obra_despesas' THEN n IN (1,2,5) ELSE false END;
   permitido:=true;
   BEGIN EXECUTE format('INSERT INTO public.%I(id,empresa_id,usuario_id) VALUES($1,$2,$3)',t) USING gen_random_uuid(),e,auth.uid();
   EXCEPTION WHEN insufficient_privilege THEN permitido:=false;END;
   IF permitido IS DISTINCT FROM esperado THEN RAISE EXCEPTION 'Inserção nível %, tabela %',n,t;END IF;
   permitido:=true;
   BEGIN EXECUTE format('UPDATE public.%I SET valor=valor+1 WHERE id=$1',t) USING id1;GET DIAGNOSTICS qtd=ROW_COUNT;permitido:=qtd=1;
   EXCEPTION WHEN insufficient_privilege THEN permitido:=false;END;
   IF permitido IS DISTINCT FROM esperado THEN RAISE EXCEPTION 'Atualização nível %, tabela %',n,t;END IF;
   permitido:=true;
   BEGIN EXECUTE format('INSERT INTO public.%I(id,empresa_id,usuario_id) VALUES($1,$2,$3)',t) USING gen_random_uuid(),outra,auth.uid();
   EXCEPTION WHEN insufficient_privilege THEN permitido:=false;END;
   IF permitido THEN RAISE EXCEPTION 'Inserção cruzada nível %, tabela %',n,t;END IF;
   permitido:=true;
   BEGIN EXECUTE format('UPDATE public.%I SET empresa_id=$1 WHERE id=$2',t) USING outra,id1;GET DIAGNOSTICS qtd=ROW_COUNT;permitido:=qtd>0;
   EXCEPTION WHEN insufficient_privilege THEN permitido:=false;END;
   IF permitido THEN RAISE EXCEPTION 'Reatribuição de empresa nível %, tabela %',n,t;END IF;
   permitido:=true;
   BEGIN EXECUTE format('DELETE FROM public.%I WHERE id=$1',t) USING id1;GET DIAGNOSTICS qtd=ROW_COUNT;permitido:=qtd>0;
   EXCEPTION WHEN insufficient_privilege THEN permitido:=false;END;
   IF permitido THEN RAISE EXCEPTION 'Exclusão direta nível %, tabela %',n,t;END IF;

  END LOOP;
 END LOOP;
 PERFORM set_config('test.uid','00000000-0000-0000-0000-000000000001',true);
 PERFORM set_config('test.session_id','00000000-0000-0000-0000-000000000098',true);
 FOREACH t IN ARRAY ARRAY['obras','esquadrias','ew_estoque_obras_movimentos','ew_obra_despesas','ew_obra_faturamentos','ew_obra_faturamentos_itens'] LOOP
  EXECUTE format('SELECT count(*) FROM public.%I',t) INTO qtd;
  IF qtd<>0 THEN RAISE EXCEPTION 'Sessão inválida, tabela %',t;END IF;
 END LOOP;
END;$test$;
RESET ROLE;
-- Sessão correta, mas login inativo ou divergente: os helpers reais devem negar.
SET LOCAL test.session_id='00000000-0000-0000-0000-000000000099';
UPDATE public.usuarios_login SET ativo=false WHERE usuario_id='00000000-0000-0000-0000-000000000001';
SET LOCAL ROLE authenticated;
DO $inativo$BEGIN IF public.ew_pode('00000000-0000-0000-0000-000000000001','obras.consultar') THEN RAISE EXCEPTION 'Login inativo permitido';END IF;END;$inativo$;
RESET ROLE;
UPDATE public.usuarios_login SET ativo=true,nivel_acesso=2 WHERE usuario_id='00000000-0000-0000-0000-000000000001';
SET LOCAL ROLE authenticated;
DO $divergente$BEGIN IF public.ew_pode('00000000-0000-0000-0000-000000000001','obras.consultar') THEN RAISE EXCEPTION 'Nível divergente permitido';END IF;END;$divergente$;
RESET ROLE;
SET LOCAL ROLE anon;
DO $anon$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['obras','esquadrias','ew_estoque_obras_movimentos','ew_obra_despesas','ew_obra_faturamentos','ew_obra_faturamentos_itens'] LOOP
  BEGIN EXECUTE format('SELECT count(*) FROM public.%I',t);RAISE EXCEPTION 'Consulta anônima permitida: %',t;
  EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 END LOOP;
END;$anon$;
RESET ROLE;
-- Segunda etapa: dependências RLS das tabelas de autenticação, com os mesmos helpers.
UPDATE public.usuarios_login SET nivel_acesso=1 WHERE usuario_id='00000000-0000-0000-0000-000000000001';
INSERT INTO public.ew_niveis_permissoes SELECT '00000000-0000-0000-0000-000000000001'::uuid,n,k,true FROM (VALUES ('usuarios.gerenciar'),('auditoria.consultar')) f(k) CROSS JOIN generate_series(1,2) n;
INSERT INTO public.usuarios_empresas VALUES('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000200','administrador',1);
INSERT INTO public.usuarios_login VALUES('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000200','administrador',1,true,NULL);
ALTER TABLE public.usuarios_empresas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.usuarios_login ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_niveis_permissoes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ew_sessoes_unicas ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Consultar meus vinculos" ON public."usuarios_empresas" AS PERMISSIVE FOR SELECT TO authenticated USING (((usuario_id = ( SELECT auth.uid() AS uid)) AND ( SELECT ew_sessao_eh_atual() AS ew_sessao_eh_atual)));
CREATE POLICY "Apenas sessao unica consulta cadastro" ON public."usuarios_login" AS RESTRICTIVE FOR SELECT TO authenticated USING (( SELECT ew_sessao_eh_atual() AS ew_sessao_eh_atual));
CREATE POLICY "Usuario consulta proprio login e administrador consulta empresa" ON public."usuarios_login" AS PERMISSIVE FOR SELECT TO authenticated USING (((usuario_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM usuarios_empresas ue
  WHERE ((ue.usuario_id = ( SELECT auth.uid() AS uid)) AND (ue.empresa_id = usuarios_login.empresa_id) AND (ue.perfil = ANY (ARRAY['administrador'::text, 'gerenciador'::text])))))));
CREATE POLICY "ew_nivel_select_restrito" ON public."usuarios_login" AS RESTRICTIVE FOR SELECT TO authenticated USING (((usuario_id = ( SELECT auth.uid() AS uid)) OR ew_pode(empresa_id, 'usuarios.gerenciar'::text) OR ew_pode(empresa_id, 'auditoria.consultar'::text) OR ew_pode(empresa_id, 'relatorios.operacionais'::text)));
GRANT SELECT ON public.usuarios_login TO authenticated;
SET LOCAL ROLE authenticated;
SET LOCAL test.session_id='00000000-0000-0000-0000-000000000099';
DO $authrls$
DECLARE n int;qtd bigint;u uuid;t text;
BEGIN
 FOR n IN 1..8 LOOP
  u:=('00000000-0000-0000-0000-00000000000'||n)::uuid;
  PERFORM set_config('test.uid',u::text,true);
  SELECT count(*) INTO qtd FROM public.usuarios_empresas;
  IF qtd<>1 THEN RAISE EXCEPTION 'Vínculo próprio nível %',n;END IF;
  SELECT count(*) INTO qtd FROM public.usuarios_login WHERE usuario_id=u;
  IF qtd<>1 THEN RAISE EXCEPTION 'Login próprio nível %',n;END IF;
  SELECT count(*) INTO qtd FROM public.usuarios_login WHERE empresa_id='00000000-0000-0000-0000-000000000001' AND usuario_id<>u;
  IF qtd<>(CASE WHEN n IN (1,2) THEN 7 ELSE 0 END) THEN RAISE EXCEPTION 'Consulta de outros logins nível %',n;END IF;
  SELECT count(*) INTO qtd FROM public.usuarios_login WHERE empresa_id='00000000-0000-0000-0000-000000000002';
  IF qtd<>0 THEN RAISE EXCEPTION 'Login de outra empresa nível %',n;END IF;
 END LOOP;
 PERFORM set_config('test.uid','00000000-0000-0000-0000-000000000001',true);
 PERFORM set_config('test.session_id','00000000-0000-0000-0000-000000000098',true);
 FOREACH t IN ARRAY ARRAY['usuarios_login','usuarios_empresas'] LOOP
  EXECUTE format('SELECT count(*) FROM public.%I',t) INTO qtd;
  IF qtd<>0 THEN RAISE EXCEPTION 'Sessão substituída acessa %',t;END IF;
 END LOOP;
 PERFORM set_config('test.session_id','00000000-0000-0000-0000-000000000099',true);
 FOREACH t IN ARRAY ARRAY['ew_niveis_permissoes','ew_sessoes_unicas'] LOOP
  BEGIN EXECUTE format('SELECT count(*) FROM public.%I',t);RAISE EXCEPTION 'Acesso direto indevido %',t;
  EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 END LOOP;
 FOREACH t IN ARRAY ARRAY['usuarios_login','usuarios_empresas'] LOOP
  BEGIN EXECUTE format('UPDATE public.%I SET nivel_acesso=8 WHERE usuario_id=$1',t) USING '00000000-0000-0000-0000-000000000001'::uuid;
   RAISE EXCEPTION 'Alteração direta de nível permitida %',t;
  EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 END LOOP;
END;$authrls$;
RESET ROLE;
ROLLBACK;
SELECT 'PASS: 350 verificações operacionais e 38 verificações adicionais das dependências de autenticação' resultado;
