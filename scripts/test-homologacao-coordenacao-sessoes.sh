#!/usr/bin/env bash
set -euo pipefail
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-coordenacao-sessoes-setup.sql
psql -X -v ON_ERROR_STOP=1 -f scripts/test-homologacao-coordenacao-sessoes-validacoes.sql
e=00000000-0000-0000-0000-000000000001
u=00000000-0000-0000-0000-000000000011
admin="set test.uid='00000000-0000-0000-0000-000000000010'; set test.session_id='00000000-0000-0000-0000-000000000099'; set statement_timeout='15s';"
tecnico="set test.uid='$u'; set test.session_id='00000000-0000-0000-0000-000000000098'; set statement_timeout='15s';"
op1=20000000-0000-0000-0000-000000000001
op2=20000000-0000-0000-0000-000000000002
op3=20000000-0000-0000-0000-000000000003
# Aguarda uma linha emitida pela primeira conexão após obter a trava.
# Se a conexão falhar ou não alcançar a etapa em até 10s, falha.
esperar() { for i in $(seq 1 100); do if grep -q "$1" "$2"; then return; fi; sleep 0.1; done; return 1; }
psql -X -qAt -v ON_ERROR_STOP=1 >"$tmp/a" 2>"$tmp/ae" <<SQL &
begin;
$admin
select ew_acesso_interna.transicao_coordenada('$e','$op1','$u','desativar');
select pg_sleep(3);
commit;
SQL
a=$!
esperar APLICADO "$tmp/a"
set +e
psql -X -qAt -v ON_ERROR_STOP=1 -c "$tecnico select ew_acesso_interna.controlar_sessao_coordenada('assumir');" >"$tmp/b" 2>"$tmp/be"
sb=$?
wait "$a"; sa=$?
set -e
test "$sa" = 0
test "$sb" != 0
grep -q 'Usuário sem acesso ativo' "$tmp/be"
test "$(psql -X -qAt -c "select count(*) from public.ew_sessoes_unicas where usuario_id='$u';")" = 0
psql -X -qAt -v ON_ERROR_STOP=1 -c "$admin select ew_acesso_interna.transicao_coordenada('$e','$op2','$u','reativar');" | grep -qx APLICADO
# A sessão vence primeiro, mas a desativação posterior deve remover o registro.
psql -X -qAt -v ON_ERROR_STOP=1 >"$tmp/c" 2>"$tmp/ce" <<SQL &
begin;
$tecnico
select ew_acesso_interna.controlar_sessao_coordenada('assumir');
select pg_sleep(3);
commit;
SQL
c=$!
esperar '"autorizado": true' "$tmp/c"
psql -X -qAt -v ON_ERROR_STOP=1 -c "$admin select ew_acesso_interna.transicao_coordenada('$e','$op3','$u','desativar');" | grep -qx APLICADO
wait "$c"
test "$(psql -X -qAt -c "select count(*) from public.ew_sessoes_unicas where usuario_id='$u';")" = 0
test "$(psql -X -qAt -c "select count(*) from public.usuarios_login where usuario_id='$u' and not ativo;")" = 1
echo 'PASS: desativação versus assumir sessão nas duas ordens; nenhuma sessão residual'
