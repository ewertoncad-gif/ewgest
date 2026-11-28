BEGIN;
CREATE FUNCTION public.ew_custo_m2_obra_mes(p_empresa_id uuid,p_competencia date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE base jsonb;resultado jsonb;fim date;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 OR p_competencia>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 fim:=(p_competencia+interval '1 month - 1 day')::date;
 base:=public.ew_rentabilidade_obra_consultar(p_empresa_id,p_competencia,fim);
 WITH docs AS MATERIALIZED(
 SELECT f.id,f.obra_id,f.categoria,round(f.valor_total*100)::bigint valor
 FROM public.ew_obra_faturamentos f
 WHERE f.empresa_id=p_empresa_id AND f.status='emitido' AND f.cancelado_em IS NULL AND f.categoria IN ('fabricacao','instalacao') AND f.data_faturamento BETWEEN p_competencia AND fim
 ), conferidos AS(
 SELECT d.id,d.obra_id,d.categoria,d.valor,
 sum(coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000)) area,
 coalesce(count(i.faturamento_id)>0 AND sum(round(i.valor_total*100)::bigint)=d.valor AND bool_and(e.id IS NOT NULL AND i.valor_total>0 AND coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000,0)>0),false) valido
 FROM docs d LEFT JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=p_empresa_id AND i.faturamento_id=d.id
 LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=d.obra_id AND e.id=i.esquadria_id
 GROUP BY d.id,d.obra_id,d.categoria,d.valor
 ), area AS(
 SELECT obra_id,
 sum(area) FILTER(WHERE categoria='fabricacao' AND valido) fab_area,
 sum(area) FILTER(WHERE categoria='instalacao' AND valido) inst_area,
 sum(valor) FILTER(WHERE categoria='fabricacao' AND valido) fab_receita,
 sum(valor) FILTER(WHERE categoria='instalacao' AND valido) inst_receita,
 count(*) FILTER(WHERE categoria='fabricacao' AND NOT valido) fab_pend,
 count(*) FILTER(WHERE categoria='instalacao' AND NOT valido) inst_pend
 FROM conferidos GROUP BY obra_id
 ), linhas AS(
 SELECT x.*,CASE WHEN coalesce(a.fab_pend,0)=0 AND a.fab_receita=x.receita_fabricacao AND a.fab_area>0 THEN a.fab_area END area_fabricacao,
 CASE WHEN coalesce(a.inst_pend,0)=0 AND a.inst_receita=x.receita_instalacao AND a.inst_area>0 THEN a.inst_area END area_instalacao,
 coalesce(a.fab_pend,0) fab_pendencias_area,coalesce(a.inst_pend,0) inst_pendencias_area
 FROM jsonb_to_recordset(base->'obras') x(id uuid,obra text,codigo text,receita_fabricacao bigint,receita_instalacao bigint,material bigint,industrial bigint,custo_instalacao bigint,despesas bigint,pendencias bigint) LEFT JOIN area a ON a.obra_id=x.id
 WHERE x.receita_fabricacao<>0 OR x.receita_instalacao<>0 OR x.material<>0 OR x.industrial<>0 OR x.custo_instalacao<>0 OR x.despesas<>0 OR x.pendencias<>0 OR a.obra_id IS NOT NULL
 )
 SELECT jsonb_build_object('competencia',p_competencia,'obras',coalesce(jsonb_agg(to_jsonb(l) ORDER BY codigo,id),'[]')) INTO resultado FROM linhas l;
 RETURN resultado;
END $$;
REVOKE ALL ON FUNCTION public.ew_custo_m2_obra_mes(uuid,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ew_custo_m2_obra_mes(uuid,date) TO authenticated;
COMMIT;
