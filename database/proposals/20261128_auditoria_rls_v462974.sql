-- Reduz avaliações de RLS sem ampliar acesso. Falha se o modelo instalado divergir.
DO $$
DECLARE t text; antiga text; p record; q record; r record;
  flag constant text := '(ew_pode(empresa_id, ''financeiro.consultar''::text) OR ew_pode(empresa_id, ''relatorios.financeiros''::text))';
BEGIN
  FOR t, antiga IN SELECT * FROM (VALUES
    ('ew_empresas_faturamento_catalogo','ew_emp_fat_cat_ler'),
    ('ew_niveis_orcamento_catalogo','ew_niveis_cat_ler'),
    ('ew_precificacao_categorias','ew_prec_cat_select'),
    ('ew_precificacao_revisoes','ew_prec_rev_select'),
    ('ew_precificacao_revisoes_categorias','ew_prec_rev_cats_select'),
    ('ew_precificacao_revisoes_itens','ew_prec_rev_itens_select'),
    ('ew_precificacao_tipologias_padrao','ew_prec_padroes_select')
  ) AS v(t,antiga) LOOP
    SELECT * INTO p FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename=t AND policyname='ew_flag_financeiro_acesso';
    SELECT * INTO q FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename=t AND policyname='ew_flag_financeiro_select';
    IF p.qual IS DISTINCT FROM flag OR q.qual IS DISTINCT FROM flag
       OR p.cmd IS DISTINCT FROM 'SELECT' OR q.cmd IS DISTINCT FROM 'SELECT'
       OR p.permissive IS DISTINCT FROM 'PERMISSIVE' OR q.permissive IS DISTINCT FROM 'RESTRICTIVE'
       OR p.roles IS DISTINCT FROM ARRAY['authenticated']::name[] OR q.roles IS DISTINCT FROM ARRAY['authenticated']::name[]
       OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relname=t AND c.relrowsecurity)
    THEN RAISE EXCEPTION 'Modelo de RLS divergente: %',t; END IF;
    SELECT * INTO r FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename=t AND policyname=antiga;
    IF FOUND THEN
      IF r.cmd <> 'SELECT' OR r.permissive <> 'PERMISSIVE' OR r.roles IS DISTINCT FROM ARRAY['authenticated']::name[] THEN
        RAISE EXCEPTION 'Política legada divergente: %',t;
      END IF;
      -- (F OR legado) AND F = F; mantém ambas as políticas F e não muda outras operações.
      EXECUTE format('DROP POLICY %I ON public.%I',antiga,t);
    END IF;
  END LOOP;
  FOR t, antiga IN SELECT * FROM (VALUES
    ('ew_fornecedores','ADM cadastra fornecedores da empresa'),
    ('ew_locais_fisicos','ADM cadastra galpoes')
  ) AS v(t,antiga) LOOP
    SELECT * INTO p FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename=t AND policyname=antiga;
    IF p.cmd IS DISTINCT FROM 'INSERT' OR p.permissive IS DISTINCT FROM 'PERMISSIVE' OR p.roles IS DISTINCT FROM ARRAY['authenticated']::name[] THEN
      RAISE EXCEPTION 'Política de cadastro divergente: %',t;
    END IF;
    IF p.with_check = '((criado_por = auth.uid()) AND ew_pode(empresa_id, ' ||
      CASE WHEN t='ew_fornecedores' THEN '''cadastros.editar''::text))' ELSE '''estoque.gerenciar_locais''::text))' END
    THEN
      EXECUTE format('ALTER POLICY %I ON public.%I WITH CHECK (%s)',antiga,t,replace(p.with_check,'auth.uid()','(SELECT auth.uid())'));
    ELSIF p.with_check NOT LIKE '((criado_por = ( SELECT auth.uid()%'
    THEN RAISE EXCEPTION 'Expressão de cadastro divergente: %',t;
    END IF;
  END LOOP;
END $$;
