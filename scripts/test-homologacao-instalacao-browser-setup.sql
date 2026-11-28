\set ON_ERROR_STOP on
BEGIN;
-- Only after the operational fixture, in a separate disposable database.
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.perm='yes';
CREATE TABLE public.test_instalacao_browser_seed(obra_a uuid,obra_b uuid,titulo uuid,dia date);
INSERT INTO public.test_instalacao_browser_seed VALUES(gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),(now() AT TIME ZONE 'America/Recife')::date);
INSERT INTO public.obras(id,empresa_id,nome,codigo)
SELECT obra_a,'00000000-0000-0000-0000-000000000001'::uuid,'Browser A','BROWSER-A' FROM public.test_instalacao_browser_seed
UNION ALL SELECT obra_b,'00000000-0000-0000-0000-000000000001'::uuid,'Browser B','BROWSER-B' FROM public.test_instalacao_browser_seed;
INSERT INTO ew_financeiro_interna.titulos(id,empresa_id,tipo,origem_tipo,competencia,categoria,centro_custo,valor_centavos,descricao)
SELECT titulo,'00000000-0000-0000-0000-000000000001','PAGAR','MANUAL',dia,'Instalação','OBRA',8000,'Serviço sintético navegador' FROM public.test_instalacao_browser_seed;
SELECT public.ew_dre_classificar_titulo('00000000-0000-0000-0000-000000000001',titulo,gen_random_uuid(),0,'CUSTO_SERVICOS','Classificação para navegador') FROM public.test_instalacao_browser_seed;
-- Two billed installation areas for the actual UI preview (synthetic invoices only).
DO $$ DECLARE x record; a uuid; b uuid; BEGIN
 FOR x IN SELECT obra_a obra,dia,1 area FROM public.test_instalacao_browser_seed UNION ALL SELECT obra_b,dia,2 FROM public.test_instalacao_browser_seed LOOP
 a:=gen_random_uuid();b:=gen_random_uuid();
 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo,quantidade,largura_mm,altura_mm) VALUES(a,'00000000-0000-0000-0000-000000000001',x.obra,'UI-AREA',1,x.area*1000,1000);
 INSERT INTO public.ew_obra_faturamentos(id,empresa_id,obra_id,categoria,data_faturamento,numero_documento,valor_total,criado_por,operacao_id) VALUES(b,'00000000-0000-0000-0000-000000000001',x.obra,'instalacao',x.dia,'UI-'||a::text,100,auth.uid(),gen_random_uuid());
 INSERT INTO public.ew_obra_faturamentos_itens(faturamento_id,empresa_id,esquadria_id,quantidade,valor_unitario,valor_total,area_m2,preco_m2) VALUES(b,'00000000-0000-0000-0000-000000000001',a,1,100,100,x.area,100::numeric/x.area);
 END LOOP;
END $$;
-- Synthetic matrix: financial level 5 receives cost consultation in this scenario, not a production flag change.
CREATE OR REPLACE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT $1='00000000-0000-0000-0000-000000000001'::uuid AND auth.uid()='00000000-0000-0000-0000-000000000099'::uuid AND CASE
 WHEN $2 IN ('financeiro.consultar','relatorios.financeiros','compras.consultar_valores','estoque.consultar') THEN current_setting('test.nivel',true) IN ('1','2','5')
 WHEN $2 IN ('financeiro.despesas','financeiro.faturar','financeiro.cancelar_despesas') THEN current_setting('test.nivel',true) IN ('1','2','5')
 ELSE false END
$$;
GRANT EXECUTE ON FUNCTION public.ew_rentabilidade_obra_piloto(uuid,uuid,date,date),public.ew_instalacao_consultar(uuid,uuid,date,date),public.ew_instalacao_ratear(uuid,uuid,uuid,jsonb,text),public.ew_instalacao_estornar_lote(uuid,uuid,uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ew_instalacao_catalogo_piloto(uuid),public.ew_instalacao_apropriar(uuid,uuid,uuid,uuid,text),public.ew_instalacao_estornar(uuid,uuid,uuid,text),public.ew_instalacao_previa_area(uuid,uuid,uuid[],date,date),public.ew_instalacao_ratear_area(uuid,uuid,uuid,uuid[],date,date,jsonb,text) TO authenticated;
DO $$ DECLARE f text; r text; BEGIN
 FOREACH f IN ARRAY ARRAY['public.ew_rentabilidade_obra_piloto(uuid,uuid,date,date)','public.ew_instalacao_consultar(uuid,uuid,date,date)','public.ew_instalacao_ratear(uuid,uuid,uuid,jsonb,text)','public.ew_instalacao_estornar_lote(uuid,uuid,uuid,text)'] LOOP
 FOREACH r IN ARRAY ARRAY['anon','service_role'] LOOP
 IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION 'ACL indevida: % %',r,f;END IF;
 END LOOP;END LOOP;
 IF has_table_privilege('authenticated','ew_financeiro_interna.instalacao_apropriacoes','SELECT') OR has_table_privilege('authenticated','ew_financeiro_interna.instalacao_lotes','UPDATE') THEN RAISE EXCEPTION 'Acesso privado indevido';END IF;
END $$;
COMMIT;
