-- PROPOSTA em fixture descartável, dependência #208 revisada. Não aplicar ao Supabase.
CREATE OR REPLACE FUNCTION public.ew_manutencao_conciliar_consultar(p_empresa_id uuid, p_competencia date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 OR p_competencia>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 WITH o AS(
 SELECT o.id,o.local_id,g.nome local,f.codigo,f.nome,o.custo_centavos,o.criado_em FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=o.empresa_id AND f.id=o.item_id LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=o.empresa_id AND g.id=o.local_id
 WHERE o.empresa_id=p_empresa_id AND o.custo_centavos>0 AND o.criado_em>=(p_competencia::timestamp AT TIME ZONE 'America/Recife') AND o.criado_em<((p_competencia+interval '1 month') AT TIME ZONE 'America/Recife')
 ), v AS(
 SELECT o.*,c.id conciliacao_id,c.titulo_id,t.descricao titulo,c.motivo,CASE WHEN c.id IS NULL THEN 'PENDENTE' WHEN EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_vinculos_estado m WHERE m.empresa_id=p_empresa_id AND m.id=c.id AND m.estado='CONCILIADO') THEN 'CONCILIADO' ELSE 'REVISAR' END situacao
 FROM o LEFT JOIN ew_financeiro_interna.manutencao_conciliacoes c ON c.empresa_id=p_empresa_id AND c.ocorrencia_id=o.id AND c.estornado_em IS NULL LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=p_empresa_id AND t.id=c.titulo_id
 )
 SELECT jsonb_build_object(
 'ocorrencias',(SELECT coalesce(jsonb_agg(to_jsonb(v) ORDER BY criado_em DESC),'[]') FROM v),
 'total_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v),
 'conciliado_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v WHERE situacao='CONCILIADO'),
 'pendente_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v WHERE situacao<>'CONCILIADO'),
 'titulos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',t.id,'descricao',t.descricao,'local_id',t.galpao_id,'valor_centavos',t.valor_centavos,'saldo_centavos',greatest(t.valor_centavos-coalesce((SELECT sum(c.valor_centavos) FROM ew_financeiro_interna.manutencao_conciliacoes c WHERE c.empresa_id=t.empresa_id AND c.titulo_id=t.id AND c.estornado_em IS NULL),0),0)) ORDER BY t.descricao),'[]') FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id WHERE t.empresa_id=p_empresa_id AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.competencia>=p_competencia AND t.competencia<p_competencia+interval '1 month' AND c.classe IN ('CUSTO_INDIRETO','CUSTO_SERVICOS') AND EXISTS(SELECT 1 FROM o WHERE o.local_id=t.galpao_id)),
 'historico',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',c.id,'ocorrencia_id',c.ocorrencia_id,'titulo_id',c.titulo_id,'valor_centavos',c.valor_centavos,'motivo',c.motivo,'estornado_em',c.estornado_em,'estorno_motivo',c.estorno_motivo) ORDER BY c.criado_em DESC),'[]') FROM ew_financeiro_interna.manutencao_conciliacoes c JOIN o ON o.id=c.ocorrencia_id WHERE c.empresa_id=p_empresa_id)) INTO r;
 RETURN r;
END $function$;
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
 'vinculos_divergentes',((SELECT count(*) FROM ew_financeiro_interna.vinculos_industriais_estado v WHERE v.empresa_id=p_empresa_id AND v.estornado_em IS NULL AND v.estado IS DISTINCT FROM 'CONCILIADO' AND v.competencia BETWEEN date_trunc('month',p_inicio)::date AND date_trunc('month',p_fim)::date)+(SELECT count(*) FROM ew_financeiro_interna.manutencao_vinculos_estado m JOIN ew_financeiro_interna.ferramentas_ocorrencias o ON o.empresa_id=m.empresa_id AND o.id=m.ocorrencia_id WHERE m.empresa_id=p_empresa_id AND m.estornado_em IS NULL AND m.estado='DIVERGENTE' AND date_trunc('month',o.criado_em AT TIME ZONE 'America/Recife')::date BETWEEN date_trunc('month',p_inicio)::date AND date_trunc('month',p_fim)::date)),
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
CREATE FUNCTION ew_financeiro_interna.guardar_estorno_manutencao_rateada()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF OLD.estornado_em IS NULL AND NEW.estornado_em IS NOT NULL THEN
  PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=OLD.empresa_id AND id=OLD.titulo_id FOR UPDATE;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=OLD.empresa_id AND r.titulo_id=OLD.titulo_id AND r.estornado_em IS NULL)
  OR EXISTS(SELECT 1 FROM ew_financeiro_interna.apropriacoes_obra a WHERE a.empresa_id=OLD.empresa_id AND a.titulo_id=OLD.titulo_id AND a.estornado_em IS NULL)
  THEN RAISE EXCEPTION 'Estorne primeiro os rateios e apropriações de manutenção';END IF;
 END IF;RETURN NEW;
END;$fn$;
CREATE TRIGGER guardar_estorno_manutencao_rateada BEFORE UPDATE ON ew_financeiro_interna.manutencao_conciliacoes FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_estorno_manutencao_rateada();
CREATE FUNCTION ew_financeiro_interna.guardar_rateio_manutencao_reconciliada()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_conciliacoes m WHERE m.empresa_id=NEW.empresa_id AND m.titulo_id=NEW.titulo_id AND m.estornado_em IS NOT NULL)
 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_conciliacoes m WHERE m.empresa_id=NEW.empresa_id AND m.titulo_id=NEW.titulo_id AND m.estornado_em IS NULL)
 THEN RAISE EXCEPTION 'Título de manutenção desvinculado; reconcilie antes de ratear';END IF;
 RETURN NEW;
END;$fn$;
CREATE TRIGGER guardar_rateio_manutencao_reconciliada BEFORE INSERT ON ew_financeiro_interna.rateios_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.guardar_rateio_manutencao_reconciliada();
REVOKE ALL ON FUNCTION ew_financeiro_interna.guardar_estorno_manutencao_rateada(),ew_financeiro_interna.guardar_rateio_manutencao_reconciliada() FROM PUBLIC,anon,authenticated,service_role;
