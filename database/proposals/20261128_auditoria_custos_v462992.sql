-- Conservação da quantidade e custo dos lotes e conciliação de transferências valorizadas.
SET LOCAL lock_timeout='3s';
CREATE INDEX ew_audit_cot_forn_empresa_idx ON public.ew_compras_cotacoes(empresa_id,fornecedor_id);
CREATE INDEX ew_audit_ped_cot_empresa_idx ON public.ew_compras_pedidos(empresa_id,cotacao_id);
CREATE INDEX ew_audit_ped_forn_empresa_idx ON public.ew_compras_pedidos(empresa_id,fornecedor_id);
CREATE INDEX ew_audit_ped_local_empresa_idx ON public.ew_compras_pedidos(empresa_id,local_empresa_id);
CREATE INDEX ew_audit_ped_solic_empresa_idx ON public.ew_compras_pedidos(empresa_id,solicitacao_id);
CREATE INDEX ew_audit_solic_grupo_empresa_idx ON public.ew_compras_solicitacoes(empresa_id,agrupada_em);
CREATE INDEX ew_audit_solic_local_empresa_idx ON public.ew_compras_solicitacoes(empresa_id,local_empresa_id);
CREATE INDEX ew_audit_solic_obra_empresa_idx ON public.ew_compras_solicitacoes(empresa_id,obra_id);
CREATE OR REPLACE FUNCTION ew_auditoria_interna.conferir(p_empresa_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $audit$
DECLARE resultados jsonb:='[]'::jsonb; total bigint; divergencias bigint;
BEGIN
 IF auth.uid() IS NULL OR p_empresa_id IS NULL THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 PERFORM public.ew_exigir_sessao_atual();
 IF NOT coalesce(public.ew_pode(p_empresa_id,'auditoria.consultar'),false) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.id=x.obra_id AND o.empresa_id=x.empresa_id)) INTO total,divergencias FROM public.esquadrias x WHERE x.empresa_id=p_empresa_id;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','obras','chave','esquadrias_obra','descricao','Esquadrias vinculadas à obra','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.id=x.obra_id AND o.empresa_id=x.empresa_id)) INTO total,divergencias FROM public.ew_estoque_obras_movimentos x WHERE x.empresa_id=p_empresa_id AND x.obra_id IS NOT NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','estoque','chave','movimento_obra','descricao','Movimentos vinculados à obra','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE x.saldo<0) INTO total,divergencias FROM (SELECT sum(m.quantidade_delta) AS saldo FROM public.ew_estoque_obras_movimentos m WHERE m.empresa_id=p_empresa_id GROUP BY m.obra_id,m.local_estoque,m.variacao_id,m.comprimento_mm,m.unidade) x WHERE true;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','estoque','chave','saldo_negativo','descricao','Saldos por obra, galpão e material','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.ew_estoque_obras_movimentos m WHERE m.id=x.movimento_original_id AND m.empresa_id=x.empresa_id) OR NOT EXISTS(SELECT 1 FROM public.ew_estoque_obras_movimentos m WHERE m.id=x.movimento_estorno_id AND m.empresa_id=x.empresa_id)) INTO total,divergencias FROM public.ew_estornos_parcelas x WHERE x.empresa_id=p_empresa_id;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','estoque','chave','estorno_movimento','descricao','Parcelas de estorno e movimentos','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'liberacoes.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.id=x.obra_id AND o.empresa_id=x.empresa_id)) INTO total,divergencias FROM public.ew_liberacoes_lotes x WHERE x.empresa_id=p_empresa_id;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','producao','chave','lote_obra','descricao','Lotes de liberação vinculados à obra','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'romaneios.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.id=x.obra_id AND o.empresa_id=x.empresa_id)) INTO total,divergencias FROM public.romaneios x WHERE x.empresa_id=p_empresa_id;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','expedicao','chave','romaneio_obra','descricao','Romaneios vinculados à obra','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'romaneios.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.esquadrias e WHERE e.id=x.esquadria_id AND e.empresa_id=r.empresa_id AND e.obra_id=r.obra_id)) INTO total,divergencias FROM public.romaneios_itens x JOIN public.romaneios r ON r.id=x.romaneio_id WHERE r.empresa_id=p_empresa_id AND x.esquadria_id IS NOT NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','expedicao','chave','romaneio_esquadria','descricao','Itens de romaneio vinculados à esquadria','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'rh.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE x.n>1) INTO total,divergencias FROM (SELECT count(*) AS n FROM ew_financeiro_interna.horas_industriais h WHERE h.empresa_id=p_empresa_id AND h.estornado_em IS NULL GROUP BY h.galpao_id,h.data_trabalho) x WHERE true;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','rh','chave','horas_duplicadas','descricao','Registros ativos de horas por local e dia','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE x.n>1) INTO total,divergencias FROM (SELECT count(*) AS n FROM ew_financeiro_interna.ferramentas_custodia c WHERE c.empresa_id=p_empresa_id AND NOT c.cancelada AND c.devolucao_id IS NULL GROUP BY c.item_id) x WHERE true;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','ferramentas','chave','custodia_duplicada','descricao','Custódias ativas por ferramenta','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas f WHERE f.id=x.item_id AND f.empresa_id=x.empresa_id) OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_entregas e WHERE e.id=x.entrega_id AND e.empresa_id=x.empresa_id)) INTO total,divergencias FROM ew_financeiro_interna.ferramentas_custodia x WHERE x.empresa_id=p_empresa_id;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','ferramentas','chave','custodia_vinculos','descricao','Custódias vinculadas a entregas e ferramentas','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes d WHERE d.empresa_id=x.empresa_id AND d.id=x.devolucao_id AND d.entrega_id=x.entrega_id)) INTO total,divergencias FROM ew_financeiro_interna.ferramentas_custodia x WHERE x.empresa_id=p_empresa_id AND x.devolucao_id IS NOT NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','ferramentas','chave','devolucao_vinculo','descricao','Devoluções vinculadas à entrega','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'rh.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.funcionarios_industriais f WHERE f.id=x.funcionario_id AND f.empresa_id=x.empresa_id)) INTO total,divergencias FROM ew_financeiro_interna.ferramentas_entregas x WHERE x.empresa_id=p_empresa_id;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','integracao','chave','entrega_funcionario','descricao','Entregas vinculadas ao funcionário','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos t WHERE t.id=x.titulo_id AND t.empresa_id=x.empresa_id AND t.cancelado_em IS NULL)) INTO total,divergencias FROM ew_financeiro_interna.baixas x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','financeiro','chave','baixa_titulo','descricao','Baixas vinculadas a títulos ativos','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE x.baixado>x.valor_centavos) INTO total,divergencias FROM (SELECT t.valor_centavos, sum(b.valor_centavos) AS baixado FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.baixas b ON b.empresa_id=t.empresa_id AND b.titulo_id=t.id AND b.estornado_em IS NULL WHERE t.empresa_id=p_empresa_id AND t.cancelado_em IS NULL GROUP BY t.id,t.valor_centavos) x WHERE true;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','financeiro','chave','baixa_excedente','descricao','Baixas acumuladas versus valor do título','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.id=x.obra_id AND o.empresa_id=x.empresa_id) OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos t WHERE t.id=x.titulo_id AND t.empresa_id=x.empresa_id AND t.cancelado_em IS NULL)) INTO total,divergencias FROM ew_financeiro_interna.apropriacoes_obra x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','financeiro','chave','apropriacao_vinculo','descricao','Apropriações vinculadas à obra e título','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos t WHERE t.id=x.titulo_id AND t.empresa_id=x.empresa_id AND t.cancelado_em IS NULL)) INTO total,divergencias FROM ew_financeiro_interna.manutencao_conciliacoes x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','integracao','chave','manutencao_titulo','descricao','Conciliação de manutenção e título financeiro','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) AND coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.ew_estoque_obras_movimentos m WHERE m.empresa_id=x.empresa_id AND m.id=x.movimento_id) OR NOT EXISTS(SELECT 1 FROM ew_compras_interna.custo_eventos e WHERE e.empresa_id=x.empresa_id AND e.operacao_id=x.operacao_custo AND e.estornado_em IS NULL)) INTO total,divergencias FROM ew_compras_interna.custo_consumos_integrados x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','integracao','chave','consumo_estoque','descricao','Consumos valorizados vinculados ao estoque','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) AND coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM ew_compras_interna.custo_eventos e WHERE e.empresa_id=x.empresa_id AND e.operacao_id=x.operacao_custo AND e.estornado_em IS NULL)) INTO total,divergencias FROM ew_compras_interna.custo_transferencias_integradas x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','integracao','chave','transferencia_custo','descricao','Transferências valorizadas vinculadas a eventos','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.ew_obra_faturamentos f JOIN public.esquadrias e ON e.id=x.esquadria_id AND e.empresa_id=f.empresa_id AND e.obra_id=f.obra_id WHERE f.id=x.faturamento_id AND f.empresa_id=x.empresa_id)) INTO total,divergencias FROM public.ew_obra_faturamentos_itens x WHERE x.empresa_id=p_empresa_id;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','financeiro','chave','faturamento_esquadria','descricao','Itens faturados vinculados à obra e esquadria','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.id=x.obra_id AND o.empresa_id=x.empresa_id)) INTO total,divergencias FROM ew_financeiro_interna.previsoes_conclusao_obra x WHERE x.empresa_id=p_empresa_id;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','financeiro','chave','previsao_obra','descricao','Previsões de conclusão vinculadas à obra','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'compras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.ew_compras_solicitacoes s WHERE s.id=x.solicitacao_id AND s.empresa_id=x.empresa_id)) INTO total,divergencias FROM public.ew_compras_pedidos x WHERE x.empresa_id=p_empresa_id AND x.solicitacao_id IS NOT NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','compras','chave','pedido_solicitacao','descricao','Pedidos vinculados à solicitação','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'compras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.ew_compras_cotacoes c WHERE c.id=x.cotacao_id AND c.empresa_id=x.empresa_id)) INTO total,divergencias FROM public.ew_compras_pedidos x WHERE x.empresa_id=p_empresa_id AND x.cotacao_id IS NOT NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','compras','chave','pedido_cotacao','descricao','Pedidos vinculados à cotação','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'compras.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.ew_compras_pedidos p WHERE p.id=x.pedido_id AND p.empresa_id=x.empresa_id AND p.status<>'CANCELADO' AND p.cancelado_em IS NULL)) INTO total,divergencias FROM public.ew_compras_recebimentos x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','compras','chave','recebimento_pedido','descricao','Recebimentos ativos vinculados a pedidos ativos','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'compras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.ew_compras_solicitacoes s WHERE s.id=x.solicitacao_id AND s.empresa_id=x.empresa_id)) INTO total,divergencias FROM public.ew_compras_cotacoes x WHERE x.empresa_id=p_empresa_id AND x.solicitacao_id IS NOT NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','compras','chave','cotacao_solicitacao','descricao','Cotações vinculadas à solicitação','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE x.saldo<0) INTO total,divergencias FROM (SELECT min(m.id::text) AS referencia,m.local_estoque,sum(m.quantidade_delta) AS saldo FROM public.ew_insumos_movimentos m WHERE m.empresa_id=p_empresa_id GROUP BY m.obra_id,m.insumo_id,m.local_estoque) x WHERE true;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','estoque','chave','insumo_saldo_negativo','descricao','Saldos de vidros e outros insumos','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'liberacoes.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE x.qtd_liberada<0 OR x.qtd_fabricada<0 OR x.qtd_liberada>x.quantidade OR x.qtd_fabricada>x.quantidade) INTO total,divergencias FROM public.esquadrias x WHERE x.empresa_id=p_empresa_id;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','producao','chave','quantidades_limites','descricao','Quantidades liberadas e fabricadas dentro do contratado','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'liberacoes.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.liberacoes_corte l JOIN public.esquadrias e ON e.id=l.esquadria_id WHERE l.id=x.liberacao_id AND l.cancelado_em IS NULL AND e.empresa_id=x.empresa_id AND e.obra_id=x.obra_id AND e.id=x.esquadria_id)) INTO total,divergencias FROM ew_financeiro_interna.rateios_industriais x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','integracao','chave','rateio_liberacao','descricao','Rateios industriais vinculados a liberações ativas','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos t WHERE t.empresa_id=x.empresa_id AND t.id=x.titulo_id AND t.cancelado_em IS NULL)) INTO total,divergencias FROM ew_financeiro_interna.rateios_industriais x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','financeiro','chave','rateio_titulo','descricao','Rateios industriais vinculados a títulos ativos','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.ew_obra_faturamentos f WHERE f.id=x.faturamento_id AND f.empresa_id=x.empresa_id AND f.obra_id=x.obra_id AND f.cancelado_em IS NULL)) INTO total,divergencias FROM ew_financeiro_interna.reconhecimento_material x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','financeiro','chave','reconhecimento_faturamento','descricao','Reconhecimento de materiais vinculado a faturamento ativo','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM public.ew_estoque_obras_movimentos m WHERE m.id=x.movimento_id AND m.empresa_id=x.empresa_id AND m.obra_id=x.obra_id)) INTO total,divergencias FROM ew_financeiro_interna.reconhecimento_material x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','integracao','chave','reconhecimento_movimento','descricao','Reconhecimento de materiais vinculado ao estoque da obra','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE v.n=0 OR x.valor_total IS DISTINCT FROM v.total) INTO total,divergencias FROM public.ew_obra_faturamentos x CROSS JOIN LATERAL (SELECT count(*) AS n,coalesce(sum(i.valor_total),0) AS total FROM public.ew_obra_faturamentos_itens i WHERE i.empresa_id=x.empresa_id AND i.faturamento_id=x.id) v WHERE x.empresa_id=p_empresa_id AND x.status='emitido' AND x.cancelado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','financeiro','chave','faturamento_total_itens','descricao','Faturamento emitido reconciliado com seus itens','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE x.quantidade IS DISTINCT FROM -m.quantidade_delta) INTO total,divergencias FROM ew_compras_interna.custo_consumos_integrados x JOIN public.ew_estoque_obras_movimentos m ON m.empresa_id=x.empresa_id AND m.id=x.movimento_id WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','integracao','chave','consumo_quantidade_fisica','descricao','Quantidade valorizada de consumo versus movimento físico','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) THEN
   SELECT count(*),count(*) FILTER (WHERE x.quantidade IS DISTINCT FROM v.total) INTO total,divergencias FROM ew_compras_interna.custo_consumos_integrados x CROSS JOIN LATERAL (SELECT coalesce(sum(e.quantidade),0) AS total FROM ew_compras_interna.custo_eventos e WHERE e.empresa_id=x.empresa_id AND e.operacao_id=x.operacao_custo AND e.estornado_em IS NULL) v WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
   resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','integracao','chave','consumo_quantidade_eventos','descricao','Quantidade valorizada de consumo versus eventos de custo','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) THEN
 SELECT count(*),count(*) FILTER (WHERE v.qtd IS DISTINCT FROM x.quantidade) INTO total,divergencias FROM ew_compras_interna.custo_lotes x CROSS JOIN LATERAL (SELECT coalesce(sum(s.quantidade),0) qtd,coalesce(sum(s.custo_centavos),0) cent FROM ew_compras_interna.custo_saldos_fragmentos s WHERE s.empresa_id=x.empresa_id AND s.lote_id=x.lote_id) v WHERE x.empresa_id=p_empresa_id AND x.cancelado_em IS NULL;
 resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','integracao','chave','lote_conservacao_quantidade','descricao','Quantidade do lote de custo versus fragmentos ativos','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) THEN
 SELECT count(*),count(*) FILTER (WHERE v.cent IS DISTINCT FROM x.custo_centavos) INTO total,divergencias FROM ew_compras_interna.custo_lotes x CROSS JOIN LATERAL (SELECT coalesce(sum(s.quantidade),0) qtd,coalesce(sum(s.custo_centavos),0) cent FROM ew_compras_interna.custo_saldos_fragmentos s WHERE s.empresa_id=x.empresa_id AND s.lote_id=x.lote_id) v WHERE x.empresa_id=p_empresa_id AND x.cancelado_em IS NULL;
 resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','integracao','chave','lote_conservacao_centavos','descricao','Custo original do lote versus fragmentos ativos','registros',total,'divergencias',divergencias));
 END IF;
 IF coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) THEN
 SELECT count(*),count(*) FILTER (WHERE NOT EXISTS(SELECT 1 FROM ew_compras_interna.transferencias_fisicas_custo t WHERE t.empresa_id=x.empresa_id AND t.fluxo=x.fluxo AND t.transferencia_id=x.transferencia_id AND t.estado='ATIVA' AND t.quantidade=x.quantidade)) INTO total,divergencias FROM ew_compras_interna.custo_transferencias_integradas x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL;
 resultados:=resultados||jsonb_build_array(jsonb_build_object('grupo','integracao','chave','transferencia_quantidade_fisica','descricao','Transferência valorizada versus transferência física ativa','registros',total,'divergencias',divergencias));
 END IF;
 RETURN jsonb_build_object('empresa_id',p_empresa_id,'consultado_em',statement_timestamp(),'verificacoes',resultados,'total_previsto',36);
END; $audit$;

CREATE OR REPLACE FUNCTION ew_auditoria_interna.detalhar(p_empresa_id uuid,p_chave text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $audit$
DECLARE itens jsonb; mais boolean;
BEGIN
 IF auth.uid() IS NULL OR p_empresa_id IS NULL THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 PERFORM public.ew_exigir_sessao_atual();
 IF NOT coalesce(public.ew_pode(p_empresa_id,'auditoria.consultar'),false) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 CASE p_chave
 WHEN 'esquadrias_obra' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.id::text AS referencia,coalesce(x.codigo,'') AS contexto FROM public.esquadrias x WHERE x.empresa_id=p_empresa_id AND (NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.id=x.obra_id AND o.empresa_id=x.empresa_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'movimento_obra' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.id::text AS referencia,coalesce(x.local_estoque,'') AS contexto FROM public.ew_estoque_obras_movimentos x WHERE x.empresa_id=p_empresa_id AND x.obra_id IS NOT NULL AND (NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.id=x.obra_id AND o.empresa_id=x.empresa_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'saldo_negativo' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.referencia AS referencia,concat(coalesce(x.local_estoque,'Sem galpão'),' · Saldo: ',x.saldo,' ',x.unidade) AS contexto FROM (SELECT min(m.id::text) AS referencia,m.local_estoque,m.unidade,sum(m.quantidade_delta) AS saldo FROM public.ew_estoque_obras_movimentos m WHERE m.empresa_id=p_empresa_id GROUP BY m.obra_id,m.local_estoque,m.variacao_id,m.comprimento_mm,m.unidade) x WHERE true AND (x.saldo<0) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'estorno_movimento' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.id::text AS referencia,'Parcela de estorno' AS contexto FROM public.ew_estornos_parcelas x WHERE x.empresa_id=p_empresa_id AND (NOT EXISTS(SELECT 1 FROM public.ew_estoque_obras_movimentos m WHERE m.id=x.movimento_original_id AND m.empresa_id=x.empresa_id) OR NOT EXISTS(SELECT 1 FROM public.ew_estoque_obras_movimentos m WHERE m.id=x.movimento_estorno_id AND m.empresa_id=x.empresa_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'lote_obra' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'liberacoes.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.id::text AS referencia,'Lote de liberação' AS contexto FROM public.ew_liberacoes_lotes x WHERE x.empresa_id=p_empresa_id AND (NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.id=x.obra_id AND o.empresa_id=x.empresa_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'romaneio_obra' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'romaneios.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.id::text AS referencia,coalesce(x.numero,'') AS contexto FROM public.romaneios x WHERE x.empresa_id=p_empresa_id AND (NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.id=x.obra_id AND o.empresa_id=x.empresa_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'romaneio_esquadria' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'romaneios.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.id::text AS referencia,coalesce(x.codigo,'') AS contexto FROM public.romaneios_itens x JOIN public.romaneios r ON r.id=x.romaneio_id WHERE r.empresa_id=p_empresa_id AND x.esquadria_id IS NOT NULL AND (NOT EXISTS(SELECT 1 FROM public.esquadrias e WHERE e.id=x.esquadria_id AND e.empresa_id=r.empresa_id AND e.obra_id=r.obra_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'horas_duplicadas' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'rh.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.referencia AS referencia,concat(x.data_trabalho,' · ',x.n,' registros ativos') AS contexto FROM (SELECT min(h.operacao_id::text) AS referencia,h.data_trabalho,count(*) AS n FROM ew_financeiro_interna.horas_industriais h WHERE h.empresa_id=p_empresa_id AND h.estornado_em IS NULL GROUP BY h.galpao_id,h.data_trabalho) x WHERE true AND (x.n>1) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'custodia_duplicada' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.referencia AS referencia,concat(x.n,' custódias ativas') AS contexto FROM (SELECT min(concat(c.entrega_id,' / ',c.item_id)) AS referencia,count(*) AS n FROM ew_financeiro_interna.ferramentas_custodia c WHERE c.empresa_id=p_empresa_id AND NOT c.cancelada AND c.devolucao_id IS NULL GROUP BY c.item_id) x WHERE true AND (x.n>1) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'custodia_vinculos' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT concat(x.entrega_id,' / ',x.item_id) AS referencia,'Referências registradas na custódia' AS contexto FROM ew_financeiro_interna.ferramentas_custodia x WHERE x.empresa_id=p_empresa_id AND (NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas f WHERE f.id=x.item_id AND f.empresa_id=x.empresa_id) OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_entregas e WHERE e.id=x.entrega_id AND e.empresa_id=x.empresa_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'devolucao_vinculo' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT concat(x.entrega_id,' / ',x.item_id) AS referencia,'Referências registradas na custódia' AS contexto FROM ew_financeiro_interna.ferramentas_custodia x WHERE x.empresa_id=p_empresa_id AND x.devolucao_id IS NOT NULL AND (NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes d WHERE d.empresa_id=x.empresa_id AND d.id=x.devolucao_id AND d.entrega_id=x.entrega_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'entrega_funcionario' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'rh.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.id::text AS referencia,concat('Romaneio ',x.numero) AS contexto FROM ew_financeiro_interna.ferramentas_entregas x WHERE x.empresa_id=p_empresa_id AND (NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.funcionarios_industriais f WHERE f.id=x.funcionario_id AND f.empresa_id=x.empresa_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'baixa_titulo' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.id::text AS referencia,'Baixa financeira' AS contexto FROM ew_financeiro_interna.baixas x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos t WHERE t.id=x.titulo_id AND t.empresa_id=x.empresa_id AND t.cancelado_em IS NULL)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'baixa_excedente' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.referencia AS referencia,concat('Título: ',x.valor_centavos,' centavos · Baixado: ',x.baixado,' centavos') AS contexto FROM (SELECT t.id::text AS referencia,t.valor_centavos, sum(b.valor_centavos) AS baixado FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.baixas b ON b.empresa_id=t.empresa_id AND b.titulo_id=t.id AND b.estornado_em IS NULL WHERE t.empresa_id=p_empresa_id AND t.cancelado_em IS NULL GROUP BY t.id,t.valor_centavos) x WHERE true AND (x.baixado>x.valor_centavos) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'apropriacao_vinculo' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.id::text AS referencia,'Apropriação' AS contexto FROM ew_financeiro_interna.apropriacoes_obra x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.id=x.obra_id AND o.empresa_id=x.empresa_id) OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos t WHERE t.id=x.titulo_id AND t.empresa_id=x.empresa_id AND t.cancelado_em IS NULL)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'manutencao_titulo' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.id::text AS referencia,'Conciliação' AS contexto FROM ew_financeiro_interna.manutencao_conciliacoes x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos t WHERE t.id=x.titulo_id AND t.empresa_id=x.empresa_id AND t.cancelado_em IS NULL)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'consumo_estoque' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) AND coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.operacao_custo::text AS referencia,'Operação de custo' AS contexto FROM ew_compras_interna.custo_consumos_integrados x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (NOT EXISTS(SELECT 1 FROM public.ew_estoque_obras_movimentos m WHERE m.empresa_id=x.empresa_id AND m.id=x.movimento_id) OR NOT EXISTS(SELECT 1 FROM ew_compras_interna.custo_eventos e WHERE e.empresa_id=x.empresa_id AND e.operacao_id=x.operacao_custo AND e.estornado_em IS NULL)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'transferencia_custo' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) AND coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.operacao_custo::text AS referencia,'Operação de custo' AS contexto FROM ew_compras_interna.custo_transferencias_integradas x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (NOT EXISTS(SELECT 1 FROM ew_compras_interna.custo_eventos e WHERE e.empresa_id=x.empresa_id AND e.operacao_id=x.operacao_custo AND e.estornado_em IS NULL)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'faturamento_esquadria' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.id::text AS referencia,'Item faturado' AS contexto FROM public.ew_obra_faturamentos_itens x WHERE x.empresa_id=p_empresa_id AND (NOT EXISTS(SELECT 1 FROM public.ew_obra_faturamentos f JOIN public.esquadrias e ON e.id=x.esquadria_id AND e.empresa_id=f.empresa_id AND e.obra_id=f.obra_id WHERE f.id=x.faturamento_id AND f.empresa_id=x.empresa_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'previsao_obra' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb)
   INTO itens FROM (SELECT x.id::text AS referencia,'Previsão de conclusão' AS contexto FROM ew_financeiro_interna.previsoes_conclusao_obra x WHERE x.empresa_id=p_empresa_id AND (NOT EXISTS(SELECT 1 FROM public.obras o WHERE o.id=x.obra_id AND o.empresa_id=x.empresa_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'pedido_solicitacao' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'compras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.id::text AS referencia,concat('Pedido ',x.numero) AS contexto FROM public.ew_compras_pedidos x WHERE x.empresa_id=p_empresa_id AND x.solicitacao_id IS NOT NULL AND (NOT EXISTS(SELECT 1 FROM public.ew_compras_solicitacoes s WHERE s.id=x.solicitacao_id AND s.empresa_id=x.empresa_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'pedido_cotacao' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'compras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.id::text AS referencia,concat('Pedido ',x.numero) AS contexto FROM public.ew_compras_pedidos x WHERE x.empresa_id=p_empresa_id AND x.cotacao_id IS NOT NULL AND (NOT EXISTS(SELECT 1 FROM public.ew_compras_cotacoes c WHERE c.id=x.cotacao_id AND c.empresa_id=x.empresa_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'recebimento_pedido' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'compras.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.id::text AS referencia,concat('Recebimento · ',x.galpao) AS contexto FROM public.ew_compras_recebimentos x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (NOT EXISTS(SELECT 1 FROM public.ew_compras_pedidos p WHERE p.id=x.pedido_id AND p.empresa_id=x.empresa_id AND p.status<>'CANCELADO' AND p.cancelado_em IS NULL)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'cotacao_solicitacao' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'compras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.id::text AS referencia,'Cotação' AS contexto FROM public.ew_compras_cotacoes x WHERE x.empresa_id=p_empresa_id AND x.solicitacao_id IS NOT NULL AND (NOT EXISTS(SELECT 1 FROM public.ew_compras_solicitacoes s WHERE s.id=x.solicitacao_id AND s.empresa_id=x.empresa_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'insumo_saldo_negativo' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.referencia AS referencia,concat(x.local_estoque,' · Saldo: ',x.saldo) AS contexto FROM (SELECT min(m.id::text) AS referencia,m.local_estoque,sum(m.quantidade_delta) AS saldo FROM public.ew_insumos_movimentos m WHERE m.empresa_id=p_empresa_id GROUP BY m.obra_id,m.insumo_id,m.local_estoque) x WHERE true AND (x.saldo<0) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'quantidades_limites' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'liberacoes.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.id::text AS referencia,concat(x.codigo,' · Previsto: ',x.quantidade,' · Liberado: ',x.qtd_liberada,' · Fabricado: ',x.qtd_fabricada) AS contexto FROM public.esquadrias x WHERE x.empresa_id=p_empresa_id AND (x.qtd_liberada<0 OR x.qtd_fabricada<0 OR x.qtd_liberada>x.quantidade OR x.qtd_fabricada>x.quantidade) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'rateio_liberacao' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'liberacoes.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.id::text AS referencia,'Rateio industrial' AS contexto FROM ew_financeiro_interna.rateios_industriais x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (NOT EXISTS(SELECT 1 FROM public.liberacoes_corte l JOIN public.esquadrias e ON e.id=l.esquadria_id WHERE l.id=x.liberacao_id AND l.cancelado_em IS NULL AND e.empresa_id=x.empresa_id AND e.obra_id=x.obra_id AND e.id=x.esquadria_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'rateio_titulo' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.id::text AS referencia,'Rateio industrial' AS contexto FROM ew_financeiro_interna.rateios_industriais x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos t WHERE t.empresa_id=x.empresa_id AND t.id=x.titulo_id AND t.cancelado_em IS NULL)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'reconhecimento_faturamento' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.id::text AS referencia,'Reconhecimento de material' AS contexto FROM ew_financeiro_interna.reconhecimento_material x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (NOT EXISTS(SELECT 1 FROM public.ew_obra_faturamentos f WHERE f.id=x.faturamento_id AND f.empresa_id=x.empresa_id AND f.obra_id=x.obra_id AND f.cancelado_em IS NULL)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'reconhecimento_movimento' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.id::text AS referencia,'Reconhecimento de material' AS contexto FROM ew_financeiro_interna.reconhecimento_material x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (NOT EXISTS(SELECT 1 FROM public.ew_estoque_obras_movimentos m WHERE m.id=x.movimento_id AND m.empresa_id=x.empresa_id AND m.obra_id=x.obra_id)) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'faturamento_total_itens' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.id::text AS referencia,concat('Faturado: ',x.valor_total,' · Soma dos itens: ',v.total,' · Itens: ',v.n) AS contexto FROM public.ew_obra_faturamentos x CROSS JOIN LATERAL (SELECT count(*) AS n,coalesce(sum(i.valor_total),0) AS total FROM public.ew_obra_faturamentos_itens i WHERE i.empresa_id=x.empresa_id AND i.faturamento_id=x.id) v WHERE x.empresa_id=p_empresa_id AND x.status='emitido' AND x.cancelado_em IS NULL AND (v.n=0 OR x.valor_total IS DISTINCT FROM v.total) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'consumo_quantidade_fisica' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.movimento_id::text AS referencia,concat('Consumo valorizado: ',x.quantidade,' · Movimento físico: ',-m.quantidade_delta) AS contexto FROM ew_compras_interna.custo_consumos_integrados x JOIN public.ew_estoque_obras_movimentos m ON m.empresa_id=x.empresa_id AND m.id=x.movimento_id WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (x.quantidade IS DISTINCT FROM -m.quantidade_delta) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'consumo_quantidade_eventos' THEN
   IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
   SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
   FROM (SELECT x.movimento_id::text AS referencia,concat('Consumo valorizado: ',x.quantidade,' · Eventos de custo: ',v.total) AS contexto FROM ew_compras_interna.custo_consumos_integrados x CROSS JOIN LATERAL (SELECT coalesce(sum(e.quantidade),0) AS total FROM ew_compras_interna.custo_eventos e WHERE e.empresa_id=x.empresa_id AND e.operacao_id=x.operacao_custo AND e.estornado_em IS NULL) v WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (x.quantidade IS DISTINCT FROM v.total) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'lote_conservacao_quantidade' THEN
 IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
 FROM (SELECT x.lote_id::text AS referencia,concat('Lote: ',x.quantidade,' · Fragmentos ativos: ',v.qtd) AS contexto FROM ew_compras_interna.custo_lotes x CROSS JOIN LATERAL (SELECT coalesce(sum(s.quantidade),0) qtd,coalesce(sum(s.custo_centavos),0) cent FROM ew_compras_interna.custo_saldos_fragmentos s WHERE s.empresa_id=x.empresa_id AND s.lote_id=x.lote_id) v WHERE x.empresa_id=p_empresa_id AND x.cancelado_em IS NULL AND (v.qtd IS DISTINCT FROM x.quantidade) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'lote_conservacao_centavos' THEN
 IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
 FROM (SELECT x.lote_id::text AS referencia,concat('Lote (centavos): ',x.custo_centavos,' · Fragmentos ativos: ',v.cent) AS contexto FROM ew_compras_interna.custo_lotes x CROSS JOIN LATERAL (SELECT coalesce(sum(s.quantidade),0) qtd,coalesce(sum(s.custo_centavos),0) cent FROM ew_compras_interna.custo_saldos_fragmentos s WHERE s.empresa_id=x.empresa_id AND s.lote_id=x.lote_id) v WHERE x.empresa_id=p_empresa_id AND x.cancelado_em IS NULL AND (v.cent IS DISTINCT FROM x.custo_centavos) ORDER BY 1,2 LIMIT 51) q;
 WHEN 'transferencia_quantidade_fisica' THEN
 IF NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false)) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('referencia',q.referencia,'contexto',q.contexto) ORDER BY q.referencia,q.contexto),'[]'::jsonb) INTO itens
 FROM (SELECT concat(x.fluxo,' / ',x.transferencia_id) AS referencia,concat('Transferência valorizada: ',x.quantidade) AS contexto FROM ew_compras_interna.custo_transferencias_integradas x WHERE x.empresa_id=p_empresa_id AND x.estornado_em IS NULL AND (NOT EXISTS(SELECT 1 FROM ew_compras_interna.transferencias_fisicas_custo t WHERE t.empresa_id=x.empresa_id AND t.fluxo=x.fluxo AND t.transferencia_id=x.transferencia_id AND t.estado='ATIVA' AND t.quantidade=x.quantidade)) ORDER BY 1,2 LIMIT 51) q;
 ELSE RAISE EXCEPTION 'Verificação inválida' USING ERRCODE='22023';
 END CASE;
 mais:=jsonb_array_length(itens)>50;
 IF mais THEN itens:=itens-50; END IF;
 RETURN jsonb_build_object('empresa_id',p_empresa_id,'chave',p_chave,'consultado_em',statement_timestamp(),'itens',itens,'limitado',mais);
END; $audit$;

CREATE OR REPLACE FUNCTION ew_auditoria_interna.listar(p_empresa_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $audit$
DECLARE uid uuid:=auth.uid(); gestor boolean; permitidas text[]; dados jsonb;
BEGIN
 IF uid IS NULL OR p_empresa_id IS NULL THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 PERFORM public.ew_exigir_sessao_atual();
 IF NOT coalesce(public.ew_pode(p_empresa_id,'auditoria.consultar'),false) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 gestor:=coalesce(public.ew_pode(p_empresa_id,'usuarios.gerenciar'),false);
 permitidas:=ARRAY(SELECT chave FROM (VALUES
 ('esquadrias_obra',(coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('movimento_obra',(coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('saldo_negativo',(coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false))),
 ('estorno_movimento',(coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false))),
 ('lote_obra',(coalesce(public.ew_pode(p_empresa_id,'liberacoes.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('romaneio_obra',(coalesce(public.ew_pode(p_empresa_id,'romaneios.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('romaneio_esquadria',(coalesce(public.ew_pode(p_empresa_id,'romaneios.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('horas_duplicadas',(coalesce(public.ew_pode(p_empresa_id,'rh.consultar'),false))),
 ('custodia_duplicada',(coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false))),
 ('custodia_vinculos',(coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false))),
 ('devolucao_vinculo',(coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false))),
 ('entrega_funcionario',(coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'rh.consultar'),false))),
 ('baixa_titulo',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false))),
 ('baixa_excedente',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false))),
 ('apropriacao_vinculo',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('manutencao_titulo',(coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false))),
 ('consumo_estoque',(coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) AND coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false))),
 ('transferencia_custo',(coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) AND coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false))),
 ('faturamento_esquadria',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('previsao_obra',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)))
,
 ('pedido_solicitacao',(coalesce(public.ew_pode(p_empresa_id,'compras.consultar'),false))),
 ('pedido_cotacao',(coalesce(public.ew_pode(p_empresa_id,'compras.consultar'),false))),
 ('recebimento_pedido',(coalesce(public.ew_pode(p_empresa_id,'compras.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false))),
 ('cotacao_solicitacao',(coalesce(public.ew_pode(p_empresa_id,'compras.consultar'),false))),
 ('insumo_saldo_negativo',(coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false))),
 ('quantidades_limites',(coalesce(public.ew_pode(p_empresa_id,'liberacoes.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)))
,
 ('rateio_liberacao',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'liberacoes.consultar'),false))),
 ('rateio_titulo',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false))),
 ('reconhecimento_faturamento',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('reconhecimento_movimento',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)))
,
 ('faturamento_total_itens',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('consumo_quantidade_fisica',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false))),
 ('consumo_quantidade_eventos',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false)))
,
 ('lote_conservacao_quantidade',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false))),
 ('lote_conservacao_centavos',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false))),
 ('transferencia_quantidade_fisica',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false)))
 ) AS v(chave,permitida) WHERE permitida);
 SELECT coalesce(jsonb_agg(jsonb_build_object('operacao_id',h.operacao_id,'usuario_id',h.usuario_id,'consultado_em',h.consultado_em,'verificacoes',h.visiveis) ORDER BY h.consultado_em DESC,h.operacao_id),'[]'::jsonb) INTO dados
 FROM (
 SELECT a.operacao_id,a.usuario_id,a.consultado_em,v.visiveis
 FROM ew_auditoria_interna.historico a
 CROSS JOIN LATERAL (SELECT jsonb_agg(x ORDER BY x->>'chave') AS visiveis FROM jsonb_array_elements(a.verificacoes) x WHERE x->>'chave'=ANY(permitidas)) v
 WHERE a.empresa_id=p_empresa_id AND (gestor OR a.usuario_id=uid) AND v.visiveis IS NOT NULL
 ORDER BY a.consultado_em DESC,a.operacao_id LIMIT 30
 ) h;
 RETURN jsonb_build_object('empresa_id',p_empresa_id,'historico',dados,'escopo',CASE WHEN gestor THEN 'empresa' ELSE 'proprio' END);
END; $audit$;

CREATE OR REPLACE FUNCTION ew_auditoria_interna.capturar(p_empresa_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $audit$
DECLARE r jsonb; x jsonb; d jsonb; refs jsonb; resultado jsonb:='[]'::jsonb; n integer;
BEGIN
 r:=ew_auditoria_interna.conferir(p_empresa_id);
 FOR x IN SELECT value FROM jsonb_array_elements(r->'verificacoes') LOOP
  n:=(x->>'divergencias')::integer;
  IF x->>'chave' IN ('esquadrias_obra','movimento_obra','estorno_movimento','lote_obra','romaneio_obra','romaneio_esquadria','custodia_vinculos','devolucao_vinculo','entrega_funcionario','baixa_titulo','baixa_excedente','apropriacao_vinculo','manutencao_titulo','faturamento_esquadria','previsao_obra','pedido_solicitacao','pedido_cotacao','recebimento_pedido','cotacao_solicitacao','quantidades_limites','rateio_liberacao','rateio_titulo','reconhecimento_faturamento','reconhecimento_movimento','faturamento_total_itens','consumo_quantidade_fisica','consumo_quantidade_eventos','lote_conservacao_quantidade','lote_conservacao_centavos','transferencia_quantidade_fisica') THEN
   IF n=0 THEN
    x:=x||jsonb_build_object('evidencia_versao',1,'referencias','[]'::jsonb,'evidencia_completa',true);
   ELSIF n<=50 THEN
    d:=ew_auditoria_interna.detalhar(p_empresa_id,x->>'chave');
    SELECT coalesce(jsonb_agg(DISTINCT i->>'referencia' ORDER BY i->>'referencia'),'[]'::jsonb) INTO refs FROM jsonb_array_elements(d->'itens') i WHERE coalesce(i->>'referencia','')<>'';
    IF NOT coalesce((d->>'limitado')::boolean,true) AND jsonb_array_length(refs)=n THEN
     x:=x||jsonb_build_object('evidencia_versao',1,'referencias',refs,'evidencia_completa',true);
    ELSE
     x:=x||jsonb_build_object('evidencia_versao',1,'evidencia_completa',false);
    END IF;
   ELSE
    x:=x||jsonb_build_object('evidencia_versao',1,'evidencia_completa',false);
   END IF;
  END IF;
  resultado:=resultado||jsonb_build_array(x);
 END LOOP;
 RETURN r||jsonb_build_object('verificacoes',resultado);
END; $audit$;

CREATE OR REPLACE FUNCTION ew_auditoria_interna.regra_tratamento(p_empresa_id uuid,p_auditoria_id uuid,p_chave text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $audit$
DECLARE r jsonb; x jsonb; setor text;
BEGIN
 -- listar valida sessão, empresa, autoria/gestão e flags setoriais atuais.
 r:=ew_auditoria_interna.listar(p_empresa_id);
 SELECT v INTO x FROM jsonb_array_elements(r->'historico') h CROSS JOIN LATERAL jsonb_array_elements(h->'verificacoes') v
 WHERE h->>'operacao_id'=p_auditoria_id::text AND v->>'chave'=p_chave AND (v->>'divergencias')::bigint>0;
 IF NOT FOUND THEN RAISE EXCEPTION 'Auditoria ou regra indisponível' USING ERRCODE='42501'; END IF;
 setor:=CASE WHEN x->>'grupo'<>'integracao' THEN x->>'grupo'
 WHEN p_chave='entrega_funcionario' THEN 'ferramentas'
 WHEN p_chave='manutencao_titulo' THEN 'financeiro'
 WHEN p_chave IN ('consumo_estoque','transferencia_custo','rateio_liberacao','reconhecimento_movimento','consumo_quantidade_fisica','consumo_quantidade_eventos','lote_conservacao_quantidade','lote_conservacao_centavos','transferencia_quantidade_fisica') THEN 'financeiro'
 ELSE 'integracao' END;
 RETURN jsonb_build_object('setor',setor,'chave',p_chave,'descricao',x->>'descricao');
END; $audit$;

CREATE OR REPLACE FUNCTION ew_auditoria_interna.flags_regra(p_chave text) RETURNS text[]
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path TO '' AS $audit$
 SELECT flags FROM (VALUES
('esquadrias_obra',ARRAY['auditoria.consultar','obras.consultar']),
('movimento_obra',ARRAY['auditoria.consultar','estoque.consultar','obras.consultar']),
('saldo_negativo',ARRAY['auditoria.consultar','estoque.consultar']),
('estorno_movimento',ARRAY['auditoria.consultar','estoque.consultar']),
('lote_obra',ARRAY['auditoria.consultar','liberacoes.consultar','obras.consultar']),
('romaneio_obra',ARRAY['auditoria.consultar','romaneios.consultar','obras.consultar']),
('romaneio_esquadria',ARRAY['auditoria.consultar','romaneios.consultar','obras.consultar']),
('horas_duplicadas',ARRAY['auditoria.consultar','rh.consultar']),
('custodia_duplicada',ARRAY['auditoria.consultar','ferramentas.consultar']),
('custodia_vinculos',ARRAY['auditoria.consultar','ferramentas.consultar']),
('devolucao_vinculo',ARRAY['auditoria.consultar','ferramentas.consultar']),
('entrega_funcionario',ARRAY['auditoria.consultar','ferramentas.consultar','rh.consultar']),
('baixa_titulo',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros']),
('baixa_excedente',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros']),
('apropriacao_vinculo',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','obras.consultar']),
('manutencao_titulo',ARRAY['auditoria.consultar','ferramentas.consultar','financeiro.consultar','relatorios.financeiros']),
('consumo_estoque',ARRAY['auditoria.consultar','estoque.consultar','compras.consultar_valores','financeiro.consultar','relatorios.financeiros']),
('transferencia_custo',ARRAY['auditoria.consultar','estoque.consultar','compras.consultar_valores','financeiro.consultar','relatorios.financeiros']),
('faturamento_esquadria',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','obras.consultar']),
('previsao_obra',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','obras.consultar']),
('pedido_solicitacao',ARRAY['auditoria.consultar','compras.consultar']),
('pedido_cotacao',ARRAY['auditoria.consultar','compras.consultar']),
('recebimento_pedido',ARRAY['auditoria.consultar','compras.consultar','estoque.consultar']),
('cotacao_solicitacao',ARRAY['auditoria.consultar','compras.consultar']),
('insumo_saldo_negativo',ARRAY['auditoria.consultar','estoque.consultar']),
('quantidades_limites',ARRAY['auditoria.consultar','liberacoes.consultar','obras.consultar']),
('rateio_liberacao',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','obras.consultar','liberacoes.consultar']),
('rateio_titulo',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros']),
('reconhecimento_faturamento',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','obras.consultar']),
('reconhecimento_movimento',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','estoque.consultar','obras.consultar']),
('faturamento_total_itens',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','obras.consultar']),
('consumo_quantidade_fisica',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','estoque.consultar','compras.consultar_valores']),
('consumo_quantidade_eventos',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','estoque.consultar','compras.consultar_valores'])
,
 ('lote_conservacao_quantidade',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','estoque.consultar','compras.consultar_valores']),
 ('lote_conservacao_centavos',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','estoque.consultar','compras.consultar_valores']),
 ('transferencia_quantidade_fisica',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','estoque.consultar','compras.consultar_valores'])
 ) v(chave,flags) WHERE chave=p_chave;
$audit$;
