-- PROPOSTA: dependências privadas e funções vigentes, não aplicar automaticamente.
-- Requer base, origens, DRE, faturamento/expedição compatíveis e revisão dos triggers de estoque.
CREATE TABLE ew_compras_interna.pesos_consumo(
 movimento_id uuid PRIMARY KEY,empresa_id uuid NOT NULL,variacao_id uuid,
 tipo text NOT NULL CHECK(tipo IN ('PERFIL','ACESSORIO','INDEFINIDO')),
 unidade text,comprimento_mm integer,quantidade_original numeric NOT NULL CHECK(quantidade_original>0),
 peso_kg_m numeric,peso_unitario_kg numeric CHECK(peso_unitario_kg>0),
 base text NOT NULL CHECK(base IN ('KG_REGISTRADO','CADASTRO_CONGELADO','SEM_BASE','NAO_APLICAVEL')),
 registrado_em timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE ew_compras_interna.pesos_consumo ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_compras_interna.pesos_consumo FROM PUBLIC,anon,authenticated;

CREATE TABLE ew_financeiro_interna.rateios_industriais(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,titulo_id uuid NOT NULL,classe_versao int NOT NULL CHECK(classe_versao>0),
 classe text NOT NULL CHECK(classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS')),
 liberacao_id uuid NOT NULL,obra_id uuid NOT NULL,esquadria_id uuid NOT NULL,fabrica text NOT NULL,competencia date NOT NULL,
 operacao_id uuid NOT NULL,valor_centavos bigint NOT NULL CHECK(valor_centavos>0),
 motivo text NOT NULL CHECK(length(btrim(motivo)) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 estornado_em timestamptz,estornado_por uuid,estorno_motivo text,estorno_operacao_id uuid,
 FOREIGN KEY(empresa_id,titulo_id,classe_versao) REFERENCES ew_financeiro_interna.classificacoes_resultado(empresa_id,titulo_id,versao),
 UNIQUE(empresa_id,operacao_id),UNIQUE(empresa_id,estorno_operacao_id),
 CHECK((estornado_em IS NULL AND estornado_por IS NULL AND estorno_motivo IS NULL AND estorno_operacao_id IS NULL) OR (estornado_em IS NOT NULL AND estornado_por IS NOT NULL AND estorno_motivo IS NOT NULL AND length(btrim(estorno_motivo)) BETWEEN 5 AND 400 AND estorno_operacao_id IS NOT NULL))
);
ALTER TABLE ew_financeiro_interna.rateios_industriais ENABLE ROW LEVEL SECURITY;
CREATE INDEX ew_rateio_titulo ON ew_financeiro_interna.rateios_industriais(empresa_id,titulo_id) WHERE estornado_em IS NULL;
CREATE INDEX ew_rateio_data ON ew_financeiro_interna.rateios_industriais(empresa_id,competencia);

CREATE TABLE ew_financeiro_interna.rateios_lotes(
 empresa_id uuid NOT NULL,operacao_id uuid NOT NULL,titulo_id uuid NOT NULL,
 entrada jsonb NOT NULL,resultado jsonb NOT NULL,criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,operacao_id)
);
ALTER TABLE ew_financeiro_interna.rateios_lotes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.rateios_lotes FROM PUBLIC,anon,authenticated;

CREATE TABLE ew_financeiro_interna.apropriacoes_obra(
 empresa_id uuid NOT NULL,id uuid NOT NULL,titulo_id uuid NOT NULL,obra_id uuid NOT NULL,classe_versao integer NOT NULL,classe text NOT NULL,
 destino text NOT NULL CHECK(destino IN ('INSTALACAO','DESPESA_OBRA')),competencia date NOT NULL,valor_centavos bigint NOT NULL CHECK(valor_centavos>0),
 motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 estornado_em timestamptz,estornado_por uuid,estorno_id uuid,estorno_motivo text,
 PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,estorno_id)
);
CREATE INDEX apropriacoes_obra_titulo ON ew_financeiro_interna.apropriacoes_obra(empresa_id,titulo_id) WHERE estornado_em IS NULL;
CREATE INDEX apropriacoes_obra_comp ON ew_financeiro_interna.apropriacoes_obra(empresa_id,competencia,obra_id) WHERE estornado_em IS NULL;
ALTER TABLE ew_financeiro_interna.apropriacoes_obra ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.apropriacoes_obra FROM PUBLIC,anon,authenticated;
-- Exclusividade por título entre fabricação e outros destinos. O mesmo bloqueio de linha
-- protege rateios individuais, em lote e apropriações, inclusive simultâneos.

CREATE TABLE ew_financeiro_interna.fechamentos_dre(
 empresa_id uuid NOT NULL,id uuid NOT NULL,mes date NOT NULL CHECK(extract(day from mes)=1),versao integer NOT NULL CHECK(versao>0),
 dados jsonb NOT NULL,motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,mes,versao));
ALTER TABLE ew_financeiro_interna.fechamentos_dre ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.fechamentos_dre FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION ew_compras_interna.capturar_peso_consumo()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_tipo text;v_linear numeric;v_peso numeric;v_base text:='SEM_BASE';
BEGIN
 SELECT v.tipo,p.peso_kg_m INTO v_tipo,v_linear FROM public.ew_materiais_variacoes v
 LEFT JOIN public.ew_perfis p ON p.empresa_id=v.empresa_id AND p.id=v.perfil_id
 WHERE v.empresa_id=NEW.empresa_id AND v.id=NEW.variacao_id;
 IF v_tipo='perfil' THEN
  IF NEW.unidade='KG' THEN v_peso:=1;v_base:='KG_REGISTRADO';
  ELSIF v_linear>0 AND v_linear<='1000000' AND NEW.unidade='BARRA' AND NEW.comprimento_mm>0 THEN v_peso:=v_linear*NEW.comprimento_mm/1000;v_base:='CADASTRO_CONGELADO';
  ELSIF v_linear>0 AND v_linear<='1000000' AND NEW.unidade IN ('M','MT') THEN v_peso:=v_linear;v_base:='CADASTRO_CONGELADO';END IF;
 ELSIF v_tipo='acessorio' THEN v_base:='NAO_APLICAVEL';END IF;
 INSERT INTO ew_compras_interna.pesos_consumo(movimento_id,empresa_id,variacao_id,tipo,unidade,comprimento_mm,quantidade_original,peso_kg_m,peso_unitario_kg,base)
 VALUES(NEW.id,NEW.empresa_id,NEW.variacao_id,CASE v_tipo WHEN 'perfil' THEN 'PERFIL' WHEN 'acessorio' THEN 'ACESSORIO' ELSE 'INDEFINIDO' END,NEW.unidade,NEW.comprimento_mm,-NEW.quantidade_delta,v_linear,v_peso,v_base);
 RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION ew_compras_interna.capturar_peso_consumo() FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ew_compras_interna.peso_liberacao(p_empresa uuid, p_liberacao uuid, p_ate date)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 WITH movimentos AS (
 SELECT m.id,m.quantidade_delta,s.peso_unitario_kg,s.tipo,s.base,
 (s.movimento_id IS NOT NULL AND s.variacao_id IS NOT DISTINCT FROM m.variacao_id AND s.unidade IS NOT DISTINCT FROM m.unidade AND s.comprimento_mm IS NOT DISTINCT FROM m.comprimento_mm AND s.quantidade_original=-m.quantidade_delta) consistente,
 -m.quantidade_delta-coalesce(z.qtd,0) liquido
 FROM public.ew_estoque_obras_movimentos m
 LEFT JOIN ew_compras_interna.pesos_consumo s ON s.empresa_id=m.empresa_id AND s.movimento_id=m.id
 LEFT JOIN LATERAL(
 SELECT sum(coalesce(ep.qtd,x.quantidade_delta)) qtd FROM public.ew_estoque_obras_movimentos x
 LEFT JOIN LATERAL(SELECT sum(p.quantidade) qtd FROM public.ew_estornos_parcelas p WHERE p.empresa_id=m.empresa_id AND p.movimento_original_id=m.id AND p.movimento_estorno_id=x.id) ep ON true
 WHERE x.empresa_id=m.empresa_id AND x.obra_id=m.obra_id AND x.origem='ESTORNO' AND x.quantidade_delta>0 AND (x.estorno_de_id=m.id OR ep.qtd IS NOT NULL)
 ) z ON true
 WHERE m.empresa_id=p_empresa AND m.liberacao_id=p_liberacao AND m.lote_id IS NULL AND m.origem='PLANO_CORTE' AND m.quantidade_delta<0 AND (m.criado_em AT TIME ZONE 'America/Recife')::date<=p_ate
 )
 SELECT CASE WHEN count(*) FILTER(WHERE liquido<>0 AND (NOT consistente OR liquido<0 OR tipo='INDEFINIDO' OR (tipo='PERFIL' AND (peso_unitario_kg IS NULL OR base NOT IN ('KG_REGISTRADO','CADASTRO_CONGELADO')))))=0
 THEN nullif(round(sum(liquido*peso_unitario_kg) FILTER(WHERE tipo='PERFIL' AND liquido>0),6),0) ELSE NULL END
 FROM movimentos
$function$;
REVOKE ALL ON FUNCTION ew_compras_interna.peso_liberacao(uuid,uuid,date) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_resultados_gerenciais(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_result jsonb;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa_id,'financeiro.consultar') OR NOT public.ew_pode(p_empresa_id,'relatorios.financeiros') OR NOT public.ew_pode(p_empresa_id,'compras.consultar_valores') OR NOT public.ew_pode(p_empresa_id,'estoque.consultar') THEN RAISE EXCEPTION 'Sem permissão para resultados gerenciais.';END IF;
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Selecione período de até 367 dias.';END IF;
 WITH docs AS MATERIALIZED (
 SELECT f.* ,round(f.valor_total*100)::bigint cents
 FROM public.ew_obra_faturamentos f WHERE f.empresa_id=p_empresa_id AND f.status='emitido' AND f.cancelado_em IS NULL AND f.data_faturamento BETWEEN p_inicio AND p_fim
), linhas AS MATERIALIZED (
 SELECT d.id doc_id,d.obra_id,d.categoria,d.data_faturamento,d.criado_em,i.esquadria_id,round(i.valor_total*100)::bigint cents,
  e.id item_ok,coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000) area
 FROM docs d JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=d.empresa_id AND i.faturamento_id=d.id
 LEFT JOIN public.esquadrias e ON e.empresa_id=d.empresa_id AND e.obra_id=d.obra_id AND e.id=i.esquadria_id
), docs_ok AS (
 SELECT d.id FROM docs d JOIN linhas l ON l.doc_id=d.id GROUP BY d.id,d.cents
 HAVING sum(l.cents)=d.cents AND bool_and(l.item_ok IS NOT NULL AND l.cents>0 AND coalesce(l.area,0)>0)
), atrib AS (
 SELECT l.obra_id,l.esquadria_id,l.cents,l.area,
  CASE WHEN a.n>0 AND a.n=a.n_nome AND a.n=a.n_area AND a.n_fabricas=1 AND a.area>=h.area AND h.area>0 THEN a.fabrica ELSE NULL END fabrica
 FROM linhas l JOIN docs_ok k ON k.id=l.doc_id
 LEFT JOIN LATERAL (
  SELECT count(*) n,count(nullif(btrim(ri.fabrica),'')) n_nome,count(DISTINCT nullif(btrim(ri.fabrica),'')) n_fabricas,count(*) FILTER(WHERE ri.area_m2>0) n_area,
   min(nullif(btrim(ri.fabrica),'')) fabrica,coalesce(sum(ri.area_m2),0) area
  FROM public.romaneios r JOIN public.romaneios_itens ri ON ri.romaneio_id=r.id AND ri.natureza='esquadria'
  WHERE r.empresa_id=p_empresa_id AND r.obra_id=l.obra_id AND r.status='emitido' AND r.cancelado_em IS NULL
   AND r.data_saida<=l.data_faturamento AND r.criado_em<=l.criado_em AND ri.esquadria_id=l.esquadria_id
 ) a ON true
 LEFT JOIN LATERAL (
  SELECT coalesce(sum(coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000)),0) area
  FROM public.ew_obra_faturamentos f JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=f.empresa_id AND i.faturamento_id=f.id
  JOIN public.esquadrias e ON e.empresa_id=f.empresa_id AND e.obra_id=f.obra_id AND e.id=i.esquadria_id
  WHERE f.empresa_id=p_empresa_id AND f.obra_id=l.obra_id AND f.categoria=l.categoria AND f.status='emitido' AND f.cancelado_em IS NULL
   AND (f.criado_em,f.id)<=(l.criado_em,l.doc_id) AND i.esquadria_id=l.esquadria_id
 ) h ON true
 WHERE l.categoria='fabricacao'
), receita AS (
 SELECT obra_id,fabrica,sum(cents)::bigint valor_centavos,count(*) linhas FROM atrib GROUP BY obra_id,fabrica
 UNION ALL SELECT d.obra_id,NULL,sum(d.cents)::bigint,count(*) FROM docs d WHERE d.categoria='fabricacao' AND NOT EXISTS(SELECT 1 FROM docs_ok k WHERE k.id=d.id) GROUP BY d.obra_id
), exped AS (
 SELECT r.obra_id,nullif(btrim(i.fabrica),'') fabrica,sum(i.area_m2) FILTER(WHERE i.area_m2>0) area_m2,count(*) FILTER(WHERE i.area_m2 IS NULL OR i.area_m2<=0) pendencias
 FROM public.romaneios r JOIN public.romaneios_itens i ON i.romaneio_id=r.id AND i.natureza='esquadria'
 WHERE r.empresa_id=p_empresa_id AND r.status='emitido' AND r.cancelado_em IS NULL AND r.data_saida BETWEEN p_inicio AND p_fim
 GROUP BY r.obra_id,nullif(btrim(i.fabrica),'')
), movimentos AS MATERIALIZED (
 SELECT m.*, -m.quantidade_delta-coalesce(z.qtd,0) qtd_liquida,
  CASE WHEN m.origem='PLANO_CORTE' AND m.lote_id IS NULL AND e.id IS NOT NULL THEN e.id ELSE NULL END esquadria_id,
  CASE WHEN m.origem='PLANO_CORTE' AND m.lote_id IS NULL AND e.id IS NOT NULL AND l.cancelado_em IS NULL THEN nullif(btrim(l.fabrica),'')
       WHEN m.origem='PLANO_CORTE_LOTE' AND b.id IS NOT NULL AND b.cancelado_em IS NULL THEN nullif(btrim(b.fabrica),'') ELSE NULL END fabrica
 FROM public.ew_estoque_obras_movimentos m
 LEFT JOIN public.liberacoes_corte l ON l.id=m.liberacao_id
 LEFT JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=m.empresa_id AND e.obra_id=m.obra_id
 LEFT JOIN public.ew_liberacoes_lotes b ON b.id=m.lote_id AND b.empresa_id=m.empresa_id AND b.obra_id=m.obra_id
 LEFT JOIN LATERAL (
  SELECT coalesce(sum(x.quantidade_delta),0) qtd FROM public.ew_estoque_obras_movimentos x
  WHERE x.empresa_id=m.empresa_id AND x.obra_id=m.obra_id AND x.origem='ESTORNO' AND x.quantidade_delta>0
   AND (x.estorno_de_id=m.id OR EXISTS(SELECT 1 FROM public.ew_estornos_parcelas ep WHERE ep.empresa_id=m.empresa_id AND ep.movimento_original_id=m.id AND ep.movimento_estorno_id=x.id AND ep.quantidade=abs(x.quantidade_delta)))
 ) z ON true
 WHERE m.empresa_id=p_empresa_id AND m.origem IN ('PLANO_CORTE','PLANO_CORTE_LOTE') AND m.quantidade_delta<0
 AND (m.criado_em AT TIME ZONE 'America/Recife')::date BETWEEN p_inicio AND p_fim
), consumos AS MATERIALIZED (
 SELECT m.obra_id,m.esquadria_id,m.fabrica,m.id,
  CASE WHEN m.qtd_liquida>0 AND m.qtd_liquida=-m.quantidade_delta AND c.quantidade=m.qtd_liquida AND c.estornado_em IS NULL AND a.qtd=c.quantidade AND a.valido THEN a.cents ELSE NULL END valor_centavos
 FROM movimentos m LEFT JOIN ew_compras_interna.custo_consumos_integrados c ON c.empresa_id=m.empresa_id AND c.movimento_id=m.id
 LEFT JOIN LATERAL (
  SELECT sum(ev.quantidade) qtd,sum(ev.custo_centavos)::bigint cents,
   bool_and(ev.destino_tipo='PRODUCAO' AND ev.destino_id=m.obra_id AND ev.destino_galpao=m.local_estoque AND EXISTS(
    SELECT 1 FROM ew_compras_interna.custo_lotes lo JOIN ew_compras_interna.lotes_aquisicao_evidencias v ON v.empresa_id=lo.empresa_id AND v.fonte=lo.fonte AND v.item_fiscal_id=lo.item_fiscal_id AND v.movimento_id=lo.movimento_id AND v.quantidade=lo.quantidade AND v.custo_centavos=lo.custo_centavos AND v.categoria=lo.categoria
    WHERE lo.empresa_id=ev.empresa_id AND lo.lote_id=ev.lote_id AND lo.cancelado_em IS NULL)) valido
  FROM ew_compras_interna.custo_eventos ev WHERE ev.empresa_id=m.empresa_id AND ev.operacao_id=c.operacao_custo AND ev.estornado_em IS NULL
 ) a ON true
 WHERE m.qtd_liquida<>0
), custos AS (
 SELECT obra_id,fabrica,coalesce(sum(valor_centavos),0)::bigint custo_centavos,count(*) FILTER(WHERE valor_centavos IS NULL) pendencias,count(*) n
 FROM consumos GROUP BY obra_id,fabrica
), por_fabrica AS (
 SELECT fabrica, sum(receita)::bigint faturamento_centavos,sum(area) area_expedida_m2,sum(custo)::bigint material_centavos,sum(pend)::bigint consumos_pendentes,sum(n)::bigint consumos,sum(area_pend)::bigint areas_pendentes
 FROM (SELECT fabrica,valor_centavos receita,0::numeric area,0::bigint custo,0::bigint pend,0::bigint n,0::bigint area_pend FROM receita
 UNION ALL SELECT fabrica,0,coalesce(area_m2,0),0,0,0,pendencias FROM exped
 UNION ALL SELECT fabrica,0,0,custo_centavos,pendencias,n,0 FROM custos) x GROUP BY fabrica
), por_obra AS (
 SELECT x.obra_id,o.nome,o.codigo,sum(receita)::bigint faturamento_centavos,sum(custo)::bigint material_centavos,sum(pend)::bigint consumos_pendentes,sum(n)::bigint consumos
 FROM (SELECT obra_id,cents receita,0::bigint custo,0::bigint pend,0::bigint n FROM docs
 UNION ALL SELECT obra_id,0,custo_centavos,pendencias,n FROM custos) x
 JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=x.obra_id GROUP BY x.obra_id,o.nome,o.codigo
), por_item AS (
 SELECT c.obra_id,c.esquadria_id,o.nome obra,e.codigo,coalesce(sum(c.valor_centavos),0)::bigint material_centavos,count(*) FILTER(WHERE c.valor_centavos IS NULL) pendencias,count(*) n
 FROM consumos c JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=c.obra_id
 LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=c.obra_id AND e.id=c.esquadria_id
 GROUP BY c.obra_id,c.esquadria_id,o.nome,e.codigo
), manuais AS (
 SELECT tipo,categoria,centro_custo,sum(valor_centavos)::bigint valor_centavos FROM ew_financeiro_interna.titulos
 WHERE empresa_id=p_empresa_id AND origem_tipo='MANUAL' AND cancelado_em IS NULL AND competencia BETWEEN p_inicio AND p_fim
 GROUP BY tipo,categoria,centro_custo
)
SELECT jsonb_build_object(
 'fabricacao_centavos',coalesce((SELECT sum(cents) FROM docs WHERE categoria='fabricacao'),0),
 'instalacao_centavos',coalesce((SELECT sum(cents) FROM docs WHERE categoria='instalacao'),0),
 'material_centavos',coalesce((SELECT sum(valor_centavos) FROM consumos),0),
 'consumos_pendentes',(SELECT count(*) FROM consumos WHERE valor_centavos IS NULL),
 'consumos',(SELECT count(*) FROM consumos),
 'material_sem_item_centavos',coalesce((SELECT sum(valor_centavos) FROM consumos WHERE esquadria_id IS NULL),0),
 'manuais_pagar_centavos',coalesce((SELECT sum(valor_centavos) FROM manuais WHERE tipo='PAGAR'),0),
 'manuais_receber_centavos',coalesce((SELECT sum(valor_centavos) FROM manuais WHERE tipo='RECEBER'),0),
 'fabrica',coalesce((SELECT jsonb_agg(to_jsonb(f) ORDER BY f.fabrica NULLS LAST) FROM por_fabrica f),'[]'::jsonb),
 'obras',coalesce((SELECT jsonb_agg(to_jsonb(o) ORDER BY o.nome,o.obra_id) FROM por_obra o),'[]'::jsonb),
 'itens_total',(SELECT count(*) FROM por_item),
 'itens',coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY i.obra,i.codigo NULLS LAST) FROM (SELECT * FROM por_item ORDER BY obra,codigo NULLS LAST,obra_id,esquadria_id LIMIT 500)i),'[]'::jsonb),
 'manuais',coalesce((SELECT jsonb_agg(to_jsonb(m) ORDER BY m.tipo,m.categoria,m.centro_custo) FROM manuais m),'[]'::jsonb)) INTO v_result;
 RETURN v_result;
END;$function$;
REVOKE ALL ON FUNCTION public.ew_resultados_gerenciais(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_resultados_gerenciais(uuid,date,date) TO authenticated;
CREATE OR REPLACE FUNCTION public.ew_rateio_industrial_criar(p_empresa_id uuid, p_titulo_id uuid, p_liberacao_id uuid, p_versao integer, p_operacao_id uuid, p_valor_centavos bigint, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;c ew_financeiro_interna.classificacao_atual%ROWTYPE;r ew_financeiro_interna.rateios_industriais%ROWTYPE;l public.liberacoes_corte%ROWTYPE;e public.esquadrias%ROWTYPE;v_usado bigint;v_id uuid;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF p_operacao_id IS NULL OR p_valor_centavos IS NULL OR p_valor_centavos<=0 OR p_versao IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Valor ou justificativa inválidos.';END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF NOT FOUND OR t.cancelado_em IS NOT NULL OR t.origem_tipo<>'MANUAL' OR t.tipo<>'PAGAR' THEN RAISE EXCEPTION 'Título industrial ativo indisponível.';END IF;
 SELECT * INTO r FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
 IF r.titulo_id<>p_titulo_id OR r.liberacao_id<>p_liberacao_id OR r.classe_versao<>p_versao OR r.valor_centavos<>p_valor_centavos OR r.motivo<>btrim(p_motivo) OR r.estornado_em IS NOT NULL THEN RAISE EXCEPTION 'Operação já utilizada ou estornada.';END IF;
 RETURN jsonb_build_object('id',r.id,'repetido',true);END IF;
 SELECT * INTO c FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=p_empresa_id AND titulo_id=p_titulo_id;
 IF NOT FOUND OR c.versao<>p_versao OR c.classe NOT IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS') THEN RAISE EXCEPTION 'Classificação industrial alterada ou indisponível.';END IF;
 SELECT lc.* INTO l FROM public.liberacoes_corte lc JOIN public.esquadrias es ON es.id=lc.esquadria_id AND es.empresa_id=p_empresa_id
 WHERE lc.id=p_liberacao_id FOR SHARE OF lc;
 IF NOT FOUND OR l.cancelado_em IS NOT NULL OR l.tipo_componente<>'completo' OR l.quantidade<=0 OR nullif(btrim(l.fabrica),'') IS NULL OR l.data_liberacao> (date_trunc('month',t.competencia::timestamp)+interval '1 month - 1 day')::date THEN RAISE EXCEPTION 'Liberação completa, ativa e compatível com a competência é obrigatória.';END IF;
 SELECT * INTO e FROM public.esquadrias WHERE empresa_id=p_empresa_id AND id=l.esquadria_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Esquadria indisponível.';END IF;
 IF t.galpao_id IS NOT NULL AND btrim(t.centro_custo)<>btrim(l.fabrica) THEN RAISE EXCEPTION 'A fábrica não corresponde ao centro de custo do título.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais a WHERE a.empresa_id=p_empresa_id AND a.titulo_id=t.id AND a.estornado_em IS NULL AND a.classe_versao<>c.versao) THEN RAISE EXCEPTION 'Revise e estorne rateios da classificação anterior.';END IF;
 SELECT coalesce(sum(valor_centavos),0)::bigint INTO v_usado FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL;
 IF v_usado+p_valor_centavos>t.valor_centavos THEN RAISE EXCEPTION 'Rateio supera o saldo do custo industrial.';END IF;
 INSERT INTO ew_financeiro_interna.rateios_industriais(empresa_id,titulo_id,classe_versao,classe,liberacao_id,obra_id,esquadria_id,fabrica,competencia,operacao_id,valor_centavos,motivo,criado_por)
 VALUES(p_empresa_id,t.id,c.versao,c.classe,l.id,e.obra_id,e.id,btrim(l.fabrica),t.competencia,p_operacao_id,p_valor_centavos,btrim(p_motivo),auth.uid()) RETURNING id INTO v_id;
 RETURN jsonb_build_object('id',v_id,'saldo_centavos',t.valor_centavos-v_usado-p_valor_centavos,'repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_rateio_industrial_criar(uuid,uuid,uuid,integer,uuid,bigint,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_rateio_industrial_criar(uuid,uuid,uuid,integer,uuid,bigint,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.ew_rateio_industrial_estornar(p_empresa_id uuid, p_id uuid, p_operacao_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r ew_financeiro_interna.rateios_industriais%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,true);
 SELECT * INTO r FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Rateio indisponível.';END IF;
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=r.titulo_id FOR UPDATE;
 SELECT * INTO STRICT r FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND id=p_id FOR UPDATE;
 IF p_operacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Informe motivo válido.';END IF;
 IF r.estornado_em IS NOT NULL THEN
 IF r.estorno_operacao_id=p_operacao_id AND r.estorno_motivo=btrim(p_motivo) THEN RETURN jsonb_build_object('id',r.id,'repetido',true);END IF;RAISE EXCEPTION 'Rateio já estornado.';END IF;
 UPDATE ew_financeiro_interna.rateios_industriais SET estornado_em=now(),estornado_por=auth.uid(),estorno_motivo=btrim(p_motivo),estorno_operacao_id=p_operacao_id WHERE empresa_id=p_empresa_id AND id=p_id;
 RETURN jsonb_build_object('id',r.id,'repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_rateio_industrial_estornar(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_rateio_industrial_estornar(uuid,uuid,uuid,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.ew_rateio_industrial_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_result jsonb;v_gerencial jsonb;v_dre jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Selecione período de até 367 dias.';END IF;
 v_gerencial:=public.ew_resultados_gerenciais(p_empresa_id,p_inicio,p_fim);
 v_dre:=public.ew_dre_consultar(p_empresa_id,p_inicio,p_fim);
 WITH titulos AS MATERIALIZED (
 SELECT t.id,t.descricao,t.competencia,t.valor_centavos,t.centro_custo,t.galpao_id,c.classe,c.versao,
 coalesce(a.usado,0)::bigint usado_centavos
 FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id
 LEFT JOIN LATERAL (SELECT sum(valor_centavos) usado FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=t.empresa_id AND r.titulo_id=t.id AND r.estornado_em IS NULL)a ON true
 WHERE t.empresa_id=p_empresa_id AND t.origem_tipo='MANUAL' AND t.tipo='PAGAR' AND t.cancelado_em IS NULL AND t.competencia BETWEEN p_inicio AND p_fim AND c.classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS')
 ), rateios AS MATERIALIZED (
 SELECT r.id,r.titulo_id,r.obra_id,r.esquadria_id,r.liberacao_id,r.fabrica,r.competencia,r.valor_centavos,r.classe,r.motivo,o.nome obra,e.codigo,
 coalesce(t.id IS NOT NULL AND t.versao=r.classe_versao AND t.classe=r.classe AND t.competencia=r.competencia AND t.usado_centavos<=t.valor_centavos
 AND l.id IS NOT NULL AND l.cancelado_em IS NULL AND l.tipo_componente='completo' AND l.quantidade>0 AND e.id IS NOT NULL AND l.esquadria_id=e.id AND btrim(l.fabrica)=r.fabrica
 AND (t.galpao_id IS NULL OR btrim(t.centro_custo)=r.fabrica),false) valido
 FROM ew_financeiro_interna.rateios_industriais r LEFT JOIN titulos t ON t.id=r.titulo_id
 LEFT JOIN public.liberacoes_corte l ON l.id=r.liberacao_id
 LEFT JOIN public.esquadrias e ON e.empresa_id=r.empresa_id AND e.obra_id=r.obra_id AND e.id=r.esquadria_id
 LEFT JOIN public.obras o ON o.empresa_id=r.empresa_id AND o.id=r.obra_id
 WHERE r.empresa_id=p_empresa_id AND r.estornado_em IS NULL AND r.competencia BETWEEN p_inicio AND p_fim
 ), materiais AS MATERIALIZED (
 SELECT r.obra_id,r.esquadria_id,r.fabrica,r.valor_centavos
 FROM jsonb_to_recordset(v_dre->'reconhecimentos') x(id uuid,valido boolean)
 JOIN ew_financeiro_interna.reconhecimento_material r ON r.empresa_id=p_empresa_id AND r.id=x.id WHERE x.valido
 ), faturamentos AS MATERIALIZED (
 SELECT f.id,f.obra_id,round(f.valor_total*100)::bigint cents
 FROM public.ew_obra_faturamentos f WHERE f.empresa_id=p_empresa_id AND f.categoria='fabricacao' AND f.status='emitido' AND f.cancelado_em IS NULL AND f.data_faturamento BETWEEN p_inicio AND p_fim
 ), linhas AS (
 SELECT f.id doc_id,f.obra_id,i.esquadria_id,e.id item_ok,round(i.valor_total*100)::bigint cents,coalesce(i.area_m2,i.quantidade*e.largura_mm*e.altura_mm/1000000) area
 FROM faturamentos f JOIN public.ew_obra_faturamentos_itens i ON i.empresa_id=p_empresa_id AND i.faturamento_id=f.id LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=f.obra_id AND e.id=i.esquadria_id
 ), docs_ok AS (
 SELECT f.id FROM faturamentos f JOIN linhas l ON l.doc_id=f.id GROUP BY f.id,f.cents HAVING sum(l.cents)=f.cents AND bool_and(l.item_ok IS NOT NULL AND l.cents>0 AND coalesce(l.area,0)>0)
 ), receita_item AS (
 SELECT l.obra_id,l.esquadria_id,sum(l.cents)::bigint receita,sum(l.area) area FROM linhas l JOIN docs_ok k ON k.id=l.doc_id GROUP BY l.obra_id,l.esquadria_id
 UNION ALL SELECT f.obra_id,NULL,sum(f.cents)::bigint,0::numeric FROM faturamentos f WHERE NOT EXISTS(SELECT 1 FROM docs_ok k WHERE k.id=f.id) GROUP BY f.obra_id
 ), por_fabrica AS (
 SELECT fabrica,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos
 FROM (
 SELECT fabrica,faturamento_centavos receita,0::bigint material,0::bigint rateio FROM jsonb_to_recordset(v_gerencial->'fabrica') x(fabrica text,faturamento_centavos bigint)
 UNION ALL SELECT fabrica,0,valor_centavos,0 FROM materiais UNION ALL SELECT fabrica,0,0,valor_centavos FROM rateios WHERE valido
 ) x GROUP BY fabrica
 ), por_obra AS (
 SELECT x.obra_id,o.nome obra,o.codigo,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos
 FROM (SELECT obra_id,cents receita,0::bigint material,0::bigint rateio FROM faturamentos UNION ALL SELECT obra_id,0,valor_centavos,0 FROM materiais UNION ALL SELECT obra_id,0,0,valor_centavos FROM rateios WHERE valido)x
 JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=x.obra_id GROUP BY x.obra_id,o.nome,o.codigo
 ), por_item AS (
 SELECT x.obra_id,x.esquadria_id,o.nome obra,e.codigo,sum(receita)::bigint receita_centavos,sum(material)::bigint material_centavos,sum(rateio)::bigint rateio_centavos,sum(area) area_faturada
 FROM (SELECT obra_id,esquadria_id,receita,0::bigint material,0::bigint rateio,area FROM receita_item UNION ALL SELECT obra_id,esquadria_id,0,valor_centavos,0,0 FROM materiais UNION ALL SELECT obra_id,esquadria_id,0,0,valor_centavos,0 FROM rateios WHERE valido)x
 JOIN public.obras o ON o.empresa_id=p_empresa_id AND o.id=x.obra_id LEFT JOIN public.esquadrias e ON e.empresa_id=p_empresa_id AND e.obra_id=x.obra_id AND e.id=x.esquadria_id GROUP BY x.obra_id,x.esquadria_id,o.nome,e.codigo
 ), liberacoes AS (
 SELECT l.id,e.obra_id,e.id esquadria_id,o.nome obra,e.codigo,btrim(l.fabrica) fabrica,l.quantidade,l.data_liberacao
 FROM public.liberacoes_corte l JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=p_empresa_id JOIN public.obras o ON o.empresa_id=e.empresa_id AND o.id=e.obra_id
 WHERE l.cancelado_em IS NULL AND l.tipo_componente='completo' AND l.quantidade>0 AND nullif(btrim(l.fabrica),'') IS NOT NULL AND l.data_liberacao<=(date_trunc('month',p_fim::timestamp)+interval '1 month - 1 day')::date
 ORDER BY l.data_liberacao DESC,l.id LIMIT 500
 )
 SELECT jsonb_build_object('receita_centavos',coalesce((SELECT sum(cents) FROM faturamentos),0),'material_centavos',coalesce((SELECT sum(valor_centavos) FROM materiais),0),
 'industrial_classificado_centavos',coalesce((SELECT sum(valor_centavos) FROM titulos),0),'rateado_centavos',coalesce((SELECT sum(valor_centavos) FROM rateios WHERE valido),0),
 'rateios_pendentes',(SELECT count(*) FROM rateios WHERE NOT valido),'titulos_total',(SELECT count(*) FROM titulos),'itens_total',(SELECT count(*) FROM por_item),
 'titulos',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY competencia,id) FROM (SELECT * FROM titulos ORDER BY competencia,id LIMIT 500)t),'[]'::jsonb),
 'liberacoes',coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY data_liberacao DESC,id) FROM liberacoes l),'[]'::jsonb),
 'rateios',coalesce((SELECT jsonb_agg(to_jsonb(r) ORDER BY competencia,id) FROM rateios r),'[]'::jsonb),
 'fabrica',coalesce((SELECT jsonb_agg(to_jsonb(f) ORDER BY receita_centavos DESC,fabrica NULLS LAST) FROM por_fabrica f),'[]'::jsonb),
 'obras',coalesce((SELECT jsonb_agg(to_jsonb(o) ORDER BY obra,obra_id) FROM por_obra o),'[]'::jsonb),
 'itens',coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY obra,codigo NULLS LAST) FROM (SELECT * FROM por_item ORDER BY obra,codigo NULLS LAST,obra_id,esquadria_id LIMIT 500)i),'[]'::jsonb)) INTO v_result;
 RETURN v_result;
END $function$;
REVOKE ALL ON FUNCTION public.ew_rateio_industrial_consultar(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_rateio_industrial_consultar(uuid,date,date) TO authenticated;
CREATE OR REPLACE FUNCTION public.ew_rateio_industrial_lote(p_empresa_id uuid, p_titulo_id uuid, p_versao integer, p_operacao_id uuid, p_criterio text, p_selecao jsonb, p_motivo text, p_confirmar boolean, p_previa jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE; c ew_financeiro_interna.classificacao_atual%ROWTYPE;
 lote ew_financeiro_interna.rateios_lotes%ROWTYPE; x record; v_plano jsonb; v_entrada jsonb; v_resultado jsonb;
 v_saldo bigint; v_ids uuid[]; v_count int; v_rows int;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_versao IS NULL OR p_confirmar IS NULL OR p_criterio IS NULL OR p_criterio NOT IN ('QUANTIDADE','AREA','PESO_INFORMADO','PESO_CONSUMO') OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 OR jsonb_typeof(p_selecao) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Parâmetros de rateio inválidos.'; END IF;
 v_count:=jsonb_array_length(p_selecao);
 IF v_count NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Selecione de 1 a 100 liberações.';END IF;
 SELECT array_agg(id ORDER BY id) INTO v_ids FROM jsonb_to_recordset(p_selecao) AS z(id uuid,peso_kg numeric);
 IF cardinality(v_ids)<>v_count OR array_position(v_ids,NULL) IS NOT NULL OR (SELECT count(DISTINCT id) FROM unnest(v_ids) AS u(id))<>v_count THEN RAISE EXCEPTION 'Liberações repetidas ou inválidas.';END IF;
 IF p_criterio='PESO_INFORMADO' AND EXISTS(SELECT 1 FROM jsonb_to_recordset(p_selecao) AS z(id uuid,peso_kg numeric) WHERE peso_kg IS NULL OR peso_kg<=0 OR peso_kg>1000000 OR peso_kg<>round(peso_kg,3)) THEN RAISE EXCEPTION 'Informe o peso total de cada liberação em kg, até três decimais.';END IF;
 v_entrada:=jsonb_build_object('titulo',p_titulo_id,'versao',p_versao,'criterio',p_criterio,'selecao',(SELECT jsonb_agg(to_jsonb(z) ORDER BY id) FROM jsonb_to_recordset(p_selecao) AS z(id uuid,peso_kg numeric)),'motivo',btrim(p_motivo),'previa',p_previa);
 IF p_confirmar THEN
  PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|RATEIO_LOTE|'||p_operacao_id::text,0));
  SELECT * INTO lote FROM ew_financeiro_interna.rateios_lotes WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
  IF FOUND THEN
   IF lote.entrada IS DISTINCT FROM v_entrada THEN RAISE EXCEPTION 'Identificador do lote já utilizado com outros dados.';END IF;
   RETURN lote.resultado||jsonb_build_object('repetido',true);
  END IF;
 END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF NOT FOUND OR t.cancelado_em IS NOT NULL OR t.origem_tipo<>'MANUAL' OR t.tipo<>'PAGAR' THEN RAISE EXCEPTION 'Título industrial indisponível.';END IF;
 SELECT * INTO c FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=p_empresa_id AND titulo_id=t.id;
 IF NOT FOUND OR c.versao<>p_versao OR c.classe NOT IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS') THEN RAISE EXCEPTION 'Classificação alterada.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=p_empresa_id AND r.titulo_id=t.id AND r.estornado_em IS NULL AND r.classe_versao<>c.versao) THEN RAISE EXCEPTION 'Revise e estorne rateios da classificação anterior.';END IF;
 SELECT t.valor_centavos-coalesce(sum(valor_centavos),0)::bigint INTO v_saldo FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL;
 IF v_saldo<=0 THEN RAISE EXCEPTION 'Sem saldo para ratear.';END IF;
 IF p_criterio='PESO_CONSUMO' AND p_confirmar THEN
  -- Não espera a produção: se houver escrita concorrente, exige nova tentativa.
  LOCK TABLE public.ew_estoque_obras_movimentos,public.ew_estornos_parcelas IN SHARE MODE NOWAIT;
 END IF;
 -- Trava as fontes para impedir mudanças de liberação/dimensões durante o cálculo.
 PERFORM l.id FROM public.liberacoes_corte l JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=p_empresa_id WHERE l.id=ANY(v_ids) ORDER BY l.id FOR SHARE OF l,e;
 WITH fontes AS (
 SELECT l.id, CASE p_criterio WHEN 'QUANTIDADE' THEN l.quantidade::numeric WHEN 'AREA' THEN round(e.largura_mm::numeric*e.altura_mm::numeric*l.quantidade/1000000,6) WHEN 'PESO_CONSUMO' THEN ew_compras_interna.peso_liberacao(p_empresa_id,l.id,(date_trunc('month',t.competencia::timestamp)+interval '1 month - 1 day')::date) ELSE z.peso_kg END peso
 FROM jsonb_to_recordset(p_selecao) AS z(id uuid,peso_kg numeric)
 JOIN public.liberacoes_corte l ON l.id=z.id JOIN public.esquadrias e ON e.id=l.esquadria_id AND e.empresa_id=p_empresa_id
 WHERE l.cancelado_em IS NULL AND l.tipo_componente='completo' AND l.quantidade>0 AND nullif(btrim(l.fabrica),'') IS NOT NULL
 AND l.data_liberacao<=(date_trunc('month',t.competencia::timestamp)+interval '1 month - 1 day')::date
 AND (t.galpao_id IS NULL OR btrim(t.centro_custo)=btrim(l.fabrica))
 AND (p_criterio<>'AREA' OR (e.largura_mm>0 AND e.altura_mm>0))
 ), validas AS (SELECT * FROM fontes WHERE peso>0 AND peso<='1000000000000'::numeric),
 partes AS (SELECT id,peso,div(v_saldo*peso,sum(peso) OVER()) base,mod(v_saldo*peso,sum(peso) OVER()) resto FROM validas),
 ordenadas AS (SELECT *,row_number() OVER(ORDER BY resto DESC,id) pos,sum(base) OVER() soma FROM partes)
 SELECT count(*)::int,jsonb_agg(jsonb_build_object('id',id,'peso',peso,'centavos',(base+CASE WHEN pos<=v_saldo-soma THEN 1 ELSE 0 END)::bigint) ORDER BY id) INTO v_rows,v_plano FROM ordenadas;
 IF v_rows<>v_count THEN RAISE EXCEPTION 'Liberação, fábrica ou medida incompatível com o título; peso de consumo exige histórico individual completo.';END IF;
 v_resultado:=jsonb_build_object('criterio',p_criterio,'saldo_centavos',v_saldo,'linhas',v_plano,'repetido',false);
 IF NOT p_confirmar THEN RETURN v_resultado;END IF;
 IF p_previa IS DISTINCT FROM v_plano THEN RAISE EXCEPTION 'Saldo ou critérios alterados. Recalcule a prévia.';END IF;
 FOR x IN SELECT * FROM jsonb_to_recordset(v_plano) AS z(id uuid,peso numeric,centavos bigint) ORDER BY id LOOP
  IF x.centavos>0 THEN
   PERFORM public.ew_rateio_industrial_criar(p_empresa_id,t.id,x.id,c.versao,gen_random_uuid(),x.centavos,'Lote '||p_operacao_id::text||' / '||p_criterio||' / '||btrim(p_motivo));
  END IF;
 END LOOP;
 INSERT INTO ew_financeiro_interna.rateios_lotes(empresa_id,operacao_id,titulo_id,entrada,resultado,criado_por) VALUES(p_empresa_id,p_operacao_id,t.id,v_entrada,v_resultado,auth.uid());
 RETURN v_resultado;
END $function$;
REVOKE ALL ON FUNCTION public.ew_rateio_industrial_lote(uuid,uuid,integer,uuid,text,jsonb,text,boolean,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_rateio_industrial_lote(uuid,uuid,integer,uuid,text,jsonb,text,boolean,jsonb) TO authenticated;
CREATE OR REPLACE FUNCTION ew_financeiro_interna.apropriacao_bloquear_rateio()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=NEW.empresa_id AND id=NEW.titulo_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=NEW.empresa_id AND titulo_id=NEW.titulo_id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Título reservado para instalação ou despesas de obra; estorne as apropriações antes de ratear na fabricação.';END IF;
 RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION ew_financeiro_interna.apropriacao_bloquear_rateio() FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_apropriacao_obra_criar(p_empresa_id uuid, p_operacao_id uuid, p_titulo_id uuid, p_obra_id uuid, p_versao integer, p_destino text, p_valor_centavos bigint, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE t ew_financeiro_interna.titulos%ROWTYPE;c ew_financeiro_interna.classificacao_atual%ROWTYPE;a ew_financeiro_interna.apropriacoes_obra%ROWTYPE;usado bigint;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_titulo_id IS NULL OR p_obra_id IS NULL OR p_versao IS NULL OR p_destino IS NULL OR p_destino NOT IN ('INSTALACAO','DESPESA_OBRA') OR p_valor_centavos IS NULL OR p_valor_centavos<=0 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Apropriação inválida.';END IF;
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=p_titulo_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Título indisponível.';END IF;
 SELECT * INTO a FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
  IF (a.titulo_id,a.obra_id,a.classe_versao,a.destino,a.valor_centavos,a.motivo) IS DISTINCT FROM (p_titulo_id,p_obra_id,p_versao,p_destino,p_valor_centavos,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'estornado',a.estornado_em IS NOT NULL);
 END IF;
 IF t.cancelado_em IS NOT NULL OR t.tipo<>'PAGAR' OR t.origem_tipo<>'MANUAL' THEN RAISE EXCEPTION 'Título manual ativo a pagar obrigatório.';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.obras WHERE empresa_id=p_empresa_id AND id=p_obra_id) THEN RAISE EXCEPTION 'Obra inexistente.';END IF;
 SELECT * INTO c FROM ew_financeiro_interna.classificacao_atual WHERE empresa_id=p_empresa_id AND titulo_id=t.id;
 IF NOT FOUND OR c.versao<>p_versao OR NOT ((p_destino='INSTALACAO' AND c.classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS')) OR (p_destino='DESPESA_OBRA' AND c.classe IN ('DEDUCOES','DESPESA_ADMIN','DESPESA_COMERCIAL','DESPESA_FINANCEIRA','IMPOSTO_LUCRO'))) THEN RAISE EXCEPTION 'Classificação incompatível ou alterada.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL) THEN RAISE EXCEPTION 'Título já reservado ao rateio de fabricação.';END IF;
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL AND classe_versao<>c.versao) THEN RAISE EXCEPTION 'Estorne apropriações da classificação anterior.';END IF;
 SELECT coalesce(sum(valor_centavos),0) INTO usado FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=p_empresa_id AND titulo_id=t.id AND estornado_em IS NULL;
 IF p_valor_centavos>t.valor_centavos-usado THEN RAISE EXCEPTION 'Apropriação supera o saldo do título.';END IF;
 INSERT INTO ew_financeiro_interna.apropriacoes_obra(empresa_id,id,titulo_id,obra_id,classe_versao,classe,destino,competencia,valor_centavos,motivo,criado_por)
 VALUES(p_empresa_id,p_operacao_id,t.id,p_obra_id,c.versao,c.classe,p_destino,t.competencia,p_valor_centavos,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_apropriacao_obra_criar(uuid,uuid,uuid,uuid,integer,text,bigint,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_apropriacao_obra_criar(uuid,uuid,uuid,uuid,integer,text,bigint,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.ew_apropriacao_obra_estornar(p_empresa_id uuid, p_operacao_id uuid, p_apropriacao_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.apropriacoes_obra%ROWTYPE;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,true);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_apropriacao_id IS NULL OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Estorno inválido.';END IF;
 SELECT * INTO a FROM ew_financeiro_interna.apropriacoes_obra WHERE empresa_id=p_empresa_id AND id=p_apropriacao_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Apropriação inexistente.';END IF;
 IF a.estornado_em IS NOT NULL THEN
 IF a.estorno_id=p_operacao_id AND a.estorno_motivo=btrim(p_motivo) THEN RETURN jsonb_build_object('repetido',true);END IF;
 RAISE EXCEPTION 'Apropriação já estornada.';
 END IF;
 UPDATE ew_financeiro_interna.apropriacoes_obra SET estornado_em=now(),estornado_por=auth.uid(),estorno_id=p_operacao_id,estorno_motivo=btrim(p_motivo) WHERE empresa_id=p_empresa_id AND id=p_apropriacao_id;
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_apropriacao_obra_estornar(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_apropriacao_obra_estornar(uuid,uuid,uuid,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.ew_rentabilidade_obra_consultar(p_empresa_id uuid, p_inicio date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE base jsonb;resultado jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>366 THEN RAISE EXCEPTION 'Período inválido.';END IF;
 base:=public.ew_rateio_industrial_consultar(p_empresa_id,p_inicio,p_fim);
 WITH a AS MATERIALIZED(
 SELECT a.*,t.descricao,coalesce(t.cancelado_em IS NULL AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.competencia=a.competencia AND c.versao=a.classe_versao AND c.classe=a.classe AND t.id IS NOT NULL,false) valido
 FROM ew_financeiro_interna.apropriacoes_obra a LEFT JOIN ew_financeiro_interna.titulos t ON t.empresa_id=a.empresa_id AND t.id=a.titulo_id LEFT JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=a.empresa_id AND c.titulo_id=a.titulo_id
 WHERE a.empresa_id=p_empresa_id AND a.competencia BETWEEN p_inicio AND p_fim
 ), ap AS(
 SELECT obra_id,coalesce(sum(valor_centavos) FILTER(WHERE valido AND estornado_em IS NULL AND destino='INSTALACAO'),0) instalacao,coalesce(sum(valor_centavos) FILTER(WHERE valido AND estornado_em IS NULL AND destino='DESPESA_OBRA'),0) despesas,count(*) FILTER(WHERE NOT valido AND estornado_em IS NULL) pendencias FROM a GROUP BY obra_id
 ), fab AS(SELECT * FROM jsonb_to_recordset(base->'obras') x(obra_id uuid,receita_centavos bigint,material_centavos bigint,rateio_centavos bigint)),
 docs AS(SELECT obra_id,coalesce(sum(round(valor_total*100)::bigint) FILTER(WHERE categoria='instalacao'),0) instalacao FROM public.ew_obra_faturamentos WHERE empresa_id=p_empresa_id AND status='emitido' AND cancelado_em IS NULL AND data_faturamento BETWEEN p_inicio AND p_fim GROUP BY obra_id),
 t AS(
 SELECT t.id,t.descricao,t.competencia,t.valor_centavos,c.versao,c.classe,coalesce((SELECT sum(x.valor_centavos) FROM ew_financeiro_interna.apropriacoes_obra x WHERE x.empresa_id=t.empresa_id AND x.titulo_id=t.id AND x.estornado_em IS NULL),0) usado
 FROM ew_financeiro_interna.titulos t JOIN ew_financeiro_interna.classificacao_atual c ON c.empresa_id=t.empresa_id AND c.titulo_id=t.id WHERE t.empresa_id=p_empresa_id AND t.tipo='PAGAR' AND t.origem_tipo='MANUAL' AND t.cancelado_em IS NULL AND t.competencia BETWEEN p_inicio AND p_fim AND c.classe IN ('CUSTO_MAO_OBRA','CUSTO_INDIRETO','CUSTO_SERVICOS','DEDUCOES','DESPESA_ADMIN','DESPESA_COMERCIAL','DESPESA_FINANCEIRA','IMPOSTO_LUCRO')
 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.rateios_industriais r WHERE r.empresa_id=t.empresa_id AND r.titulo_id=t.id AND r.estornado_em IS NULL)
 )
 SELECT jsonb_build_object(
 'obras',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'obra',o.nome,'codigo',o.codigo,'receita_fabricacao',coalesce(f.receita_centavos,0),'receita_instalacao',coalesce(d.instalacao,0),'material',coalesce(f.material_centavos,0),'industrial',coalesce(f.rateio_centavos,0),'custo_instalacao',coalesce(ap.instalacao,0),'despesas',coalesce(ap.despesas,0),'pendencias',coalesce(ap.pendencias,0)) ORDER BY o.nome,o.id),'[]') FROM public.obras o LEFT JOIN fab f ON f.obra_id=o.id LEFT JOIN docs d ON d.obra_id=o.id LEFT JOIN ap ON ap.obra_id=o.id WHERE o.empresa_id=p_empresa_id),
 'titulos',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY competencia,descricao,id),'[]') FROM t WHERE usado<valor_centavos),
 'historico',(SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY criado_em DESC),'[]') FROM a),
 'rateios_pendentes',base->'rateios_pendentes',
 'industrial_sem_rateio_bruto',greatest((base->>'industrial_classificado_centavos')::bigint-(base->>'rateado_centavos')::bigint,0),
 'instalacao_apropriada',(SELECT coalesce(sum(instalacao),0) FROM ap)) INTO resultado;
 RETURN resultado;
END $function$;
REVOKE ALL ON FUNCTION public.ew_rentabilidade_obra_consultar(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_rentabilidade_obra_consultar(uuid,date,date) TO authenticated;
CREATE OR REPLACE FUNCTION public.ew_dre_fechamento_salvar(p_empresa_id uuid, p_operacao_id uuid, p_mes date, p_versao integer, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.fechamentos_dre%ROWTYPE;v int;d jsonb;r jsonb;rent jsonb;fim date;snapshot jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa_id,'financeiro.cancelar_despesas') THEN RAISE EXCEPTION 'Sem permissão para fechamento.';END IF;
 IF p_operacao_id IS NULL OR p_mes IS NULL OR extract(day from p_mes)<>1 OR p_mes>=date_trunc('month',now() AT TIME ZONE 'America/Recife')::date OR p_versao IS NULL OR p_versao<0 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Selecione competência encerrada e justificativa.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|FECHAMENTO_DRE',0));
 SELECT * INTO a FROM ew_financeiro_interna.fechamentos_dre WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
 IF (a.mes,a.versao,a.motivo) IS DISTINCT FROM (p_mes,p_versao+1,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
 RETURN jsonb_build_object('repetido',true,'versao',a.versao);END IF;
 SELECT coalesce(max(versao),0) INTO v FROM ew_financeiro_interna.fechamentos_dre WHERE empresa_id=p_empresa_id AND mes=p_mes;
 IF v<>p_versao THEN RAISE EXCEPTION 'Fechamento alterado; consulte novamente.';END IF;
 fim:=(p_mes+interval '1 month - 1 day')::date;
 d:=public.ew_dre_consultar(p_empresa_id,p_mes,fim);r:=public.ew_rateio_industrial_consultar(p_empresa_id,p_mes,fim);rent:=public.ew_rentabilidade_obra_consultar(p_empresa_id,p_mes,fim);
 -- Fotografia gerencial, inclusive quando há pendências: não bloqueia lançamentos futuros.
 snapshot:=jsonb_build_object('dre',d,'rateio',r,'rentabilidade',rent,'inicio',p_mes,'fim',fim);
 INSERT INTO ew_financeiro_interna.fechamentos_dre(empresa_id,id,mes,versao,dados,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_mes,v+1,snapshot,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false,'versao',v+1);
END $function$;
REVOKE ALL ON FUNCTION public.ew_dre_fechamento_salvar(uuid,uuid,date,integer,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_dre_fechamento_salvar(uuid,uuid,date,integer,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.ew_dre_fechamento_consultar(p_empresa_id uuid, p_mes date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_mes IS NULL OR extract(day from p_mes)<>1 THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'versao',versao,'motivo',motivo,'criado_em',criado_em,'dados',dados) ORDER BY versao DESC),'[]') INTO r FROM ew_financeiro_interna.fechamentos_dre WHERE empresa_id=p_empresa_id AND mes=p_mes;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION public.ew_dre_fechamento_consultar(uuid,date) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_dre_fechamento_consultar(uuid,date) TO authenticated;
CREATE TRIGGER apropriacao_bloqueia_rateio BEFORE INSERT ON ew_financeiro_interna.rateios_industriais FOR EACH ROW EXECUTE FUNCTION ew_financeiro_interna.apropriacao_bloquear_rateio();
CREATE TRIGGER ew_peso_consumo_historico AFTER INSERT ON public.ew_estoque_obras_movimentos FOR EACH ROW WHEN (NEW.origem IN ('PLANO_CORTE','PLANO_CORTE_LOTE') AND NEW.quantidade_delta<0) EXECUTE FUNCTION ew_compras_interna.capturar_peso_consumo();
REVOKE ALL ON ew_financeiro_interna.rateios_industriais,ew_financeiro_interna.rateios_lotes,ew_financeiro_interna.apropriacoes_obra,ew_financeiro_interna.fechamentos_dre,ew_compras_interna.pesos_consumo FROM PUBLIC,anon,authenticated,service_role;
