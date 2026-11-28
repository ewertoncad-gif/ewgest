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
