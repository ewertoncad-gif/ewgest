-- Índices auxiliares não únicos; sem alterar dados, políticas ou constraints.
-- A migração falha rapidamente se houver contenção de locks.
SET LOCAL lock_timeout = '3s';
CREATE INDEX ew_audit_estoque_liberacao_idx ON public.ew_estoque_obras_movimentos (liberacao_id);
CREATE INDEX ew_audit_estoque_lote_idx ON public.ew_estoque_obras_movimentos (lote_id);
CREATE INDEX ew_audit_estoque_obra_idx ON public.ew_estoque_obras_movimentos (obra_id);
CREATE INDEX ew_audit_fatura_esquadria_idx ON public.ew_obra_faturamentos_itens (esquadria_id);
CREATE INDEX ew_audit_romaneio_esquadria_idx ON public.romaneios_itens (esquadria_id);
CREATE INDEX ew_audit_custodia_devolucao_idx ON ew_financeiro_interna.ferramentas_custodia (empresa_id, devolucao_id);
CREATE INDEX ew_audit_devolucao_entrega_idx ON ew_financeiro_interna.ferramentas_devolucoes (empresa_id, entrega_id);
CREATE INDEX ew_audit_ocorrencia_entrega_idx ON ew_financeiro_interna.ferramentas_ocorrencias (empresa_id, entrega_id);
CREATE INDEX ew_audit_ocorrencia_devolucao_idx ON ew_financeiro_interna.ferramentas_ocorrencias (empresa_id, devolucao_id);
CREATE INDEX ew_audit_rateio_titulo_versao_idx ON ew_financeiro_interna.rateios_industriais (empresa_id, titulo_id, classe_versao);
