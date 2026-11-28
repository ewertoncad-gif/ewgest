-- PROPOSTA de ensaio privado, não expor RPCs nem aplicar ao Supabase.
CREATE OR REPLACE FUNCTION ew_financeiro_interna.exigir_ferramentas(p_empresa uuid, p_flag text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa,'ferramentas.consultar') OR NOT public.ew_pode(p_empresa,p_flag) THEN RAISE EXCEPTION 'Sem acesso às ferramentas.';END IF;
END $function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.exigir_ferramentas(p_empresa uuid, p_flag text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.exigir_rh(p_empresa uuid, p_flag text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa,'rh.consultar') OR NOT public.ew_pode(p_empresa,p_flag) THEN RAISE EXCEPTION 'Sem acesso ao RH.';END IF;
END $function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.exigir_rh(p_empresa uuid, p_flag text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.ferramenta_estado(p_empresa uuid, p_item uuid)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT coalesce((SELECT estado FROM ew_financeiro_interna.ferramentas_ocorrencias o WHERE empresa_id=p_empresa AND item_id=p_item AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL) ORDER BY sequencia DESC LIMIT 1),'DISPONIVEL')
$function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.ferramenta_estado(p_empresa uuid, p_item uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.ferramenta_guardar_custodia()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(NEW.empresa_id::text||'|FERRAMENTAS',0));
 IF NEW.devolucao_id IS NULL AND ew_financeiro_interna.ferramenta_estado(NEW.empresa_id,NEW.item_id)<>'DISPONIVEL' THEN
  RAISE EXCEPTION 'Ferramenta bloqueada por ocorrência operacional.';
 END IF;
 RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.ferramenta_guardar_custodia() FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramentas_consultar(p_empresa_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.consultar');
 SELECT jsonb_build_object(
 'locais',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome) ORDER BY nome),'[]') FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND ativo),
 'funcionarios',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'nome',f.nome,'matricula',f.matricula) ORDER BY f.nome),'[]') FROM ew_financeiro_interna.funcionarios_industriais f WHERE f.empresa_id=p_empresa_id AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.movimentacoes_industriais m WHERE m.empresa_id=f.empresa_id AND m.tipo='FUNCIONARIO' AND m.entidade_id=f.id AND m.evento='DESLIGAMENTO')),
 'itens',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'codigo',f.codigo,'nome',f.nome,'tipo',f.tipo,'local',g.nome,'entrega_id',c.entrega_id,'responsavel',e.funcionario_nome) ORDER BY f.codigo),'[]') FROM ew_financeiro_interna.ferramentas f LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=f.empresa_id AND g.id=f.local_id LEFT JOIN ew_financeiro_interna.ferramentas_custodia c ON c.empresa_id=f.empresa_id AND c.item_id=f.id AND c.devolucao_id IS NULL AND NOT c.cancelada LEFT JOIN ew_financeiro_interna.ferramentas_entregas e ON e.empresa_id=c.empresa_id AND e.id=c.entrega_id WHERE f.empresa_id=p_empresa_id),
 'maletas',(SELECT coalesce(jsonb_agg(jsonb_build_object('maleta_id',maleta_id,'item_id',item_id)),'[]') FROM ew_financeiro_interna.maleta_itens WHERE empresa_id=p_empresa_id),
 'entregas',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'numero',e.numero,'funcionario_nome',e.funcionario_nome,'matricula',e.matricula,'itens',e.itens,'motivo',e.motivo,'criado_em',e.criado_em,'estorno_id',e.estorno_id,'pendentes',(SELECT coalesce(jsonb_agg(c.item_id),'[]') FROM ew_financeiro_interna.ferramentas_custodia c WHERE c.empresa_id=e.empresa_id AND c.entrega_id=e.id AND c.devolucao_id IS NULL AND NOT c.cancelada)) ORDER BY e.numero DESC),'[]') FROM ew_financeiro_interna.ferramentas_entregas e WHERE e.empresa_id=p_empresa_id),
 'estornos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'tipo',tipo,'romaneio_id',romaneio_id,'motivo',motivo,'criado_em',criado_em) ORDER BY criado_em DESC),'[]') FROM ew_financeiro_interna.ferramentas_estornos WHERE empresa_id=p_empresa_id),
 'devolucoes',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'numero',numero,'entrega_id',entrega_id,'itens',itens,'criado_em',criado_em,'estorno_id',estorno_id) ORDER BY numero DESC),'[]') FROM ew_financeiro_interna.ferramentas_devolucoes WHERE empresa_id=p_empresa_id)) INTO r;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramentas_consultar(p_empresa_id uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_ferramentas_ocorrencias_consultar(p_empresa_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM ew_financeiro_interna.exigir_ferramentas(p_empresa_id,'ferramentas.consultar');
 RETURN jsonb_build_object(
 'estados',(SELECT coalesce(jsonb_object_agg(f.id,ew_financeiro_interna.ferramenta_estado(f.empresa_id,f.id)),'{}') FROM ew_financeiro_interna.ferramentas f WHERE f.empresa_id=p_empresa_id),
 'historico',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'item_id',o.item_id,'codigo',f.codigo,'nome',f.nome,'local',g.nome,'estado',o.estado,'estornado',NOT (NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes dv WHERE dv.empresa_id=o.empresa_id AND dv.id=o.devolucao_id AND dv.estorno_id IS NOT NULL)),'motivo',o.motivo,'criado_em',o.criado_em,'entrega_id',o.entrega_id,'custo_centavos',CASE WHEN public.ew_pode(p_empresa_id,'ferramentas.ocorrencias') THEN o.custo_centavos ELSE NULL END) ORDER BY o.sequencia DESC),'[]') FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=o.empresa_id AND f.id=o.item_id LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=o.empresa_id AND g.id=o.local_id WHERE o.empresa_id=p_empresa_id));
END $function$;
REVOKE ALL ON FUNCTION public.ew_ferramentas_ocorrencias_consultar(p_empresa_id uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_rh_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.consultar');
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Período inválido.';END IF;
 SELECT jsonb_build_object(
 'locais',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome) ORDER BY nome),'[]') FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND ativo),
 'funcionarios',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'matricula',f.matricula,'nome',f.nome,'funcao',f.funcao,'admissao',f.admissao,'local',g.nome,'desligado_em',CASE WHEN m.evento='DESLIGAMENTO' THEN m.data_evento END,'ferramentas_pendentes',(SELECT count(*) FROM ew_financeiro_interna.ferramentas_entregas en JOIN ew_financeiro_interna.ferramentas_custodia c ON c.empresa_id=en.empresa_id AND c.entrega_id=en.id WHERE en.empresa_id=f.empresa_id AND en.funcionario_id=f.id AND c.devolucao_id IS NULL AND NOT c.cancelada AND en.estorno_id IS NULL)) ORDER BY f.nome,f.id),'[]') FROM ew_financeiro_interna.funcionarios_industriais f LEFT JOIN LATERAL(SELECT evento,data_evento,origem_id,destino_id FROM ew_financeiro_interna.movimentacoes_industriais m WHERE m.empresa_id=f.empresa_id AND m.tipo='FUNCIONARIO' AND m.entidade_id=f.id ORDER BY data_evento DESC LIMIT 1)m ON true LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=f.empresa_id AND g.id=coalesce(m.destino_id,m.origem_id,f.galpao_id) WHERE f.empresa_id=p_empresa_id),
 'horas',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',h.operacao_id,'local',g.nome,'data',h.data_trabalho,'minutos',h.minutos,'motivo',h.motivo,'estornado_em',h.estornado_em) ORDER BY h.data_trabalho DESC,h.operacao_id),'[]') FROM ew_financeiro_interna.horas_industriais h LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=h.empresa_id AND g.id=h.galpao_id WHERE h.empresa_id=p_empresa_id AND h.data_trabalho BETWEEN p_inicio AND p_fim),
 'folhas',CASE WHEN public.ew_pode(p_empresa_id,'rh.folha') THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'local',g.nome,'competencia',f.competencia,'salarios',f.salarios,'encargos',f.encargos,'beneficios',f.beneficios,'referencia',f.referencia,'estornado_em',f.estornado_em) ORDER BY f.competencia DESC,f.id),'[]') FROM ew_financeiro_interna.folhas_industriais f LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=f.empresa_id AND g.id=f.galpao_id WHERE f.empresa_id=p_empresa_id AND f.competencia BETWEEN date_trunc('month',p_inicio::timestamp)::date AND p_fim) ELSE '[]'::jsonb END) INTO r;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION public.ew_rh_consultar(p_empresa_id uuid, p_inicio date, p_fim date) FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER ferramentas_custodia_bloqueio BEFORE INSERT ON ew_financeiro_interna.ferramentas_custodia FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.ferramenta_guardar_custodia();
