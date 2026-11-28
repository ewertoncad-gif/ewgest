\set ON_ERROR_STOP on
BEGIN;
DO $acl$BEGIN
 IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='ew_compras_interna.custo_lotes'::regclass) THEN RAISE EXCEPTION 'RLS não preservada';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_policies WHERE schemaname='ew_compras_interna' AND tablename='custo_lotes' AND policyname='fixture_leitura') THEN RAISE EXCEPTION 'Política não preservada';END IF;
 IF NOT has_schema_privilege('ew_fixture_leitura','ew_compras_interna','USAGE') OR NOT has_table_privilege('ew_fixture_leitura','ew_compras_interna.custo_lotes','SELECT') OR has_table_privilege('ew_fixture_leitura','ew_compras_interna.custo_lotes','INSERT,UPDATE,DELETE,TRUNCATE') THEN RAISE EXCEPTION 'Privilégios de leitura divergentes';END IF;
 IF has_schema_privilege('ew_fixture_restrita','ew_compras_interna','USAGE') OR has_table_privilege('ew_fixture_restrita','ew_compras_interna.custo_lotes','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') THEN RAISE EXCEPTION 'Privilégios indevidos';END IF;
END;$acl$;
SET LOCAL ROLE ew_fixture_leitura;
DO $read$BEGIN
 IF (SELECT count(*) FROM ew_compras_interna.custo_lotes)<>1 THEN RAISE EXCEPTION 'Leitura esperada ausente';END IF;
 BEGIN UPDATE ew_compras_interna.custo_lotes SET custo_centavos=0;RAISE EXCEPTION 'Escrita permitida';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END;$read$;
RESET ROLE;
SET LOCAL ROLE ew_fixture_restrita;
DO $deny$BEGIN
 BEGIN PERFORM 1 FROM ew_compras_interna.custo_lotes;RAISE EXCEPTION 'Leitura indevida';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
END;$deny$;
RESET ROLE;
ROLLBACK;
SELECT 'PASS: ACL/RLS sintéticas preservadas' resultado;
