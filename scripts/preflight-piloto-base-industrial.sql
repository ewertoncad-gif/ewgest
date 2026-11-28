\set ON_ERROR_STOP on
-- Execute somente após confirmar a conexão exclusiva ao projeto de restauração.
-- Não faz commit e não ativa RPCs.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='90s';
\ir ../database/pilot/01_base_industrial_preflight.sql
SELECT 'PREFLIGHT_BASE_INDUSTRIAL' AS etapa,(SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='ew_financeiro_interna' AND c.relkind='r') AS tabelas, to_regprocedure('public.ew_rh_consultar(uuid,date,date)') IS NOT NULL AS rh, to_regprocedure('public.ew_ferramenta_cadastrar(uuid,uuid,text,text,text,uuid)') IS NOT NULL AS ferramentas;
SELECT count(*) AS endpoints_novos_expostos FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN('public','ew_compras_interna','ew_financeiro_interna') AND NOT EXISTS(SELECT 1 FROM pg_temp.ew_piloto_funcoes_antes a WHERE a.oid=p.oid) AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR has_function_privilege('service_role',p.oid,'EXECUTE'));
ROLLBACK;
