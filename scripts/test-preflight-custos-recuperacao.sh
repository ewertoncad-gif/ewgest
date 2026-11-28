#!/usr/bin/env bash
set -euo pipefail
# Somente serviço descartável do CI, sem ligação com Supabase.
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-preflight-custos-setup.sql
# Impede divergência silenciosa entre a consulta versionada e a view da fixture.
python3 - <<'PY'
from pathlib import Path
q=Path("scripts/homologacao-conciliacao-custos-preflight.sql").read_text().strip()
s=Path("scripts/test-preflight-custos-setup.sql").read_text()
assert q in s, "Consulta da fixture desatualizada"
PY
psql -X -v ON_ERROR_STOP=1 -f scripts/test-preflight-custos-cenarios.sql
pg_dump --format=custom --no-owner --no-acl --file="$tmp/fixture.dump" ewgest_fixture
test -s "$tmp/fixture.dump"
createdb ewgest_fixture_restaurada
pg_restore --exit-on-error --no-owner --no-acl --dbname=ewgest_fixture_restaurada "$tmp/fixture.dump"
# Reexecuta casos positivos e negativos no destino independente.
PGDATABASE=ewgest_fixture_restaurada psql -X -v ON_ERROR_STOP=1 -f scripts/test-preflight-custos-cenarios.sql
# Compara esquema e dados de negócio da fixture (sem metadados de pg_dump).
for db in ewgest_fixture ewgest_fixture_restaurada; do
  PGDATABASE="$db" psql -X -At -v ON_ERROR_STOP=1 -c "SELECT row_to_json(t) FROM public.test_preflight t" >"$tmp/$db.json"
done
cmp "$tmp/ewgest_fixture.json" "$tmp/ewgest_fixture_restaurada.json"
echo 'PASS: recuperação de banco sintético; não comprova backup ou recuperação Supabase.'
