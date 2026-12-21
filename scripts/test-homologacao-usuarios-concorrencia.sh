#!/usr/bin/env bash
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-usuarios-concorrencia-setup.sql
# As duas conexões disputam a mesma linha; a primeira mantém o lock por dois segundos.
op="select ew_acesso_interna.transicao_usuario_atomica('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000011','desativar');"
context="set test.uid='00000000-0000-0000-0000-000000000010'; set test.session_id='00000000-0000-0000-0000-000000000099'; set statement_timeout='15s';"
psql -X -qAt -v ON_ERROR_STOP=1 -c "begin; $context $op select pg_sleep(2); commit;" >"$tmp/a" &
pid_a=$!
psql -X -qAt -v ON_ERROR_STOP=1 -c "begin; $context $op commit;" >"$tmp/b" &
pid_b=$!
wait "$pid_a"
wait "$pid_b"
test "$(cat "$tmp/a" "$tmp/b" | grep -xc APLICADO)" = 1
test "$(cat "$tmp/a" "$tmp/b" | grep -xc JA_APLICADO)" = 1
test "$(psql -X -qAt -v ON_ERROR_STOP=1 -c "select count(*) from public.usuarios_login where usuario_id='00000000-0000-0000-0000-000000000011' and not ativo;")" = 1
test "$(psql -X -qAt -v ON_ERROR_STOP=1 -c "select count(*) from public.usuarios_empresas where usuario_id='00000000-0000-0000-0000-000000000011';")" = 0
test "$(psql -X -qAt -v ON_ERROR_STOP=1 -c "select count(*) from public.ew_sessoes_unicas where usuario_id='00000000-0000-0000-0000-000000000011';")" = 0
echo 'PASS: duas conexões, uma desativação efetiva, uma repetição, cadastro preservado'
