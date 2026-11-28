BEGIN;
INSERT INTO public.ew_permissoes_catalogo(chave,grupo,descricao,ordem) VALUES ('ferramentas.estornar','Ferramentas','Estornar romaneios de ferramentas',60) ON CONFLICT(chave) DO NOTHING;
INSERT INTO public.ew_niveis_permissoes(empresa_id,nivel,chave,permitido) SELECT empresa_id,nivel,'ferramentas.estornar',nivel=1 FROM public.ew_niveis_acesso ON CONFLICT(empresa_id,nivel,chave) DO NOTHING;
CREATE TABLE ew_financeiro_interna.ferramentas_estornos(
 empresa_id uuid NOT NULL,id uuid NOT NULL,tipo text NOT NULL CHECK(tipo IN ('ENTREGA','DEVOLUCAO')),romaneio_id uuid NOT NULL,
 motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 300),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,tipo,romaneio_id)
);
ALTER TABLE ew_financeiro_interna.ferramentas_estornos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_estornos FROM PUBLIC,anon,authenticated;
ALTER TABLE ew_financeiro_interna.ferramentas_entregas ADD COLUMN estorno_id uuid, ADD FOREIGN KEY(empresa_id,estorno_id) REFERENCES ew_financeiro_interna.ferramentas_estornos(empresa_id,id);
ALTER TABLE ew_financeiro_interna.ferramentas_devolucoes ADD COLUMN estorno_id uuid, ADD FOREIGN KEY(empresa_id,estorno_id) REFERENCES ew_financeiro_interna.ferramentas_estornos(empresa_id,id);
ALTER TABLE ew_financeiro_interna.ferramentas_custodia ADD COLUMN cancelada boolean NOT NULL DEFAULT false;
DROP INDEX ew_financeiro_interna.ferramenta_custodia_ativa;
CREATE UNIQUE INDEX ferramenta_custodia_ativa ON ew_financeiro_interna.ferramentas_custodia(empresa_id,item_id) WHERE devolucao_id IS NULL AND NOT cancelada;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_compor_maleta(p_empresa_id uuid,p_maleta_id uuid,p_itens uuid[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.cadastrar');
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 IF p_itens IS NULL OR cardinality(p_itens)>100 OR array_position(p_itens,NULL) IS NOT NULL OR (SELECT count(DISTINCT i) FROM unnest(p_itens)i)<>cardinality(p_itens) THEN RAISE EXCEPTION 'Composição inválida.';END IF;
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=p_maleta_id AND tipo='MALETA') OR EXISTS(SELECT 1 FROM unnest(p_itens)i WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas f WHERE f.empresa_id=p_empresa_id AND f.id=i AND f.tipo<>'MALETA')) THEN RAISE EXCEPTION 'Maleta ou item inválido.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_custodia c WHERE c.empresa_id=p_empresa_id AND c.devolucao_id IS NULL AND NOT c.cancelada AND (c.item_id=p_maleta_id OR c.item_id=ANY(p_itens) OR EXISTS(SELECT 1 FROM ew_financeiro_interna.maleta_itens m WHERE m.empresa_id=c.empresa_id AND m.maleta_id=p_maleta_id AND m.item_id=c.item_id))) THEN RAISE EXCEPTION 'Devolva os componentes antes de alterar a composição.';END IF;
 DELETE FROM ew_financeiro_interna.maleta_itens WHERE empresa_id=p_empresa_id AND maleta_id=p_maleta_id;
 INSERT INTO ew_financeiro_interna.maleta_itens SELECT p_empresa_id,p_maleta_id,i FROM unnest(p_itens)i;
 RETURN jsonb_build_object('ok',true);
END $$;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_entregar(p_empresa_id uuid,p_operacao_id uuid,p_funcionario_id uuid,p_itens uuid[],p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE f ew_financeiro_interna.funcionarios_industriais%ROWTYPE; a ew_financeiro_interna.ferramentas_entregas%ROWTYPE;v jsonb;n bigint;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.entregar');
 IF p_operacao_id IS NULL OR p_itens IS NULL OR cardinality(p_itens) NOT BETWEEN 1 AND 100 OR array_position(p_itens,NULL) IS NOT NULL OR (SELECT count(DISTINCT i) FROM unnest(p_itens)i)<>cardinality(p_itens) OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Entrega inválida.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF a.funcionario_id IS DISTINCT FROM p_funcionario_id OR a.motivo IS DISTINCT FROM btrim(p_motivo) OR (SELECT array_agg((x->>'id')::uuid ORDER BY (x->>'id')::uuid) FROM jsonb_array_elements(a.itens)x) IS DISTINCT FROM (SELECT array_agg(i ORDER BY i) FROM unnest(p_itens)i) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'numero',a.numero,'estornado',a.estorno_id IS NOT NULL);
 END IF;
 SELECT * INTO f FROM ew_financeiro_interna.funcionarios_industriais WHERE empresa_id=p_empresa_id AND id=p_funcionario_id FOR UPDATE;
 IF NOT FOUND OR EXISTS(SELECT 1 FROM ew_financeiro_interna.movimentacoes_industriais WHERE empresa_id=p_empresa_id AND tipo='FUNCIONARIO' AND entidade_id=p_funcionario_id AND evento='DESLIGAMENTO') THEN RAISE EXCEPTION 'Funcionário indisponível.';END IF;
 IF EXISTS(SELECT 1 FROM unnest(p_itens)i WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=i)) OR EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND item_id=ANY(p_itens) AND devolucao_id IS NULL AND NOT cancelada) THEN RAISE EXCEPTION 'Item indisponível ou já entregue.';END IF;
 SELECT jsonb_agg(jsonb_build_object('id',id,'codigo',codigo,'nome',nome,'tipo',tipo) ORDER BY id) INTO v FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=ANY(p_itens);
 SELECT coalesce(max(numero),0)+1 INTO n FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id;
 INSERT INTO ew_financeiro_interna.ferramentas_entregas(empresa_id,id,numero,funcionario_id,funcionario_nome,matricula,itens,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,n,f.id,f.nome,f.matricula,v,btrim(p_motivo),auth.uid());
 INSERT INTO ew_financeiro_interna.ferramentas_custodia(empresa_id,entrega_id,item_id) SELECT p_empresa_id,p_operacao_id,i FROM unnest(p_itens)i;
 RETURN jsonb_build_object('repetido',false,'numero',n);
END $$;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_devolver(p_empresa_id uuid,p_operacao_id uuid,p_entrega_id uuid,p_itens jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a ew_financeiro_interna.ferramentas_devolucoes%ROWTYPE;v jsonb;ids uuid[];n bigint;q int;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.devolver');
 IF p_operacao_id IS NULL OR jsonb_typeof(p_itens) IS DISTINCT FROM 'array' OR jsonb_array_length(p_itens) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Devolução inválida.';END IF;
 SELECT array_agg(id ORDER BY id),jsonb_agg(jsonb_build_object('id',id,'condicao',btrim(condicao)) ORDER BY id) INTO ids,v FROM jsonb_to_recordset(p_itens)x(id uuid,condicao text);
 IF array_position(ids,NULL) IS NOT NULL OR (SELECT count(DISTINCT i) FROM unnest(ids)i)<>cardinality(ids) OR EXISTS(SELECT 1 FROM jsonb_to_recordset(v)x(id uuid,condicao text) WHERE length(coalesce(condicao,'')) NOT BETWEEN 2 AND 300) THEN RAISE EXCEPTION 'Informe condição de cada item.';END IF;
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
 RETURN jsonb_build_object('repetido',false,'numero',n);
END $$;
CREATE OR REPLACE FUNCTION public.ew_ferramentas_consultar(p_empresa_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.consultar');
 SELECT jsonb_build_object(
 'locais',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome) ORDER BY nome),'[]') FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND ativo),
 'funcionarios',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'nome',f.nome,'matricula',f.matricula) ORDER BY f.nome),'[]') FROM ew_financeiro_interna.funcionarios_industriais f WHERE f.empresa_id=p_empresa_id AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.movimentacoes_industriais m WHERE m.empresa_id=f.empresa_id AND m.tipo='FUNCIONARIO' AND m.entidade_id=f.id AND m.evento='DESLIGAMENTO')),
 'itens',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'codigo',f.codigo,'nome',f.nome,'tipo',f.tipo,'local',g.nome,'entrega_id',c.entrega_id,'responsavel',e.funcionario_nome) ORDER BY f.codigo),'[]') FROM ew_financeiro_interna.ferramentas f LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=f.empresa_id AND g.id=f.local_id LEFT JOIN ew_financeiro_interna.ferramentas_custodia c ON c.empresa_id=f.empresa_id AND c.item_id=f.id AND c.devolucao_id IS NULL AND NOT c.cancelada LEFT JOIN ew_financeiro_interna.ferramentas_entregas e ON e.empresa_id=c.empresa_id AND e.id=c.entrega_id WHERE f.empresa_id=p_empresa_id),
 'maletas',(SELECT coalesce(jsonb_agg(jsonb_build_object('maleta_id',maleta_id,'item_id',item_id)),'[]') FROM ew_financeiro_interna.maleta_itens WHERE empresa_id=p_empresa_id),
 'entregas',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'numero',e.numero,'funcionario_nome',e.funcionario_nome,'matricula',e.matricula,'itens',e.itens,'motivo',e.motivo,'criado_em',e.criado_em,'estorno_id',e.estorno_id,'pendentes',(SELECT coalesce(jsonb_agg(c.item_id),'[]') FROM ew_financeiro_interna.ferramentas_custodia c WHERE c.empresa_id=e.empresa_id AND c.entrega_id=e.id AND c.devolucao_id IS NULL AND NOT c.cancelada)) ORDER BY e.numero DESC),'[]') FROM ew_financeiro_interna.ferramentas_entregas e WHERE e.empresa_id=p_empresa_id),
 'estornos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'tipo',tipo,'romaneio_id',romaneio_id,'motivo',motivo,'criado_em',criado_em) ORDER BY criado_em DESC),'[]') FROM ew_financeiro_interna.ferramentas_estornos WHERE empresa_id=p_empresa_id),
 'devolucoes',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'numero',numero,'entrega_id',entrega_id,'itens',itens,'criado_em',criado_em,'estorno_id',estorno_id) ORDER BY numero DESC),'[]') FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id)) INTO r;
 RETURN r;
END $$;
CREATE OR REPLACE FUNCTION public.ew_ferramenta_ocorrencia(p_empresa_id uuid,p_operacao_id uuid,p_item_id uuid,p_estado text,p_motivo text,p_custo_centavos bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a ew_financeiro_interna.ferramentas_ocorrencias%ROWTYPE; f ew_financeiro_interna.ferramentas%ROWTYPE; anterior text; entrega uuid;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.ocorrencias');
 IF p_operacao_id IS NULL OR p_item_id IS NULL OR p_estado IS NULL OR p_estado NOT IN ('DISPONIVEL','AVARIA','MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA','EXTRAVIO')
 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 OR p_custo_centavos IS NULL OR p_custo_centavos NOT BETWEEN 0 AND 100000000000
 OR (p_custo_centavos>0 AND p_estado<>'DISPONIVEL') THEN RAISE EXCEPTION 'Ocorrência inválida; custo efetivo somente no encerramento.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FERRAMENTAS',0));
 SELECT * INTO a FROM ew_financeiro_interna.ferramentas_ocorrencias WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.item_id,a.estado,a.motivo,a.custo_centavos) IS DISTINCT FROM (p_item_id,p_estado,btrim(p_motivo),p_custo_centavos) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 SELECT * INTO f FROM ew_financeiro_interna.ferramentas WHERE empresa_id=p_empresa_id AND id=p_item_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Ferramenta inexistente.';END IF;
 SELECT entrega_id INTO entrega FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND item_id=p_item_id AND devolucao_id IS NULL AND NOT cancelada;
 anterior:=ew_financeiro_interna.ferramenta_estado(p_empresa_id,p_item_id);
 IF anterior=p_estado THEN RAISE EXCEPTION 'Estado já registrado.';END IF;
 IF entrega IS NOT NULL AND p_estado IN ('DISPONIVEL','MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA') THEN RAISE EXCEPTION 'Registre a devolução física antes de liberar ou enviar para manutenção.';END IF;
 IF anterior='EXTRAVIO' AND p_estado NOT IN ('DISPONIVEL','AVARIA') THEN RAISE EXCEPTION 'Registre a recuperação antes da manutenção.';END IF;
 IF p_custo_centavos>0 AND anterior NOT IN ('MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA') THEN RAISE EXCEPTION 'Custo permitido somente no encerramento da manutenção.';END IF;
 INSERT INTO ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,id,item_id,estado,motivo,custo_centavos,entrega_id,local_id,criado_por)
 VALUES(p_empresa_id,p_operacao_id,p_item_id,p_estado,btrim(p_motivo),p_custo_centavos,entrega,f.local_id,auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $$;
CREATE FUNCTION public.ew_ferramenta_estornar(p_empresa_id uuid,p_operacao_id uuid,p_tipo text,p_romaneio_id uuid,p_motivo text)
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
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_ocorrencias o WHERE o.empresa_id=p_empresa_id AND o.item_id=ANY(ids) AND (o.entrega_id=e.id OR o.criado_em>=e.criado_em)) THEN RAISE EXCEPTION 'Há ocorrências posteriores vinculadas aos itens.';END IF;
 ELSE
  SELECT * INTO d FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id AND id=p_romaneio_id;
  IF NOT FOUND OR d.estorno_id IS NOT NULL THEN RAISE EXCEPTION 'Devolução inexistente ou estornada.';END IF;
  SELECT * INTO e FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=p_empresa_id AND id=d.entrega_id AND estorno_id IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Entrega original indisponível.';END IF;
  SELECT array_agg(item_id) INTO ids FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND entrega_id=e.id AND devolucao_id=d.id AND NOT cancelada;
  IF coalesce(cardinality(ids),0)<>jsonb_array_length(d.itens) THEN RAISE EXCEPTION 'Custódia divergente.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_custodia c JOIN ew_financeiro_interna.ferramentas_entregas t ON t.empresa_id=c.empresa_id AND t.id=c.entrega_id WHERE c.empresa_id=p_empresa_id AND c.item_id=ANY(ids) AND t.numero>e.numero AND NOT c.cancelada) THEN RAISE EXCEPTION 'Item já movimentado em entrega posterior.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_ocorrencias o WHERE o.empresa_id=p_empresa_id AND o.item_id=ANY(ids) AND o.criado_em>=d.criado_em) THEN RAISE EXCEPTION 'Há ocorrências posteriores vinculadas aos itens.';END IF;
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
REVOKE ALL ON FUNCTION public.ew_ferramenta_estornar(uuid,uuid,text,uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ew_ferramenta_estornar(uuid,uuid,text,uuid,text) TO authenticated;
COMMIT;
