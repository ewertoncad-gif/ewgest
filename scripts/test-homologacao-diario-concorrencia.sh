#!/usr/bin/env bash
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-diario-concorrencia-setup.sql
ctx="set test.uid='00000000-0000-0000-0000-000000000010'; set test.session_id='00000000-0000-0000-0000-000000000099'; set statement_timeout='15s';"
e=00000000-0000-0000-0000-000000000001
u=00000000-0000-0000-0000-000000000011
op1=10000000-0000-0000-0000-000000000001
op2=10000000-0000-0000-0000-000000000002
# Duas reservas distintas sobre o mesmo alvo; somente uma pode vencer.
psql -X -qAt -v ON_ERROR_STOP=1 -c "begin; $ctx select ew_acesso_interna.recuperacao_reservar('$e','$op1','$u','desativar'); select pg_sleep(2); commit;" >"$tmp/a" 2>"$tmp/ae" &
a=$!
psql -X -qAt -v ON_ERROR_STOP=1 -c "begin; $ctx select ew_acesso_interna.recuperacao_reservar('$e','$op2','$u','reativar'); commit;" >"$tmp/b" 2>"$tmp/be" &
b=$!
set +e
wait "$a"; sa=$?
wait "$b"; sb=$?
set -e
test "$(( (sa==0)+(sb==0) ))" = 1
grep -q 'recuperacao_auth_usuario_pendente' "$tmp/ae" "$tmp/be"
test "$(psql -X -qAt -c "select count(*) from ew_acesso_interna.recuperacoes_auth where usuario_id='$u';")" = 1
test "$(psql -X -qAt -c "select count(*) from ew_acesso_interna.recuperacoes_auth_eventos;")" = 1
op=$(psql -X -qAt -c "select operacao_id from ew_acesso_interna.recuperacoes_auth where usuario_id='$u';")
# Dois workers com a mesma revisão: somente um pode avançar.
psql -X -qAt -v ON_ERROR_STOP=1 -c "begin; $ctx select ew_acesso_interna.recuperacao_avancar('$e','$op',0,'INICIAR'); select pg_sleep(2); commit;" >"$tmp/c" 2>"$tmp/ce" &
c=$!
psql -X -qAt -v ON_ERROR_STOP=1 -c "begin; $ctx select ew_acesso_interna.recuperacao_avancar('$e','$op',0,'INICIAR'); commit;" >"$tmp/d" 2>"$tmp/de" &
d=$!
set +e
wait "$c"; sc=$?
wait "$d"; sd=$?
set -e
test "$(( (sc==0)+(sd==0) ))" = 1
grep -q 'Revisão divergente' "$tmp/ce" "$tmp/de"
test "$(psql -X -qAt -c "select revisao from ew_acesso_interna.recuperacoes_auth where operacao_id='$op';")" = 1
test "$(psql -X -qAt -c "select count(*) from ew_acesso_interna.recuperacoes_auth_eventos where operacao_id='$op';")" = 2
echo 'PASS: duas reservas conflitantes, uma vencedora; duas revisões concorrentes, um avanço e trilha única'
