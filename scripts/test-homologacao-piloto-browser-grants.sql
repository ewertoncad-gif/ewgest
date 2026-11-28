\set ON_ERROR_STOP on
BEGIN;
CREATE OR REPLACE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT $1='00000000-0000-0000-0000-000000000001' AND auth.uid()='00000000-0000-0000-0000-000000000099' AND CASE
 WHEN $2 IN ('financeiro.consultar','relatorios.financeiros') THEN current_setting('test.nivel',true) IN ('1','2','5','6')
 WHEN $2 IN ('financeiro.despesas','compras.consultar','compras.consultar_valores') THEN current_setting('test.nivel',true) IN ('1','2','5')
 WHEN $2='estoque.consultar' THEN current_setting('test.nivel',true) IN ('1','2','3','4','6','7')
 ELSE false END AND $2 IS DISTINCT FROM current_setting('test.revogar',true)
$$;
INSERT INTO public.ew_fornecedores(id,empresa_id,nome) VALUES('70000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','Fornecedor A');
GRANT EXECUTE ON FUNCTION public.ew_fin_empresa_consultar_piloto(uuid,date,date),public.ew_manutencao_conciliar_pagina(uuid,date,integer,integer),public.ew_fin_empresa_criar_titulo_documental(uuid,uuid,jsonb) TO authenticated;
COMMIT;
