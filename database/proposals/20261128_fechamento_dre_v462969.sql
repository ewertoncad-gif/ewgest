BEGIN;
CREATE TABLE ew_financeiro_interna.fechamentos_dre(
 empresa_id uuid NOT NULL,id uuid NOT NULL,mes date NOT NULL CHECK(extract(day from mes)=1),versao integer NOT NULL CHECK(versao>0),
 dados jsonb NOT NULL,motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,mes,versao));
ALTER TABLE ew_financeiro_interna.fechamentos_dre ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.fechamentos_dre FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.ew_dre_fechamento_salvar(p_empresa_id uuid,p_operacao_id uuid,p_mes date,p_versao integer,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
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
END $$;
CREATE FUNCTION public.ew_dre_fechamento_consultar(p_empresa_id uuid,p_mes date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir_resultado(p_empresa_id,false,false);
 IF auth.uid() IS NULL OR p_mes IS NULL OR extract(day from p_mes)<>1 THEN RAISE EXCEPTION 'Competência inválida.';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'versao',versao,'motivo',motivo,'criado_em',criado_em,'dados',dados) ORDER BY versao DESC),'[]') INTO r FROM ew_financeiro_interna.fechamentos_dre WHERE empresa_id=p_empresa_id AND mes=p_mes;
 RETURN r;
END $$;
REVOKE ALL ON FUNCTION public.ew_dre_fechamento_salvar(uuid,uuid,date,integer,text),public.ew_dre_fechamento_consultar(uuid,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ew_dre_fechamento_salvar(uuid,uuid,date,integer,text),public.ew_dre_fechamento_consultar(uuid,date) TO authenticated;
COMMIT;
