#!/usr/bin/env bash
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-manutencao-estornos-setup.sql
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-manutencao-estornos-mensais.sql
e=00000000-0000-0000-0000-000000000001
t=60000000-0000-0000-0000-000000000006
v=60000000-0000-0000-0000-000000000007
l=60000000-0000-0000-0000-000000000003
ctx="set test.uid='00000000-0000-0000-0000-000000000099'; set test.perm='yes'; set statement_timeout='20s';"
rateio="select public.ew_rateio_industrial_criar('$e','$t','$l',1,gen_random_uuid(),800,'Rateio sintético')"
estorno="select public.ew_manutencao_estornar_conciliacao('$e',gen_random_uuid(),'$v','Estorno sintético')"
race() {
 local tag="$1" first="$2" second="$3" expected="$4"
 psql -X -qAt -v ON_ERROR_STOP=1 >"$tmp/$tag.a" 2>"$tmp/$tag.ae" <<SQL &
begin;
$ctx
$first;
select 'PRONTO';
select pg_sleep(5);
commit;
SQL
 local a=$!
 for i in $(seq 1 100); do if grep -qx PRONTO "$tmp/$tag.a"; then break; fi; sleep 0.1; done
 grep -qx PRONTO "$tmp/$tag.a"
 PGAPPNAME="$tag" psql -X -qAt -v ON_ERROR_STOP=1 -c "$ctx $second;" >"$tmp/$tag.b" 2>"$tmp/$tag.be" &
 local b=$! espera=0
 for i in $(seq 1 40); do if test "$(psql -X -At -c "select count(*) from pg_stat_activity where application_name='$tag' and wait_event_type='Lock' and wait_event in ('transactionid','tuple','advisory');")" = 1; then espera=1; break; fi; sleep 0.1; done
 test "$espera" = 1
 set +e
 wait "$a"; local sa=$?
 wait "$b"; local sb=$?
 set -e
 test "$sa" = 0
 test "$sb" != 0
 grep -Fq "$expected" "$tmp/$tag.be"
 echo "PASS: $tag com espera comprovada"
}
race manut_rateio_primeiro "$rateio" "$estorno" 'Estorne primeiro os rateios e apropriações de manutenção'
psql -X -v ON_ERROR_STOP=1 -c "$ctx select public.ew_rateio_industrial_estornar('$e',id,gen_random_uuid(),'Estorno sintético') from ew_financeiro_interna.rateios_industriais where empresa_id='$e' and titulo_id='$t' and estornado_em is null;"
race manut_estorno_primeiro "$estorno" "$rateio" 'Título de manutenção desvinculado; reconcilie antes de ratear'
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.manutencao_conciliacoes where empresa_id='$e' and id='$v' and estornado_em is not null;")" = 1
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.rateios_industriais where empresa_id='$e' and titulo_id='$t' and estornado_em is not null;")" = 1
echo 'PASS: manutenção e rateio nas duas ordens, histórico único'
