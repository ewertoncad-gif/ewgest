BEGIN;
CREATE OR REPLACE FUNCTION public.ew_ferramentas_ocorrencias_consultar(p_empresa_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.consultar');
 RETURN jsonb_build_object(
 'estados',(SELECT coalesce(jsonb_object_agg(f.id,ew_financeiro_interna.ferramenta_estado(f.empresa_id,f.id)),'{}') FROM ew_financeiro_interna.ferramentas f WHERE f.empresa_id=p_empresa_id),
 'historico',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'item_id',o.item_id,'codigo',f.codigo,'nome',f.nome,'local',g.nome,'estado',o.estado,'estornado',NOT (NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL)),'motivo',o.motivo,'criado_em',o.criado_em,'entrega_id',o.entrega_id,'custo_centavos',CASE WHEN public.ew_pode(p_empresa_id,'ferramentas.ocorrencias') THEN o.custo_centavos ELSE NULL END) ORDER BY o.sequencia DESC),'[]') FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=o.empresa_id AND f.id=o.item_id LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=o.empresa_id AND g.id=o.local_id WHERE o.empresa_id=p_empresa_id));
END $$;


COMMIT;
