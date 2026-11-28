-- Fixture local e descartável. Não contém dados nem credenciais do Supabase.
CREATE SCHEMA ew_compras_interna;
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid NOT NULL);
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid PRIMARY KEY,empresa_id uuid NOT NULL,obra_id uuid,quantidade_delta numeric NOT NULL,origem text NOT NULL,local_estoque text);
CREATE TABLE ew_compras_interna.custo_lotes(empresa_id uuid,lote_id uuid,fonte text,item_fiscal_id uuid,movimento_id uuid,categoria text,quantidade numeric,custo_centavos bigint,cancelado_em timestamptz,PRIMARY KEY(empresa_id,lote_id));
CREATE TABLE ew_compras_interna.lotes_aquisicao_evidencias(empresa_id uuid,fonte text,item_fiscal_id uuid,movimento_id uuid,categoria text,quantidade numeric,custo_centavos bigint);
CREATE TABLE ew_compras_interna.custo_fragmentos(empresa_id uuid,lote_id uuid,fragmento_id uuid,inicio numeric,fim numeric,tipo text,local_id uuid,galpao text,evento_origem uuid,PRIMARY KEY(empresa_id,lote_id,fragmento_id));
CREATE TABLE ew_compras_interna.custo_eventos(empresa_id uuid,lote_id uuid,evento_id uuid,operacao_id uuid,fragmento_origem uuid,quantidade numeric,destino_tipo text,destino_id uuid,destino_galpao text,custo_centavos bigint,estornado_em timestamptz,PRIMARY KEY(empresa_id,lote_id,evento_id));
CREATE TABLE ew_compras_interna.custo_consumos_integrados(empresa_id uuid,movimento_id uuid,operacao_custo uuid,quantidade numeric,estornado_em timestamptz);
-- Fórmula de saldo por fragmento conforme a definição consultada na homologação.
CREATE VIEW ew_compras_interna.custo_saldos_fragmentos AS
 SELECT f.*,f.fim-f.inicio AS quantidade,
 (round(l.custo_centavos::numeric*f.fim/l.quantidade)-round(l.custo_centavos::numeric*f.inicio/l.quantidade))::bigint AS custo_centavos
 FROM ew_compras_interna.custo_fragmentos f JOIN ew_compras_interna.custo_lotes l USING(empresa_id,lote_id)
 WHERE l.cancelado_em IS NULL
 AND (f.evento_origem IS NULL OR EXISTS(SELECT 1 FROM ew_compras_interna.custo_eventos e WHERE e.empresa_id=f.empresa_id AND e.lote_id=f.lote_id AND e.evento_id=f.evento_origem AND e.estornado_em IS NULL))
 AND NOT EXISTS(SELECT 1 FROM ew_compras_interna.custo_eventos e WHERE e.empresa_id=f.empresa_id AND e.lote_id=f.lote_id AND e.fragmento_origem=f.fragmento_id AND e.estornado_em IS NULL);
CREATE VIEW public.test_preflight AS
-- SOMENTE LEITURA: auditoria agregada de custos; não exporta IDs ou valores de negócios.
-- Não considera ausência de amostra como aprovação. Não executar operação PR #186.
-- Diagnóstico parcial: não substitui conciliação de transferências, DRE ou autenticação real.
WITH ativos AS (
 SELECT l.empresa_id,l.lote_id,l.quantidade,l.custo_centavos,
 EXISTS(SELECT 1 FROM ew_compras_interna.lotes_aquisicao_evidencias v WHERE v.empresa_id=l.empresa_id AND v.fonte=l.fonte AND v.item_fiscal_id=l.item_fiscal_id AND v.movimento_id=l.movimento_id AND v.quantidade=l.quantidade AND v.custo_centavos=l.custo_centavos AND v.categoria=l.categoria) evidencia
 FROM ew_compras_interna.custo_lotes l WHERE l.cancelado_em IS NULL
), fragmentos AS (
 SELECT f.*,lag(f.fim) OVER(PARTITION BY f.empresa_id,f.lote_id ORDER BY f.inicio,f.fim,f.fragmento_id) anterior
 FROM ew_compras_interna.custo_saldos_fragmentos f
), saldos AS (
 SELECT l.empresa_id,l.lote_id,l.evidencia,l.quantidade,l.custo_centavos,count(f.fragmento_id) n,
 coalesce(sum(f.quantidade),0) qtd,coalesce(sum(f.custo_centavos),0) cents,
 count(*) FILTER(WHERE f.fragmento_id IS NOT NULL AND (f.inicio<0 OR f.fim>l.quantidade OR f.fim<=f.inicio OR f.inicio<>coalesce(f.anterior,0))) falhas
 FROM ativos l LEFT JOIN fragmentos f USING(empresa_id,lote_id) GROUP BY l.empresa_id,l.lote_id,l.evidencia,l.quantidade,l.custo_centavos
), m AS (
 SELECT m.id,m.empresa_id,m.obra_id,m.quantidade_delta,m.origem,m.local_estoque FROM public.ew_estoque_obras_movimentos m
), c AS (
 SELECT c.*,m.id mid,m.obra_id,m.quantidade_delta,m.origem,m.local_estoque FROM ew_compras_interna.custo_consumos_integrados c LEFT JOIN m ON m.id=c.movimento_id AND m.empresa_id=c.empresa_id WHERE c.estornado_em IS NULL
), ev AS (
 SELECT c.movimento_id,c.empresa_id,c.quantidade,c.mid,c.quantidade_delta,c.origem,coalesce(sum(e.quantidade),0) qtd,
 coalesce(bool_and(coalesce(e.destino_tipo='PRODUCAO' AND e.destino_id=c.obra_id AND e.destino_galpao=c.local_estoque AND l.evidencia AND e.custo_centavos>=0,false)),false) valido
 FROM c LEFT JOIN ew_compras_interna.custo_eventos e ON e.empresa_id=c.empresa_id AND e.operacao_id=c.operacao_custo AND e.estornado_em IS NULL LEFT JOIN ativos l ON l.empresa_id=e.empresa_id AND l.lote_id=e.lote_id
 GROUP BY c.movimento_id,c.empresa_id,c.quantidade,c.mid,c.quantidade_delta,c.origem
), eventos_divergentes AS (
 SELECT e.empresa_id,e.lote_id,e.evento_id
 FROM ew_compras_interna.custo_eventos e
 LEFT JOIN ativos l ON l.empresa_id=e.empresa_id AND l.lote_id=e.lote_id
 LEFT JOIN ew_compras_interna.custo_fragmentos f ON f.empresa_id=e.empresa_id AND f.lote_id=e.lote_id AND f.fragmento_id=e.fragmento_origem
 WHERE e.estornado_em IS NULL AND (
 l.lote_id IS NULL OR f.fragmento_id IS NULL OR l.quantidade<=0 OR e.quantidade IS NULL OR e.quantidade<=0
 OR f.inicio IS NULL OR f.fim IS NULL OR f.inicio<0 OR f.fim>l.quantidade OR f.fim<=f.inicio OR e.quantidade>f.fim-f.inicio
 OR e.custo_centavos IS DISTINCT FROM (round(l.custo_centavos::numeric*(f.inicio+e.quantidade)/nullif(l.quantidade,0))-round(l.custo_centavos::numeric*f.inicio/nullif(l.quantidade,0)))::bigint
 )
), totais AS (
 SELECT (SELECT count(*) FROM m) movimentos,
 (SELECT count(*) FROM m LEFT JOIN public.obras o ON o.id=m.obra_id AND o.empresa_id=m.empresa_id WHERE m.obra_id IS NOT NULL AND o.id IS NULL) vinculos_obra_invalidos,
 (SELECT count(*) FROM ativos) lotes_ativos,
 (SELECT count(*) FROM ativos WHERE NOT evidencia) lotes_sem_evidencia,
 (SELECT count(*) FROM saldos WHERE n=0 OR falhas>0 OR qtd<>quantidade OR cents<>custo_centavos) lotes_sem_conservacao,
 (SELECT count(*) FROM eventos_divergentes) eventos_sem_conservacao,
 (SELECT count(*) FROM c) consumos_ativos,
 (SELECT count(*) FROM ev WHERE mid IS NULL OR quantidade_delta IS NULL OR origem IS NULL OR origem NOT IN ('PLANO_CORTE','PLANO_CORTE_LOTE') OR quantidade<>-quantidade_delta OR qtd<>quantidade OR NOT valido) consumos_divergentes
)
SELECT *, CASE WHEN vinculos_obra_invalidos+lotes_sem_evidencia+lotes_sem_conservacao+eventos_sem_conservacao+consumos_divergentes>0 THEN 'DIVERGENCIA' WHEN movimentos=0 OR lotes_ativos=0 OR consumos_ativos=0 THEN 'SEM_AMOSTRA_COMPLETA' ELSE 'SEM_DIVERGENCIAS_NOS_CRITERIOS' END resultado FROM totais;

CREATE FUNCTION public.test_esperar(esperado text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v text; BEGIN SELECT resultado INTO v FROM public.test_preflight; IF v IS DISTINCT FROM esperado THEN RAISE EXCEPTION 'Esperado %, obtido %',esperado,v; END IF;END $$;
SELECT public.test_esperar('SEM_AMOSTRA_COMPLETA');
DO $$
DECLARE e uuid:= '00000000-0000-0000-0000-000000000001';o uuid:='00000000-0000-0000-0000-000000000002';l uuid:='00000000-0000-0000-0000-000000000003';m uuid:='00000000-0000-0000-0000-000000000004';f uuid:='00000000-0000-0000-0000-000000000005';op uuid:='00000000-0000-0000-0000-000000000006';orig uuid:='00000000-0000-0000-0000-000000000007';ev uuid:='00000000-0000-0000-0000-000000000008';
BEGIN
 INSERT INTO public.obras VALUES(o,e);
 INSERT INTO public.ew_estoque_obras_movimentos VALUES(orig,e,o,10,'RECEBIMENTO','AFOGADOS'),(m,e,o,-2,'PLANO_CORTE','AFOGADOS');
 INSERT INTO ew_compras_interna.custo_lotes VALUES(e,l,'NFE_DIRETA',f,orig,'aluminio',10,100000,NULL);
 INSERT INTO ew_compras_interna.lotes_aquisicao_evidencias VALUES(e,'NFE_DIRETA',f,orig,'aluminio',10,100000);
 INSERT INTO ew_compras_interna.custo_fragmentos VALUES(e,l,gen_random_uuid(),0,10,'OBRA',o,'AFOGADOS',NULL);
 INSERT INTO ew_compras_interna.custo_eventos SELECT e,l,ev,op,fragmento_id,2,'PRODUCAO',o,'AFOGADOS',20000,NULL FROM ew_compras_interna.custo_fragmentos WHERE lote_id=l;
 INSERT INTO ew_compras_interna.custo_fragmentos VALUES(e,l,gen_random_uuid(),0,2,'PRODUCAO',o,'AFOGADOS',ev),(e,l,gen_random_uuid(),2,10,'OBRA',o,'AFOGADOS',ev);
 INSERT INTO ew_compras_interna.custo_consumos_integrados VALUES(e,m,op,2,NULL);
END $$;
SELECT public.test_esperar('SEM_DIVERGENCIAS_NOS_CRITERIOS');
