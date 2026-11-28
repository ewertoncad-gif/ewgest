\set ON_ERROR_STOP on
-- Read-only, deterministic fingerprints of disposable finance tables.
BEGIN READ ONLY;
DO $$ BEGIN
 IF current_database() NOT IN ('ewgest_instalacao_ci','ewgest_instalacao_restore_ci') THEN RAISE EXCEPTION 'Auditoria exclusiva CI';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes a JOIN ew_financeiro_interna.rateios_industriais r ON r.empresa_id=a.empresa_id AND r.titulo_id=a.titulo_id WHERE a.estornado_em IS NULL AND r.estornado_em IS NULL) THEN RAISE EXCEPTION 'Dupla destinação ativa';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_lotes l WHERE (SELECT count(*) FROM ew_financeiro_interna.instalacao_apropriacoes a WHERE a.empresa_id=l.empresa_id AND a.lote_id=l.id)<>jsonb_array_length(l.linhas) OR EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes a WHERE a.empresa_id=l.empresa_id AND a.lote_id=l.id AND (a.estornado_em IS NULL)<>(l.estornado_em IS NULL))) THEN RAISE EXCEPTION 'Histórico de lote inconsistente';END IF;
 IF (SELECT count(*) FROM ew_financeiro_interna.ferramentas_ocorrencias)<>10000 THEN RAISE EXCEPTION 'Carga de manutenção incompleta';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos t WHERE (SELECT coalesce(sum(b.valor_centavos),0) FROM ew_financeiro_interna.baixas b WHERE b.empresa_id=t.empresa_id AND b.titulo_id=t.id AND b.estornado_em IS NULL)>t.valor_centavos) THEN RAISE EXCEPTION 'Baixa supera título';END IF;
END $$;
SELECT 'titulos',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.titulos t
UNION ALL SELECT 'baixas',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.baixas t
UNION ALL SELECT 'lotes',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.instalacao_lotes t
UNION ALL SELECT 'instalacao',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.instalacao_apropriacoes t
UNION ALL SELECT 'industrial',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.rateios_industriais t
UNION ALL SELECT 'manutencao',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.manutencao_conciliacoes t
UNION ALL SELECT 'folha',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.vinculos_origens_industriais t
UNION ALL SELECT 'ocorrencias',count(*),md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' ORDER BY t.id),'')) FROM ew_financeiro_interna.ferramentas_ocorrencias t
ORDER BY 1;
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),p.prosecdef,pg_get_userbyid(p.proowner),coalesce((SELECT string_agg(x::text,',' ORDER BY x::text) FROM unnest(coalesce(p.proacl,acldefault('f',p.proowner))) x),'EMPTY'),coalesce(p.proconfig::text,'')
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','ew_financeiro_interna') AND p.proname LIKE 'ew_%' ORDER BY 1,2,3;
-- Restore must preserve all fixture tables, including purchases, physical movements and dispatch history.
-- Hash canonical row JSON ordered by its entire value, not physical order or a guessed PK.
SELECT format('SELECT %L,count(*),md5(coalesce(string_agg(md5(to_jsonb(t)::text),'''' ORDER BY md5(to_jsonb(t)::text)),'''')) FROM %I.%I t;',n.nspname||'.'||c.relname,n.nspname,c.relname)
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname IN ('public','ew_financeiro_interna','ew_compras_interna','auth','ew_expedicao_interna') AND c.relkind='r'
ORDER BY n.nspname,c.relname
\gexec
-- Fingerprint executable definitions and constraints, not merely the ACL.
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),md5(pg_get_functiondef(p.oid))
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname IN ('public','ew_financeiro_interna','ew_compras_interna','auth','ew_expedicao_interna') AND p.prokind='f'
ORDER BY 1,2,3;
SELECT n.nspname,c.relname,k.conname,k.convalidated,pg_get_constraintdef(k.oid)
FROM pg_constraint k JOIN pg_class c ON c.oid=k.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname IN ('public','ew_financeiro_interna','ew_compras_interna','auth','ew_expedicao_interna') ORDER BY 1,2,3;
-- Compare effective ACL, not the NULL vs explicit default catalog representation.
-- An empty ACL is deliberately distinct from a NULL ACL (built-in defaults).
-- Keep grantors, grantees, grant options, ownership and RLS flags in the fingerprint.
SELECT n.nspname,c.relname,c.relkind,pg_get_userbyid(c.relowner),c.relrowsecurity,c.relforcerowsecurity,coalesce((SELECT string_agg(x::text,',' ORDER BY x::text) FROM unnest(coalesce(c.relacl,acldefault(CASE WHEN c.relkind='S' THEN 's'::"char" ELSE 'r'::"char" END,c.relowner))) x),'EMPTY')
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('public','ew_financeiro_interna','ew_compras_interna','auth') AND c.relkind IN ('r','p','v','m','S') ORDER BY 1,2;
-- Schema grants can change effective access even when table ACLs are identical.
SELECT n.nspname,pg_get_userbyid(n.nspowner),coalesce((SELECT string_agg(x::text,',' ORDER BY x::text) FROM unnest(coalesce(n.nspacl,acldefault('n',n.nspowner))) x),'EMPTY')
FROM pg_namespace n WHERE n.nspname IN ('public','ew_financeiro_interna','ew_compras_interna','auth') ORDER BY 1;
SELECT schemaname,tablename,policyname,permissive,roles::text,cmd,coalesce(qual,''),coalesce(with_check,'') FROM pg_policies WHERE schemaname IN ('public','ew_financeiro_interna','ew_compras_interna','auth') ORDER BY 1,2,3;
DO $audit$ DECLARE role_name text; rel text; BEGIN
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='ew_ci_fin_reader' AND (rolcanlogin OR rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication)) OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='ew_ci_fin_reader') THEN RAISE EXCEPTION 'Proprietário piloto inseguro';END IF;
 IF (SELECT pg_get_userbyid(proowner) FROM pg_proc WHERE oid='public.ew_fin_empresa_consultar_piloto(uuid,date,date)'::regprocedure)<>'ew_ci_fin_reader' THEN RAISE EXCEPTION 'Proprietário incorreto';END IF;
 FOREACH role_name IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
 FOREACH rel IN ARRAY ARRAY['instalacao_apropriacoes','instalacao_lotes','manutencao_conciliacoes','vinculos_origens_industriais','ferramentas_ocorrencias','baixas'] LOOP
 IF has_table_privilege(role_name,'ew_financeiro_interna.'||rel,'SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'Acesso direto indevido: % %',role_name,rel;END IF;
 IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid=('ew_financeiro_interna.'||rel)::regclass) THEN RAISE EXCEPTION 'RLS ausente: %',rel;END IF;
 END LOOP;END LOOP;
END $audit$;
-- Execute the restored boundary as authenticated, not postgres.
SELECT set_config('test.uid','00000000-0000-0000-0000-000000000099',true) IS NOT NULL;
SELECT set_config('test.nivel','1',true) IS NOT NULL;
SET LOCAL ROLE authenticated;
DO $isolation$ DECLARE d date:=(now() AT TIME ZONE 'America/Recife')::date; r jsonb; denied boolean:=false; BEGIN
 r:=public.ew_fin_empresa_consultar_piloto('00000000-0000-0000-0000-000000000001',d,d);
 IF NOT (r ? 'titulos') THEN RAISE EXCEPTION 'Consulta restaurada incompleta';END IF;
 BEGIN PERFORM public.ew_fin_empresa_consultar_piloto('00000000-0000-0000-0000-000000000002',d,d);EXCEPTION WHEN insufficient_privilege THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Isolamento restaurado falhou';END IF;
END $isolation$;
RESET ROLE;
-- Independent actor, actual sentinel rows and direct RLS check after restore.
RESET ROLE;
DO $owner$ BEGIN
 IF (SELECT pg_get_userbyid(proowner) FROM pg_proc WHERE oid='public.ew_fin_empresa_consultar(uuid,date,date)'::regprocedure)<>'ew_ci_fin_reader' THEN RAISE EXCEPTION 'Proprietário interno incorreto';END IF;
 IF pg_has_role('authenticated','ew_ci_fin_reader','MEMBER') OR pg_has_role('anon','ew_ci_fin_reader','MEMBER') OR pg_has_role('service_role','ew_ci_fin_reader','MEMBER') THEN RAISE EXCEPTION 'Associação ao proprietário indevida';END IF;
 IF has_table_privilege('ew_ci_fin_reader','ew_financeiro_interna.titulos','INSERT,UPDATE,DELETE,TRUNCATE') THEN RAISE EXCEPTION 'Proprietário leitor pode escrever';END IF;
END $owner$;
SELECT set_config('test.uid','00000000-0000-0000-0000-000000000098',true) IS NOT NULL;
SELECT set_config('test.nivel','1',true) IS NOT NULL;
SET LOCAL ROLE authenticated;
DO $tenant_b$ DECLARE d date:=(now() AT TIME ZONE 'America/Recife')::date; j jsonb; denied boolean:=false; BEGIN
 j:=public.ew_fin_empresa_consultar_piloto('00000000-0000-0000-0000-000000000002',d,d);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(j->'titulos') t WHERE t->>'id'='80000000-0000-0000-0000-000000000007') OR j::text NOT LIKE '%FORNECEDOR EMPRESA B%' OR j::text LIKE '%FORNECEDOR EMPRESA A%' THEN RAISE EXCEPTION 'Vazamento ou ausência empresa B';END IF;
 BEGIN PERFORM public.ew_fin_empresa_consultar_piloto('00000000-0000-0000-0000-000000000001',d,d);EXCEPTION WHEN insufficient_privilege THEN denied:=true;END;
 IF NOT denied THEN RAISE EXCEPTION 'Isolamento B para A falhou';END IF;
END $tenant_b$;
RESET ROLE;
SET LOCAL ROLE ew_ci_fin_reader;
DO $rls_read$ BEGIN
 IF (SELECT count(*) FROM ew_financeiro_interna.titulos WHERE empresa_id='00000000-0000-0000-0000-000000000001')<>0 OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos WHERE id='80000000-0000-0000-0000-000000000007') THEN RAISE EXCEPTION 'RLS direto falhou';END IF;
END $rls_read$;
RESET ROLE;
COMMIT;
