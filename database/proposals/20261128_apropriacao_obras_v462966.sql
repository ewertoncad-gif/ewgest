BEGIN;
CREATE TABLE ew_financeiro_interna.apropriacoes_obra(
 empresa_id uuid NOT NULL,id uuid NOT NULL,titulo_id uuid NOT NULL,obra_id uuid NOT NULL,classe_versao integer NOT NULL,classe text NOT NULL,
 destino text NOT NULL CHECK(destino IN ('INSTALACAO','DESPESA_OBRA')),competencia date NOT NULL,valor_centavos bigint NOT NULL CHECK(valor_centavos>0),
 motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 estornado_em timestamptz,estornado_por uuid,estorno_id uuid,estorno_motivo text,
 PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,estorno_id)
);
CREATE INDEX apropriacoes_obra_titulo ON ew_financeiro_interna.apropriacoes_obra(empresa_id,titulo_id) WHERE estornado_em IS NULL;
CREATE INDEX apropriacoes_obra_comp ON ew_financeiro_interna.apropriacoes_obra(empresa_id,competencia,obra_id) WHERE estornado_em IS NULL;
ALTER TABLE ew_financeiro_interna.apropriacoes_obra ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.apropriacoes_obra FROM PUBLIC,anon,authenticated;
-- Exclusividade por título entre fabricação e outros destinos. O mesmo bloqueio de linha
-- protege rateios individuais, em lote e apropriações, inclusive simultâneos.
CREATE FUNCTION ew_financeiro_interna.apropriacao_bloquear_rateio() RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=NEW.empresa_id AND id=NEW.titulo_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Título reservado para instalação ou despesas de obra; estorne as apropriações antes de ratear na fabricação.';END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.apropriacao_bloquear_rateio() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER apropriacao_bloqueia_rateio BEFORE INSERT ON ew_financeiro_interna.rateios_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.apropriacao_bloquear_rateio();
CREATE FUNCTION public.ew_apropriacao_obra_criar(p_empresa_id uuid,p_operacao_id uuid,p_titulo_id uuid,p_obra_id uuid,p_versao integer,p_destino text,p_valor_centavos bigint,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;c ew_financeiro_interna.classificacao_atual%ROWTYPE;a ew_financeiro_interna.apropriacoes_obra%ROWTYPE;usado bigint;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_titulo_id IS NULL OR p_obra_id IS NULL OR p_versao IS NULL OR p_destino IS NULL OR p_destino NOT IN ('INSTALACAO','DESPESA_OBRA') OR p_valor_centavos IS NULL OR p_valor_centavos<=0 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Apropriação inválida.';END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Título indisponível.';END IF;
 SELECT * INTO a FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.titulo_id,a.obra_id,a.classe_versao,a.destino,a.valor_centavos,a.motivo) IS DISTINCT FROM (p_titulo_id,p_obra_id,p_versao,p_destino,p_valor_centavos,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'estornado',a.estornado_em IS NOT NULL);
 END IF;
 IF t.cancelado_em IS NOT NULL OR t.tipo<>'PAGAR' OR t.origem_tipo<>'MANUAL' THEN RAISE EXCEPTION 'Título manual ativo a pagar obrigatório.';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.obras WHERE empresa_id=p_empresa_id AND id=p_obra_id) THEN RAISE EXCEPTION 'Obra inexistente.';END IF;
 SELECT * INTO c FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=p_empresa_id AND titulo_id=t.id;
 IF NOT FOUND OR c.versao<>p_versao OR NOT ((p_destino='INSTALACAO' AND c.classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS')) OR (p_destino='DESPESA_OBRA' AND c.classe IN ('DEDUCOES','DESPESA_ADMIN','DESPESA_COMERCIAL','DESPESA_FINANCEIRA','IMPOSTO_LUCRO'))) THEN RAISE EXCEPTION 'Classificação incompatível ou alterada.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Título já reservado ao rateio de fabricação.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL AND classe_versao<>c.versao) THEN RAISE EXCEPTION 'Estorne apropriações da classificação anterior.';END IF;
 SELECT coalesce(sum(valor_centavos),0) INTO usado FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL;
 IF p_valor_centavos>t.valor_centavos-usado THEN RAISE EXCEPTION 'Apropriação supera o saldo do título.';END IF;
 INSERT INTO ew_financeiro_interna.apropriacoes_obra(empresa_id,id,titulo_id,obra_id,classe_versao,classe,destino,competencia,valor_centavos,motivo,criado_por)
 VALUES(p_empresa_id,p_operacao_id,t.id,p_obra_id,c.versao,c.classe,p_destino,t.competencia,p_valor_centavos,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $$;
CREATE FUNCTION public.ew_apropriacao_obra_estornar(p_empresa_id uuid,p_operacao_id uuid,p_apropriacao_id uuid,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a ew_financeiro_interna.apropriacoes_obra%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,true);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_apropriacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Estorno inválido.';END IF;
 SELECT * INTO a FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=p_empresa_id AND id=p_apropriacao_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Apropriação inexistente.';END IF;
 IF a.estornado_em IS NOT NULL THEN
 IF a.estorno_id=p_operacao_id AND a.estorno_motivo=btrim(p_motivo) THEN RETURN jsonb_build_object('repetido',true);END IF;
 RAISE EXCEPTION 'Apropriação já estornada.';
 END IF;
 UPDATE ew_financeiro_interna.apropriacoes_obra SET estornado_em=now(),estornado_por=auth.uid(),estorno_id=p_operacao_id,estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa_id AND id=p_apropriacao_id;
 RETURN jsonb_build_object('repetido',false);
END $$;
CREATE FUNCTION public.ew_rentabilidade_obra_consultar(p_empresa_id uuid,p_inicio date,p_fim date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE base jsonb;resultado jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Período inválido.';END IF;
 base:=public.ew_rateio_industrial_consultar(p_empresa_id,p_inicio,p_fim);
 WITH a AS MATERIALIZED(
 SELECT a.*,t.descricao,coalesce(t.cancelado_em IS NULL AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.competencia=a.competencia AND c.versao=a.classe_versao AND c.classe=a.classe AND t.id IS NOT NULL,false) valido
 FROM ew_financeiro_interna.apropriacoes_obra a LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=a.empresa_id AND t.id=a.titulo_id LEFT JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=a.empresa_id AND c.titulo_id=a.titulo_id
 WHERE a.empresa_id=p_empresa_id AND a.competencia BETWEEN p_inicio AND p_fim
 ), ap AS(
 SELECT obra_id,coalesce(sum(valor_centavos) FILTER(WHERE valido AND estornado_em IS NULL AND destino='INSTALACAO'),0) instalacao,coalesce(sum(valor_centavos) FILTER(WHERE valido AND estornado_em IS NULL AND destino='DESPESA_OBRA'),0) despesas,count(*) FILTER(WHERE NOT valido AND estornado_em IS NULL) pendencias FROM a GROUP BY obra_id
 ), fab AS(SELECT * FROM jsonb_to_recordset(base->'obras') x(obra_id uuid,receita_centavos bigint,material_centavos bigint,rateio_centavos bigint)),
 docs AS(SELECT obra_id,coalesce(sum(round(valor_total*100)::bigint) FILTER(WHERE categoria='instalacao'),0) instalacao FROM public.ew_obra_faturamentos WHERE empresa_id=p_empresa_id AND status='emitido' AND cancelado_em IS NULL AND data_faturamento BETWEEN p_inicio AND p_fim GROUP BY obra_id),
 t AS(
 SELECT t.id,t.descricao,t.competencia,t.valor_centavos,c.versao,c.classe,coalesce((SELECT sum(x.valor_centavos) FROM ew_financeiro_interna.apropriacoes_obra x WHERE x.empresa_id=t.empresa_id AND x.titulo_id=t.id AND x.estornado_em IS NULL),0) usado
 FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id WHERE t.empresa_id=p_empresa_id AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.competencia BETWEEN p_inicio AND p_fim AND c.classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS','DEDUCOES','DESPESA_ADMIN','DESPESA_COMERCIAL','DESPESA_FINANCEIRA','IMPOSTO_LUCRO')
 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=t.empresa_id AND r.titulo_id=t.id AND r.estornado_em IS NULL)
 )
 SELECT jsonb_build_object(
 'obras',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'obra',o.nome,'codigo',o.codigo,'receita_fabricacao',coalesce(f.receita_centavos,0),'receita_instalacao',coalesce(d.instalacao,0),'material',coalesce(f.material_centavos,0),'industrial',coalesce(f.rateio_centavos,0),'custo_instalacao',coalesce(ap.instalacao,0),'despesas',coalesce(ap.despesas,0),'pendencias',coalesce(ap.pendencias,0)) ORDER BY o.nome,o.id),'[]') FROM public.obras o LEFT JOIN fab f ON f.obra_id=o.id LEFT JOIN docs d ON d.obra_id=o.id LEFT JOIN ap ON ap.obra_id=o.id WHERE o.empresa_id=p_empresa_id),
 'titulos',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY competencia,descricao,id),'[]') FROM t WHERE usado<valor_centavos),
 'historico',(SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY criado_em DESC),'[]') FROM a),
 'rateios_pendentes',base->'rateios_pendentes',
 'industrial_sem_rateio_bruto',greatest((base->>'industrial_classificado_centavos')::bigint-(base->>'rateado_centavos')::bigint,0),
 'instalacao_apropriada',(SELECT coalesce(sum(instalacao),0) FROM ap)) INTO resultado;
 RETURN resultado;
END $$;
REVOKE ALL ON FUNCTION public.ew_apropriacao_obra_criar(uuid,uuid,uuid,uuid,integer,text,bigint,text),public.ew_apropriacao_obra_estornar(uuid,uuid,uuid,text),public.ew_rentabilidade_obra_consultar(uuid,date,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ew_apropriacao_obra_criar(uuid,uuid,uuid,uuid,integer,text,bigint,text),public.ew_apropriacao_obra_estornar(uuid,uuid,uuid,text),public.ew_rentabilidade_obra_consultar(uuid,date,date) TO authenticated;
COMMIT;
