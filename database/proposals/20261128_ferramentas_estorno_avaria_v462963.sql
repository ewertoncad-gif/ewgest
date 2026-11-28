BEGIN;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.ferramenta_estado(p_empresa uuid,p_item uuid) RETURNS text
LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT coalesce((SELECT estado FROM ew_financeiro_interna.ferramentas_ocorrencias o WHERE empresa_id=p_empresa AND item_id=p_item AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL) ORDER BY sequencia DESC LIMIT 1),'DISPONIVEL')
$$;

CREATE OR REPLACE FUNCTION public.ew_ferramenta_estornar(p_empresa_id uuid,p_operacao_id uuid,p_tipo text,p_romaneio_id uuid,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a ew_financeiro_interna.ferramentas_estornos%ROWTYPE;e ew_financeiro_interna.ferramentas_entregas%ROWTYPE;d ew_financeiro_interna.ferramentas_devolucoes%ROWTYPE;ids uuid[];
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.estornar');
 IF p_operacao_id IS NULL OR p_romaneio_id IS NULL OR p_tipo IS NULL OR p_tipo NOT IN ('ENTREGA','DEVOLUCAO') OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Estorno inválido.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas_estornos WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.tipo,a.romaneio_id,a.motivo) IS DISTINCT FROM (p_tipo,p_romaneio_id,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 IF p_tipo='ENTREGA' THEN
  SELECT * INTO e FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id AND id=p_romaneio_id;
  IF NOT FOUND OR e.estorno_id IS NOT NULL THEN RAISE EXCEPTION 'Entrega inexistente ou estornada.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND estorno_id IS NULL) THEN RAISE EXCEPTION 'Estorne primeiro as devoluções ativas.';END IF;
  SELECT array_agg(item_id) INTO ids FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND devolucao_id IS NULL AND NOT cancelada;
  IF coalesce(cardinality(ids),0)<>jsonb_array_length(e.itens) THEN RAISE EXCEPTION 'Custódia divergente.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_ocorrencias o WHERE o.empresa_id=p_empresa_id AND o.item_id=ANY(ids) AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL) AND (o.entrega_id=e.id OR o.criado_em>=e.criado_em)) THEN RAISE EXCEPTION 'Há ocorrências posteriores vinculadas aos itens.';END IF;
 ELSE
  SELECT * INTO d FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id AND id=p_romaneio_id;
  IF NOT FOUND OR d.estorno_id IS NOT NULL THEN RAISE EXCEPTION 'Devolução inexistente ou estornada.';END IF;
  SELECT * INTO e FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id AND id=d.entrega_id AND estorno_id IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Entrega original indisponível.';END IF;
  SELECT array_agg(item_id) INTO ids FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND devolucao_id=d.id AND NOT cancelada;
  IF coalesce(cardinality(ids),0)<>jsonb_array_length(d.itens) THEN RAISE EXCEPTION 'Custódia divergente.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_custodia c JOIN ew_financeiro_interna.ferramentas_entregas t ON t.empresa_id=c.empresa_id AND t.id=c.entrega_id WHERE c.empresa_id=p_empresa_id AND c.item_id=ANY(ids) AND t.numero>e.numero AND NOT c.cancelada) THEN RAISE EXCEPTION 'Item já movimentado em entrega posterior.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_ocorrencias o WHERE o.empresa_id=p_empresa_id AND o.item_id=ANY(ids) AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL) AND o.devolucao_id IS DISTINCT FROM d.id AND o.criado_em>=d.criado_em) THEN RAISE EXCEPTION 'Há ocorrências posteriores vinculadas aos itens.';END IF;
 END IF;
 INSERT INTO ew_financeiro_interna.ferramentas_estornos(empresa_id,id,tipo,romaneio_id,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_tipo,p_romaneio_id,btrim(p_motivo),auth.uid());
 IF p_tipo='ENTREGA' THEN
  UPDATE ew_financeiro_interna.ferramentas_entregas SET estorno_id=p_operacao_id WHERE empresa_id=p_empresa_id AND id=e.id;
  UPDATE ew_financeiro_interna.ferramentas_custodia SET cancelada=true WHERE empresa_id=p_empresa_id AND entrega_id=e.id;
 ELSE
  UPDATE ew_financeiro_interna.ferramentas_devolucoes SET estorno_id=p_operacao_id WHERE empresa_id=p_empresa_id AND id=d.id;
  UPDATE ew_financeiro_interna.ferramentas_custodia SET devolucao_id=NULL WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND devolucao_id=d.id;
 END IF;
 RETURN jsonb_build_object('repetido',false);
END $$;

CREATE OR REPLACE FUNCTION public.ew_ferramentas_ocorrencias_consultar(p_empresa_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.consultar');
 RETURN jsonb_build_object(
 'estados',(SELECT coalesce(jsonb_object_agg(f.id,ew_financeiro_interna.ferramenta_estado(f.empresa_id,f.id)),'{}') FROM ew_financeiro_interna.ferramentas f WHERE f.empresa_id=p_empresa_id),
 'historico',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'item_id',o.item_id,'codigo',f.codigo,'nome',f.nome,'estado',o.estado,'estornado',NOT (NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL)),'motivo',o.motivo,'criado_em',o.criado_em,'entrega_id',o.entrega_id,'custo_centavos',CASE WHEN public.ew_pode(p_empresa_id,'ferramentas.ocorrencias') THEN o.custo_centavos ELSE NULL END) ORDER BY o.sequencia DESC),'[]') FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=o.empresa_id AND f.id=o.item_id WHERE o.empresa_id=p_empresa_id));
END $$;

COMMIT;
