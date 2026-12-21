#!/usr/bin/env bash
set -euo pipefail
# Somente serviço descartável do CI, sem ligação com Supabase.
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-preflight-custos-setup.sql
psql -X -v ON_ERROR_STOP=1 -f scripts/test-preflight-custos-cenarios.sql
psql -X -v ON_ERROR_STOP=1 -f scripts/test-preflight-custos-fluxo.sql
psql -X -v ON_ERROR_STOP=1 -f scripts/test-preflight-custos-recuperacao-acl-setup.sql
psql -X -v ON_ERROR_STOP=1 -f scripts/test-preflight-custos-recuperacao-acl-check.sql
pg_dump --format=custom --no-owner --file="$tmp/fixture.dump" ewgest_fixture
test -s "$tmp/fixture.dump"
createdb ewgest_fixture_restaurada
pg_restore --exit-on-error --no-owner --dbname=ewgest_fixture_restaurada "$tmp/fixture.dump"
# Reexecuta casos positivos e negativos no destino independente.
PGDATABASE=ewgest_fixture_restaurada psql -X -v ON_ERROR_STOP=1 -f scripts/test-preflight-custos-cenarios.sql
PGDATABASE=ewgest_fixture_restaurada psql -X -v ON_ERROR_STOP=1 -f scripts/test-preflight-custos-fluxo.sql
PGDATABASE=ewgest_fixture_restaurada psql -X -v ON_ERROR_STOP=1 -f scripts/test-preflight-custos-recuperacao-acl-check.sql
# Compara esquema e dados de negócio da fixture (sem metadados de pg_dump).
for db in ewgest_fixture ewgest_fixture_restaurada; do
  PGDATABASE="$db" psql -X -At -v ON_ERROR_STOP=1 -c "SELECT row_to_json(t) FROM public.test_preflight t" >"$tmp/$db.json"
  PGDATABASE="$db" psql -X -At -v ON_ERROR_STOP=1 -f scripts/test-preflight-custos-recuperacao-dados.sql >"$tmp/$db.hash"
done
cmp "$tmp/ewgest_fixture.hash" "$tmp/ewgest_fixture_restaurada.hash"
cmp "$tmp/ewgest_fixture.json" "$tmp/ewgest_fixture_restaurada.json"
echo 'PASS: recuperação de banco sintético; não comprova backup ou recuperação Supabase.'
