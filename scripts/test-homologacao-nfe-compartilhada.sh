#!/usr/bin/env bash
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-nfe-compartilhada-setup.sql
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-nfe-compartilhada.sql
e=00000000-0000-0000-0000-000000000001
ctx="set test.uid='00000000-0000-0000-0000-000000000099'; set test.compra='yes'; set test.write='yes'; set statement_timeout='20s';"
manual="jsonb_build_object('tipo','PAGAR','origem_tipo','MANUAL','descricao','Nota sintética','contraparte','Fornecedor A','categoria','Manutenção','numero_documento','NF-001','competencia',current_date,'vencimento',current_date+1,'valor_centavos',5000,'identidade_documental',jsonb_build_object('fornecedor_id','70000000-0000-0000-0000-000000000001','tipo','NF','serie','1','parcela',1,'chave_nfe',repeat('1',44)))"
nota="jsonb_build_object('tipo','PAGAR','origem_tipo','NOTA_ESTOQUE','origem_id','80000000-0000-0000-0000-000000000002','valor_centavos',10000,'vencimento',current_date+1)"
race(){
 local tag="$1" first="$2" second="$3"
 psql -X -qAt -v ON_ERROR_STOP=1 >"$tmp/$tag.a" 2>"$tmp/$tag.ae" <<SQL &
begin;
$ctx
select public.ew_fin_empresa_criar_titulo('$e',gen_random_uuid(),$first);
select 'PRONTO';
select pg_sleep(5);
commit;
SQL
 local a=$!
 for i in $(seq 1 100); do if grep -qx PRONTO "$tmp/$tag.a"; then break; fi; sleep 0.1; done
 grep -qx PRONTO "$tmp/$tag.a"
 PGAPPNAME="$tag" psql -X -qAt -v ON_ERROR_STOP=1 -c "$ctx select public.ew_fin_empresa_criar_titulo('$e',gen_random_uuid(),$second);" >"$tmp/$tag.b" 2>"$tmp/$tag.be" &
 local b=$! espera=0
 for i in $(seq 1 40); do if test "$(psql -X -At -c "select count(*) from pg_stat_activity where application_name='$tag' and wait_event_type='Lock' and wait_event='transactionid';")" = 1; then espera=1; break; fi; sleep 0.1; done
 test "$espera" = 1
 set +e
 wait "$a"; local sa=$?
 wait "$b"; local sb=$?
 set -e
 test "$sa" = 0
 test "$sb" != 0
 grep -Fq 'NF-e já possui programação financeira incompatível' "$tmp/$tag.be"
 test "$(psql -X -At -c "select count(*) from ew_financeiro_interna.titulos where empresa_id='$e' and documento_chave_nfe=repeat('1',44) and cancelado_em is null;")" = 1
 echo "PASS: $tag, espera comprovada e programação única"
}
race nfe_manual_primeiro "$manual" "$nota"
psql -X -v ON_ERROR_STOP=1 -c "$ctx select public.ew_fin_empresa_cancelar_titulo('$e',id,gen_random_uuid(),'Cancelamento sintético') from ew_financeiro_interna.titulos where empresa_id='$e' and documento_chave_nfe=repeat('1',44) and cancelado_em is null;"
race nfe_nota_primeiro "$nota" "$manual"
