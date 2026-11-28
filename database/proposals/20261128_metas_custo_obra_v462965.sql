BEGIN;
CREATE TABLE ew_financeiro_interna.metas_custo_obra(
 empresa_id uuid NOT NULL,id uuid NOT NULL,obra_id uuid NOT NULL,competencia date NOT NULL CHECK(extract(day from competencia)=1),versao integer NOT NULL CHECK(versao>0),
 receita_centavos bigint NOT NULL CHECK(receita_centavos BETWEEN 0 AND 100000000000000),
 material_centavos bigint NOT NULL CHECK(material_centavos BETWEEN 0 AND 100000000000000),
 industrial_centavos bigint NOT NULL CHECK(industrial_centavos BETWEEN 0 AND 100000000000000),
 motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,obra_id,competencia,versao)
);
ALTER TABLE ew_financeiro_interna.metas_custo_obra ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.metas_custo_obra FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.ew_meta_custo_obra_salvar(p_empresa_id uuid,p_operacao_id uuid,p_obra_id uuid,p_competencia date,p_versao integer,p_receita_centavos bigint,p_material_centavos bigint,p_industrial_centavos bigint,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a ew_financeiro_interna.metas_custo_obra%ROWTYPE;v int;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_obra_id IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 OR p_versao IS NULL OR p_versao<0 OR p_receita_centavos IS NULL OR p_receita_centavos NOT BETWEEN 0 AND 100000000000000 OR p_material_centavos IS NULL OR p_material_centavos NOT BETWEEN 0 AND 100000000000000 OR p_industrial_centavos IS NULL OR p_industrial_centavos NOT BETWEEN 0 AND 100000000000000 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Meta inválida.';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.obras WHERE empresa_id=p_empresa_id AND id=p_obra_id) THEN RAISE EXCEPTION 'Obra inexistente.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|METAS_CUSTO_OBRA',0));
 SELECT * INTO a FROM ew_financeiro_interna.metas_custo_obra WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.obra_id,a.competencia,a.versao,a.receita_centavos,a.material_centavos,a.industrial_centavos,a.motivo) IS DISTINCT FROM (p_obra_id,p_competencia,p_versao+1,p_receita_centavos,p_material_centavos,p_industrial_centavos,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'versao',a.versao);
 END IF;
 SELECT coalesce(max(versao),0) INTO v FROM ew_financeiro_interna.metas_custo_obra WHERE empresa_id=p_empresa_id AND obra_id=p_obra_id AND competencia=p_competencia;
 IF v<>p_versao THEN RAISE EXCEPTION 'Meta alterada; consulte novamente.';END IF;
 INSERT INTO ew_financeiro_interna.metas_custo_obra(empresa_id,id,obra_id,competencia,versao,receita_centavos,material_centavos,industrial_centavos,motivo,criado_por)
 VALUES(p_empresa_id,p_operacao_id,p_obra_id,p_competencia,v+1,p_receita_centavos,p_material_centavos,p_industrial_centavos,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false,'versao',v+1);
END $$;
CREATE FUNCTION public.ew_meta_custo_obra_consultar(p_empresa_id uuid,p_competencia date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r jsonb;real jsonb;fim date;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 fim:=(p_competencia+interval '1 month - 1 day')::date;
 real:=public.ew_rateio_industrial_consultar(p_empresa_id,p_competencia,fim);
 WITH m AS(SELECT DISTINCT ON(obra_id) obra_id,versao,receita_centavos,material_centavos,industrial_centavos,motivo FROM ew_financeiro_interna.metas_custo_obra WHERE empresa_id=p_empresa_id AND competencia=p_competencia ORDER BY obra_id,versao DESC),
 a AS(SELECT * FROM jsonb_to_recordset(real->'obras') x(obra_id uuid,receita_centavos bigint,material_centavos bigint,rateio_centavos bigint))
 SELECT jsonb_build_object('competencia',p_competencia,'rateios_pendentes',real->'rateios_pendentes','industrial_sem_rateio_centavos',(real->>'industrial_classificado_centavos')::bigint-(real->>'rateado_centavos')::bigint,
 'obras',coalesce(jsonb_agg(jsonb_build_object('id',o.id,'obra',o.nome,'codigo',o.codigo,'versao',coalesce(m.versao,0),'prev_receita',m.receita_centavos,'prev_material',m.material_centavos,'prev_industrial',m.industrial_centavos,'motivo',m.motivo,'real_receita',coalesce(a.receita_centavos,0),'real_material',coalesce(a.material_centavos,0),'real_industrial',coalesce(a.rateio_centavos,0)) ORDER BY o.nome,o.id),'[]')) INTO r
 FROM public.obras o LEFT JOIN m ON m.obra_id=o.id LEFT JOIN a ON a.obra_id=o.id WHERE o.empresa_id=p_empresa_id;
 RETURN r;
END $$;
REVOKE ALL ON FUNCTION public.ew_meta_custo_obra_salvar(uuid,uuid,uuid,date,integer,bigint,bigint,bigint,text),public.ew_meta_custo_obra_consultar(uuid,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ew_meta_custo_obra_salvar(uuid,uuid,uuid,date,integer,bigint,bigint,bigint,text),public.ew_meta_custo_obra_consultar(uuid,date) TO authenticated;
COMMIT;
