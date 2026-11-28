-- Exclusivamente fixture descartável; NÃO é migração.
-- Fronteira candidata: proprietário confiável, sem login, revisão de ACL obrigatória.
CREATE FUNCTION public.ew_fin_empresa_consultar_piloto(p_empresa_id uuid,p_inicio date,p_fim date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) OR NOT coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) THEN RAISE EXCEPTION 'Sem acesso' USING ERRCODE='42501'; END IF;
 RETURN ew_financeiro_interna.fin_consulta_capacidades(p_empresa_id,p_inicio,p_fim);
END $$;
CREATE OR REPLACE FUNCTION public.ew_manutencao_conciliar_pagina(p_empresa_id uuid,p_competencia date,p_limite integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT (coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false)) THEN RAISE EXCEPTION 'Sem acesso' USING ERRCODE='42501'; END IF;
 RETURN ew_financeiro_interna.manutencao_consultar_pagina(p_empresa_id,p_competencia,p_limite,p_offset);
END $$;
-- O adapter documental existente já exige sessão e cinco flags; elevar somente na fixture.
ALTER FUNCTION public.ew_fin_empresa_criar_titulo_documental(uuid,uuid,jsonb) SECURITY DEFINER;
REVOKE ALL ON FUNCTION public.ew_fin_empresa_consultar_piloto(uuid,date,date),public.ew_manutencao_conciliar_pagina(uuid,date,integer,integer),public.ew_fin_empresa_criar_titulo_documental(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
-- Sem grants nesta proposta: habilitar apenas em fixture com owner e ACL revisados.
