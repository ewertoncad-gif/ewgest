#!/usr/bin/env bash
set -euo pipefail
# Somente serviço PostgreSQL descartável. Nunca apontar para Supabase.
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-backup-diario-setup.sql
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-backup-diario-interrupcao.sql
pg_dump --format=custom --no-owner --file="$tmp/fixture.dump" ewgest_fixture
test -s "$tmp/fixture.dump"
createdb ewgest_fixture_restaurada
pg_restore --exit-on-error --no-owner --dbname=ewgest_fixture_restaurada "$tmp/fixture.dump"
# Compare dados sintéticos de todas as tabelas envolvidas antes da retomada.
for db in ewgest_fixture ewgest_fixture_restaurada; do
  for tab in auth.users public.usuarios_login public.usuarios_empresas public.ew_sessoes_unicas public.ew_niveis_permissoes ew_acesso_interna.recuperacoes_auth ew_acesso_interna.recuperacoes_auth_eventos ew_acesso_interna.operacoes_usuario; do
    PGDATABASE="$db" psql -X -At -v ON_ERROR_STOP=1 -c "select '$tab',count(*),md5(coalesce(string_agg(to_jsonb(t)::text, E'\\n' order by to_jsonb(t)::text),'')) from $tab t;" >>"$tmp/$db.hash"
  done
done
cmp "$tmp/ewgest_fixture.hash" "$tmp/ewgest_fixture_restaurada.hash"
PGDATABASE=ewgest_fixture_restaurada psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-backup-diario-retomada.sql
test "$(psql -X -At -c "select count(*) from ew_acesso_interna.recuperacoes_auth where estado='AUTH_INCERTO';")" = 1
echo 'PASS: restauração sintética e retomada em destino independente; origem preservada'
