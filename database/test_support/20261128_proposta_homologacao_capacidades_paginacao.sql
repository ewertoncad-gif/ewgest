-- Adapter candidato sem grants, somente fixture após #213 e #215.
CREATE FUNCTION public.ew_manutencao_conciliar_pagina(p_empresa_id uuid,p_competencia date,p_limite integer,p_offset integer)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $fn$
 SELECT ew_financeiro_interna.manutencao_consultar_pagina(p_empresa_id,p_competencia,p_limite,p_offset)
$fn$;
CREATE FUNCTION ew_financeiro_interna.fin_consulta_capacidades(e uuid,inicio date,fim date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $fn$
DECLARE r jsonb;
BEGIN
 r:=ew_financeiro_interna.fin_consulta_documental(e,inicio,fim);
 IF auth.uid() IS NOT NULL AND coalesce(public.ew_pode(e,'financeiro.consultar'),false) AND coalesce(public.ew_pode(e,'relatorios.financeiros'),false)
 AND coalesce(public.ew_pode(e,'estoque.consultar'),false) AND coalesce(public.ew_pode(e,'compras.consultar_valores'),false)
 THEN RETURN r||jsonb_build_object('manutencao_paginada_versao',1);END IF;
 RETURN r;
END;$fn$;
REVOKE ALL ON FUNCTION public.ew_manutencao_conciliar_pagina(uuid,date,integer,integer),ew_financeiro_interna.fin_consulta_capacidades(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
