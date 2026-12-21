#!/usr/bin/env bash
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-industrial-concorrencia-setup.sql
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-industrial-depreciacao-desligamento.sql
e=00000000-0000-0000-0000-000000000001
f=00000000-0000-0000-0000-000000000201
x=00000000-0000-0000-0000-000000000301
a=00000000-0000-0000-0000-000000000010
b=00000000-0000-0000-0000-000000000011
o1=40000000-0000-0000-0000-000000000001
o2=40000000-0000-0000-0000-000000000002
d1=40000000-0000-0000-0000-000000000003
d2=40000000-0000-0000-0000-000000000004
ctx1="set test.uid='$a'; set test.session='yes'; set test.nivel='4'; set statement_timeout='20s';"
ctx2="set test.uid='$b'; set test.session='yes'; set test.nivel='4'; set statement_timeout='20s';"
esperar() { for i in $(seq 1 100); do if grep -q '"repetido": false' "$1"; then return; fi; sleep 0.1; done; return 1; }
trava() { for i in $(seq 1 40); do if test "$(psql -X -At -c "select count(*) from pg_stat_activity where application_name='$1' and wait_event_type='Lock' and wait_event='advisory';")" = 1; then return; fi; sleep 0.1; done; echo "Não comprovou disputa de trava" >&2; return 1; }
psql -X -qAt -v ON_ERROR_STOP=1 >"$tmp/a" 2>"$tmp/ae" <<SQL &
begin;
$ctx1
select public.ew_ferramenta_entregar('$e','$o1','$f',array['$x'::uuid],'Entrega sintética');
select pg_sleep(5);
commit;
SQL
p1=$!
esperar "$tmp/a"
PGAPPNAME=fixture_entrega_espera psql -X -qAt -v ON_ERROR_STOP=1 -c "$ctx2 select public.ew_ferramenta_entregar('$e','$o2','$f',array['$x'::uuid],'Entrega sintética');" >"$tmp/b" 2>"$tmp/be" &
p2=$!
trava fixture_entrega_espera
set +e
wait "$p1"; s1=$?
wait "$p2"; s2=$?
set -e
test "$s1" = 0
test "$s2" != 0
grep -q 'Item indisponível ou já entregue' "$tmp/be"
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.ferramentas_entregas where empresa_id='$e';")" = 1
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.ferramentas_custodia where empresa_id='$e' and devolucao_id is null and not cancelada;")" = 1
payload="jsonb_build_array(jsonb_build_object('id','$x','condicao','Bom estado','estado_retorno','BOM'))"
psql -X -qAt -v ON_ERROR_STOP=1 >"$tmp/c" 2>"$tmp/ce" <<SQL &
begin;
$ctx1
select public.ew_ferramenta_devolver('$e','$d1','$o1',$payload);
select pg_sleep(5);
commit;
SQL
p3=$!
esperar "$tmp/c"
PGAPPNAME=fixture_devolucao_espera psql -X -qAt -v ON_ERROR_STOP=1 -c "$ctx2 select public.ew_ferramenta_devolver('$e','$d2','$o1',$payload);" >"$tmp/d" 2>"$tmp/de" &
p4=$!
trava fixture_devolucao_espera
set +e
wait "$p3"; s3=$?
wait "$p4"; s4=$?
set -e
test "$s3" = 0
test "$s4" != 0
grep -q 'Item não pertence à entrega ou já devolvido' "$tmp/de"
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.ferramentas_devolucoes where empresa_id='$e';")" = 1
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.ferramentas_custodia where empresa_id='$e' and devolucao_id='$d1' and not cancelada;")" = 1
echo 'PASS: duas entregas e duas devoluções concorrentes, espera comprovada e histórico único'
