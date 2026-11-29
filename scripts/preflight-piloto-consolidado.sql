\set ON_ERROR_STOP on
-- Read connection/project metadata before executing. Never production.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='120s';
\ir ../database/pilot/01_base_industrial_preflight.sql
\ir ../database/pilot/02_conciliacao_cadastros_preflight.sql
SELECT 'PREFLIGHT_CONSOLIDADO' etapa,
 (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN('ew_financeiro_interna','ew_fiscal_interna') AND c.relkind='r') tabelas_privadas,
 (SELECT count(*) FROM public.ew_niveis_acesso WHERE nivel IN(9,10)) reservas,
 (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN('public','ew_compras_interna','ew_financeiro_interna','ew_fiscal_interna') AND NOT EXISTS(SELECT 1 FROM pg_temp.ew_piloto_funcoes_antes a WHERE a.oid=p.oid) AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR has_function_privilege('service_role',p.oid,'EXECUTE'))) endpoints_novos_expostos,
 to_regprocedure('public.ew_fiscal_previa_obra(uuid,uuid)') IS NOT NULL fiscal,
 to_regprocedure('public.ew_rh_funcionario_cadastrar(uuid,uuid,uuid,jsonb)') IS NOT NULL rh,
 to_regprocedure('public.ew_ferramenta_patrimonio_vincular(uuid,uuid,uuid,uuid,date,date,bigint,bigint,integer)') IS NOT NULL patrimonio;
ROLLBACK;
