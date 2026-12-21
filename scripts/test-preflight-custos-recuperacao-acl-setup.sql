-- Somente banco descartável de CI. Não representa os usuários do Supabase.
\set ON_ERROR_STOP on
CREATE ROLE ew_fixture_leitura NOLOGIN;
CREATE ROLE ew_fixture_restrita NOLOGIN;
ALTER TABLE ew_compras_interna.custo_lotes ENABLE ROW LEVEL SECURITY;
CREATE POLICY fixture_leitura ON ew_compras_interna.custo_lotes FOR SELECT TO ew_fixture_leitura USING (true);
REVOKE ALL ON SCHEMA ew_compras_interna FROM PUBLIC,ew_fixture_restrita;
GRANT USAGE ON SCHEMA ew_compras_interna TO ew_fixture_leitura;
GRANT SELECT ON ew_compras_interna.custo_lotes TO ew_fixture_leitura;
REVOKE ALL ON ew_compras_interna.custo_lotes FROM PUBLIC,ew_fixture_restrita;
