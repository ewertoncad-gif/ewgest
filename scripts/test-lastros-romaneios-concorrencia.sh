#!/usr/bin/env bash
set -euo pipefail
# Exclusivamente no serviço PostgreSQL descartável deste workflow.
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fixture
psql -X -v ON_ERROR_STOP=1 -f scripts/test-lastros-romaneios-concorrencia-setup.sql
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Primeira sessão mantém o lock da esquadria até concluir a transação.
psql -X -v ON_ERROR_STOP=1 >"$tmp/primeira.log" 2>&1 <<'SQL' &
BEGIN;
SET LOCAL test.perm='yes';
SET LOCAL test.session='yes';
SELECT public.cancelar_romaneio_com_estorno('00000000-0000-0000-0000-000000000101','Teste estorno concorrente A');
\echo PRIMEIRA_EXECUTADA
SELECT pg_sleep(5);
COMMIT;
SQL
pid=$!
for i in $(seq 1 100); do
  if grep -q PRIMEIRA_EXECUTADA "$tmp/primeira.log"; then break; fi
  if ! kill -0 "$pid" 2>/dev/null; then cat "$tmp/primeira.log"; exit 1; fi
  sleep 0.05
done
grep -q PRIMEIRA_EXECUTADA "$tmp/primeira.log"
# A segunda sessão precisa recalcular o saldo depois que a primeira liberar o lock.
if psql -X -v ON_ERROR_STOP=1 >"$tmp/segunda.log" 2>&1 <<'SQL'
BEGIN;
SET LOCAL lock_timeout='10s';
SET LOCAL test.perm='yes';
SET LOCAL test.session='yes';
SELECT public.cancelar_romaneio_com_estorno('00000000-0000-0000-0000-000000000102','Teste estorno concorrente B');
COMMIT;
SQL
then
  cat "$tmp/segunda.log"; wait "$pid"; echo 'Segundo estorno indevidamente permitido'; exit 1
fi
wait "$pid"
grep -q 'lastro insuficiente após cancelamento' "$tmp/segunda.log"
psql -X -v ON_ERROR_STOP=1 <<'SQL'
DO $$BEGIN
 IF (SELECT count(*) FROM public.romaneios WHERE status='cancelado')<>1 OR
 (SELECT count(*) FROM public.saidas_producao WHERE cancelado_em IS NULL)<>1 OR
 (SELECT sum(valor_total) FROM public.ew_obra_faturamentos WHERE status='emitido')<>400
 THEN RAISE EXCEPTION 'Concorrência alterou o lastro ou os valores';END IF;
END$$;
SQL
echo 'PASS: dois estornos concorrentes, um permitido, outro negado, fatura preservada.'
