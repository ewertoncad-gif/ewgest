-- PROPOSTA de lastro alternativo, exclusivamente para revisão e fixture. Não aplicar sem homologação.
CREATE OR REPLACE FUNCTION public.cancelar_romaneio_com_estorno(p_romaneio_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_uid uuid:=auth.uid();
 v_header public.romaneios%rowtype;
 v_esq record;v_fat record;v_area_unit numeric;v_lastro numeric;
 v_expected integer;v_updated integer;v_materal record;v_movimento uuid;v_materiais integer:=0;
 v_motivo text:=btrim(coalesce(p_motivo,''));
BEGIN
 PERFORM public.ew_exigir_permissao('romaneios.cancelar');
  PERFORM public.ew_exigir_sessao_atual();
 IF v_uid IS NULL OR p_romaneio_id IS NULL THEN RAISE EXCEPTION 'Entre no EWGEST e escolha um romaneio.'; END IF;
 IF length(v_motivo) NOT BETWEEN 10 AND 400 THEN
  RAISE EXCEPTION 'Informe um motivo de cancelamento com 10 a 400 caracteres.';
 END IF;
 SELECT * INTO v_header FROM public.romaneios WHERE id=p_romaneio_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Romaneio não encontrado.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_empresas ue
  WHERE ue.empresa_id=v_header.empresa_id AND ue.usuario_id=v_uid AND public.ew_pode(v_header.empresa_id,'romaneios.cancelar')) THEN
   RAISE EXCEPTION 'Apenas um administrador pode cancelar romaneios.';
 END IF;
 IF v_header.status='cancelado' THEN RAISE EXCEPTION 'Este romaneio já foi cancelado.'; END IF;
 -- Mesmos bloqueios de esquadria usados pelo registrador de saídas.
 PERFORM 1 FROM public.esquadrias e
 JOIN public.romaneios_itens ri ON ri.esquadria_id=e.id
 WHERE ri.romaneio_id=p_romaneio_id
 ORDER BY e.id FOR UPDATE OF e;
 -- Verificar o saldo que permanecerá expedido, por esquadria e categoria.
 -- Os bloqueios das esquadrias acima são compartilhados com a emissão.
 FOR v_esq IN SELECT DISTINCT e.id,e.quantidade,e.largura_mm,e.altura_mm
   FROM public.esquadrias e JOIN public.romaneios_itens ri ON ri.esquadria_id=e.id
   WHERE ri.romaneio_id=p_romaneio_id AND ri.natureza='esquadria'
     AND e.empresa_id=v_header.empresa_id AND e.obra_id=v_header.obra_id
   ORDER BY e.id
 LOOP
   IF NOT EXISTS(SELECT 1 FROM public.ew_obra_faturamentos_itens fi
      JOIN public.ew_obra_faturamentos f ON f.id=fi.faturamento_id AND f.empresa_id=fi.empresa_id
      WHERE fi.esquadria_id=v_esq.id AND f.empresa_id=v_header.empresa_id
      AND f.obra_id=v_header.obra_id AND f.status='emitido') THEN CONTINUE;END IF;
   v_area_unit:=v_esq.largura_mm::numeric*v_esq.altura_mm::numeric/1000000;
   IF v_area_unit IS NULL OR v_area_unit<=0 OR v_esq.quantidade IS NULL OR v_esq.quantidade<=0 THEN
    RAISE EXCEPTION 'Lastro financeiro inconsistente: dimensões ou quantidade inválidas.';END IF;
   IF EXISTS(SELECT 1 FROM public.romaneios_itens ri JOIN public.romaneios rr ON rr.id=ri.romaneio_id
     LEFT JOIN public.esquadrias_saida_config cfg ON cfg.esquadria_id=ri.esquadria_id
     WHERE ri.esquadria_id=v_esq.id AND rr.empresa_id=v_header.empresa_id AND rr.obra_id=v_header.obra_id
       AND rr.id<>p_romaneio_id AND rr.status='emitido' AND rr.cancelado_em IS NULL AND ri.natureza='esquadria'
       AND (ri.quantidade IS NULL OR ri.quantidade<=0 OR
         (ri.composicao_revisao_id IS NOT NULL AND (ri.equivalente_expedido IS NULL OR ri.equivalente_expedido<=0)) OR
         (ri.composicao_revisao_id IS NULL AND (ri.tipo_saida IS NULL OR ri.tipo_saida NOT IN ('completo','marco','folha') OR
            (ri.tipo_saida='folha' AND (cfg.folhas_por_unidade IS NULL OR cfg.folhas_por_unidade NOT BETWEEN 1 AND 12)))))
   ) THEN RAISE EXCEPTION 'Lastro financeiro inconsistente: confira a composição das saídas restantes.';END IF;
   SELECT coalesce(sum(CASE WHEN ri.composicao_revisao_id IS NOT NULL THEN ri.equivalente_expedido
    ELSE CASE ri.tipo_saida WHEN 'completo' THEN ri.quantidade::numeric WHEN 'marco' THEN ri.quantidade::numeric/2
       WHEN 'folha' THEN ri.quantidade::numeric/(2*cfg.folhas_por_unidade) ELSE 0 END END),0)
    INTO v_lastro
    FROM public.romaneios_itens ri JOIN public.romaneios rr ON rr.id=ri.romaneio_id
    LEFT JOIN public.esquadrias_saida_config cfg ON cfg.esquadria_id=ri.esquadria_id
    WHERE ri.esquadria_id=v_esq.id AND rr.empresa_id=v_header.empresa_id AND rr.obra_id=v_header.obra_id
      AND rr.id<>p_romaneio_id AND rr.status='emitido' AND rr.cancelado_em IS NULL AND ri.natureza='esquadria';
   v_lastro:=least(v_lastro,v_esq.quantidade);
   FOR v_fat IN SELECT f.categoria,sum(fi.quantidade) qtd,
     sum(coalesce(fi.area_m2,fi.quantidade*v_area_unit)) area,
     bool_or(fi.area_m2 IS NULL) legado
     FROM public.ew_obra_faturamentos_itens fi JOIN public.ew_obra_faturamentos f
       ON f.id=fi.faturamento_id AND f.empresa_id=fi.empresa_id
     WHERE fi.esquadria_id=v_esq.id AND f.empresa_id=v_header.empresa_id
       AND f.obra_id=v_header.obra_id AND f.status='emitido' GROUP BY f.categoria
   LOOP
    IF v_fat.area IS NULL OR v_fat.qtd IS NULL OR v_fat.area<=0 OR v_fat.qtd<=0 OR
       round(v_fat.area,6)>round(v_lastro*v_area_unit,6) OR (v_fat.legado AND v_fat.qtd>v_lastro)
    THEN RAISE EXCEPTION 'Estorne os faturamentos ativos: lastro insuficiente após cancelamento (%).',v_fat.categoria;END IF;
   END LOOP;
 END LOOP;
 -- Um item com vínculo inconsistente não pode escapar do cálculo.
 IF EXISTS(SELECT 1 FROM public.romaneios_itens ri LEFT JOIN public.esquadrias e ON e.id=ri.esquadria_id
   WHERE ri.romaneio_id=p_romaneio_id AND ri.natureza='esquadria'
   AND (e.id IS NULL OR e.empresa_id IS DISTINCT FROM v_header.empresa_id OR e.obra_id IS DISTINCT FROM v_header.obra_id))
 THEN RAISE EXCEPTION 'Lastro financeiro inconsistente: vínculo de esquadria inválido.';END IF;
 SELECT count(*) INTO v_expected FROM public.romaneios_itens ri
 WHERE ri.romaneio_id=p_romaneio_id AND ri.natureza='esquadria';
 IF EXISTS(
  SELECT 1 FROM public.romaneios_itens ri
  LEFT JOIN public.saidas_producao s ON s.id=ri.saida_producao_id
  WHERE ri.romaneio_id=p_romaneio_id AND ri.natureza='esquadria'
    AND (s.id IS NULL OR s.cancelado_em IS NOT NULL OR s.esquadria_id IS DISTINCT FROM ri.esquadria_id
      OR s.tipo IS DISTINCT FROM ri.tipo_saida OR s.quantidade IS DISTINCT FROM ri.quantidade
      OR s.composicao_revisao_id IS DISTINCT FROM ri.composicao_revisao_id OR s.componente_id IS DISTINCT FROM ri.componente_id OR s.equivalente_expedido IS DISTINCT FROM ri.equivalente_expedido)
 ) THEN RAISE EXCEPTION 'Os movimentos não coincidem com o romaneio. Solicite revisão técnica antes do estorno.'; END IF;
 UPDATE public.saidas_producao s
 SET cancelado_em=now(),cancelado_por=v_uid
 WHERE s.id IN (
  SELECT ri.saida_producao_id FROM public.romaneios_itens ri
  WHERE ri.romaneio_id=p_romaneio_id AND ri.natureza='esquadria'
 ) AND s.cancelado_em IS NULL;
 GET DIAGNOSTICS v_updated=ROW_COUNT;
 IF v_updated<>v_expected THEN RAISE EXCEPTION 'Estorno incompleto. Nenhum registro foi alterado.'; END IF;
 -- A devolução física deve ser confirmada na interface antes de cancelar.
 -- O estoque é recomposto com um movimento de ESTORNO rastreável, não com DELETE.
 FOR v_materal IN
   SELECT x.id AS vinculo_id,m.id AS mov_id,m.empresa_id,m.obra_id,m.variacao_id,
    m.comprimento_mm,m.unidade,m.quantidade_delta,m.local_estoque,m.origem,x.estorno_movimento_id
   FROM public.ew_romaneios_materiais_saidas x
   JOIN public.ew_estoque_obras_movimentos m ON m.id=x.movimento_id
   WHERE x.romaneio_id=p_romaneio_id ORDER BY x.id FOR UPDATE OF x
 LOOP
   IF v_materal.origem<>'SAIDA_OBRA' OR v_materal.quantidade_delta>=0
     OR v_materal.estorno_movimento_id IS NOT NULL
     OR EXISTS(SELECT 1 FROM public.ew_estoque_obras_movimentos m
       WHERE m.estorno_de_id=v_materal.mov_id)
     THEN RAISE EXCEPTION 'Material do romaneio já estornado ou inconsistente. Cancelamento suspenso.';END IF;
   PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_materal.obra_id::text||'|'||v_materal.variacao_id::text||'|'||
    coalesce(v_materal.comprimento_mm::text,'-')||'|'||v_materal.unidade,34777));
   INSERT INTO public.ew_estoque_obras_movimentos
     (empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,
      origem,operacao_id,observacao,usuario_id,local_estoque,estorno_de_id)
   VALUES(v_materal.empresa_id,v_materal.obra_id,v_materal.variacao_id,
      v_materal.comprimento_mm,v_materal.unidade,-v_materal.quantidade_delta,
      'ESTORNO',gen_random_uuid(),'Devolução física confirmada no cancelamento de romaneio '||
      v_header.numero||'. Motivo: '||v_motivo,v_uid,v_materal.local_estoque,v_materal.mov_id)
   RETURNING id INTO v_movimento;
   UPDATE public.ew_romaneios_materiais_saidas
     SET estorno_movimento_id=v_movimento WHERE id=v_materal.vinculo_id;
   v_materiais:=v_materiais+1;
 END LOOP;
 UPDATE public.romaneios SET status='cancelado',cancelado_em=now(),
  cancelado_por=v_uid,motivo_cancelamento=v_motivo WHERE id=p_romaneio_id;
 RETURN pg_catalog.jsonb_build_object('id',p_romaneio_id,'numero',v_header.numero,
  'status','cancelado','saidas_estornadas',v_updated,'materiais_devolvidos',v_materiais,
  'historico_preservado',true);
END;$function$;
