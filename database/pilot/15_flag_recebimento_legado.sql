-- Candidata exclusiva do projeto piloto evvoqgkldmpesmyyivzt. Nunca produção.
-- Mantém a assinatura, perfil legado, sessão, empresa e regras de soma.
BEGIN;
SET LOCAL lock_timeout='5s';
DO $guard$
BEGIN
 IF (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas p JOIN public.empresas e ON e.id=p.empresa_id WHERE (p.codigo='A' AND e.nome='EWGEST PILOTO SINTETICO A') OR (p.codigo='B' AND e.nome='EWGEST PILOTO SINTETICO B'))<>2
 OR EXISTS(SELECT 1 FROM public.usuarios_login l WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.piloto_empresas_sinteticas p WHERE p.empresa_id=l.empresa_id))
 THEN RAISE EXCEPTION 'Ambiente piloto divergente'; END IF;
END $guard$;
CREATE OR REPLACE FUNCTION public.ew_quantidades_recebidas_obra(p_empresa_id uuid, p_obra_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=auth.uid(); v_result jsonb;
begin
 perform public.ew_exigir_sessao_atual();
 if v_uid is null or not public.ew_pode(p_empresa_id,'estoque.receber') or not exists (
  select 1 from public.usuarios_empresas u where u.usuario_id=v_uid
    and u.empresa_id=p_empresa_id and u.perfil in ('almoxarife','administrador')
 ) or not exists (
  select 1 from public.obras o where o.id=p_obra_id and o.empresa_id=p_empresa_id
 ) then
  raise exception 'Acesso não autorizado ao recebimento.';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object(
   'variacao_id',r.variacao_id,'comprimento_mm',r.comprimento_mm,
   'unidade',r.unidade,'quantidade',r.quantidade
 )), '[]'::jsonb)
 into v_result from (
  select n.variacao_id,n.comprimento_mm,n.unidade,sum(n.quantidade) quantidade
  from public.ew_nfe_recebimentos n
  join public.ew_obra_despesas_itens i on i.id=n.despesa_item_id and i.empresa_id=n.empresa_id
  join public.ew_obra_despesas d on d.id=i.despesa_id and d.empresa_id=n.empresa_id
  where n.empresa_id=p_empresa_id and n.obra_id=p_obra_id and d.status='aprovada' and n.estornado_em is null
  group by n.variacao_id,n.comprimento_mm,n.unidade
 ) r;
 return coalesce(v_result,'[]'::jsonb);
end
$function$;
-- CREATE OR REPLACE preserva ACL e proprietário; não concede permissões novas.
DO $verify$
BEGIN
 IF has_function_privilege('anon','public.ew_quantidades_recebidas_obra(uuid,uuid)','EXECUTE')
 OR NOT has_function_privilege('authenticated','public.ew_quantidades_recebidas_obra(uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'ACL divergente'; END IF;
END $verify$;
NOTIFY pgrst,'reload schema';
COMMIT;
