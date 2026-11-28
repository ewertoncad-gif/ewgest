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
-- Real versioned financial read function, adapted only through fixture source relations.
ALTER TABLE ew_financeiro_interna.titulos ADD COLUMN origem_id uuid,ADD COLUMN contraparte text DEFAULT 'Fornecedor sintético',ADD COLUMN numero_documento text DEFAULT 'CI',ADD COLUMN vencimento date DEFAULT current_date,ADD COLUMN cancelamento_motivo text;
CREATE TABLE ew_financeiro_interna.baixas(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid,titulo_id uuid,valor_centavos bigint,data_baixa date,meio text,observacoes text,estornado_em timestamptz,estorno_motivo text);
CREATE TABLE ew_financeiro_interna.documentos_origem(empresa_id uuid,origem_tipo text,origem_id uuid,tipo text,descricao text,contraparte text,numero_documento text,categoria text,competencia date,valor_centavos bigint,valido boolean);
ALTER TABLE ew_financeiro_interna.baixas ENABLE ROW LEVEL SECURITY;
ALTER TABLE ew_financeiro_interna.documentos_origem ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.baixas,ew_financeiro_interna.documentos_origem FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_fin_empresa_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_ver_estoque boolean;v_result jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir(p_empresa_id);
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Selecione período de até 367 dias.';END IF;
 v_ver_estoque:=public.ew_pode(p_empresa_id,'compras.consultar_valores');
 WITH tit AS MATERIALIZED (
  SELECT t.*,t.origem_tipo='MANUAL' OR coalesce(d.valido AND d.valor_centavos=t.valor_centavos,false) origem_valida,
   coalesce(b.pago,0)::bigint baixado_centavos,
   t.valor_centavos-coalesce(b.pago,0)::bigint saldo_centavos
  FROM ew_financeiro_interna.titulos t LEFT JOIN ew_financeiro_interna.documentos_origem d ON d.empresa_id=t.empresa_id AND d.origem_tipo=t.origem_tipo AND d.origem_id=t.origem_id
  LEFT JOIN LATERAL (SELECT sum(valor_centavos) pago FROM ew_financeiro_interna.baixas b WHERE b.empresa_id=t.empresa_id AND b.titulo_id=t.id AND b.estornado_em IS NULL) b ON true
  WHERE t.empresa_id=p_empresa_id AND (v_ver_estoque OR t.origem_tipo<>'NOTA_ESTOQUE')
 ), docs AS MATERIALIZED (
  SELECT d.* FROM ew_financeiro_interna.documentos_origem d WHERE d.empresa_id=p_empresa_id AND d.valido AND d.valor_centavos>0 AND (v_ver_estoque OR d.origem_tipo<>'NOTA_ESTOQUE')
   AND NOT EXISTS(SELECT 1 FROM tit t WHERE t.origem_tipo=d.origem_tipo AND t.origem_id=d.origem_id AND t.cancelado_em IS NULL)
 ), caixa AS MATERIALIZED (
  SELECT t.tipo,t.centro_custo,b.valor_centavos,b.data_baixa
  FROM tit t JOIN ew_financeiro_interna.baixas b ON b.empresa_id=t.empresa_id AND b.titulo_id=t.id
  WHERE b.estornado_em IS NULL AND b.data_baixa BETWEEN p_inicio AND p_fim
 ), centros AS (
  SELECT centro_custo,coalesce(sum(valor_centavos) FILTER(WHERE tipo='PAGAR'),0) saidas_centavos,coalesce(sum(valor_centavos) FILTER(WHERE tipo='RECEBER'),0) entradas_centavos FROM caixa GROUP BY centro_custo
 ), listados AS (
  SELECT id,tipo,origem_tipo,origem_id,descricao,contraparte,numero_documento,categoria,centro_custo,competencia,vencimento,valor_centavos,baixado_centavos,saldo_centavos,origem_valida,cancelado_em,cancelamento_motivo,
   CASE WHEN cancelado_em IS NOT NULL THEN 'CANCELADO' WHEN NOT origem_valida THEN 'ORIGEM PENDENTE' WHEN saldo_centavos=0 THEN 'LIQUIDADO' WHEN baixado_centavos>0 THEN 'PARCIAL' ELSE 'ABERTO' END situacao,
   (SELECT coalesce(jsonb_agg(jsonb_build_object('id',b.id,'valor_centavos',b.valor_centavos,'data_baixa',b.data_baixa,'meio',b.meio,'observacoes',b.observacoes,'estornado_em',b.estornado_em,'estorno_motivo',b.estorno_motivo) ORDER BY b.data_baixa DESC,b.id),'[]'::jsonb)
    FROM ew_financeiro_interna.baixas b WHERE b.empresa_id=t.empresa_id AND b.titulo_id=t.id) baixas
  FROM tit t
  ORDER BY (cancelado_em IS NOT NULL), (saldo_centavos=0),vencimento,id LIMIT 500
 )
 SELECT jsonb_build_object(
  'escopo_completo',v_ver_estoque,
  'a_pagar_centavos',coalesce((SELECT sum(saldo_centavos) FROM tit WHERE cancelado_em IS NULL AND origem_valida AND tipo='PAGAR'),0),
  'a_receber_centavos',coalesce((SELECT sum(saldo_centavos) FROM tit WHERE cancelado_em IS NULL AND origem_valida AND tipo='RECEBER'),0),
  'vencido_pagar_centavos',coalesce((SELECT sum(saldo_centavos) FROM tit WHERE cancelado_em IS NULL AND origem_valida AND tipo='PAGAR' AND vencimento<current_date),0),
  'vencido_receber_centavos',coalesce((SELECT sum(saldo_centavos) FROM tit WHERE cancelado_em IS NULL AND origem_valida AND tipo='RECEBER' AND vencimento<current_date),0),
  'entradas_centavos',coalesce((SELECT sum(valor_centavos) FROM caixa WHERE tipo='RECEBER'),0),
  'saidas_centavos',coalesce((SELECT sum(valor_centavos) FROM caixa WHERE tipo='PAGAR'),0),
  'origens_pendentes',(SELECT count(*) FROM tit WHERE cancelado_em IS NULL AND NOT origem_valida),
  'documentos_sem_programacao',(SELECT count(*) FROM docs),
  'titulos_total',(SELECT count(*) FROM tit),
  'titulos',coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY (l.cancelado_em IS NOT NULL),(l.saldo_centavos=0),l.vencimento,l.id) FROM listados l),'[]'::jsonb),
  'documentos',coalesce((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.competencia DESC,d.origem_id) FROM (SELECT origem_tipo,origem_id,tipo,descricao,contraparte,numero_documento,categoria,competencia,valor_centavos FROM docs ORDER BY competencia DESC,origem_id LIMIT 500)d),'[]'::jsonb),
  'centros',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'nome',nome) ORDER BY nome,id) FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND ativo),'[]'::jsonb),
  'caixa_centros',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY centro_custo) FROM centros c),'[]'::jsonb)) INTO v_result;
 RETURN v_result;
END $function$;

CREATE FUNCTION ew_financeiro_interna.documental_permitido(e uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $fn$
 SELECT auth.uid() IS NOT NULL AND coalesce(public.ew_pode(e,'financeiro.consultar'),false)
 AND coalesce(public.ew_pode(e,'relatorios.financeiros'),false)
 AND coalesce(public.ew_pode(e,'financeiro.despesas'),false)
 AND coalesce(public.ew_pode(e,'compras.consultar'),false)
 AND coalesce(public.ew_pode(e,'compras.consultar_valores'),false)
$fn$;

CREATE FUNCTION ew_financeiro_interna.fin_consulta_documental(e uuid,inicio date,fim date)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' AS $fn$
DECLARE r jsonb;fs jsonb;n bigint;
BEGIN
 r:=public.ew_fin_empresa_consultar(e,inicio,fim);
 IF NOT ew_financeiro_interna.documental_permitido(e) THEN RETURN r;END IF;
 SELECT count(*) INTO n FROM public.ew_fornecedores WHERE empresa_id=e AND ativo;
 IF n>5000 THEN RETURN r;END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome) ORDER BY nome,id),'[]') INTO fs FROM public.ew_fornecedores WHERE empresa_id=e AND ativo;
 RETURN r||jsonb_build_object('identidade_documental',jsonb_build_object('versao',1,'nfe',true,'fornecedores',fs));
END;$fn$;

REVOKE ALL ON FUNCTION ew_financeiro_interna.documental_permitido(uuid),ew_financeiro_interna.fin_consulta_documental(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
-- Minimal source relations for the versioned maintenance reader; no write endpoints exposed.
CREATE TABLE ew_financeiro_interna.ferramentas(empresa_id uuid,id uuid,codigo text,nome text,PRIMARY KEY(empresa_id,id));
CREATE TABLE ew_financeiro_interna.ferramentas_ocorrencias(empresa_id uuid,id uuid,item_id uuid,local_id uuid,custo_centavos bigint,criado_em timestamptz,PRIMARY KEY(empresa_id,id));
CREATE TABLE ew_financeiro_interna.manutencao_conciliacoes(empresa_id uuid,id uuid,ocorrencia_id uuid,titulo_id uuid,motivo text,valor_centavos bigint,criado_em timestamptz,estornado_em timestamptz,estorno_motivo text,PRIMARY KEY(empresa_id,id));
-- No reconciled occurrences in this load scenario; authoritative state is empty.
CREATE VIEW ew_financeiro_interna.manutencao_vinculos_estado AS SELECT empresa_id,id,'REVISAR'::text estado FROM ew_financeiro_interna.manutencao_conciliacoes;
ALTER TABLE ew_financeiro_interna.ferramentas ENABLE ROW LEVEL SECURITY;
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ENABLE ROW LEVEL SECURITY;
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas,ew_financeiro_interna.ferramentas_ocorrencias,ew_financeiro_interna.manutencao_conciliacoes,ew_financeiro_interna.manutencao_vinculos_estado FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO ew_financeiro_interna.ferramentas VALUES('00000000-0000-0000-0000-000000000001','80000000-0000-0000-0000-000000000001','M-CI','Ferramenta sintética');
INSERT INTO ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,id,item_id,custo_centavos,criado_em)
SELECT '00000000-0000-0000-0000-000000000001',gen_random_uuid(),'80000000-0000-0000-0000-000000000001',1,now() FROM generate_series(1,10000);
CREATE INDEX instalacao_ci_manutencao ON ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,criado_em DESC,id DESC) WHERE custo_centavos>0;
ANALYZE ew_financeiro_interna.ferramentas_ocorrencias;
\ir ../database/test_support/20261128_proposta_homologacao_manutencao_paginada.sql
\ir ../database/test_support/20261128_proposta_homologacao_capacidades_paginacao.sql
ALTER FUNCTION public.ew_manutencao_conciliar_pagina(uuid,date,integer,integer) SECURITY DEFINER;
GRANT EXECUTE ON FUNCTION public.ew_manutencao_conciliar_pagina(uuid,date,integer,integer) TO authenticated;

-- Pilot boundary delegates to the actual versioned financial query; no simulated JSON in the browser.
CREATE FUNCTION public.ew_fin_empresa_consultar_piloto(p_empresa_id uuid,p_inicio date,p_fim date) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) OR NOT coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) THEN RAISE EXCEPTION 'Sem acesso' USING ERRCODE='42501';END IF;
 RETURN ew_financeiro_interna.fin_consulta_capacidades(p_empresa_id,p_inicio,p_fim);
END $fn$;
REVOKE ALL ON FUNCTION public.ew_fin_empresa_consultar(uuid,date,date),public.ew_fin_empresa_consultar_piloto(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_fin_empresa_consultar_piloto(uuid,date,date) TO authenticated;
-- Synthetic matrix: financial level 5 receives cost consultation in this scenario, not a production flag change.
CREATE OR REPLACE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT $1='00000000-0000-0000-0000-000000000001'::uuid AND auth.uid()='00000000-0000-0000-0000-000000000099'::uuid AND CASE
 WHEN $2 IN ('financeiro.consultar','relatorios.financeiros') THEN current_setting('test.nivel',true) IN ('1','2','5','6')
 WHEN $2 IN ('compras.consultar','compras.consultar_valores','estoque.consultar') THEN current_setting('test.nivel',true) IN ('1','2','5')
 WHEN $2 IN ('financeiro.despesas','financeiro.faturar','financeiro.cancelar_despesas') THEN current_setting('test.nivel',true) IN ('1','2','5')
 ELSE false END
$$;
GRANT EXECUTE ON FUNCTION public.ew_rentabilidade_obra_piloto(uuid,uuid,date,date),public.ew_instalacao_consultar(uuid,uuid,date,date),public.ew_instalacao_ratear(uuid,uuid,uuid,jsonb,text),public.ew_instalacao_estornar_lote(uuid,uuid,uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ew_instalacao_catalogo_piloto(uuid),public.ew_instalacao_apropriar(uuid,uuid,uuid,uuid,text),public.ew_instalacao_estornar(uuid,uuid,uuid,text),public.ew_instalacao_previa_area(uuid,uuid,uuid[],date,date),public.ew_instalacao_ratear_area(uuid,uuid,uuid,uuid[],date,date,jsonb,text) TO authenticated;
-- Add a real partial payment in the disposable source to exercise balance and cash.
INSERT INTO ew_financeiro_interna.baixas(empresa_id,titulo_id,valor_centavos,data_baixa,meio,observacoes)
SELECT '00000000-0000-0000-0000-000000000001',titulo,1000,dia,'Pix','Baixa sintética' FROM public.test_instalacao_browser_seed;
CREATE INDEX instalacao_ci_baixas_titulo ON ew_financeiro_interna.baixas(empresa_id,titulo_id) WHERE estornado_em IS NULL;
CREATE INDEX instalacao_ci_faturas_area ON public.ew_obra_faturamentos(empresa_id,obra_id,data_faturamento) WHERE categoria='instalacao' AND status='emitido' AND cancelado_em IS NULL;
CREATE INDEX instalacao_ci_fatura_itens ON public.ew_obra_faturamentos_itens(empresa_id,faturamento_id);
DO $$ DECLARE f text; r text; BEGIN
 FOREACH f IN ARRAY ARRAY['public.ew_rentabilidade_obra_piloto(uuid,uuid,date,date)','public.ew_instalacao_consultar(uuid,uuid,date,date)','public.ew_instalacao_ratear(uuid,uuid,uuid,jsonb,text)','public.ew_instalacao_estornar_lote(uuid,uuid,uuid,text)'] LOOP
 FOREACH r IN ARRAY ARRAY['anon','service_role'] LOOP
 IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION 'ACL indevida: % %',r,f;END IF;
 END LOOP;END LOOP;
 IF has_table_privilege('authenticated','ew_financeiro_interna.instalacao_apropriacoes','SELECT') OR has_table_privilege('authenticated','ew_financeiro_interna.instalacao_lotes','UPDATE') THEN RAISE EXCEPTION 'Acesso privado indevido';END IF;
END $$;
COMMIT;
