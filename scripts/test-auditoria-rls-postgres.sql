\set ON_ERROR_STOP on
CREATE ROLE authenticated NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid', true),'')::uuid $$;
CREATE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT $1='00000000-0000-0000-0000-000000000001'::uuid AND coalesce(current_setting('test.flag',true),'')=$2 $$;
DO $$
DECLARE t text; a text;
BEGIN
 FOR t,a IN SELECT * FROM (VALUES
    ('ew_empresas_faturamento_catalogo','ew_emp_fat_cat_ler'),
    ('ew_niveis_orcamento_catalogo','ew_niveis_cat_ler'),
    ('ew_precificacao_categorias','ew_prec_cat_select'),
    ('ew_precificacao_revisoes','ew_prec_rev_select'),
    ('ew_precificacao_revisoes_categorias','ew_prec_rev_cats_select'),
    ('ew_precificacao_revisoes_itens','ew_prec_rev_itens_select'),
    ('ew_precificacao_tipologias_padrao','ew_prec_padroes_select')
 ) v(t,a) LOOP
   EXECUTE format('CREATE TABLE public.%I(empresa_id uuid)',t);
   EXECUTE format('INSERT INTO public.%I VALUES (''00000000-0000-0000-0000-000000000001''),(''00000000-0000-0000-0000-000000000002'')',t);
   EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
   EXECUTE format('GRANT SELECT ON public.%I TO authenticated',t);
   EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (true)',a,t);
   EXECUTE format('CREATE POLICY ew_flag_financeiro_acesso ON public.%I FOR SELECT TO authenticated USING (ew_pode(empresa_id, ''financeiro.consultar'') OR ew_pode(empresa_id, ''relatorios.financeiros''))',t);
   EXECUTE format('CREATE POLICY ew_flag_financeiro_select ON public.%I AS RESTRICTIVE FOR SELECT TO authenticated USING (ew_pode(empresa_id, ''financeiro.consultar'') OR ew_pode(empresa_id, ''relatorios.financeiros''))',t);
 END LOOP;
 FOR t,a IN SELECT * FROM (VALUES ('ew_fornecedores','ADM cadastra fornecedores da empresa'),('ew_locais_fisicos','ADM cadastra galpoes')) v(t,a) LOOP
   EXECUTE format('CREATE TABLE public.%I(empresa_id uuid, criado_por uuid)',t);
   EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
   EXECUTE format('GRANT INSERT ON public.%I TO authenticated',t);
   EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (criado_por=auth.uid() AND ew_pode(empresa_id,%L))',a,t,CASE WHEN t='ew_fornecedores' THEN 'cadastros.editar' ELSE 'estoque.gerenciar_locais' END);
 END LOOP;
END $$;
GRANT USAGE ON SCHEMA auth TO authenticated;
CREATE FUNCTION public.test_rls() RETURNS void LANGUAGE plpgsql SECURITY INVOKER AS $$
DECLARE f text; t text; n int; expected int; denied boolean; u uuid:='00000000-0000-0000-0000-000000000099'; e uuid:='00000000-0000-0000-0000-000000000001';
BEGIN
 PERFORM set_config('test.uid',u::text,false);
 FOREACH f IN ARRAY ARRAY['','financeiro.consultar','relatorios.financeiros','cadastros.editar','estoque.gerenciar_locais'] LOOP
  PERFORM set_config('test.flag',f,false);
  expected:=CASE WHEN f IN ('financeiro.consultar','relatorios.financeiros') THEN 1 ELSE 0 END;
  FOREACH t IN ARRAY ARRAY['ew_empresas_faturamento_catalogo','ew_niveis_orcamento_catalogo','ew_precificacao_categorias','ew_precificacao_revisoes','ew_precificacao_revisoes_categorias','ew_precificacao_revisoes_itens','ew_precificacao_tipologias_padrao'] LOOP
   EXECUTE format('SELECT count(*) FROM public.%I',t) INTO n;
   IF n<>expected THEN RAISE EXCEPTION 'Acesso inesperado: % % %',t,f,n; END IF;
  END LOOP;
  FOREACH t IN ARRAY ARRAY['ew_fornecedores','ew_locais_fisicos'] LOOP
   denied:=false;
   BEGIN EXECUTE format('INSERT INTO public.%I VALUES ($1,$2)',t) USING e,u; EXCEPTION WHEN insufficient_privilege THEN denied:=true; END;
   IF denied IS DISTINCT FROM (f<>CASE WHEN t='ew_fornecedores' THEN 'cadastros.editar' ELSE 'estoque.gerenciar_locais' END) THEN RAISE EXCEPTION 'Cadastro inesperado: % %',t,f; END IF;
   denied:=false;
   BEGIN EXECUTE format('INSERT INTO public.%I VALUES ($1,$2)',t) USING e,gen_random_uuid(); EXCEPTION WHEN insufficient_privilege THEN denied:=true; END;
   IF NOT denied THEN RAISE EXCEPTION 'Autor incorreto aceito: %',t; END IF;
   denied:=false;
   BEGIN EXECUTE format('INSERT INTO public.%I VALUES ($1,$2)',t) USING '00000000-0000-0000-0000-000000000002'::uuid,u; EXCEPTION WHEN insufficient_privilege THEN denied:=true; END;
   IF NOT denied THEN RAISE EXCEPTION 'Empresa incorreta aceita: %',t; END IF;
  END LOOP;
 END LOOP;
END $$;
SET ROLE authenticated;
SELECT public.test_rls();
RESET ROLE;
\ir ../database/proposals/20261128_auditoria_rls_v462974.sql
SET ROLE authenticated;
SELECT public.test_rls();
RESET ROLE;
SELECT 'RLS antes e depois: OK';
