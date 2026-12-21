#!/usr/bin/env bash
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-desligamento-entrega-setup.sql
e=00000000-0000-0000-0000-000000000001
f1=00000000-0000-0000-0000-000000000201
f2=00000000-0000-0000-0000-000000000202
x1=00000000-0000-0000-0000-000000000301
x2=00000000-0000-0000-0000-000000000302
rh="set test.uid='00000000-0000-0000-0000-000000000010'; set test.session='yes'; set test.nivel='1'; set statement_timeout='20s';"
alm="set test.uid='00000000-0000-0000-0000-000000000011'; set test.session='yes'; set test.nivel='4'; set statement_timeout='20s';"
dia="(now() AT TIME ZONE 'America/Recife')::date"
esperar() { for i in $(seq 1 100); do if grep -q '"repetido": false' "$1"; then return; fi; sleep 0.1; done; return 1; }
trava() { for i in $(seq 1 40); do if test "$(psql -X -At -c "select count(*) from pg_stat_activity where application_name='$1' and wait_event_type='Lock' and wait_event in ('transactionid','tuple');")" = 1; then return; fi; sleep 0.1; done; echo "Não comprovou disputa de linha" >&2; return 1; }
# Desligamento obtém primeiro a linha do funcionário. Entrega deve esperar e recusar.
psql -X -qAt -v ON_ERROR_STOP=1 >"$tmp/a" 2>"$tmp/ae" <<SQL &
begin;
$rh
select public.ew_industrial_movimentar('$e',gen_random_uuid(),'FUNCIONARIO','$f1','DESLIGAMENTO',$dia,NULL,'Desligamento teste');
select pg_sleep(5);
commit;
SQL
p1=$!
esperar "$tmp/a"
PGAPPNAME=fixture_desligado_espera psql -X -qAt -v ON_ERROR_STOP=1 -c "$alm select public.ew_ferramenta_entregar('$e',gen_random_uuid(),'$f1',array['$x1'::uuid],'Entrega sintética');" >"$tmp/b" 2>"$tmp/be" &
p2=$!
trava fixture_desligado_espera
set +e
wait "$p1"; s1=$?
wait "$p2"; s2=$?
set -e
test "$s1" = 0
test "$s2" != 0
grep -q 'Funcionário indisponível' "$tmp/be"
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.ferramentas_entregas where empresa_id='$e' and funcionario_id='$f1';")" = 0
# Entrega obtém primeiro a linha. RH aguarda e mantém pendência existente.
psql -X -qAt -v ON_ERROR_STOP=1 >"$tmp/c" 2>"$tmp/ce" <<SQL &
begin;
$alm
select public.ew_ferramenta_entregar('$e',gen_random_uuid(),'$f2',array['$x2'::uuid],'Entrega sintética');
select pg_sleep(5);
commit;
SQL
p3=$!
esperar "$tmp/c"
PGAPPNAME=fixture_rh_espera psql -X -qAt -v ON_ERROR_STOP=1 -c "$rh select public.ew_industrial_movimentar('$e',gen_random_uuid(),'FUNCIONARIO','$f2','DESLIGAMENTO',$dia,NULL,'Desligamento teste');" >"$tmp/d" 2>"$tmp/de" &
p4=$!
trava fixture_rh_espera
wait "$p3"
wait "$p4"
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.ferramentas_entregas e join ew_financeiro_interna.ferramentas_custodia c on c.empresa_id=e.empresa_id and c.entrega_id=e.id where e.funcionario_id='$f2' and c.devolucao_id is null and not c.cancelada;")" = 1
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.movimentacoes_industriais where empresa_id='$e' and evento='DESLIGAMENTO';")" = 2
echo 'PASS: desligamento e entrega nas duas ordens, espera comprovada e pendência preservada'
