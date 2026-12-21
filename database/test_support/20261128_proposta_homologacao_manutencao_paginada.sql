-- PROPOSTA em fixture descartável, dependência #208 revisada. Não aplicar ao Supabase.
CREATE OR REPLACE FUNCTION ew_financeiro_interna.manutencao_consultar_pagina(p_empresa_id uuid, p_competencia date, p_limite integer, p_offset integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 OR p_competencia>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 200 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000 THEN RAISE EXCEPTION 'Paginação inválida';END IF;
 WITH o AS MATERIALIZED(
 SELECT o.id,o.local_id,g.nome local,f.codigo,f.nome,o.custo_centavos,o.criado_em FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=o.empresa_id AND f.id=o.item_id LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=o.empresa_id AND g.id=o.local_id
 WHERE o.empresa_id=p_empresa_id AND o.custo_centavos>0 AND o.criado_em>=(p_competencia::timestamp AT TIME ZONE 'America/Recife') AND o.criado_em<((p_competencia+interval '1 month') AT TIME ZONE 'America/Recife')
 ), v AS MATERIALIZED(
 SELECT o.*,c.id conciliacao_id,c.titulo_id,t.descricao titulo,c.motivo,CASE WHEN c.id IS NULL THEN 'PENDENTE' WHEN EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_vinculos_estado m WHERE m.empresa_id=p_empresa_id AND m.id=c.id AND m.estado='CONCILIADO') THEN 'CONCILIADO' ELSE 'REVISAR' END situacao
 FROM o LEFT JOIN ew_financeiro_interna.manutencao_conciliacoes c ON c.empresa_id=p_empresa_id AND c.ocorrencia_id=o.id AND c.estornado_em IS NULL LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=p_empresa_id AND t.id=c.titulo_id
 ), pagina AS MATERIALIZED (SELECT * FROM v ORDER BY criado_em DESC,id DESC LIMIT p_limite OFFSET p_offset)
 SELECT jsonb_build_object(
 'paginacao',jsonb_build_object('limite',p_limite,'offset',p_offset,'total_ocorrencias',(SELECT count(*) FROM v),'historico_da_pagina',true),
 'ocorrencias',(SELECT coalesce(jsonb_agg(to_jsonb(pagina) ORDER BY criado_em DESC,id DESC),'[]') FROM pagina),
 'total_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v),
 'conciliado_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v WHERE situacao='CONCILIADO'),
 'pendente_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v WHERE situacao<>'CONCILIADO'),
 'titulos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',t.id,'descricao',t.descricao,'local_id',t.galpao_id,'valor_centavos',t.valor_centavos,'saldo_centavos',greatest(t.valor_centavos-coalesce((SELECT sum(c.valor_centavos) FROM ew_financeiro_interna.manutencao_conciliacoes c WHERE c.empresa_id=t.empresa_id AND c.titulo_id=t.id AND c.estornado_em IS NULL),0),0)) ORDER BY t.descricao,t.id),'[]') FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id WHERE t.empresa_id=p_empresa_id AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.competencia>=p_competencia AND t.competencia<p_competencia+interval '1 month' AND c.classe IN ('CUSTO_INDIRETO','CUSTO_SERVICOS') AND EXISTS(SELECT 1 FROM o WHERE o.local_id=t.galpao_id)),
 'historico',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',c.id,'ocorrencia_id',c.ocorrencia_id,'titulo_id',c.titulo_id,'valor_centavos',c.valor_centavos,'motivo',c.motivo,'estornado_em',c.estornado_em,'estorno_motivo',c.estorno_motivo) ORDER BY c.criado_em DESC,c.id DESC),'[]') FROM ew_financeiro_interna.manutencao_conciliacoes c JOIN pagina o ON o.id=c.ocorrencia_id WHERE c.empresa_id=p_empresa_id)) INTO r;
 RETURN r;
END $function$;

REVOKE ALL ON FUNCTION ew_financeiro_interna.manutencao_consultar_pagina(uuid,date,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
