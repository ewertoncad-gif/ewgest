\set ON_ERROR_STOP on
BEGIN;
DO $guard$ BEGIN IF current_database() IS DISTINCT FROM 'ewgest_instalacao_ci' THEN RAISE EXCEPTION 'Fixture exclusiva do banco descartável ewgest_instalacao_ci';END IF;END $guard$;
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
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ADD COLUMN devolucao_id uuid;
CREATE TABLE ew_financeiro_interna.ferramentas_devolucoes(empresa_id uuid,id uuid,estorno_id uuid,PRIMARY KEY(empresa_id,id));
-- Ensaio descartável: autoridade vigente de manutenção, sem dados reais. Não aplicar ao Supabase.
CREATE TABLE ew_financeiro_interna.manutencao_conciliacoes(
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 ocorrencia_id uuid NOT NULL,
 titulo_id uuid NOT NULL,
 valor_centavos bigint NOT NULL,
 motivo text NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now(),
 estornado_em timestamp with time zone,
 estornado_por uuid,
 estorno_id uuid,
 estorno_motivo text
);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT ew_fk_manut_titulo_empresa FOREIGN KEY (empresa_id, titulo_id) REFERENCES ew_financeiro_interna.titulos(empresa_id, id);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT manutencao_conciliacoes_empresa_id_estorno_id_key UNIQUE (empresa_id, estorno_id);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT manutencao_conciliacoes_empresa_id_ocorrencia_id_fkey FOREIGN KEY (empresa_id, ocorrencia_id) REFERENCES ew_financeiro_interna.ferramentas_ocorrencias(empresa_id, id);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT manutencao_conciliacoes_motivo_check CHECK (((length(motivo) >= 5) AND (length(motivo) <= 400)));
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT manutencao_conciliacoes_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ADD CONSTRAINT manutencao_conciliacoes_valor_centavos_check CHECK ((valor_centavos > 0));
CREATE UNIQUE INDEX manutencao_conciliacao_ativa ON ew_financeiro_interna.manutencao_conciliacoes USING btree (empresa_id, ocorrencia_id) WHERE (estornado_em IS NULL);
CREATE INDEX manutencao_conciliacao_titulo ON ew_financeiro_interna.manutencao_conciliacoes USING btree (empresa_id, titulo_id) WHERE (estornado_em IS NULL);
CREATE INDEX ew_audit_manut_titulo_empresa_idx ON ew_financeiro_interna.manutencao_conciliacoes USING btree (empresa_id, titulo_id);
ALTER TABLE ew_financeiro_interna.manutencao_conciliacoes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.manutencao_conciliacoes FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.manutencao_titulo_valido(p_empresa uuid, p_ocorrencia uuid, p_titulo uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.titulos t ON t.empresa_id=o.empresa_id AND t.id=p_titulo
 JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id
 WHERE o.empresa_id=p_empresa AND o.id=p_ocorrencia AND o.custo_centavos>0 AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.galpao_id=o.local_id
 AND date_trunc('month',t.competencia::timestamp)=date_trunc('month',o.criado_em AT TIME ZONE 'America/Recife') AND c.classe IN ('CUSTO_INDIRETO','CUSTO_SERVICOS'))
$function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.manutencao_titulo_valido(p_empresa uuid, p_ocorrencia uuid, p_titulo uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_manutencao_conciliar(p_empresa_id uuid, p_operacao_id uuid, p_ocorrencia_id uuid, p_titulo_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.manutencao_conciliacoes%ROWTYPE;v bigint;lim bigint;usado bigint;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_ocorrencia_id IS NULL OR p_titulo_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Conciliação inválida.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|MANUTENCAO_CONCILIACAO',0));
 SELECT * INTO a FROM ew_financeiro_interna.manutencao_conciliacoes WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.ocorrencia_id,a.titulo_id,a.motivo) IS DISTINCT FROM (p_ocorrencia_id,p_titulo_id,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'estornado',a.estornado_em IS NOT NULL);
 END IF;
 SELECT custo_centavos INTO v FROM ew_financeiro_interna.ferramentas_ocorrencias WHERE empresa_id=p_empresa_id AND id=p_ocorrencia_id;
 SELECT valor_centavos INTO lim FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF v IS NULL OR lim IS NULL OR NOT ew_financeiro_interna.manutencao_titulo_valido(p_empresa_id,p_ocorrencia_id,p_titulo_id) THEN RAISE EXCEPTION 'Título incompatível: confira competência, fábrica e classificação.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_conciliacoes WHERE empresa_id=p_empresa_id AND ocorrencia_id=p_ocorrencia_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Ocorrência já vinculada.';END IF;
 SELECT coalesce(sum(valor_centavos),0) INTO usado FROM ew_financeiro_interna.manutencao_conciliacoes WHERE empresa_id=p_empresa_id AND titulo_id=p_titulo_id AND estornado_em IS NULL;
 IF v>lim-usado THEN RAISE EXCEPTION 'Custo supera saldo do título disponível para conciliação.';END IF;
 INSERT INTO ew_financeiro_interna.manutencao_conciliacoes(empresa_id,id,ocorrencia_id,titulo_id,valor_centavos,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_ocorrencia_id,p_titulo_id,v,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_manutencao_conciliar(p_empresa_id uuid, p_operacao_id uuid, p_ocorrencia_id uuid, p_titulo_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_manutencao_conciliar_consultar(p_empresa_id uuid, p_competencia date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 OR p_competencia>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 WITH o AS(
 SELECT o.id,o.local_id,g.nome local,f.codigo,f.nome,o.custo_centavos,o.criado_em FROM ew_financeiro_interna.ferramentas_ocorrencias o JOIN ew_financeiro_interna.ferramentas f ON f.empresa_id=o.empresa_id AND f.id=o.item_id LEFT JOIN public.ew_locais_fisicos g ON g.empresa_id=o.empresa_id AND g.id=o.local_id
 WHERE o.empresa_id=p_empresa_id AND o.custo_centavos>0 AND o.criado_em>=(p_competencia::timestamp AT TIME ZONE 'America/Recife') AND o.criado_em<((p_competencia+interval '1 month') AT TIME ZONE 'America/Recife')
 ), v AS(
 SELECT o.*,c.id conciliacao_id,c.titulo_id,t.descricao titulo,c.motivo,CASE WHEN c.id IS NULL THEN 'PENDENTE' WHEN ew_financeiro_interna.manutencao_titulo_valido(p_empresa_id,o.id,c.titulo_id) THEN 'CONCILIADO' ELSE 'REVISAR' END situacao
 FROM o LEFT JOIN ew_financeiro_interna.manutencao_conciliacoes c ON c.empresa_id=p_empresa_id AND c.ocorrencia_id=o.id AND c.estornado_em IS NULL LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=p_empresa_id AND t.id=c.titulo_id
 )
 SELECT jsonb_build_object(
 'ocorrencias',(SELECT coalesce(jsonb_agg(to_jsonb(v) ORDER BY criado_em DESC),'[]') FROM v),
 'total_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v),
 'conciliado_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v WHERE situacao='CONCILIADO'),
 'pendente_centavos',(SELECT coalesce(sum(custo_centavos),0) FROM v WHERE situacao<>'CONCILIADO'),
 'titulos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',t.id,'descricao',t.descricao,'local_id',t.galpao_id,'valor_centavos',t.valor_centavos,'saldo_centavos',greatest(t.valor_centavos-coalesce((SELECT sum(c.valor_centavos) FROM ew_financeiro_interna.manutencao_conciliacoes c WHERE c.empresa_id=t.empresa_id AND c.titulo_id=t.id AND c.estornado_em IS NULL),0),0)) ORDER BY t.descricao),'[]') FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id WHERE t.empresa_id=p_empresa_id AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.competencia>=p_competencia AND t.competencia<p_competencia+interval '1 month' AND c.classe IN ('CUSTO_INDIRETO','CUSTO_SERVICOS') AND EXISTS(SELECT 1 FROM o WHERE o.local_id=t.galpao_id)),
 'historico',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',c.id,'ocorrencia_id',c.ocorrencia_id,'titulo_id',c.titulo_id,'valor_centavos',c.valor_centavos,'motivo',c.motivo,'estornado_em',c.estornado_em,'estorno_motivo',c.estorno_motivo) ORDER BY c.criado_em DESC),'[]') FROM ew_financeiro_interna.manutencao_conciliacoes c JOIN o ON o.id=c.ocorrencia_id WHERE c.empresa_id=p_empresa_id)) INTO r;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION public.ew_manutencao_conciliar_consultar(p_empresa_id uuid, p_competencia date) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_manutencao_estornar_conciliacao(p_empresa_id uuid, p_operacao_id uuid, p_conciliacao_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.manutencao_conciliacoes%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,true);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_conciliacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Estorno inválido.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|MANUTENCAO_CONCILIACAO',0));
 SELECT * INTO a FROM ew_financeiro_interna.manutencao_conciliacoes WHERE empresa_id=p_empresa_id AND id=p_conciliacao_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Conciliação inexistente.';END IF;
 IF a.estornado_em IS NOT NULL THEN
  IF a.estorno_id=p_operacao_id AND a.estorno_motivo=btrim(p_motivo) THEN RETURN jsonb_build_object('repetido',true);END IF;
  RAISE EXCEPTION 'Conciliação já estornada.';
 END IF;
 UPDATE ew_financeiro_interna.manutencao_conciliacoes SET estornado_em=now(),estornado_por=auth.uid(),estorno_id=p_operacao_id,estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa_id AND id=p_conciliacao_id;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_manutencao_estornar_conciliacao(p_empresa_id uuid, p_operacao_id uuid, p_conciliacao_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;

CREATE VIEW ew_financeiro_interna.manutencao_vinculos_estado WITH (security_invoker=true) AS
 SELECT c.*,CASE WHEN c.estornado_em IS NOT NULL THEN 'ESTORNADO'
 WHEN o.id IS NULL OR t.id IS NULL OR NOT ew_financeiro_interna.manutencao_titulo_valido(c.empresa_id,c.ocorrencia_id,c.titulo_id)
 OR o.custo_centavos IS DISTINCT FROM c.valor_centavos OR coalesce(a.total,0)>t.valor_centavos
 OR EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_devolucoes d WHERE d.empresa_id=o.empresa_id AND d.id=o.devolucao_id AND d.estorno_id IS NOT NULL)
 THEN 'DIVERGENTE' ELSE 'CONCILIADO' END estado
 FROM ew_financeiro_interna.manutencao_conciliacoes c
 LEFT JOIN ew_financeiro_interna.ferramentas_ocorrencias o ON o.empresa_id=c.empresa_id AND o.id=c.ocorrencia_id
 LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=c.empresa_id AND t.id=c.titulo_id
 LEFT JOIN (SELECT empresa_id,titulo_id,sum(valor_centavos) total FROM ew_financeiro_interna.manutencao_conciliacoes WHERE estornado_em IS NULL GROUP BY empresa_id,titulo_id)a ON a.empresa_id=c.empresa_id AND a.titulo_id=c.titulo_id;

ALTER TABLE ew_financeiro_interna.ferramentas ENABLE ROW LEVEL SECURITY;
ALTER TABLE ew_financeiro_interna.ferramentas_ocorrencias ENABLE ROW LEVEL SECURITY;
ALTER TABLE ew_financeiro_interna.ferramentas_devolucoes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ferramentas,ew_financeiro_interna.ferramentas_ocorrencias,ew_financeiro_interna.ferramentas_devolucoes,ew_financeiro_interna.manutencao_vinculos_estado FROM PUBLIC,anon,authenticated,service_role;
-- Candidate integration guard: do not reverse maintenance already allocated to industrial or installation costs.
CREATE FUNCTION ew_financeiro_interna.piloto_guardar_estorno_manutencao() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $fn$
BEGIN
 IF OLD.estornado_em IS NULL AND NEW.estornado_em IS NOT NULL THEN
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=OLD.empresa_id AND id=OLD.titulo_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=OLD.empresa_id AND titulo_id=OLD.titulo_id AND estornado_em IS NULL) OR EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes WHERE empresa_id=OLD.empresa_id AND titulo_id=OLD.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Estorne primeiro os rateios e apropriações de manutenção';END IF;
 END IF;RETURN NEW;
END $fn$;
CREATE TRIGGER piloto_guardar_estorno_manutencao BEFORE UPDATE ON ew_financeiro_interna.manutencao_conciliacoes FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.piloto_guardar_estorno_manutencao();
REVOKE ALL ON FUNCTION ew_financeiro_interna.piloto_guardar_estorno_manutencao() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_manutencao_conciliar(uuid,uuid,uuid,uuid,text),public.ew_manutencao_estornar_conciliacao(uuid,uuid,uuid,text) TO authenticated;
INSERT INTO ew_financeiro_interna.ferramentas VALUES('00000000-0000-0000-0000-000000000001','80000000-0000-0000-0000-000000000001','M-CI','Ferramenta sintética');
INSERT INTO ew_financeiro_interna.ferramentas_ocorrencias(empresa_id,id,item_id,custo_centavos,criado_em)
SELECT '00000000-0000-0000-0000-000000000001',gen_random_uuid(),'80000000-0000-0000-0000-000000000001',1,now() FROM generate_series(1,10000);
-- Payroll-only source projection in this disposable fixture. Real versioned linkage functions below.
CREATE TABLE ew_financeiro_interna.folhas_industriais(empresa_id uuid,id uuid,galpao_id uuid,competencia date,salarios bigint,encargos bigint,beneficios bigint,estornado_em timestamptz,PRIMARY KEY(empresa_id,id));
CREATE VIEW ew_financeiro_interna.origens_industriais_conferencia WITH (security_invoker=true) AS
 SELECT empresa_id,'FOLHA'::text tipo,id origem_id,galpao_id,competencia,(salarios+encargos+beneficios)::bigint valor_centavos,estornado_em IS NULL ativa,'CUSTO_MAO_OBRA'::text classe FROM ew_financeiro_interna.folhas_industriais;
CREATE TABLE ew_financeiro_interna.vinculos_origens_industriais(
 empresa_id uuid NOT NULL, id uuid NOT NULL, tipo text NOT NULL CHECK(tipo IN ('FOLHA','MANUTENCAO')),
 origem_id uuid NOT NULL,titulo_id uuid NOT NULL,galpao_id uuid NOT NULL,competencia date NOT NULL CHECK(extract(day from competencia)=1),
 valor_centavos bigint NOT NULL CHECK(valor_centavos>0),classe text NOT NULL,classe_versao integer NOT NULL,
 motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 300),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 estorno_id uuid,estornado_por uuid,estornado_em timestamptz,estorno_motivo text,
 PRIMARY KEY(empresa_id,id),
 FOREIGN KEY(empresa_id,titulo_id) REFERENCES ew_financeiro_interna.titulos(empresa_id,id),
 CHECK((tipo='FOLHA' AND classe='CUSTO_MAO_OBRA') OR (tipo='MANUTENCAO' AND classe='CUSTO_INDIRETO')),
 CHECK((estorno_id IS NULL AND estornado_por IS NULL AND estornado_em IS NULL AND estorno_motivo IS NULL) OR
 (estorno_id IS NOT NULL AND estornado_por IS NOT NULL AND estornado_em IS NOT NULL AND estorno_motivo IS NOT NULL AND length(estorno_motivo) BETWEEN 5 AND 300))
);
CREATE UNIQUE INDEX vinculo_industrial_origem_ativa ON ew_financeiro_interna.vinculos_origens_industriais(empresa_id,tipo,origem_id) WHERE estornado_em IS NULL;
CREATE UNIQUE INDEX vinculo_industrial_titulo_ativo ON ew_financeiro_interna.vinculos_origens_industriais(empresa_id,titulo_id) WHERE estornado_em IS NULL;
CREATE UNIQUE INDEX vinculo_industrial_estorno_unico ON ew_financeiro_interna.vinculos_origens_industriais(empresa_id,estorno_id) WHERE estorno_id IS NOT NULL;
ALTER TABLE ew_financeiro_interna.vinculos_origens_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.vinculos_origens_industriais,ew_financeiro_interna.origens_industriais_conferencia FROM PUBLIC,anon,authenticated,service_role;

ALTER TABLE ew_financeiro_interna.vinculos_origens_industriais ADD CONSTRAINT piloto_somente_folha CHECK(tipo='FOLHA');
CREATE OR REPLACE FUNCTION ew_financeiro_interna.exigir_pessoal(e uuid,editar boolean) RETURNS void LANGUAGE plpgsql SET search_path='' AS $fn$
BEGIN PERFORM ew_financeiro_interna.exigir_resultado(e,editar,false);IF NOT coalesce(public.ew_pode(e,'rh.consultar'),false) OR (editar AND NOT coalesce(public.ew_pode(e,'rh.editar'),false)) THEN RAISE EXCEPTION 'Sem permissão RH';END IF;END $fn$;
CREATE FUNCTION ew_financeiro_interna.vinculo_industrial_criar(e uuid,op uuid,tipo_origem text,origem uuid,titulo uuid,justificativa text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE v ew_financeiro_interna.vinculos_origens_industriais%ROWTYPE; s record; t ew_financeiro_interna.titulos%ROWTYPE; c record;
BEGIN
 PERFORM ew_financeiro_interna.exigir_pessoal(e,true);
 IF auth.uid() IS NULL OR op IS NULL OR origem IS NULL OR titulo IS NULL OR tipo_origem IS NULL OR tipo_origem NOT IN ('FOLHA','MANUTENCAO') OR length(btrim(coalesce(justificativa,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Vínculo inválido ou origem sem política definida';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(e::text||'|VINCULO_INDUSTRIAL',0));
 SELECT * INTO v FROM ew_financeiro_interna.vinculos_origens_industriais WHERE empresa_id=e AND id=op;
 IF FOUND THEN
  IF (v.tipo,v.origem_id,v.titulo_id,v.motivo) IS DISTINCT FROM (tipo_origem,origem,titulo,btrim(justificativa)) THEN RAISE EXCEPTION 'Operação reutilizada';END IF;
  RETURN 'REPETIDO';
 END IF;
 IF tipo_origem='FOLHA' THEN
  PERFORM 1 FROM ew_financeiro_interna.folhas_industriais WHERE empresa_id=e AND id=origem FOR UPDATE;
 ELSE
  PERFORM 1 FROM ew_financeiro_interna.ferramentas_ocorrencias WHERE empresa_id=e AND id=origem FOR UPDATE;
 END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'Origem indisponível';END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=e AND id=titulo FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Título indisponível';END IF;
 SELECT * INTO s FROM ew_financeiro_interna.origens_industriais_conferencia WHERE empresa_id=e AND tipo=tipo_origem AND origem_id=origem AND ativa;
 IF NOT FOUND OR s.valor_centavos<=0 THEN RAISE EXCEPTION 'Origem sem valor ativo';END IF;
 SELECT * INTO c FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=e AND titulo_id=titulo;
 IF NOT FOUND OR t.cancelado_em IS NOT NULL OR t.tipo IS DISTINCT FROM 'PAGAR' OR t.origem_tipo IS DISTINCT FROM 'MANUAL'
 OR t.valor_centavos IS DISTINCT FROM s.valor_centavos OR t.galpao_id IS DISTINCT FROM s.galpao_id OR date_trunc('month',t.competencia)::date IS DISTINCT FROM s.competencia OR c.classe IS DISTINCT FROM s.classe
 THEN RAISE EXCEPTION 'Título não corresponde integralmente à origem';END IF;
 INSERT INTO ew_financeiro_interna.vinculos_origens_industriais(empresa_id,id,tipo,origem_id,titulo_id,galpao_id,competencia,valor_centavos,classe,classe_versao,motivo,criado_por)
 VALUES(e,op,tipo_origem,origem,titulo,s.galpao_id,s.competencia,s.valor_centavos,s.classe,c.versao,btrim(justificativa),auth.uid());
 RETURN 'VINCULADO';
END;$fn$;

CREATE FUNCTION ew_financeiro_interna.vinculo_industrial_estornar(e uuid,op uuid,vinculo uuid,justificativa text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE v ew_financeiro_interna.vinculos_origens_industriais%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_pessoal(e,true);
 IF public.ew_pode(e,'financeiro.cancelar_despesas') IS DISTINCT FROM true OR op IS NULL OR vinculo IS NULL OR length(btrim(coalesce(justificativa,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Estorno não autorizado';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(e::text||'|VINCULO_INDUSTRIAL',0));
 SELECT * INTO v FROM ew_financeiro_interna.vinculos_origens_industriais WHERE empresa_id=e AND estorno_id=op;
 IF FOUND THEN
  IF v.id IS DISTINCT FROM vinculo OR v.estorno_motivo IS DISTINCT FROM btrim(justificativa) THEN RAISE EXCEPTION 'Operação reutilizada';END IF;
  RETURN 'REPETIDO';
 END IF;
 SELECT * INTO v FROM ew_financeiro_interna.vinculos_origens_industriais WHERE empresa_id=e AND id=vinculo AND estornado_em IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Vínculo ativo indisponível';END IF;
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=e AND id=v.titulo_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=e AND titulo_id=v.titulo_id AND estornado_em IS NULL)
 OR EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes WHERE empresa_id=e AND titulo_id=v.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Estorne primeiro os rateios e apropriações ativos';END IF;
 UPDATE ew_financeiro_interna.vinculos_origens_industriais SET estorno_id=op,estornado_por=auth.uid(),estornado_em=now(),estorno_motivo=btrim(justificativa) WHERE empresa_id=e AND id=vinculo;
 RETURN 'ESTORNADO';
END;$fn$;

CREATE VIEW ew_financeiro_interna.vinculos_industriais_estado WITH (security_invoker=true) AS
 SELECT v.*,CASE WHEN v.estornado_em IS NOT NULL THEN 'ESTORNADO'
 WHEN s.origem_id IS NULL OR NOT s.ativa THEN 'ORIGEM_INATIVA'
 WHEN t.id IS NULL OR t.cancelado_em IS NOT NULL THEN 'TITULO_INATIVO'
 WHEN s.valor_centavos IS DISTINCT FROM v.valor_centavos OR s.galpao_id IS DISTINCT FROM v.galpao_id OR s.competencia IS DISTINCT FROM v.competencia
 OR t.valor_centavos IS DISTINCT FROM v.valor_centavos OR t.galpao_id IS DISTINCT FROM v.galpao_id OR date_trunc('month',t.competencia)::date IS DISTINCT FROM v.competencia OR t.tipo IS DISTINCT FROM 'PAGAR' OR t.origem_tipo IS DISTINCT FROM 'MANUAL' OR c.classe IS DISTINCT FROM v.classe OR c.versao IS DISTINCT FROM v.classe_versao THEN 'DIVERGENTE'
 ELSE 'CONCILIADO' END estado
 FROM ew_financeiro_interna.vinculos_origens_industriais v
 LEFT JOIN ew_financeiro_interna.origens_industriais_conferencia s ON s.empresa_id=v.empresa_id AND s.tipo=v.tipo AND s.origem_id=v.origem_id
 LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=v.empresa_id AND t.id=v.titulo_id
 LEFT JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=v.empresa_id AND c.titulo_id=v.titulo_id;

ALTER TABLE ew_financeiro_interna.folhas_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.folhas_industriais,ew_financeiro_interna.vinculos_industriais_estado FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION ew_financeiro_interna.exigir_pessoal(uuid,boolean),ew_financeiro_interna.vinculo_industrial_criar(uuid,uuid,text,uuid,uuid,text),ew_financeiro_interna.vinculo_industrial_estornar(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.ew_folha_vincular_piloto(e uuid,op uuid,origem uuid,titulo uuid,motivo text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $fn$
 SELECT jsonb_build_object('estado',ew_financeiro_interna.vinculo_industrial_criar(e,op,'FOLHA',origem,titulo,motivo))
$fn$;
CREATE FUNCTION public.ew_folha_estornar_piloto(e uuid,op uuid,vinculo uuid,motivo text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $fn$
 SELECT jsonb_build_object('estado',ew_financeiro_interna.vinculo_industrial_estornar(e,op,vinculo,motivo))
$fn$;
REVOKE ALL ON FUNCTION public.ew_folha_vincular_piloto(uuid,uuid,uuid,uuid,text),public.ew_folha_estornar_piloto(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_folha_vincular_piloto(uuid,uuid,uuid,uuid,text),public.ew_folha_estornar_piloto(uuid,uuid,uuid,text) TO authenticated;
CREATE FUNCTION ew_financeiro_interna.piloto_guardar_folha() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $fn$
BEGIN
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=NEW.empresa_id AND id=NEW.titulo_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_conciliacoes WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) OR EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) OR EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Estorne primeiro os vínculos e custos existentes';END IF;
 RETURN NEW;
END $fn$;
CREATE TRIGGER piloto_folha BEFORE INSERT ON ew_financeiro_interna.vinculos_origens_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.piloto_guardar_folha();
REVOKE ALL ON FUNCTION ew_financeiro_interna.piloto_guardar_folha() FROM PUBLIC,anon,authenticated,service_role;
-- Shared title lock serializes competing cost destinations.
CREATE FUNCTION ew_financeiro_interna.piloto_guardar_destino_custo() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $fn$
BEGIN
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=NEW.empresa_id AND id=NEW.titulo_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_industriais_estado WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL AND (estado<>'CONCILIADO' OR TG_TABLE_NAME='instalacao_apropriacoes')) THEN RAISE EXCEPTION 'Vínculo de folha incompatível com o destino';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_origens_industriais WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NOT NULL) AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_origens_industriais WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Folha desvinculada; reconcilie antes de ratear';END IF;
 IF TG_TABLE_NAME='instalacao_apropriacoes' THEN
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Título já rateado na fabricação';END IF;
 ELSE
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Título já apropriado na instalação';END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_vinculos_estado WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL AND estado<>'CONCILIADO') THEN RAISE EXCEPTION 'Conciliação de manutenção divergente';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_conciliacoes WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NOT NULL) AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.manutencao_conciliacoes WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Título de manutenção desvinculado; reconcilie antes de ratear';END IF;
 RETURN NEW;
END $fn$;
CREATE TRIGGER piloto_destino_inst BEFORE INSERT ON ew_financeiro_interna.instalacao_apropriacoes FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.piloto_guardar_destino_custo();
CREATE TRIGGER piloto_destino_ind BEFORE INSERT ON ew_financeiro_interna.rateios_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.piloto_guardar_destino_custo();
REVOKE ALL ON FUNCTION ew_financeiro_interna.piloto_guardar_destino_custo() FROM PUBLIC,anon,authenticated,service_role;
-- Maintenance may not be attached after costs were already allocated: reverse first.
CREATE FUNCTION ew_financeiro_interna.piloto_guardar_nova_manutencao() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $fn$
BEGIN
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=NEW.empresa_id AND id=NEW.titulo_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.vinculos_origens_industriais WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Título já vinculado à folha';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) OR EXISTS(SELECT 1 FROM ew_financeiro_interna.instalacao_apropriacoes WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Estorne primeiro os custos apropriados';END IF;
 RETURN NEW;
END $fn$;
CREATE TRIGGER piloto_nova_manutencao BEFORE INSERT ON ew_financeiro_interna.manutencao_conciliacoes FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.piloto_guardar_nova_manutencao();
REVOKE ALL ON FUNCTION ew_financeiro_interna.piloto_guardar_nova_manutencao() FROM PUBLIC,anon,authenticated,service_role;
-- Dedicated maintenance title, distinct from installation and its payment.
INSERT INTO public.ew_locais_fisicos(empresa_id,id,nome,ativo) VALUES('00000000-0000-0000-0000-000000000001','80000000-0000-0000-0000-000000000002','Fábrica manutenção CI',true);
UPDATE ew_financeiro_interna.ferramentas_ocorrencias SET local_id='80000000-0000-0000-0000-000000000002' WHERE item_id='80000000-0000-0000-0000-000000000001';
INSERT INTO ew_financeiro_interna.titulos(id,empresa_id,tipo,origem_tipo,competencia,categoria,centro_custo,valor_centavos,descricao,galpao_id) VALUES('80000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000001','PAGAR','MANUAL',(now() AT TIME ZONE 'America/Recife')::date,'Manutenção','Fábrica manutenção CI',1000,'Manutenção navegador','80000000-0000-0000-0000-000000000002');
SELECT public.ew_dre_classificar_titulo('00000000-0000-0000-0000-000000000001','80000000-0000-0000-0000-000000000003',gen_random_uuid(),0,'CUSTO_SERVICOS','Classificação manutenção navegador');
INSERT INTO ew_financeiro_interna.folhas_industriais VALUES('00000000-0000-0000-0000-000000000001','80000000-0000-0000-0000-000000000004','80000000-0000-0000-0000-000000000002',date_trunc('month',now() AT TIME ZONE 'America/Recife')::date,7000,2000,1000,NULL);
INSERT INTO ew_financeiro_interna.titulos(id,empresa_id,tipo,origem_tipo,competencia,categoria,centro_custo,valor_centavos,descricao,galpao_id) VALUES('80000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000001','PAGAR','MANUAL',(now() AT TIME ZONE 'America/Recife')::date,'Folha','Fábrica manutenção CI',10000,'Folha navegador','80000000-0000-0000-0000-000000000002');
SELECT public.ew_dre_classificar_titulo('00000000-0000-0000-0000-000000000001','80000000-0000-0000-0000-000000000005',gen_random_uuid(),0,'CUSTO_MAO_OBRA','Classificação folha navegador');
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
 SELECT (($1='00000000-0000-0000-0000-000000000001'::uuid AND auth.uid()='00000000-0000-0000-0000-000000000099'::uuid) OR ($1='00000000-0000-0000-0000-000000000002'::uuid AND auth.uid()='00000000-0000-0000-0000-000000000098'::uuid)) AND CASE
 WHEN $2 IN ('financeiro.consultar','relatorios.financeiros') THEN current_setting('test.nivel',true) IN ('1','2','5','6')
 WHEN $2 IN ('compras.consultar','compras.consultar_valores','estoque.consultar') THEN current_setting('test.nivel',true) IN ('1','2','5')
 WHEN $2 IN ('rh.consultar','rh.editar') THEN current_setting('test.nivel',true) IN ('1','2')
 WHEN $2 IN ('financeiro.despesas','financeiro.faturar','financeiro.cancelar_despesas') THEN current_setting('test.nivel',true) IN ('1','2','5')
 ELSE false END
$$;
GRANT EXECUTE ON FUNCTION public.ew_rentabilidade_obra_piloto(uuid,uuid,date,date),public.ew_instalacao_consultar(uuid,uuid,date,date),public.ew_instalacao_ratear(uuid,uuid,uuid,jsonb,text),public.ew_instalacao_estornar_lote(uuid,uuid,uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ew_instalacao_catalogo_piloto(uuid),public.ew_instalacao_apropriar(uuid,uuid,uuid,uuid,text),public.ew_instalacao_estornar(uuid,uuid,uuid,text),public.ew_instalacao_previa_area(uuid,uuid,uuid[],date,date),public.ew_instalacao_ratear_area(uuid,uuid,uuid,uuid[],date,date,jsonb,text) TO authenticated;
-- Real industrial RPCs in the isolated HTTP adapter; seed complete release for cross-destination race.
GRANT EXECUTE ON FUNCTION public.ew_rateio_industrial_criar(uuid,uuid,uuid,integer,uuid,bigint,text),public.ew_rateio_industrial_estornar(uuid,uuid,uuid,text) TO authenticated;
INSERT INTO public.liberacoes_corte(id,esquadria_id,fabrica,quantidade,data_liberacao,usuario_id,tipo_componente)
SELECT '80000000-0000-0000-0000-000000000006',id,'Fábrica manutenção CI',1,(now() AT TIME ZONE 'America/Recife')::date,'00000000-0000-0000-0000-000000000099','completo' FROM public.esquadrias WHERE obra_id=(SELECT obra_a FROM public.test_instalacao_browser_seed) LIMIT 1;
-- Add a real partial payment in the disposable source to exercise balance and cash.
INSERT INTO ew_financeiro_interna.baixas(empresa_id,titulo_id,valor_centavos,data_baixa,meio,observacoes)
SELECT '00000000-0000-0000-0000-000000000001',titulo,1000,dia,'Pix','Baixa sintética' FROM public.test_instalacao_browser_seed;
CREATE INDEX instalacao_ci_baixas_titulo ON ew_financeiro_interna.baixas(empresa_id,titulo_id) WHERE estornado_em IS NULL;
CREATE INDEX instalacao_ci_faturas_area ON public.ew_obra_faturamentos(empresa_id,obra_id,data_faturamento) WHERE categoria='instalacao' AND status='emitido' AND cancelado_em IS NULL;
CREATE INDEX instalacao_ci_fatura_itens ON public.ew_obra_faturamentos_itens(empresa_id,faturamento_id);
-- Isolated owner for one reviewed read boundary; it cannot log in or bypass RLS.
CREATE ROLE ew_ci_fin_reader NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public,auth,ew_financeiro_interna TO ew_ci_fin_reader;
GRANT EXECUTE ON FUNCTION auth.uid(),public.ew_exigir_sessao_atual(),public.ew_pode(uuid,text),ew_financeiro_interna.fin_consulta_capacidades(uuid,date,date),ew_financeiro_interna.fin_consulta_documental(uuid,date,date),ew_financeiro_interna.documental_permitido(uuid),public.ew_fin_empresa_consultar(uuid,date,date) TO ew_ci_fin_reader;
GRANT SELECT ON public.ew_fornecedores TO ew_ci_fin_reader;
ALTER FUNCTION public.ew_fin_empresa_consultar_piloto(uuid,date,date) OWNER TO ew_ci_fin_reader;
-- Financial reader must not delegate to a superuser-owned financial query.
GRANT EXECUTE ON FUNCTION ew_financeiro_interna.exigir(uuid) TO ew_ci_fin_reader;
GRANT SELECT ON ew_financeiro_interna.titulos,ew_financeiro_interna.baixas,ew_financeiro_interna.documentos_origem,public.ew_locais_fisicos TO ew_ci_fin_reader;
ALTER FUNCTION public.ew_fin_empresa_consultar(uuid,date,date) OWNER TO ew_ci_fin_reader;
DO $rls$ DECLARE tab regclass; BEGIN
 FOREACH tab IN ARRAY ARRAY['ew_financeiro_interna.titulos'::regclass,'ew_financeiro_interna.baixas'::regclass,'ew_financeiro_interna.documentos_origem'::regclass,'public.ew_locais_fisicos'::regclass,'public.ew_fornecedores'::regclass] LOOP
 EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY',tab);
 EXECUTE format('CREATE POLICY ci_fin_reader_select ON %s FOR SELECT TO ew_ci_fin_reader USING (coalesce(public.ew_pode(empresa_id,''financeiro.consultar''),false) AND coalesce(public.ew_pode(empresa_id,''relatorios.financeiros''),false))',tab);
 END LOOP;
END $rls$;
INSERT INTO ew_financeiro_interna.titulos(id,empresa_id,tipo,origem_tipo,competencia,categoria,centro_custo,valor_centavos,descricao)
VALUES('80000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000002','PAGAR','MANUAL',(now() AT TIME ZONE 'America/Recife')::date,'Teste isolado','OBRA',98765,'SENTINELA EMPRESA B');
INSERT INTO public.ew_fornecedores(id,empresa_id,nome,ativo) VALUES
('80000000-0000-0000-0000-000000000008','00000000-0000-0000-0000-000000000002','FORNECEDOR EMPRESA B',true),
('80000000-0000-0000-0000-000000000009','00000000-0000-0000-0000-000000000001','FORNECEDOR EMPRESA A',true);

DO $$ DECLARE f text; r text; BEGIN
 FOREACH f IN ARRAY ARRAY['public.ew_rentabilidade_obra_piloto(uuid,uuid,date,date)','public.ew_instalacao_consultar(uuid,uuid,date,date)','public.ew_instalacao_ratear(uuid,uuid,uuid,jsonb,text)','public.ew_instalacao_estornar_lote(uuid,uuid,uuid,text)'] LOOP
 FOREACH r IN ARRAY ARRAY['anon','service_role'] LOOP
 IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION 'ACL indevida: % %',r,f;END IF;
 END LOOP;END LOOP;
 IF has_table_privilege('authenticated','ew_financeiro_interna.instalacao_apropriacoes','SELECT') OR has_table_privilege('authenticated','ew_financeiro_interna.instalacao_lotes','UPDATE') THEN RAISE EXCEPTION 'Acesso privado indevido';END IF;
END $$;
COMMIT;
