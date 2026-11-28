#!/usr/bin/env bash
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-relatorios-origem-setup.sql
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-relatorios-origem.sql
e=00000000-0000-0000-0000-000000000001
f=00000000-0000-0000-0000-000000000201
t=00000000-0000-0000-0000-000000000301
v=50000000-0000-0000-0000-000000000001
v2=50000000-0000-0000-0000-000000000002
o=50000000-0000-0000-0000-000000000003
esq=50000000-0000-0000-0000-000000000004
l=50000000-0000-0000-0000-000000000005
ctx="set test.uid='00000000-0000-0000-0000-000000000099'; set test.perm='yes'; set statement_timeout='20s';"
# Exigir espera real por lock de linha ou transação e rejeição específica.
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
 local b=$!
 local espera=0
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
race fixture_vinculo_folha "select ew_financeiro_interna.vinculo_industrial_criar('$e','$v','FOLHA','$f','$t','Conferência sintética')" "select public.ew_industrial_estornar_folha('$e',gen_random_uuid(),'$f','Estorno sintético')" 'Estorne o vínculo industrial antes de alterar a folha'
psql -X -v ON_ERROR_STOP=1 -c "insert into public.obras values('$o','$e','Obra sintética','A');insert into public.esquadrias values('$esq','$e','$o','EA',1000,1000);insert into public.liberacoes_corte values('$l','$esq',NULL,'AFOGADOS',1,'completo',(now() AT TIME ZONE 'America/Recife')::date);"
race fixture_rateio_desvinculo "select public.ew_rateio_industrial_criar('$e','$t','$l',1,gen_random_uuid(),10000,'Rateio sintético')" "select ew_financeiro_interna.vinculo_industrial_estornar('$e',gen_random_uuid(),'$v','Estorno sintético')" 'Estorne primeiro os rateios e apropriações ativos'
psql -X -v ON_ERROR_STOP=1 -c "$ctx select public.ew_rateio_industrial_estornar('$e',id,gen_random_uuid(),'Estorno sintético') from ew_financeiro_interna.rateios_industriais where empresa_id='$e' and titulo_id='$t' and estornado_em is null;"
race fixture_desvinculo_rateio "select ew_financeiro_interna.vinculo_industrial_estornar('$e',gen_random_uuid(),'$v','Estorno sintético')" "select public.ew_rateio_industrial_criar('$e','$t','$l',1,gen_random_uuid(),10000,'Rateio sintético')" 'Título industrial desvinculado; reconcilie a origem antes de ratear'
race fixture_folha_vinculo "select public.ew_industrial_estornar_folha('$e',gen_random_uuid(),'$f','Estorno sintético')" "select ew_financeiro_interna.vinculo_industrial_criar('$e','$v2','FOLHA','$f','$t','Conferência sintética')" 'Origem sem valor ativo'
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.vinculos_origens_industriais where empresa_id='$e' and origem_id='$f' and estornado_em is not null;")" = 1
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.rateios_industriais where empresa_id='$e' and titulo_id='$t' and estornado_em is not null;")" = 1
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.folhas_industriais where empresa_id='$e' and id='$f' and estornado_em is not null;")" = 1
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.titulos where empresa_id='$e';")" = 2
echo 'PASS: concorrência vínculo/folha e rateio/desvínculo nas duas ordens, histórico preservado'
