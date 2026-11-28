BEGIN;
CREATE TABLE ew_financeiro_interna.comportamento_custos(
 empresa_id uuid NOT NULL,id uuid NOT NULL,titulo_id uuid NOT NULL,classe_versao integer NOT NULL,versao integer NOT NULL CHECK(versao>0),
 fixo_centavos bigint NOT NULL CHECK(fixo_centavos>=0),variavel_centavos bigint NOT NULL CHECK(variavel_centavos>=0),motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,titulo_id,versao));
ALTER TABLE ew_financeiro_interna.comportamento_custos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.comportamento_custos FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.ew_comportamento_custo_salvar(p_empresa_id uuid,p_operacao_id uuid,p_titulo_id uuid,p_classe_versao integer,p_versao integer,p_fixo_centavos bigint,p_variavel_centavos bigint,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;c ew_financeiro_interna.classificacao_atual%ROWTYPE;a ew_financeiro_interna.comportamento_custos%ROWTYPE;v int;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_titulo_id IS NULL OR p_classe_versao IS NULL OR p_versao IS NULL OR p_versao<0 OR p_fixo_centavos IS NULL OR p_fixo_centavos<0 OR p_variavel_centavos IS NULL OR p_variavel_centavos<0 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Classificação inválida.';END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Título inexistente.';END IF;
 SELECT * INTO a FROM ew_financeiro_interna.comportamento_custos WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
 IF (a.titulo_id,a.classe_versao,a.versao,a.fixo_centavos,a.variavel_centavos,a.motivo) IS DISTINCT FROM (p_titulo_id,p_classe_versao,p_versao+1,p_fixo_centavos,p_variavel_centavos,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
 RETURN jsonb_build_object('repetido',true,'versao',a.versao);END IF;
 SELECT * INTO c FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=p_empresa_id AND titulo_id=t.id;
 IF NOT FOUND OR c.versao<>p_classe_versao OR c.classe NOT IN ('DEDUCOES','CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS','DESPESA_ADMIN','DESPESA_COMERCIAL') OR t.tipo<>'PAGAR' OR t.origem_tipo<>'MANUAL' OR t.cancelado_em IS NOT NULL THEN RAISE EXCEPTION 'Título operacional ativo e classificação vigente obrigatórios.';END IF;
 IF p_fixo_centavos::numeric+p_variavel_centavos::numeric<>t.valor_centavos THEN RAISE EXCEPTION 'A soma deve corresponder ao valor integral do título.';END IF;
 SELECT coalesce(max(versao),0) INTO v FROM ew_financeiro_interna.comportamento_custos WHERE empresa_id=p_empresa_id AND titulo_id=t.id;
 IF v<>p_versao THEN RAISE EXCEPTION 'Classificação alterada; consulte novamente.';END IF;
 INSERT INTO ew_financeiro_interna.comportamento_custos(empresa_id,id,titulo_id,classe_versao,versao,fixo_centavos,variavel_centavos,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,t.id,c.versao,v+1,p_fixo_centavos,p_variavel_centavos,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false,'versao',v+1);
END $$;
CREATE FUNCTION public.ew_equilibrio_real_consultar(p_empresa_id uuid,p_mes date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE d jsonb;r jsonb;fim date;receita numeric;mat numeric;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_mes IS NULL OR extract(day from p_mes)<>1 OR p_mes>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 fim:=(p_mes+interval '1 month - 1 day')::date;
 d:=public.ew_dre_consultar(p_empresa_id,p_mes,fim);
 receita:=(d->>'fabricacao_centavos')::numeric+(d->>'instalacao_centavos')::numeric+coalesce((d->'classes'->>'RECEITA_OPERACIONAL')::numeric,0);
 mat:=(d->>'material_reconhecido_centavos')::numeric;
 WITH t AS(
 SELECT t.id,t.descricao,t.valor_centavos,c.versao classe_versao,c.classe,coalesce(a.versao,0) versao,a.fixo_centavos,a.variavel_centavos,a.motivo,
 coalesce(a.classe_versao=c.versao AND a.fixo_centavos+a.variavel_centavos=t.valor_centavos,false) valido
 FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id
 LEFT JOIN LATERAL(SELECT * FROM ew_financeiro_interna.comportamento_custos a WHERE a.empresa_id=t.empresa_id AND a.titulo_id=t.id ORDER BY a.versao DESC LIMIT 1)a ON true
 WHERE t.empresa_id=p_empresa_id AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.competencia BETWEEN p_mes AND fim AND c.classe IN ('DEDUCOES','CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS','DESPESA_ADMIN','DESPESA_COMERCIAL')
 ), s AS(SELECT coalesce(sum(fixo_centavos) FILTER(WHERE valido),0) fixo,coalesce(sum(variavel_centavos) FILTER(WHERE valido),0)+mat variavel,coalesce(sum(valor_centavos) FILTER(WHERE NOT valido),0) pendente,count(*) FILTER(WHERE NOT valido) n FROM t)
 SELECT jsonb_build_object('receita',receita,'material_variavel',mat,'fixo',s.fixo,'variavel',s.variavel,'pendente',s.pendente,'pendencias',s.n,'dre_pendencias',(d->>'manuais_pendentes')::bigint+(d->>'reconhecimentos_pendentes')::bigint+(d->>'materiais_disponiveis_total')::bigint,
 'ponto_centavos',CASE WHEN s.n=0 AND (d->>'manuais_pendentes')::bigint=0 AND (d->>'reconhecimentos_pendentes')::bigint=0 AND (d->>'materiais_disponiveis_total')::bigint=0 AND receita>s.variavel THEN ceil(s.fixo*receita/(receita-s.variavel)) END,
 'titulos',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY descricao,id),'[]') FROM t)) INTO r FROM s;
 RETURN r;
END $$;
REVOKE ALL ON FUNCTION public.ew_comportamento_custo_salvar(uuid,uuid,uuid,integer,integer,bigint,bigint,text),public.ew_equilibrio_real_consultar(uuid,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ew_comportamento_custo_salvar(uuid,uuid,uuid,integer,integer,bigint,bigint,text),public.ew_equilibrio_real_consultar(uuid,date) TO authenticated;
COMMIT;
