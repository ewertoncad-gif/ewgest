#!/usr/bin/env bash
set -euo pipefail
# Exclusivamente serviço local descartável de CI, nunca Supabase.
export PGHOST=127.0.0.1 PGPORT=5432 PGUSER=postgres PGDATABASE=ewgest_fatura_fixture
createdb -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" "$PGDATABASE"
psql -X -v ON_ERROR_STOP=1 -f scripts/test-lastros-faturamento-estorno-setup.sql
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
race(){
 local first="$1" second="$2" expected="$3" tag="$4" pid
 stdbuf -oL -eL psql -X -v ON_ERROR_STOP=1 >"$tmp/$tag-a" 2>&1 <<SQL &
BEGIN;
SET LOCAL test.uid='00000000-0000-0000-0000-000000000001';
SET LOCAL test.perm='yes';
$first
\echo PRIMEIRA_EXECUTADA
SELECT pg_sleep(4);
COMMIT;
SQL
 pid=$!
 for i in $(seq 1 100); do
  if grep -q PRIMEIRA_EXECUTADA "$tmp/$tag-a"; then break; fi
  if ! kill -0 "$pid" 2>/dev/null; then cat "$tmp/$tag-a"; exit 1; fi
  sleep 0.05
 done
 grep -q PRIMEIRA_EXECUTADA "$tmp/$tag-a"
 if psql -X -v ON_ERROR_STOP=1 >"$tmp/$tag-b" 2>&1 <<SQL
BEGIN;
SET LOCAL lock_timeout='10s';
SET LOCAL test.uid='00000000-0000-0000-0000-000000000001';
SET LOCAL test.perm='yes';
$second
COMMIT;
SQL
 then
  cat "$tmp/$tag-b"; wait "$pid"; echo 'Operação concorrente indevidamente permitida'; exit 1
 fi
 wait "$pid"
 grep -q "$expected" "$tmp/$tag-b" || { cat "$tmp/$tag-b"; exit 1; }
}
race "SELECT public.test_fatura_corrida(1);" "SELECT public.cancelar_romaneio_com_estorno('00000000-0000-0000-0000-000000000311','Teste concorrencia faturamento');" 'lastro insuficiente após cancelamento' fatura_primeiro
race "SELECT public.cancelar_romaneio_com_estorno('00000000-0000-0000-0000-000000000321','Teste concorrencia estorno');" "SELECT public.test_fatura_corrida(2);" 'Área ou preço por m² incompatível' estorno_primeiro
psql -X -v ON_ERROR_STOP=1 <<'SQL'
DO $$BEGIN
 IF (SELECT count(*) FROM public.ew_obra_faturamentos WHERE status='emitido')<>1 OR
 (SELECT sum(valor_total) FROM public.ew_obra_faturamentos WHERE status='emitido')<>103.50 OR
 (SELECT sum(area_m2) FROM public.ew_obra_faturamentos_itens)<>1.035 OR
 (SELECT count(*) FROM public.romaneios WHERE status='cancelado')<>1 OR
 NOT EXISTS(SELECT 1 FROM public.romaneios WHERE id='00000000-0000-0000-0000-000000000321' AND status='cancelado')
 THEN RAISE EXCEPTION 'Conciliação das corridas falhou';END IF;
END$$;
SQL
echo 'PASS: ambas as ordens de concorrência, faturamento fracionado e lastro preservados.'
