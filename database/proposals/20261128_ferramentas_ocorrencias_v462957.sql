BEGIN;
INSERT INTO public.ew_permissoes_catalogo(chave,grupo,descricao,ordem) VALUES
('ferramentas.ocorrencias','Ferramentas','Registrar avarias, manutenção e extravios',50)
ON CONFLICT(chave) DO NOTHING;
INSERT INTO public.ew_niveis_permissoes(empresa_id,nivel,chave,permitido)
SELECT empresa_id,nivel,'ferramentas.ocorrencias',nivel=1 FROM public.ew_niveis_acesso
ON CONFLICT(empresa_id,nivel,chave) DO NOTHING;
-- Não ampliar automaticamente as permissões de funcionários existentes.
CREATE TABLE ew_financeiro_interna.ferramentas_ocorrencias(
 empresa_id uuid NOT NULL,id uuid NOT NULL,item_id uuid NOT NULL,sequencia bigint GENERATED ALWAYS AS IDENTITY,
 estado text NOT NULL CHECK(estado IN ('DISPONIVEL','AVARIA','MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA','EXTRAVIO')),
 motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 300), custo_centavos bigint NOT NULL CHECK(custo_centavos BETWEEN 0 AND 100000000000),
 entrega_id uuid,local_id uuid NOT NULL,criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,id),FOREIGN KEY(empresa_id,item_id) REFERENCES ew_financeiro_interna.ferramentas(empresa_id,id),
 FOREIGN KEY(empresa_id,entrega_id) REFERENCES ew_financeiro_interna.ferramentas_entregas(empresa_id,id)
);
CREATE INDEX ferramentas_ocorrencias_item ON ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,item_id,sequencia DESC);
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas_ocorrencias FROM PUBLIC,anon,authenticated;
CREATE FUNCTION ew_financeiro_interna.ferramenta_estado(p_empresa uuid,p_item uuid) RETURNS text
LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT coalesce((SELECT estado FROM ew_financeiro_interna.ferramentas_ocorrencias WHERE empresa_id=p_empresa AND item_id=p_item ORDER BY sequencia DESC LIMIT 1),'DISPONIVEL')
$$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.ferramenta_estado(uuid,uuid) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION ew_financeiro_interna.ferramenta_guardar_custodia() RETURNS trigger
LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(NEW.empresa_id::text||'|FERRAMENTAS',0));
 IF NEW.devolucao_id IS NULL AND ew_financeiro_interna.ferramenta_estado(NEW.empresa_id,NEW.item_id)<>'DISPONIVEL' THEN
  RAISE EXCEPTION 'Ferramenta bloqueada por ocorrência operacional.';
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.ferramenta_guardar_custodia() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER ferramentas_custodia_bloqueio BEFORE INSERT ON ew_financeiro_interna.ferramentas_custodia FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.ferramenta_guardar_custodia();
CREATE FUNCTION public.ew_ferramenta_ocorrencia(p_empresa_id uuid,p_operacao_id uuid,p_item_id uuid,p_estado text,p_motivo text,p_custo_centavos bigint)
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
 SELECT entrega_id INTO entrega FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=p_empresa_id AND item_id=p_item_id AND devolucao_id IS NULL;
 anterior:=ew_financeiro_interna.ferramenta_estado(p_empresa_id,p_item_id);
 IF anterior=p_estado THEN RAISE EXCEPTION 'Estado já registrado.';END IF;
 IF entrega IS NOT NULL AND p_estado IN ('DISPONIVEL','MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA') THEN RAISE EXCEPTION 'Registre a devolução física antes de liberar ou enviar para manutenção.';END IF;
 IF anterior='EXTRAVIO' AND p_estado NOT IN ('DISPONIVEL','AVARIA') THEN RAISE EXCEPTION 'Registre a recuperação antes da manutenção.';END IF;
 IF p_custo_centavos>0 AND anterior NOT IN ('MANUTENCAO_PREVENTIVA','MANUTENCAO_CORRETIVA') THEN RAISE EXCEPTION 'Custo permitido somente no encerramento da manutenção.';END IF;
 INSERT INTO ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,id,item_id,estado,motivo,custo_centavos,entrega_id,local_id,criado_por)
 VALUES(p_empresa_id,p_operacao_id,p_item_id,p_estado,btrim(p_motivo),p_custo_centavos,entrega,f.local_id,auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $$;
CREATE FUNCTION public.ew_ferramentas_ocorrencias_consultar(p_empresa_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.consultar');
 RETURN jsonb_build_object(
 'estados',(SELECT coalesce(jsonb_object_agg(f.id,ew_financeiro_interna.ferramenta_estado(f.empresa_id,f.id)),'{}') FROM ew_financeiro_interna.ferramentas f WHERE f.empresa_id=p_empresa_id),
 'historico',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'item_id',o.item_id,'codigo',f.codigo,'nome',f.nome,'estado',o.estado,'motivo',o.motivo,'criado_em',o.criado_em,'entrega_id',o.entrega_id,'custo_centavos',CASE WHEN public.ew_pode(p_empresa_id,'ferramentas.ocorrencias') THEN o.custo_centavos ELSE NULL END) ORDER BY o.sequencia DESC),'[]') FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=o.empresa_id AND f.id=o.item_id WHERE o.empresa_id=p_empresa_id));
END $$;
REVOKE ALL ON FUNCTION public.ew_ferramenta_ocorrencia(uuid,uuid,uuid,text,text,bigint),public.ew_ferramentas_ocorrencias_consultar(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ew_ferramenta_ocorrencia(uuid,uuid,uuid,text,text,bigint),public.ew_ferramentas_ocorrencias_consultar(uuid) TO authenticated;
COMMIT;
