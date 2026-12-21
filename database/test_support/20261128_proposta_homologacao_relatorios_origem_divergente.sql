-- Proposta para fixture, após #205. Preservar DRE registrado, não aplicar no Supabase.
CREATE OR REPLACE FUNCTION public.ew_rateio_industrial_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_result jsonb;v_gerencial jsonb;v_dre jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Selecione período de até 367 dias.';END IF;
 v_gerencial:=public.ew_resultados_gerenciais(p_empresa_id,p_inicio,p_fim);
 v_dre:=public.ew_dre_consultar(p_empresa_id,p_inicio,p_fim);
 WITH titulos AS MATERIALIZED (
 SELECT t.id,t.descricao,t.competencia,t.valor_centavos,t.centro_custo,t.galpao_id,c.classe,c.versao,
 coalesce(a.usado,0)::bigint usado_centavos
 FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id
 LEFT JOIN LATERAL (SELECT sum(valor_centavos) usado FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=t.empresa_id AND r.titulo_id=t.id AND r.estornado_em IS NULL)a ON true
 WHERE t.empresa_id=p_empresa_id AND t.origem_tipo='MANUAL' AND t.tipo='PAGAR' AND t.cancelado_em IS NULL AND t.competencia BETWEEN p_inicio AND p_fim AND c.classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS')
 ), rateios AS MATERIALIZED (
 SELECT r.id,r.titulo_id,r.obra_id,r.esquadria_id,r.liberacao_id,r.fabrica,r.competencia,r.valor_centavos,r.classe,r.motivo,o.nome obra,e.codigo,
 coalesce(t.id IS NOT NULL AND t.versao=r.classe_versao AND t.classe=r.classe AND t.competencia=r.competencia AND t.usado_centavos<=t.valor_centavos
 AND l.id IS NOT NULL AND l.cancelado_em IS NULL AND l.tipo_componente='completo' AND l.quantidade>0 AND e.id IS NOT NULL AND l.esquadria_id=e.id AND btrim(l.fabrica)=r.fabrica
 AND (t.galpao_id IS NULL OR btrim(t.centro_custo)=r.fabrica)
 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_origem_pendente p WHERE p.empresa_id=r.empresa_id AND p.id=r.id),false) valido
 FROM ew_financeiro_interna.rateios_industriais r LEFT JOIN titulos t ON t.id=r.titulo_id
 LEFT JOIN public.liberacoes_corte l ON l.id=r.liberacao_id
 LEFT JOIN public.esquadrias e ON e.empresa_id=r.empresa_id AND e.obra_id=r.obra_id AND e.id=r.esquadria_id
 LEFT JOIN public.obras o ON o.empresa_id=r.empresa_id AND o.id=r.obra_id
 WHERE r.empresa_id=p_empresa_id AND r.estornado_em IS NULL AND r.competencia BETWEEN p_inicio AND p_fim
 ), materiais AS MATERIALIZED (
 SELECT r.obra_id,r.esquadria_id,r.fabrica,r.valor_centavos
 FROM jsonb_to_recordset(v_dre->'reconhecimentos') x(id uuid,valido boolean)
 JOIN ew_financeiro_interna.reconhecimento_material r ON r.empresa_id=p_empresa_id AND r.id=x.id WHERE x.valido
 ), faturamentos AS MATERIALIZED (
 SELECT f.id,f.obra_id,round(f.valor_total*100)::bigint cents
 FROM public.ew_obra_faturamentos f WHERE f.empresa_id=p_empresa_id AND f.categoria='fabricacao' AND f.status='emitido' AND f.cancelado_em IS NULL AND f.data_faturamento BETWEEN p_inicio AND p_fim
 ), linhas AS (
 SELECT f.id doc_id,f.obra_id,i.esquadria_id,e.id item_ok,round(i.valor_total*100)::bigint cents,coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000) area
 FROM faturamentos f JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=p_empresa_id AND i.faturamento_id=f.id LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=f.obra_id AND e.id=i.esquadria_id
 ), docs_ok AS (
 SELECT f.id FROM faturamentos f JOIN linhas l ON l.doc_id=f.id GROUP BY f.id,f.cents HAVING sum(l.cents)=f.cents AND bool_and(l.item_ok IS NOT NULL AND l.cents>0 AND coalesce(l.area,0)>0)
 ), receita_item AS (
 SELECT l.obra_id,l.esquadria_id,sum(l.cents)::bigint receita,sum(l.area) area FROM linhas l JOIN docs_ok k ON k.id=l.doc_id GROUP BY l.obra_id,l.esquadria_id
 UNION ALL SELECT f.obra_id,NULL,sum(f.cents)::bigint,0::numeric FROM faturamentos f WHERE NOT EXISTS(SELECT 1 FROM docs_ok k WHERE k.id=f.id) GROUP BY f.obra_id
 ), por_fabrica AS (
 SELECT fabrica,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos
 FROM (
 SELECT fabrica,faturamento_centavos receita,0::bigint material,0::bigint rateio FROM jsonb_to_recordset(v_gerencial->'fabrica') x(fabrica text,faturamento_centavos bigint)
 UNION ALL SELECT fabrica,0,valor_centavos,0 FROM materiais UNION ALL SELECT fabrica,0,0,valor_centavos FROM rateios WHERE valido
 ) x GROUP BY fabrica
 ), por_obra AS (
 SELECT x.obra_id,o.nome obra,o.codigo,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos
 FROM (SELECT obra_id,cents receita,0::bigint material,0::bigint rateio FROM faturamentos UNION ALL SELECT obra_id,0,valor_centavos,0 FROM materiais UNION ALL SELECT obra_id,0,0,valor_centavos FROM rateios WHERE valido)x
 JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=x.obra_id GROUP BY x.obra_id,o.nome,o.codigo
 ), por_item AS (
 SELECT x.obra_id,x.esquadria_id,o.nome obra,e.codigo,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos,sum(area) area_faturada
 FROM (SELECT obra_id,esquadria_id,receita,0::bigint material,0::bigint rateio,area FROM receita_item UNION ALL SELECT obra_id,esquadria_id,0,valor_centavos,0,0 FROM materiais UNION ALL SELECT obra_id,esquadria_id,0,0,valor_centavos,0 FROM rateios WHERE valido)x
 JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=x.obra_id LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=x.obra_id AND e.id=x.esquadria_id GROUP BY x.obra_id,x.esquadria_id,o.nome,e.codigo
 ), liberacoes AS (
 SELECT l.id,e.obra_id,e.id esquadria_id,o.nome obra,e.codigo,btrim(l.fabrica) fabrica,l.quantidade,l.data_liberacao
 FROM public.liberacoes_corte l JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=p_empresa_id JOIN public.obras o ON o.empresa_id=e.empresa_id AND o.id=e.obra_id
 WHERE l.cancelado_em IS NULL AND l.tipo_componente='completo' AND l.quantidade>0 AND nullif(btrim(l.fabrica),'') IS NOT NULL AND l.data_liberacao<=(date_trunc('month',p_fim::timestamp)+interval '1 month - 1 day')::date
 ORDER BY l.data_liberacao DESC,l.id LIMIT 500
 )
 SELECT jsonb_build_object('receita_centavos',coalesce((SELECT sum(cents) FROM faturamentos),0),'material_centavos',coalesce((SELECT sum(valor_centavos) FROM materiais),0),
 'industrial_classificado_centavos',coalesce((SELECT sum(valor_centavos) FROM titulos),0),'rateado_centavos',coalesce((SELECT sum(valor_centavos) FROM rateios WHERE valido),0),
 'rateios_pendentes',(SELECT count(*) FROM rateios WHERE NOT valido),
 'vinculos_divergentes',(SELECT count(*) FROM ew_financeiro_interna.vinculos_industriais_estado v WHERE v.empresa_id=p_empresa_id AND v.estornado_em IS NULL AND v.estado IS DISTINCT FROM 'CONCILIADO' AND v.competencia BETWEEN date_trunc('month',p_inicio)::date AND date_trunc('month',p_fim)::date),
 'origens_divergentes_centavos',coalesce((SELECT sum(p.valor_centavos) FROM ew_financeiro_interna.rateios_origem_pendente p JOIN rateios r ON r.id=p.id WHERE p.empresa_id=p_empresa_id),0),'titulos_total',(SELECT count(*) FROM titulos),'itens_total',(SELECT count(*) FROM por_item),
 'titulos',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY competencia,id) FROM (SELECT * FROM titulos ORDER BY competencia,id LIMIT 500)t),'[]'::jsonb),
 'liberacoes',coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY data_liberacao DESC,id) FROM liberacoes l),'[]'::jsonb),
 'rateios',coalesce((SELECT jsonb_agg(to_jsonb(r) ORDER BY competencia,id) FROM rateios r),'[]'::jsonb),
 'fabrica',coalesce((SELECT jsonb_agg(to_jsonb(f) ORDER BY receita_centavos DESC,fabrica NULLS LAST) FROM por_fabrica f),'[]'::jsonb),
 'obras',coalesce((SELECT jsonb_agg(to_jsonb(o) ORDER BY obra,obra_id) FROM por_obra o),'[]'::jsonb),
 'itens',coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY obra,codigo NULLS LAST) FROM (SELECT * FROM por_item ORDER BY obra,codigo NULLS LAST,obra_id,esquadria_id LIMIT 500)i),'[]'::jsonb)) INTO v_result;
 RETURN v_result;
END $function$;
-- Apenas fixture. Não conceder privilégios adicionais.

CREATE OR REPLACE FUNCTION public.ew_rentabilidade_obra_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 'origens_divergentes_centavos',base->'origens_divergentes_centavos',
 'vinculos_divergentes',base->'vinculos_divergentes',
 'resultado_provisorio',((base->>'rateios_pendentes')::bigint>0 OR (base->>'vinculos_divergentes')::bigint>0 OR (base->>'industrial_classificado_centavos')::bigint>(base->>'rateado_centavos')::bigint),
 'divergencias_por_obra',(SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.obra_id),'[]') FROM (SELECT p.obra_id,sum(p.valor_centavos) valor_centavos FROM ew_financeiro_interna.rateios_origem_pendente p JOIN ew_financeiro_interna.rateios_industriais r ON r.empresa_id=p.empresa_id AND r.id=p.id WHERE p.empresa_id=p_empresa_id AND r.competencia BETWEEN p_inicio AND p_fim GROUP BY p.obra_id)z),
 'industrial_sem_rateio_bruto',greatest((base->>'industrial_classificado_centavos')::bigint-(base->>'rateado_centavos')::bigint,0),
 'instalacao_apropriada',(SELECT coalesce(sum(instalacao),0) FROM ap)) INTO resultado;
 RETURN resultado;
END $function$;
CREATE FUNCTION ew_financeiro_interna.dre_conciliacao_industrial(e uuid,inicio date,fim date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $fn$
DECLARE d jsonb;r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(e,false,false);
 d:=public.ew_dre_consultar(e,inicio,fim);
 r:=public.ew_rateio_industrial_consultar(e,inicio,fim);
 RETURN jsonb_build_object('dre_registrado',d,'rateado_validado_centavos',r->'rateado_centavos','origens_divergentes_centavos',r->'origens_divergentes_centavos','rateios_pendentes',r->'rateios_pendentes','vinculos_divergentes',r->'vinculos_divergentes','resultado_provisorio',((r->>'rateios_pendentes')::bigint>0 OR (r->>'vinculos_divergentes')::bigint>0 OR (r->>'industrial_classificado_centavos')::bigint>(r->>'rateado_centavos')::bigint));
END;$fn$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.dre_conciliacao_industrial(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;

-- Proposta conservadora: título já identificado como custo de origem industrial não
-- volta a aceitar rateio automaticamente após desvinculação; exigir nova conciliação.
CREATE FUNCTION ew_financeiro_interna.guardar_rateio_reconciliacao()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_origens_industriais v WHERE v.empresa_id=NEW.empresa_id AND v.titulo_id=NEW.titulo_id)
 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_origens_industriais v WHERE v.empresa_id=NEW.empresa_id AND v.titulo_id=NEW.titulo_id AND v.estornado_em IS NULL) THEN
  RAISE EXCEPTION 'Título industrial desvinculado; reconcilie a origem antes de ratear';
 END IF;
 RETURN NEW;
END;$fn$;
CREATE TRIGGER guardar_rateio_reconciliacao BEFORE INSERT ON ew_financeiro_interna.rateios_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_rateio_reconciliacao();
REVOKE ALL ON FUNCTION ew_financeiro_interna.guardar_rateio_reconciliacao() FROM PUBLIC,anon,authenticated,service_role;
