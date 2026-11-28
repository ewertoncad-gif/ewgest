-- Proposta de ensaio de integração, sem aplicação ao Supabase. Funções vigentes do catálogo.
CREATE OR REPLACE FUNCTION ew_financeiro_interna.exigir_pessoal(p_empresa uuid, p_gravar boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa,p_gravar,false);
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa,'usuarios.gerenciar') THEN RAISE EXCEPTION 'Sem acesso à gestão de pessoal.';END IF;
END $function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.exigir_pessoal(p_empresa uuid, p_gravar boolean) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_indicadores_industriais(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE resultado jsonb; financeiro jsonb;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa_id,'financeiro.consultar') OR NOT public.ew_pode(p_empresa_id,'relatorios.financeiros') OR NOT public.ew_pode(p_empresa_id,'compras.consultar_valores') OR NOT public.ew_pode(p_empresa_id,'estoque.consultar') THEN RAISE EXCEPTION 'Sem permissão para indicadores industriais.';END IF;
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Selecione período de até 367 dias.';END IF;
 financeiro:=public.ew_rateio_industrial_consultar(p_empresa_id,p_inicio,p_fim);
 WITH docs AS MATERIALIZED (
 SELECT f.* ,round(f.valor_total*100)::bigint cents
 FROM public.ew_obra_faturamentos f WHERE f.empresa_id=p_empresa_id AND f.status='emitido' AND f.cancelado_em IS NULL AND f.data_faturamento BETWEEN p_inicio AND p_fim
), linhas AS MATERIALIZED (
 SELECT d.id doc_id,d.obra_id,d.categoria,d.data_faturamento,d.criado_em,i.esquadria_id,round(i.valor_total*100)::bigint cents,
  e.id item_ok,coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000) area
 FROM docs d JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=d.empresa_id AND i.faturamento_id=d.id
 LEFT JOIN public.esquadrias e ON e.empresa_id=d.empresa_id AND e.obra_id=d.obra_id AND e.id=i.esquadria_id
), docs_ok AS (
 SELECT d.id FROM docs d JOIN linhas l ON l.doc_id=d.id GROUP BY d.id,d.cents
 HAVING sum(l.cents)=d.cents AND bool_and(l.item_ok IS NOT NULL AND l.cents>0 AND coalesce(l.area,0)>0)
), atrib AS (
 SELECT l.obra_id,l.esquadria_id,l.cents,l.area,
  CASE WHEN a.n>0 AND a.n=a.n_nome AND a.n=a.n_area AND a.n_fabricas=1 AND a.area>=h.area AND h.area>0 THEN a.fabrica ELSE NULL END fabrica
 FROM linhas l JOIN docs_ok k ON k.id=l.doc_id
 LEFT JOIN LATERAL (
  SELECT count(*) n,count(nullif(btrim(ri.fabrica),'')) n_nome,count(DISTINCT nullif(btrim(ri.fabrica),'')) n_fabricas,count(*) FILTER(WHERE ri.area_m2>0) n_area,
   min(nullif(btrim(ri.fabrica),'')) fabrica,coalesce(sum(ri.area_m2),0) area
  FROM public.romaneios r JOIN public.romaneios_itens ri ON ri.romaneio_id=r.id AND ri.natureza='esquadria'
  WHERE r.empresa_id=p_empresa_id AND r.obra_id=l.obra_id AND r.status='emitido' AND r.cancelado_em IS NULL
   AND r.data_saida<=l.data_faturamento AND r.criado_em<=l.criado_em AND ri.esquadria_id=l.esquadria_id
 ) a ON true
 LEFT JOIN LATERAL (
  SELECT coalesce(sum(coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000)),0) area
  FROM public.ew_obra_faturamentos f JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=f.empresa_id AND i.faturamento_id=f.id
  JOIN public.esquadrias e ON e.empresa_id=f.empresa_id AND e.obra_id=f.obra_id AND e.id=i.esquadria_id
  WHERE f.empresa_id=p_empresa_id AND f.obra_id=l.obra_id AND f.categoria=l.categoria AND f.status='emitido' AND f.cancelado_em IS NULL
   AND (f.criado_em,f.id)<=(l.criado_em,l.doc_id) AND i.esquadria_id=l.esquadria_id
 ) h ON true
 WHERE l.categoria='fabricacao'

 ), areas AS (
 SELECT fabrica,sum(area) area_m2,sum(cents)::bigint receita FROM atrib GROUP BY fabrica
 ), movimentos AS MATERIALIZED (
 SELECT m.id,m.liberacao_id,m.lote_id,m.unidade,m.comprimento_mm,p.peso_kg_m,s.peso_unitario_kg,s.base,s.movimento_id IS NOT NULL historico,(s.variacao_id IS NOT DISTINCT FROM m.variacao_id AND s.unidade IS NOT DISTINCT FROM m.unidade AND s.comprimento_mm IS NOT DISTINCT FROM m.comprimento_mm AND s.quantidade_original=-m.quantidade_delta) consistente,
 CASE WHEN m.origem='PLANO_CORTE' AND m.lote_id IS NULL AND e.id IS NOT NULL AND l.cancelado_em IS NULL THEN nullif(btrim(l.fabrica),'')
 WHEN m.origem='PLANO_CORTE_LOTE' AND b.id IS NOT NULL AND b.cancelado_em IS NULL THEN nullif(btrim(b.fabrica),'') ELSE NULL END fabrica,
 -m.quantidade_delta-coalesce(z.qtd,0) qtd
 FROM public.ew_estoque_obras_movimentos m
 LEFT JOIN ew_compras_interna.pesos_consumo s ON s.empresa_id=m.empresa_id AND s.movimento_id=m.id
 LEFT JOIN public.ew_materiais_variacoes v ON v.empresa_id=m.empresa_id AND v.id=m.variacao_id
 LEFT JOIN public.ew_perfis p ON p.empresa_id=v.empresa_id AND p.id=v.perfil_id
 LEFT JOIN public.liberacoes_corte l ON l.id=m.liberacao_id
 LEFT JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=m.empresa_id AND e.obra_id=m.obra_id
 LEFT JOIN public.ew_liberacoes_lotes b ON b.id=m.lote_id AND b.empresa_id=m.empresa_id AND b.obra_id=m.obra_id
 LEFT JOIN LATERAL (
 SELECT sum(CASE WHEN ep.qtd IS NOT NULL THEN ep.qtd ELSE x.quantidade_delta END) qtd
 FROM public.ew_estoque_obras_movimentos x
 LEFT JOIN LATERAL(SELECT sum(p.quantidade) qtd FROM public.ew_estornos_parcelas p WHERE p.empresa_id=m.empresa_id AND p.movimento_original_id=m.id AND p.movimento_estorno_id=x.id) ep ON true
 WHERE x.empresa_id=m.empresa_id AND x.obra_id=m.obra_id AND x.origem='ESTORNO' AND x.quantidade_delta>0 AND (x.estorno_de_id=m.id OR ep.qtd IS NOT NULL)
 ) z ON true
 WHERE m.empresa_id=p_empresa_id AND (s.tipo='PERFIL' OR (s.movimento_id IS NULL AND v.tipo='perfil')) AND m.origem IN ('PLANO_CORTE','PLANO_CORTE_LOTE') AND m.quantidade_delta<0 AND (m.criado_em AT TIME ZONE 'America/Recife')::date BETWEEN p_inicio AND p_fim
 ), pesos AS (
 SELECT *, CASE WHEN historico THEN CASE WHEN consistente AND qtd>0 THEN qtd*peso_unitario_kg ELSE NULL END WHEN qtd>0 AND unidade='KG' THEN qtd WHEN qtd>0 AND unidade='BARRA' AND comprimento_mm>0 AND peso_kg_m>0 THEN qtd*comprimento_mm*peso_kg_m/1000 WHEN qtd>0 AND unidade IN ('M','MT') AND peso_kg_m>0 THEN qtd*peso_kg_m ELSE NULL END kg
 FROM movimentos WHERE qtd<>0
 ), por_fabrica AS (
 SELECT fabrica,coalesce(sum(kg) FILTER(WHERE unidade='KG'),0) kg_registrado,
 coalesce(sum(kg) FILTER(WHERE unidade<>'KG' AND NOT historico),0) kg_estimado,
 coalesce(sum(kg) FILTER(WHERE unidade<>'KG' AND historico),0) kg_historico,
 count(*) FILTER(WHERE kg IS NULL) peso_pendente,count(*) FILTER(WHERE kg IS NOT NULL) peso_com_base
 FROM pesos GROUP BY fabrica
 ), fin AS (
 SELECT * FROM jsonb_to_recordset(financeiro->'fabrica') x(fabrica text,receita_centavos bigint,material_centavos bigint,rateio_centavos bigint)
 ), chaves AS (SELECT fabrica FROM areas UNION SELECT fabrica FROM por_fabrica UNION SELECT fabrica FROM fin)
 SELECT jsonb_build_object('fabrica',coalesce(jsonb_agg(jsonb_build_object('fabrica',k.fabrica,'receita_centavos',coalesce(f.receita_centavos,0),'material_centavos',coalesce(f.material_centavos,0),'rateio_centavos',coalesce(f.rateio_centavos,0),'area_m2',CASE WHEN k.fabrica IS NOT NULL AND a.receita=f.receita_centavos AND a.area_m2>0 THEN a.area_m2 ELSE NULL END,'kg_registrado',coalesce(p.kg_registrado,0),'kg_estimado',coalesce(p.kg_estimado,0),'kg_historico',coalesce(p.kg_historico,0),'peso_pendente',coalesce(p.peso_pendente,0),'peso_com_base',coalesce(p.peso_com_base,0)) ORDER BY k.fabrica NULLS LAST),'[]'::jsonb),
 'peso_pendente',coalesce(sum(p.peso_pendente),0)) INTO resultado
 FROM chaves k LEFT JOIN fin f ON f.fabrica IS NOT DISTINCT FROM k.fabrica LEFT JOIN areas a ON a.fabrica IS NOT DISTINCT FROM k.fabrica LEFT JOIN por_fabrica p ON p.fabrica IS NOT DISTINCT FROM k.fabrica;
 RETURN resultado;
END $function$;
REVOKE ALL ON FUNCTION public.ew_indicadores_industriais(p_empresa_id uuid, p_inicio date, p_fim date) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_conferencia_mes(p_empresa_id uuid, p_competencia date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE fim date;r jsonb;ind jsonb;rateio jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_pessoal(p_empresa_id,false);
 IF auth.uid() IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 OR p_competencia>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 fim:=(p_competencia+interval '1 month - 1 day')::date;
 ind:=public.ew_indicadores_industriais(p_empresa_id,p_competencia,fim);
 rateio:=public.ew_rateio_industrial_consultar(p_empresa_id,p_competencia,fim);
 WITH custos AS(
 SELECT fabrica,receita_centavos,material_centavos,rateio_centavos,area_m2
 FROM jsonb_to_recordset(ind->'fabrica') z(fabrica text,receita_centavos bigint,material_centavos bigint,rateio_centavos bigint,area_m2 numeric)
 ), folha AS(
 SELECT g.nome fabrica,sum(f.salarios+f.encargos+f.beneficios) total,count(*) n
 FROM ew_financeiro_interna.folhas_industriais f LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=f.empresa_id AND g.id=f.galpao_id WHERE f.empresa_id=p_empresa_id AND f.competencia=p_competencia AND f.estornado_em IS NULL GROUP BY g.nome
 ), ativos AS(
 SELECT g.nome fabrica,a.id,d.valor_centavos,d.ativo_id IS NULL pendente
 FROM ew_financeiro_interna.ativos_industriais a
 LEFT JOIN LATERAL(SELECT destino_id FROM ew_financeiro_interna.movimentacoes_industriais m WHERE m.empresa_id=a.empresa_id AND m.tipo='ATIVO' AND m.entidade_id=a.id AND m.data_evento<=p_competencia ORDER BY data_evento DESC LIMIT 1)m ON true
 LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=a.empresa_id AND g.id=coalesce(m.destino_id,a.galpao_id)
 LEFT JOIN ew_financeiro_interna.depreciacoes_industriais d ON d.empresa_id=a.empresa_id AND d.ativo_id=a.id AND d.competencia=p_competencia
 WHERE a.empresa_id=p_empresa_id AND p_competencia>=a.inicio AND p_competencia<a.inicio+make_interval(months=>a.vida_meses)
 ), dep AS(
 SELECT fabrica,coalesce(sum(valor_centavos),0) total,count(*) FILTER(WHERE pendente) pendencias,count(*) ativos FROM ativos GROUP BY fabrica
 ), mao AS(
 SELECT fabrica,sum(valor_centavos) total FROM jsonb_to_recordset(rateio->'rateios') z(fabrica text,valor_centavos bigint,classe text,valido boolean) WHERE classe='CUSTO_MAO_OBRA' AND valido GROUP BY fabrica
 ), manut AS(
 SELECT g.nome fabrica,sum(o.custo_centavos) total,count(*) n
 FROM ew_financeiro_interna.ferramentas_ocorrencias o LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=o.empresa_id AND g.id=o.local_id
 WHERE o.empresa_id=p_empresa_id AND o.custo_centavos>0 AND o.criado_em>=(p_competencia::timestamp AT TIME ZONE 'America/Recife') AND o.criado_em<((fim+1)::timestamp AT TIME ZONE 'America/Recife')
 GROUP BY g.nome
 ), chaves AS(SELECT fabrica FROM custos UNION SELECT fabrica FROM folha UNION SELECT fabrica FROM dep UNION SELECT fabrica FROM mao UNION SELECT fabrica FROM manut)
 SELECT jsonb_build_object('competencia',p_competencia,'mes_encerrado',fim<(now() AT TIME ZONE 'America/Recife')::date,
 'rateio_pendente_centavos',(rateio->>'industrial_classificado_centavos')::numeric-(rateio->>'rateado_centavos')::numeric,
 'rateios_pendentes',rateio->'rateios_pendentes',
 'fabrica',coalesce(jsonb_agg(jsonb_build_object('fabrica',k.fabrica,'receita_centavos',coalesce(c.receita_centavos,0),'material_centavos',coalesce(c.material_centavos,0),'rateio_centavos',coalesce(c.rateio_centavos,0),'area_m2',c.area_m2,'folha_centavos',f.total,'folhas',coalesce(f.n,0),'mao_obra_rateada_centavos',coalesce(m.total,0),'diferenca_folha_centavos',CASE WHEN f.n=1 THEN f.total-coalesce(m.total,0) END,'depreciacao_centavos',coalesce(d.total,0),'ativos',coalesce(d.ativos,0),'depreciacoes_pendentes',coalesce(d.pendencias,0),'manutencao_informada_centavos',coalesce(mt.total,0),'manutencoes_com_custo',coalesce(mt.n,0)) ORDER BY k.fabrica NULLS LAST),'[]'::jsonb)) INTO r
 FROM chaves k LEFT JOIN custos c ON c.fabrica IS NOT DISTINCT FROM k.fabrica LEFT JOIN folha f ON f.fabrica IS NOT DISTINCT FROM k.fabrica LEFT JOIN dep d ON d.fabrica IS NOT DISTINCT FROM k.fabrica LEFT JOIN mao m ON m.fabrica IS NOT DISTINCT FROM k.fabrica LEFT JOIN manut mt ON mt.fabrica IS NOT DISTINCT FROM k.fabrica;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_conferencia_mes(p_empresa_id uuid, p_competencia date) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_horas_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Período inválido.';END IF;
 WITH h AS MATERIALIZED(SELECT h.*,g.nome FROM ew_financeiro_interna.horas_industriais h LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=h.empresa_id AND g.id=h.galpao_id WHERE h.empresa_id=p_empresa_id AND h.data_trabalho BETWEEN p_inicio AND p_fim),
 totais AS(SELECT galpao_id,nome,sum(minutos) minutos,count(*) dias_informados FROM h WHERE estornado_em IS NULL GROUP BY galpao_id,nome)
 SELECT jsonb_build_object('total',(SELECT count(*) FROM h),'registros',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.data_trabalho DESC,x.operacao_id) FROM (SELECT operacao_id,galpao_id,nome,data_trabalho,minutos,motivo,estornado_em,estorno_motivo FROM h ORDER BY (estornado_em IS NOT NULL),data_trabalho DESC,operacao_id LIMIT 500)x),'[]'::jsonb),
 'totais',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY nome,galpao_id) FROM totais t),'[]'::jsonb)) INTO r;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_horas_consultar(p_empresa_id uuid, p_inicio date, p_fim date) FROM PUBLIC,anon,authenticated,service_role;
