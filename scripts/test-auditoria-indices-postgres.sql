\set ON_ERROR_STOP on
CREATE SCHEMA ew_financeiro_interna;
CREATE TABLE public.ew_estoque_obras_movimentos (liberacao_id uuid, lote_id uuid, obra_id uuid);
CREATE TABLE public.ew_obra_faturamentos_itens (esquadria_id uuid);
CREATE TABLE public.romaneios_itens (esquadria_id uuid);
CREATE TABLE ew_financeiro_interna.ferramentas_custodia (empresa_id uuid, devolucao_id uuid);
CREATE TABLE ew_financeiro_interna.ferramentas_devolucoes (empresa_id uuid, entrega_id uuid);
CREATE TABLE ew_financeiro_interna.ferramentas_ocorrencias (empresa_id uuid, entrega_id uuid, devolucao_id uuid);
CREATE TABLE ew_financeiro_interna.rateios_industriais (empresa_id uuid, titulo_id uuid, classe_versao integer);
BEGIN;
\ir ../database/proposals/20261128_auditoria_indices_v462977.sql
COMMIT;
DO $$
DECLARE r record; cols text[];
BEGIN
 FOR r IN SELECT * FROM (VALUES
('public','ew_estoque_obras_movimentos','ew_audit_estoque_liberacao_idx',ARRAY['liberacao_id']::text[]),
('public','ew_estoque_obras_movimentos','ew_audit_estoque_lote_idx',ARRAY['lote_id']::text[]),
('public','ew_estoque_obras_movimentos','ew_audit_estoque_obra_idx',ARRAY['obra_id']::text[]),
('public','ew_obra_faturamentos_itens','ew_audit_fatura_esquadria_idx',ARRAY['esquadria_id']::text[]),
('public','romaneios_itens','ew_audit_romaneio_esquadria_idx',ARRAY['esquadria_id']::text[]),
('ew_financeiro_interna','ferramentas_custodia','ew_audit_custodia_devolucao_idx',ARRAY['empresa_id','devolucao_id']::text[]),
('ew_financeiro_interna','ferramentas_devolucoes','ew_audit_devolucao_entrega_idx',ARRAY['empresa_id','entrega_id']::text[]),
('ew_financeiro_interna','ferramentas_ocorrencias','ew_audit_ocorrencia_entrega_idx',ARRAY['empresa_id','entrega_id']::text[]),
('ew_financeiro_interna','ferramentas_ocorrencias','ew_audit_ocorrencia_devolucao_idx',ARRAY['empresa_id','devolucao_id']::text[]),
('ew_financeiro_interna','rateios_industriais','ew_audit_rateio_titulo_versao_idx',ARRAY['empresa_id','titulo_id','classe_versao']::text[])
 ) AS v(esquema,tabela,indice,colunas) LOOP
 SELECT array_agg(a.attname::text ORDER BY k.ord) INTO cols
 FROM pg_index x JOIN pg_class i ON i.oid=x.indexrelid JOIN pg_class t ON t.oid=x.indrelid
 JOIN pg_namespace n ON n.oid=t.relnamespace
 CROSS JOIN LATERAL unnest(x.indkey) WITH ORDINALITY k(attnum,ord)
 JOIN pg_attribute a ON a.attrelid=t.oid AND a.attnum=k.attnum
 WHERE n.nspname=r.esquema AND t.relname=r.tabela AND i.relname=r.indice AND x.indisvalid AND NOT x.indisunique AND x.indpred IS NULL;
 IF cols IS DISTINCT FROM r.colunas THEN RAISE EXCEPTION 'Indice inválido: %',r.indice; END IF;
 END LOOP;
END; $$;
