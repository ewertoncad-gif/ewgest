-- Detalhe consultivo sob demanda: apenas referências dos registros da empresa; máximo 50 por consulta.
CREATE FUNCTION ew_auditoria_interna.detalhar(p_empresa_id uuid,p_chave text)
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
 ELSE RAISE EXCEPTION 'Verificação inválida' USING ERRCODE='22023';
 END CASE;
 mais:=jsonb_array_length(itens)>50;
 IF mais THEN itens:=itens-50; END IF;
 RETURN jsonb_build_object('empresa_id',p_empresa_id,'chave',p_chave,'consultado_em',statement_timestamp(),'itens',itens,'limitado',mais);
END; $audit$;
REVOKE ALL ON FUNCTION ew_auditoria_interna.detalhar(uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION ew_auditoria_interna.detalhar(uuid,text) TO authenticated;
CREATE FUNCTION public.ew_auditoria_detalhar(p_empresa_id uuid,p_chave text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $audit$
 SELECT ew_auditoria_interna.detalhar(p_empresa_id,p_chave);
$audit$;
REVOKE ALL ON FUNCTION public.ew_auditoria_detalhar(uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ew_auditoria_detalhar(uuid,text) TO authenticated;
