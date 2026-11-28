BEGIN;
CREATE TABLE ew_financeiro_interna.metas_complementares_obra(
 empresa_id uuid NOT NULL,id uuid NOT NULL,obra_id uuid NOT NULL,mes date NOT NULL CHECK(extract(day from mes)=1),versao integer NOT NULL CHECK(versao>0),
 receita_instalacao bigint NOT NULL CHECK(receita_instalacao BETWEEN 0 AND 100000000000000),
 custo_instalacao bigint NOT NULL CHECK(custo_instalacao BETWEEN 0 AND 100000000000000),
 despesas bigint NOT NULL CHECK(despesas BETWEEN 0 AND 100000000000000),
 motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,obra_id,mes,versao));
ALTER TABLE ew_financeiro_interna.metas_complementares_obra ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.metas_complementares_obra FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.ew_meta_complementar_salvar(p_empresa_id uuid,p_operacao_id uuid,p_obra_id uuid,p_mes date,p_versao integer,p_receita_instalacao bigint,p_custo_instalacao bigint,p_despesas bigint,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a ew_financeiro_interna.metas_complementares_obra%ROWTYPE;v int;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_obra_id IS NULL OR p_mes IS NULL OR extract(day from p_mes)<>1 OR extract(year from p_mes) NOT BETWEEN 2000 AND 2100 OR p_versao IS NULL OR p_versao<0 OR p_receita_instalacao IS NULL OR p_receita_instalacao NOT BETWEEN 0 AND 100000000000000 OR p_custo_instalacao IS NULL OR p_custo_instalacao NOT BETWEEN 0 AND 100000000000000 OR p_despesas IS NULL OR p_despesas NOT BETWEEN 0 AND 100000000000000 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Meta inválida.';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.obras WHERE empresa_id=p_empresa_id AND id=p_obra_id) THEN RAISE EXCEPTION 'Obra inexistente.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|METAS_COMPLEMENTARES',0));
 SELECT * INTO a FROM ew_financeiro_interna.metas_complementares_obra WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
 IF (a.obra_id,a.mes,a.versao,a.receita_instalacao,a.custo_instalacao,a.despesas,a.motivo) IS DISTINCT FROM (p_obra_id,p_mes,p_versao+1,p_receita_instalacao,p_custo_instalacao,p_despesas,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
 RETURN jsonb_build_object('repetido',true,'versao',a.versao);END IF;
 SELECT coalesce(max(versao),0) INTO v FROM ew_financeiro_interna.metas_complementares_obra WHERE empresa_id=p_empresa_id AND obra_id=p_obra_id AND mes=p_mes;
 IF v<>p_versao THEN RAISE EXCEPTION 'Meta alterada; consulte novamente.';END IF;
 INSERT INTO ew_financeiro_interna.metas_complementares_obra(empresa_id,id,obra_id,mes,versao,receita_instalacao,custo_instalacao,despesas,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_obra_id,p_mes,v+1,p_receita_instalacao,p_custo_instalacao,p_despesas,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false,'versao',v+1);
END $$;
CREATE FUNCTION public.ew_painel_diretoria(p_empresa_id uuid,p_ano integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE hoje date:=(now() AT TIME ZONE 'America/Recife')::date;inicio date;fim date;corte date;r jsonb;d jsonb;resultado jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_ano IS NULL OR p_ano NOT BETWEEN 2000 AND 2100 THEN RAISE EXCEPTION 'Ano inválido.';END IF;
 inicio:=make_date(p_ano,1,1);fim:=make_date(p_ano,12,31);corte:=least(hoje,fim);
 IF corte>=inicio THEN r:=public.ew_rentabilidade_obra_consultar(p_empresa_id,inicio,corte);d:=public.ew_dre_consultar(p_empresa_id,inicio,corte);
 ELSE r:=jsonb_build_object('obras','[]'::jsonb);d:=NULL;END IF;
 WITH f AS(SELECT DISTINCT ON(obra_id,competencia) obra_id,competencia,versao,receita_centavos,material_centavos,industrial_centavos FROM ew_financeiro_interna.metas_custo_obra WHERE empresa_id=p_empresa_id AND competencia BETWEEN inicio AND fim ORDER BY obra_id,competencia,versao DESC),
 c AS(SELECT DISTINCT ON(obra_id,mes) obra_id,mes,versao,receita_instalacao,custo_instalacao,despesas FROM ew_financeiro_interna.metas_complementares_obra WHERE empresa_id=p_empresa_id AND mes BETWEEN inicio AND fim ORDER BY obra_id,mes,versao DESC),
 p AS(SELECT coalesce(f.obra_id,c.obra_id) obra_id,coalesce(f.competencia,c.mes) mes,f.versao versao_fab,coalesce(c.versao,0) versao_comp,f.receita_centavos receita_fab,f.material_centavos material,f.industrial_centavos industrial,c.receita_instalacao receita_inst,c.custo_instalacao custo_inst,c.despesas FROM f FULL JOIN c ON c.obra_id=f.obra_id AND c.mes=f.competencia),
 a AS(SELECT * FROM jsonb_to_recordset(r->'obras') x(id uuid,receita_fabricacao bigint,receita_instalacao bigint,material bigint,industrial bigint,custo_instalacao bigint,despesas bigint,pendencias bigint))
 SELECT jsonb_build_object('ano',p_ano,'data_base',hoje,'corte_realizado',CASE WHEN corte>=inicio THEN corte END,'dre',d,
 'obras',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'obra',o.nome,'codigo',o.codigo,'receita_fabricacao',coalesce(a.receita_fabricacao,0),'receita_instalacao',coalesce(a.receita_instalacao,0),'material',coalesce(a.material,0),'industrial',coalesce(a.industrial,0),'custo_instalacao',coalesce(a.custo_instalacao,0),'despesas',coalesce(a.despesas,0),'pendencias',coalesce(a.pendencias,0),'metas',(SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY mes),'[]') FROM p WHERE p.obra_id=o.id)) ORDER BY o.nome,o.id),'[]') FROM public.obras o LEFT JOIN a ON a.id=o.id WHERE o.empresa_id=p_empresa_id),
 'rateios_pendentes',r->'rateios_pendentes','industrial_sem_rateio_bruto',r->'industrial_sem_rateio_bruto','instalacao_apropriada',r->'instalacao_apropriada') INTO resultado;
 RETURN resultado;
END $$;
REVOKE ALL ON FUNCTION public.ew_meta_complementar_salvar(uuid,uuid,uuid,date,integer,bigint,bigint,bigint,text),public.ew_painel_diretoria(uuid,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ew_meta_complementar_salvar(uuid,uuid,uuid,date,integer,bigint,bigint,bigint,text),public.ew_painel_diretoria(uuid,integer) TO authenticated;
COMMIT;
