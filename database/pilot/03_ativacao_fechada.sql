-- Only the empty restored pilot, never an operational database.
DO $guard$ BEGIN
 IF EXISTS(SELECT 1 FROM public.usuarios_login) OR EXISTS(SELECT 1 FROM public.obras) OR EXISTS(SELECT 1 FROM storage.objects)
 OR (SELECT count(*) FROM public.empresas)<>1 OR (SELECT count(*) FROM auth.users)<>1
 OR to_regnamespace('ew_financeiro_interna') IS NOT NULL OR to_regnamespace('ew_fiscal_interna') IS NOT NULL
 THEN RAISE EXCEPTION 'Estado do piloto restaurado divergente; interromper'; END IF;
END $guard$;
CREATE TEMP TABLE ew_piloto_empresa_original ON COMMIT DROP AS SELECT id FROM public.empresas;
CREATE TEMP TABLE ew_piloto_contas_originais ON COMMIT DROP AS SELECT id FROM auth.users;
-- INCLUIR 01_base_industrial_preflight.sql e 02_conciliacao_cadastros_preflight.sql NESTE PONTO, na mesma transação.
-- Existing company receives new catalogue entries only, not active new rights.
INSERT INTO public.ew_permissoes_catalogo(chave,grupo,descricao,ordem) VALUES
 ('rh.consultar','RH','Consultar RH',48),('rh.funcionarios','RH','Gerenciar funcionários e funções',49),('rh.horas','RH','Registrar horas',50),('rh.estornar_horas','RH','Estornar horas',51),('rh.folha','RH','Registrar folha',52),('rh.estornar_folha','RH','Estornar folha',53),
 ('ferramentas.consultar','Ferramentas','Consultar ferramentas',54),('ferramentas.cadastrar','Ferramentas','Cadastrar ferramentas',55),('ferramentas.entregar','Ferramentas','Entregar ferramentas',56),('ferramentas.devolver','Ferramentas','Devolver ferramentas',57),('ferramentas.estornar','Ferramentas','Estornar romaneios de ferramentas',58),('ferramentas.ocorrencias','Ferramentas','Registrar manutenção e ocorrências',59)
 ON CONFLICT(chave) DO NOTHING;
INSERT INTO public.ew_niveis_permissoes(empresa_id,nivel,chave,permitido)
 SELECT n.empresa_id,n.nivel,c.chave,false FROM public.ew_niveis_acesso n CROSS JOIN public.ew_permissoes_catalogo c
 WHERE c.chave LIKE 'rh.%' OR c.chave LIKE 'ferramentas.%' ON CONFLICT(empresa_id,nivel,chave) DO NOTHING;
CREATE OR REPLACE FUNCTION public.ew_sessao_eh_atual() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $fn$
 SELECT auth.uid() IS NOT NULL AND nullif(auth.jwt()->>'session_id','') IS NOT NULL
 AND EXISTS(SELECT 1 FROM auth.sessions a WHERE a.user_id=auth.uid() AND a.id=nullif(auth.jwt()->>'session_id','')::uuid)
 AND EXISTS(SELECT 1 FROM public.ew_sessoes_unicas s WHERE s.usuario_id=auth.uid() AND s.sessao_auth_id=nullif(auth.jwt()->>'session_id','')::uuid)
$fn$;
DO $verify$ BEGIN
 IF EXISTS(SELECT * FROM pg_temp.ew_piloto_flags_antes EXCEPT SELECT * FROM public.ew_niveis_permissoes)
 OR EXISTS(SELECT id FROM pg_temp.ew_piloto_contas_originais EXCEPT SELECT id FROM auth.users)
 OR EXISTS(SELECT 1 FROM public.ew_niveis_permissoes WHERE (nivel IN(9,10) OR chave LIKE 'rh.%' OR chave LIKE 'ferramentas.%') AND permitido)
 THEN RAISE EXCEPTION 'Flags ou contas originais divergentes';END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN('public','ew_compras_interna','ew_financeiro_interna','ew_fiscal_interna') AND NOT EXISTS(SELECT 1 FROM pg_temp.ew_piloto_funcoes_antes a WHERE a.oid=p.oid) AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'Endpoint novo exposto';END IF;
END $verify$;
NOTIFY pgrst,'reload schema';
