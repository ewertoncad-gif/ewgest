BEGIN;
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD COLUMN devolucao_id uuid, ADD FOREIGN KEY(empresa_id,devolucao_id) REFERENCES ew_financeiro_interna.ferramentas_devolucoes(empresa_id,id);
CREATE OR REPLACE FUNCTION public.ew_ferramenta_devolver(p_empresa_id uuid,p_operacao_id uuid,p_entrega_id uuid,p_itens jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a ew_financeiro_interna.ferramentas_devolucoes%ROWTYPE;v jsonb;ids uuid[];n bigint;q int;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.devolver');
 IF p_operacao_id IS NULL OR jsonb_typeof(p_itens) IS DISTINCT FROM 'array' OR jsonb_array_length(p_itens) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Devolução inválida.';END IF;
 SELECT array_agg(id ORDER BY id),jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id',id,'condicao',btrim(condicao),'estado_retorno',estado_retorno)) ORDER BY id) INTO ids,v FROM jsonb_to_recordset(p_itens)x(id uuid,condicao text,estado_retorno text);
 IF array_position(ids,NULL) IS NOT NULL OR (SELECT count(DISTINCT i) FROM unnest(ids)i)<>cardinality(ids) OR EXISTS(SELECT 1 FROM jsonb_to_recordset(v)x(id uuid,condicao text) WHERE length(coalesce(condicao,'')) NOT BETWEEN 2 AND 300) OR EXISTS(SELECT 1 FROM jsonb_to_recordset(v)x(estado_retorno text) WHERE estado_retorno NOT IN ('BOM','AVARIA')) THEN RAISE EXCEPTION 'Informe condição de cada item.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF a.entrega_id IS DISTINCT FROM p_entrega_id OR a.itens IS DISTINCT FROM v THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'numero',a.numero,'estornado',a.estorno_id IS NOT NULL);
 END IF;
 SELECT count(*) INTO q FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND entrega_id=p_entrega_id AND item_id=ANY(ids) AND devolucao_id IS NULL AND NOT cancelada;
 IF q<>cardinality(ids) THEN RAISE EXCEPTION 'Item não pertence à entrega ou já devolvido.';END IF;
 SELECT coalesce(max(numero),0)+1 INTO n FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id;
 INSERT INTO ew_financeiro_interna.ferramentas_devolucoes(empresa_id,id,entrega_id,numero,itens,criado_por) VALUES(p_empresa_id,p_operacao_id,p_entrega_id,n,v,auth.uid());
 UPDATE ew_financeiro_interna.ferramentas_custodia SET devolucao_id=p_operacao_id WHERE empresa_id=p_empresa_id AND entrega_id=p_entrega_id AND item_id=ANY(ids) AND devolucao_id IS NULL AND NOT cancelada;
 -- Avaria confirmada na recepção bloqueia imediatamente nova entrega.
 INSERT INTO ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,id,item_id,estado,motivo,custo_centavos,entrega_id,local_id,criado_por,devolucao_id)
 SELECT p_empresa_id,gen_random_uuid(),x.id,'AVARIA',left('Devolução: '||x.condicao,300),0,p_entrega_id,f.local_id,auth.uid(),p_operacao_id
 FROM jsonb_to_recordset(v)x(id uuid,condicao text,estado_retorno text) JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=p_empresa_id AND f.id=x.id
 WHERE x.estado_retorno='AVARIA';
 RETURN jsonb_build_object('repetido',false,'numero',n);
END $$;
CREATE OR REPLACE FUNCTION public.ew_rh_consultar(p_empresa_id uuid,p_inicio date,p_fim date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.consultar');
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Período inválido.';END IF;
 SELECT jsonb_build_object(
 'locais',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome) ORDER BY nome),'[]') FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND ativo),
 'funcionarios',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'matricula',f.matricula,'nome',f.nome,'funcao',f.funcao,'admissao',f.admissao,'local',g.nome,'desligado_em',CASE WHEN m.evento='DESLIGAMENTO' THEN m.data_evento END,'ferramentas_pendentes',(SELECT count(*) FROM ew_financeiro_interna.ferramentas_entregas en JOIN ew_financeiro_interna.ferramentas_custodia c ON c.empresa_id=en.empresa_id AND c.entrega_id=en.id WHERE en.empresa_id=f.empresa_id AND en.funcionario_id=f.id AND c.devolucao_id IS NULL AND NOT c.cancelada AND en.estorno_id IS NULL)) ORDER BY f.nome,f.id),'[]') FROM ew_financeiro_interna.funcionarios_industriais f LEFT JOIN LATERAL(SELECT evento,data_evento,origem_id,destino_id FROM ew_financeiro_interna.movimentacoes_industriais m WHERE m.empresa_id=f.empresa_id AND m.tipo='FUNCIONARIO' AND m.entidade_id=f.id ORDER BY data_evento DESC LIMIT 1)m ON true LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=f.empresa_id AND g.id=coalesce(m.destino_id,m.origem_id,f.galpao_id) WHERE f.empresa_id=p_empresa_id),
 'horas',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',h.operacao_id,'local',g.nome,'data',h.data_trabalho,'minutos',h.minutos,'motivo',h.motivo,'estornado_em',h.estornado_em) ORDER BY h.data_trabalho DESC,h.operacao_id),'[]') FROM ew_financeiro_interna.horas_industriais h LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=h.empresa_id AND g.id=h.galpao_id WHERE h.empresa_id=p_empresa_id AND h.data_trabalho BETWEEN p_inicio AND p_fim),
 'folhas',CASE WHEN public.ew_pode(p_empresa_id,'rh.folha') THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'local',g.nome,'competencia',f.competencia,'salarios',f.salarios,'encargos',f.encargos,'beneficios',f.beneficios,'referencia',f.referencia,'estornado_em',f.estornado_em) ORDER BY f.competencia DESC,f.id),'[]') FROM ew_financeiro_interna.folhas_industriais f LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=f.empresa_id AND g.id=f.galpao_id WHERE f.empresa_id=p_empresa_id AND f.competencia BETWEEN date_trunc('month',p_inicio::timestamp)::date AND p_fim) ELSE '[]'::jsonb END) INTO r;
 RETURN r;
END $$;
COMMIT;
