-- Central de auditoria: somente leitura e contagens por empresa.
CREATE SCHEMA ew_auditoria_interna;
REVOKE ALL ON SCHEMA ew_auditoria_interna FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA ew_auditoria_interna TO authenticated;
CREATE FUNCTION ew_auditoria_interna.conferir(p_empresa_id uuid)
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
 RETURN jsonb_build_object('empresa_id',p_empresa_id,'consultado_em',statement_timestamp(),'verificacoes',resultados,'total_previsto',20);
END; $audit$;
REVOKE ALL ON FUNCTION ew_auditoria_interna.conferir(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION ew_auditoria_interna.conferir(uuid) TO authenticated;
CREATE FUNCTION public.ew_auditoria_integrada(p_empresa_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $audit$
 SELECT ew_auditoria_interna.conferir(p_empresa_id);
$audit$;
REVOKE ALL ON FUNCTION public.ew_auditoria_integrada(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ew_auditoria_integrada(uuid) TO authenticated;
