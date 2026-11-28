-- Aplicar exclusivamente em ewgest-restauracao-teste; não executar em produção.
CREATE OR REPLACE FUNCTION public.ew_entregas_pendentes_producao(p_empresa_id uuid, p_obra_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=auth.uid();v_result jsonb;
begin
 IF NOT public.ew_pode(p_empresa_id,'estoque.consultar') THEN RAISE EXCEPTION 'PERMISSAO_NEGADA: estoque.consultar'; END IF;
 IF NOT public.ew_pode(p_empresa_id,'estoque.baixar') THEN RAISE EXCEPTION 'PERMISSAO_NEGADA: estoque.baixar'; END IF;
 perform public.ew_exigir_sessao_atual();
 if v_uid is null or not exists(select 1 from public.usuarios_empresas u
  where u.usuario_id=v_uid and u.empresa_id=p_empresa_id
  and u.perfil in ('administrador','almoxarife'))
 then raise exception 'Sem permissão para consultar entregas à produção.';end if;
 if not exists(select 1 from public.obras o where o.id=p_obra_id and o.empresa_id=p_empresa_id
   and o.arquivada_em is null)
 then raise exception 'Obra não encontrada ou arquivada.';end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'tipo',x.tipo,'id',x.id,'data',x.data_liberacao,'fabrica',x.fabrica,
  'codigo',x.codigo,'arquivo',x.arquivo_nome,'materiais',x.materiais
 ) order by x.data_liberacao desc,x.id),'[]'::jsonb) into v_result
 from (
  select 'PLANO'::text tipo,p.id,p.data_liberacao,l.fabrica,
   e.codigo,p.arquivo_nome,p.materiais_confirmados materiais
  from public.ew_planos_liberados p
   join public.liberacoes_corte l on l.id=p.liberacao_id and l.cancelado_em is null
   join public.esquadrias e on e.id=p.esquadria_id
  where p.empresa_id=p_empresa_id and p.obra_id=p_obra_id and p.entregue_em is null
   and jsonb_typeof(p.materiais_confirmados)='array'
   and jsonb_array_length(p.materiais_confirmados)>0
   and not exists(select 1 from public.ew_estoque_obras_movimentos m
     where m.empresa_id=p_empresa_id and m.obra_id=p_obra_id
     and m.liberacao_id=p.liberacao_id and m.origem='PLANO_CORTE')
  union all
  select 'LOTE'::text tipo,l.id,l.data_liberacao,l.fabrica,
   'LOTE CEM'::text codigo,l.arquivo_nome,l.materiais_confirmados materiais
  from public.ew_liberacoes_lotes l
  where l.empresa_id=p_empresa_id and l.obra_id=p_obra_id and l.cancelado_em is null
   and l.entregue_em is null and jsonb_typeof(l.materiais_confirmados)='array'
   and jsonb_array_length(l.materiais_confirmados)>0
   and not exists(select 1 from public.ew_estoque_obras_movimentos m
     where m.empresa_id=p_empresa_id and m.obra_id=p_obra_id
     and m.lote_id=l.id and m.origem='PLANO_CORTE_LOTE')
 ) x;
 return v_result;
end
$function$;
REVOKE ALL ON FUNCTION public.ew_entregas_pendentes_producao(uuid,uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.ew_entregas_pendentes_producao(uuid,uuid) TO authenticated;
