#!/usr/bin/env bash
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-identidade-documental-setup.sql
e=00000000-0000-0000-0000-000000000001
ctx="set test.uid='00000000-0000-0000-0000-000000000099'; set test.compra='yes'; set test.write='yes'; set statement_timeout='20s';"
doc="jsonb_build_object('tipo','PAGAR','origem_tipo','MANUAL','descricao','Documento sintético','contraparte','Fornecedor A','categoria','Manutenção','numero_documento','NF-001','competencia',current_date,'vencimento',current_date+1,'valor_centavos',5000,'identidade_documental',jsonb_build_object('fornecedor_id','70000000-0000-0000-0000-000000000001','tipo','NF','serie','1','parcela',1))"
psql -X -qAt -v ON_ERROR_STOP=1 >"$tmp/a" 2>"$tmp/ae" <<SQL &
begin;
$ctx
select public.ew_fin_empresa_criar_titulo('$e',gen_random_uuid(),$doc);
select 'PRONTO';
select pg_sleep(5);
commit;
SQL
a=$!
for i in $(seq 1 100); do if grep -qx PRONTO "$tmp/a"; then break; fi; sleep 0.1; done
grep -qx PRONTO "$tmp/a"
PGAPPNAME=fixture_documento_espera psql -X -qAt -v ON_ERROR_STOP=1 -c "$ctx select public.ew_fin_empresa_criar_titulo('$e',gen_random_uuid(),$doc);" >"$tmp/b" 2>"$tmp/be" &
b=$!
espera=0
for i in $(seq 1 40); do if test "$(psql -X -At -c "select count(*) from pg_stat_activity where application_name='fixture_documento_espera' and wait_event_type='Lock' and wait_event='transactionid';")" = 1; then espera=1; break; fi; sleep 0.1; done
test "$espera" = 1
set +e
wait "$a"; sa=$?
wait "$b"; sb=$?
set -e
test "$sa" = 0
test "$sb" != 0
grep -q 'ew_fin_titulo_documento_parcela_ativa' "$tmp/be"
test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.titulos where empresa_id='$e';")" = 1
echo 'PASS: documentos concorrentes com operações distintas, espera comprovada e título único'
