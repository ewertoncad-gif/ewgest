BEGIN;
CREATE TABLE ew_financeiro_interna.previsoes_conclusao_obra(
 empresa_id uuid NOT NULL,id uuid NOT NULL,obra_id uuid NOT NULL,versao int NOT NULL CHECK(versao>0),data_base date NOT NULL,conclusao date NOT NULL CHECK(conclusao>=data_base),
 material bigint NOT NULL CHECK(material BETWEEN 0 AND 100000000000000),industrial bigint NOT NULL CHECK(industrial BETWEEN 0 AND 100000000000000),instalacao bigint NOT NULL CHECK(instalacao BETWEEN 0 AND 100000000000000),despesas bigint NOT NULL CHECK(despesas BETWEEN 0 AND 100000000000000),
 motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,obra_id,versao));
ALTER TABLE ew_financeiro_interna.previsoes_conclusao_obra ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.previsoes_conclusao_obra FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.ew_conclusao_obra_salvar(p_empresa_id uuid,p_operacao_id uuid,p_obra_id uuid,p_versao int,p_conclusao date,p_material bigint,p_industrial bigint,p_instalacao bigint,p_despesas bigint,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a ew_financeiro_interna.previsoes_conclusao_obra%ROWTYPE;v int;hoje date:=(now() AT TIME ZONE 'America/Recife')::date;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_obra_id IS NULL OR p_versao IS NULL OR p_versao<0 OR p_conclusao IS NULL OR p_material IS NULL OR p_material NOT BETWEEN 0 AND 100000000000000 OR p_industrial IS NULL OR p_industrial NOT BETWEEN 0 AND 100000000000000 OR p_instalacao IS NULL OR p_instalacao NOT BETWEEN 0 AND 100000000000000 OR p_despesas IS NULL OR p_despesas NOT BETWEEN 0 AND 100000000000000 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Previsão inválida.';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.obras WHERE empresa_id=p_empresa_id AND id=p_obra_id) THEN RAISE EXCEPTION 'Obra inexistente.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|CONCLUSAO_OBRA',0));
 SELECT * INTO a FROM ew_financeiro_interna.previsoes_conclusao_obra WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
 IF (a.obra_id,a.versao,a.conclusao,a.material,a.industrial,a.instalacao,a.despesas,a.motivo) IS DISTINCT FROM (p_obra_id,p_versao+1,p_conclusao,p_material,p_industrial,p_instalacao,p_despesas,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
 RETURN jsonb_build_object('repetido',true,'versao',a.versao);END IF;
 IF p_conclusao<hoje THEN RAISE EXCEPTION 'Conclusão anterior à data-base.';END IF;
 SELECT coalesce(max(versao),0) INTO v FROM ew_financeiro_interna.previsoes_conclusao_obra WHERE empresa_id=p_empresa_id AND obra_id=p_obra_id;
 IF v<>p_versao THEN RAISE EXCEPTION 'Previsão alterada; consulte novamente.';END IF;
 INSERT INTO ew_financeiro_interna.previsoes_conclusao_obra(empresa_id,id,obra_id,versao,data_base,conclusao,material,industrial,instalacao,despesas,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_obra_id,v+1,hoje,p_conclusao,p_material,p_industrial,p_instalacao,p_despesas,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false,'versao',v+1);
END $$;
CREATE FUNCTION public.ew_conclusao_obras_consultar(p_empresa_id uuid,p_inicio date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE hoje date:=(now() AT TIME ZONE 'America/Recife')::date;d date;fim date;acum jsonb:='[]';r jsonb;resultado jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_inicio IS NULL OR p_inicio>hoje OR p_inicio<hoje-3660 THEN RAISE EXCEPTION 'Selecione início de até dez anos.';END IF;
 d:=p_inicio;
 WHILE d<=hoje LOOP
 fim:=least(hoje,(date_trunc('year',d::timestamp)+interval '1 year - 1 day')::date);
 r:=public.ew_rentabilidade_obra_consultar(p_empresa_id,d,fim);
 acum:=acum||coalesce(r->'obras','[]');
 d:=fim+1;
 END LOOP;
 WITH a AS(SELECT id,sum(receita_fabricacao) receita_fabricacao,sum(receita_instalacao) receita_instalacao,sum(material) material,sum(industrial) industrial,sum(custo_instalacao) custo_instalacao,sum(despesas) despesas,sum(pendencias) pendencias FROM jsonb_to_recordset(acum) x(id uuid,receita_fabricacao bigint,receita_instalacao bigint,material bigint,industrial bigint,custo_instalacao bigint,despesas bigint,pendencias bigint) GROUP BY id),
 fat AS(SELECT obra_id,coalesce(sum(round(valor_total*100)) FILTER(WHERE categoria='fabricacao'),0) fab,coalesce(sum(round(valor_total*100)) FILTER(WHERE categoria='instalacao'),0) inst FROM public.ew_obra_faturamentos WHERE empresa_id=p_empresa_id AND status='emitido' AND cancelado_em IS NULL GROUP BY obra_id),
 n AS(SELECT obra_id,coalesce(sum(round(valor*100)) FILTER(WHERE categoria_base='fabricacao' AND faturar),0) fab,coalesce(sum(round(valor*100)) FILTER(WHERE categoria_base='instalacao' AND faturar),0) inst FROM public.ew_obra_orcamento_niveis WHERE empresa_id=p_empresa_id GROUP BY obra_id),
 prec AS(SELECT DISTINCT ON(obra_id) obra_id,fabricacao_distribuida_centavos fab,instalacao_distribuida_centavos inst FROM public.ew_precificacao_revisoes WHERE empresa_id=p_empresa_id AND estado='aprovada' ORDER BY obra_id,versao DESC),
 p AS(SELECT DISTINCT ON(obra_id) obra_id,versao,data_base,conclusao,material,industrial,instalacao,despesas,motivo FROM ew_financeiro_interna.previsoes_conclusao_obra WHERE empresa_id=p_empresa_id ORDER BY obra_id,versao DESC),
 b AS(SELECT o.id,o.nome obra,o.codigo,CASE WHEN pr.obra_id IS NOT NULL THEN pr.fab WHEN n.obra_id IS NOT NULL THEN n.fab ELSE round(orç.fabricacao*100) END limite_fab,CASE WHEN pr.obra_id IS NOT NULL THEN pr.inst WHEN n.obra_id IS NOT NULL THEN n.inst ELSE round(orç.instalacao*100) END limite_inst,coalesce(f.fab,0) faturado_fab,coalesce(f.inst,0) faturado_inst,a.receita_fabricacao,a.receita_instalacao,a.material,a.industrial,a.custo_instalacao,a.despesas,a.pendencias,CASE WHEN p.obra_id IS NOT NULL THEN to_jsonb(p) END previsao
 FROM public.obras o LEFT JOIN public.ew_obra_orcamento orç ON orç.empresa_id=o.empresa_id AND orç.obra_id=o.id LEFT JOIN n ON n.obra_id=o.id LEFT JOIN prec pr ON pr.obra_id=o.id LEFT JOIN fat f ON f.obra_id=o.id LEFT JOIN a ON a.id=o.id LEFT JOIN p ON p.obra_id=o.id WHERE o.empresa_id=p_empresa_id)
 SELECT jsonb_build_object('inicio',p_inicio,'data_base',hoje,'obras',coalesce(jsonb_agg(to_jsonb(b) ORDER BY codigo,id),'[]')) INTO resultado FROM b;
 RETURN resultado;
END $$;
REVOKE ALL ON FUNCTION public.ew_conclusao_obra_salvar(uuid,uuid,uuid,int,date,bigint,bigint,bigint,bigint,text),public.ew_conclusao_obras_consultar(uuid,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ew_conclusao_obra_salvar(uuid,uuid,uuid,int,date,bigint,bigint,bigint,bigint,text),public.ew_conclusao_obras_consultar(uuid,date) TO authenticated;
COMMIT;
