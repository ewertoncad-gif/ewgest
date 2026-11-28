#!/usr/bin/env bash
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-guardas-industriais-setup.sql
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-guardas-industriais.sql
e=00000000-0000-0000-0000-000000000001
f=00000000-0000-0000-0000-000000000201
t1=00000000-0000-0000-0000-000000000301
t2=00000000-0000-0000-0000-000000000302
ctx="set test.uid='00000000-0000-0000-0000-000000000099'; set test.perm='yes'; set statement_timeout='20s';"
psql -X -qAt -v ON_ERROR_STOP=1 >"$tmp/a" 2>"$tmp/ae" <<SQL &
begin;
$ctx
select ew_financeiro_interna.vinculo_industrial_criar('$e',gen_random_uuid(),'FOLHA','$f','$t1','Conferência sintética');
select pg_sleep(5);
commit;
SQL
a=$!
for i in $(seq 1 100); do if grep -qx VINCULADO "$tmp/a"; then break; fi; sleep 0.1; done
grep -qx VINCULADO "$tmp/a"
PGAPPNAME=fixture_vinculo_espera psql -X -qAt -v ON_ERROR_STOP=1 -c "$ctx select ew_financeiro_interna.vinculo_industrial_criar('$e',gen_random_uuid(),'FOLHA','$f','$t2','Conferência sintética');" >"$tmp/b" 2>"$tmp/be" &
b=$!
espera=0
for i in $(seq 1 40); do if test "$(psql -X -At -c "select count(*) from pg_stat_activity where application_name='fixture_vinculo_espera' and wait_event_type='Lock' and wait_event='advisory';")" = 1; then espera=1; break; fi; sleep 0.1; done
test "$espera" = 1
set +e
wait "$a"; sa=$?
wait "$b"; sb=$?
set -e
test "$sa" = 0
test "$sb" != 0
grep -q 'vinculo_industrial_origem_ativa' "$tmp/be"
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.vinculos_origens_industriais where empresa_id='$e' and origem_id='$f' and estornado_em is null;")" = 1
echo 'PASS: dois vínculos concorrentes, espera comprovada, uma única origem ativa'
