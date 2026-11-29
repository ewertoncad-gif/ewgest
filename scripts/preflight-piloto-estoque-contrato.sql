-- EWGEST PR 219: preflight somente leitura do contrato de consulta de estoque.
-- Executar apenas no projeto de homologação confirmado pelo operador.
-- Lista TODAS as colunas ausentes antes de falhar, sem mascarar dados.
\set ON_ERROR_STOP on
BEGIN READ ONLY;
SET LOCAL statement_timeout = '15s';
DO $check$
DECLARE faltantes text;
BEGIN
  SELECT string_agg(e.t || '.' || e.c, ', ' ORDER BY e.t,e.c)
    INTO faltantes
  FROM (VALUES
    ('ew_estoque_movimentacoes','empresa_id'),
    ('ew_estoque_movimentacoes','variacao_id'),
    ('ew_estoque_movimentacoes','quantidade_delta'),
    ('ew_estoque_movimentacoes','unidade'),
    ('ew_estoque_movimentacoes','tipo'),
    ('ew_estoque_movimentacoes','criado_em'),
    ('ew_estoque_obras_movimentos','empresa_id'),
    ('ew_estoque_obras_movimentos','id'),
    ('ew_estoque_obras_movimentos','obra_id'),
    ('ew_estoque_obras_movimentos','variacao_id'),
    ('ew_estoque_obras_movimentos','comprimento_mm'),
    ('ew_estoque_obras_movimentos','unidade'),
    ('ew_estoque_obras_movimentos','quantidade_delta'),
    ('ew_estoque_obras_movimentos','origem'),
    ('ew_estoque_obras_movimentos','criado_em'),
    ('ew_estoque_obras_movimentos','local_estoque'),
    ('ew_estoque_obras_movimentos','estorno_de_id'),
    ('ew_estoque_obras_movimentos','transferencia_id'),
    ('ew_estoque_obras_movimentos','observacao'),
    ('ew_estoque_obras_movimentos','usuario_id'),
    ('ew_estoques_locais','empresa_id'),
    ('ew_estoques_locais','id'),
    ('ew_estoques_locais','obra_id'),
    ('ew_estoques_locais','excluido_em'),
    ('ew_estoques_locais','restauravel_ate'),
    ('ew_estoques_locais','criado_em'),
    ('ew_comprimentos_comerciais','empresa_id'),
    ('ew_comprimentos_comerciais','comprimento_mm'),
    ('ew_locais_fisicos','empresa_id'),
    ('ew_locais_fisicos','nome'),
    ('ew_locais_fisicos','ativo')
  ) AS e(t,c)
  WHERE NOT EXISTS (
    SELECT 1 FROM information_schema.columns i
    WHERE i.table_schema='public' AND i.table_name=e.t AND i.column_name=e.c
  );
  IF faltantes IS NOT NULL THEN
    RAISE EXCEPTION 'Contrato de consulta de estoque incompleto: %', faltantes;
  END IF;
END
$check$;
SELECT 'PASS: colunas do contrato de leitura de estoque presentes' AS resultado;
ROLLBACK;
