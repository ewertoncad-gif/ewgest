-- Proposta para fixture descartável, após base #200 e operações #201. Não aplicar ao Supabase.
CREATE TABLE ew_financeiro_interna.ativos_industriais (
 empresa_id uuid NOT NULL,
 id uuid NOT NULL,
 codigo text NOT NULL,
 descricao text NOT NULL,
 galpao_id uuid NOT NULL,
 inicio date NOT NULL,
 valor_centavos bigint NOT NULL,
 residual_centavos bigint NOT NULL,
 vida_meses integer NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now()
);
CREATE TABLE ew_financeiro_interna.depreciacoes_industriais (
 empresa_id uuid NOT NULL,
 ativo_id uuid NOT NULL,
 competencia date NOT NULL,
 valor_centavos bigint NOT NULL,
 operacao_id uuid NOT NULL,
 criado_por uuid NOT NULL,
 criado_em timestamp with time zone NOT NULL DEFAULT now()
);
ALTER TABLE ew_financeiro_interna.ativos_industriais ADD CONSTRAINT ativos_industriais_check CHECK (((residual_centavos >= 0) AND (residual_centavos <= valor_centavos)));
ALTER TABLE ew_financeiro_interna.ativos_industriais ADD CONSTRAINT ativos_industriais_empresa_id_codigo_key UNIQUE (empresa_id, codigo);
ALTER TABLE ew_financeiro_interna.ativos_industriais ADD CONSTRAINT ativos_industriais_inicio_check CHECK ((EXTRACT(day FROM inicio) = (1)::numeric));
ALTER TABLE ew_financeiro_interna.ativos_industriais ADD CONSTRAINT ativos_industriais_pkey PRIMARY KEY (empresa_id, id);
ALTER TABLE ew_financeiro_interna.ativos_industriais ADD CONSTRAINT ativos_industriais_valor_centavos_check CHECK ((valor_centavos > 0));
ALTER TABLE ew_financeiro_interna.ativos_industriais ADD CONSTRAINT ativos_industriais_vida_meses_check CHECK (((vida_meses >= 1) AND (vida_meses <= 1200)));
ALTER TABLE ew_financeiro_interna.depreciacoes_industriais ADD CONSTRAINT depreciacoes_industriais_empresa_id_operacao_id_key UNIQUE (empresa_id, operacao_id);
ALTER TABLE ew_financeiro_interna.depreciacoes_industriais ADD CONSTRAINT depreciacoes_industriais_pkey PRIMARY KEY (empresa_id, ativo_id, competencia);
ALTER TABLE ew_financeiro_interna.depreciacoes_industriais ADD CONSTRAINT depreciacoes_industriais_valor_centavos_check CHECK ((valor_centavos >= 0));
ALTER TABLE ew_financeiro_interna.ativos_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.ativos_industriais FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE ew_financeiro_interna.depreciacoes_industriais ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.depreciacoes_industriais FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_depreciar(p_empresa_id uuid, p_operacao_id uuid, p_ativo_id uuid, p_competencia date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a ew_financeiro_interna.ativos_industriais%ROWTYPE;v ew_financeiro_interna.depreciacoes_industriais%ROWTYPE;n int;val bigint;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_competencia IS NULL OR extract(day from p_competencia)<>1 OR p_competencia>date_trunc('month',now() AT TIME ZONE 'America/Recife')::date THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|DEPRECIACAO|'||p_operacao_id::text,0));
 SELECT * INTO v FROM ew_financeiro_interna.depreciacoes_industriais WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
  IF v.ativo_id IS DISTINCT FROM p_ativo_id OR v.competencia IS DISTINCT FROM p_competencia THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
  RETURN jsonb_build_object('repetido',true,'valor_centavos',v.valor_centavos);
 END IF;
 SELECT * INTO a FROM ew_financeiro_interna.ativos_industriais WHERE empresa_id=p_empresa_id AND id=p_ativo_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Ativo indisponível.';END IF;
 n:=(extract(year from p_competencia)::int-extract(year from a.inicio)::int)*12+extract(month from p_competencia)::int-extract(month from a.inicio)::int+1;
 IF n NOT BETWEEN 1 AND a.vida_meses THEN RAISE EXCEPTION 'Competência fora da vida útil.';END IF;
 IF (SELECT count(*) FROM ew_financeiro_interna.depreciacoes_industriais WHERE empresa_id=p_empresa_id AND ativo_id=a.id AND competencia<p_competencia)<>n-1 THEN RAISE EXCEPTION 'Registre as competências anteriores primeiro.';END IF;
 val:=round((a.valor_centavos-a.residual_centavos)::numeric*n/a.vida_meses)-round((a.valor_centavos-a.residual_centavos)::numeric*(n-1)/a.vida_meses);
 INSERT INTO ew_financeiro_interna.depreciacoes_industriais(empresa_id,ativo_id,competencia,valor_centavos,operacao_id,criado_por) VALUES(p_empresa_id,a.id,p_competencia,val,p_operacao_id,auth.uid());
 RETURN jsonb_build_object('repetido',false,'valor_centavos',val);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_depreciar(p_empresa_id uuid, p_operacao_id uuid, p_ativo_id uuid, p_competencia date) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_industrial_movimentar(p_empresa_id uuid, p_operacao_id uuid, p_tipo text, p_entidade_id uuid, p_evento text, p_data date, p_destino_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE m ew_financeiro_interna.movimentacoes_industriais%ROWTYPE;g uuid;inicio date;
BEGIN
 IF p_tipo='FUNCIONARIO' THEN PERFORM ew_financeiro_interna.exigir_rh(p_empresa_id,'rh.funcionarios');
 ELSE PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,true,false);END IF;
 IF auth.uid() IS NULL OR p_operacao_id IS NULL OR p_tipo IS NULL OR p_tipo NOT IN ('FUNCIONARIO','ATIVO') OR p_evento IS NULL OR p_evento NOT IN ('TRANSFERENCIA','DESLIGAMENTO') OR p_data IS NULL OR p_data>(now() AT TIME ZONE 'America/Recife')::date OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 300 THEN RAISE EXCEPTION 'Movimentação inválida.';END IF;
 IF p_tipo='ATIVO' AND (p_evento<>'TRANSFERENCIA' OR extract(day from p_data)<>1) THEN RAISE EXCEPTION 'Transferência patrimonial somente no primeiro dia da competência.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|MOV_INDUSTRIAL|'||p_operacao_id::text,0));
 SELECT * INTO m FROM ew_financeiro_interna.movimentacoes_industriais WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
  IF m.tipo IS DISTINCT FROM p_tipo OR m.entidade_id IS DISTINCT FROM p_entidade_id OR m.evento IS DISTINCT FROM p_evento OR m.data_evento IS DISTINCT FROM p_data OR m.destino_id IS DISTINCT FROM p_destino_id OR m.motivo IS DISTINCT FROM btrim(p_motivo) THEN RAISE EXCEPTION 'Operação já utilizada.';END IF;
  RETURN jsonb_build_object('repetido',true);
 END IF;
 IF p_tipo='FUNCIONARIO' THEN
  SELECT galpao_id,admissao INTO g,inicio FROM ew_financeiro_interna.funcionarios_industriais WHERE empresa_id=p_empresa_id AND id=p_entidade_id FOR UPDATE;
 ELSE
  SELECT a.galpao_id,a.inicio INTO g,inicio FROM ew_financeiro_interna.ativos_industriais a WHERE a.empresa_id=p_empresa_id AND a.id=p_entidade_id FOR UPDATE;
 END IF;
 IF NOT FOUND OR p_data<inicio THEN RAISE EXCEPTION 'Cadastro ou data indisponível.';END IF;
 SELECT * INTO m FROM ew_financeiro_interna.movimentacoes_industriais WHERE empresa_id=p_empresa_id AND tipo=p_tipo AND entidade_id=p_entidade_id ORDER BY data_evento DESC LIMIT 1;
 IF FOUND THEN
  IF m.evento='DESLIGAMENTO' OR p_data<=m.data_evento THEN RAISE EXCEPTION 'Histórico encerrado ou data fora de sequência.';END IF;
  g:=m.destino_id;
 END IF;
 IF p_tipo='ATIVO' AND EXISTS(SELECT 1 FROM ew_financeiro_interna.depreciacoes_industriais WHERE empresa_id=p_empresa_id AND ativo_id=p_entidade_id AND competencia>=p_data) THEN RAISE EXCEPTION 'Competência já depreciada; não é permitido alterar seu local histórico.';END IF;
 IF p_evento='TRANSFERENCIA' THEN
  IF p_destino_id IS NULL OR p_destino_id=g THEN RAISE EXCEPTION 'Escolha outro local.';END IF;
  PERFORM 1 FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND id=p_destino_id AND ativo FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Destino indisponível.';END IF;
 ELSIF p_destino_id IS NOT NULL THEN RAISE EXCEPTION 'Desligamento não possui destino.';END IF;
 INSERT INTO ew_financeiro_interna.movimentacoes_industriais(empresa_id,operacao_id,tipo,entidade_id,evento,data_evento,origem_id,destino_id,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_tipo,p_entidade_id,p_evento,p_data,g,p_destino_id,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false);
END $function$;
REVOKE ALL ON FUNCTION public.ew_industrial_movimentar(p_empresa_id uuid, p_operacao_id uuid, p_tipo text, p_entidade_id uuid, p_evento text, p_data date, p_destino_id uuid, p_motivo text) FROM PUBLIC,anon,authenticated,service_role;
