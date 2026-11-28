BEGIN;
CREATE FUNCTION public.ew_fluxo_projetado(p_empresa_id uuid,p_ano integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE hoje date:=(now() AT TIME ZONE 'America/Recife')::date;inicio date;fim date;resultado jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir(p_empresa_id);
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa_id,'compras.consultar_valores') THEN RAISE EXCEPTION 'Sem acesso à projeção completa.';END IF;
 IF p_ano IS NULL OR p_ano NOT BETWEEN 2000 AND 2100 THEN RAISE EXCEPTION 'Ano inválido.';END IF;
 inicio:=make_date(p_ano,1,1);fim:=make_date(p_ano,12,31);
 WITH tit AS MATERIALIZED(
 SELECT t.id,t.tipo,t.vencimento,t.cancelado_em,t.valor_centavos,t.origem_tipo='MANUAL' OR coalesce(d.valido AND d.valor_centavos=t.valor_centavos,false) valido,
 t.valor_centavos-coalesce((SELECT sum(b.valor_centavos) FROM ew_financeiro_interna.baixas b WHERE b.empresa_id=t.empresa_id AND b.titulo_id=t.id AND b.estornado_em IS NULL),0) saldo
 FROM ew_financeiro_interna.titulos t LEFT JOIN ew_financeiro_interna.documentos_origem d ON d.empresa_id=t.empresa_id AND d.origem_tipo=t.origem_tipo AND d.origem_id=t.origem_id WHERE t.empresa_id=p_empresa_id
 ), mov AS(
 SELECT date_trunc('month',b.data_baixa::timestamp)::date mes,sum(b.valor_centavos) FILTER(WHERE t.tipo='RECEBER') entradas,sum(b.valor_centavos) FILTER(WHERE t.tipo='PAGAR') saidas
 FROM tit t JOIN ew_financeiro_interna.baixas b ON b.empresa_id=p_empresa_id AND b.titulo_id=t.id WHERE b.estornado_em IS NULL AND b.data_baixa BETWEEN inicio AND least(fim,hoje) GROUP BY 1
 ), prev AS(
 SELECT date_trunc('month',vencimento::timestamp)::date mes,sum(saldo) FILTER(WHERE tipo='RECEBER') entradas,sum(saldo) FILTER(WHERE tipo='PAGAR') saidas
 FROM tit WHERE cancelado_em IS NULL AND valido AND saldo>0 AND vencimento BETWEEN greatest(inicio,hoje) AND fim GROUP BY 1
 ), meses AS(SELECT make_date(p_ano,m,1) mes FROM generate_series(1,12)m)
 SELECT jsonb_build_object('ano',p_ano,'data_base',hoje,
 'atrasado_receber',coalesce((SELECT sum(saldo) FROM tit WHERE cancelado_em IS NULL AND valido AND saldo>0 AND tipo='RECEBER' AND vencimento<hoje),0),
 'atrasado_pagar',coalesce((SELECT sum(saldo) FROM tit WHERE cancelado_em IS NULL AND valido AND saldo>0 AND tipo='PAGAR' AND vencimento<hoje),0),
 'origens_pendentes',(SELECT count(*) FROM tit WHERE cancelado_em IS NULL AND NOT valido),
 'documentos_sem_programacao',(SELECT count(*) FROM ew_financeiro_interna.documentos_origem d WHERE d.empresa_id=p_empresa_id AND d.valido AND d.valor_centavos>0 AND NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos t WHERE t.empresa_id=d.empresa_id AND t.origem_tipo=d.origem_tipo AND t.origem_id=d.origem_id AND t.cancelado_em IS NULL)),
 'meses',coalesce(jsonb_agg(jsonb_build_object('mes',m.mes,'entradas_realizadas',coalesce(v.entradas,0),'saidas_realizadas',coalesce(v.saidas,0),'entradas_previstas',coalesce(p.entradas,0),'saidas_previstas',coalesce(p.saidas,0)) ORDER BY m.mes),'[]')) INTO resultado
 FROM meses m LEFT JOIN mov v ON v.mes=m.mes LEFT JOIN prev p ON p.mes=m.mes;
 RETURN resultado;
END $$;
REVOKE ALL ON FUNCTION public.ew_fluxo_projetado(uuid,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ew_fluxo_projetado(uuid,integer) TO authenticated;
CREATE TABLE ew_financeiro_interna.plano_caixa(
 empresa_id uuid NOT NULL,id uuid NOT NULL,mes date NOT NULL CHECK(extract(day from mes)=1),versao integer NOT NULL CHECK(versao>0),
 entradas bigint NOT NULL CHECK(entradas BETWEEN 0 AND 100000000000000),saidas bigint NOT NULL CHECK(saidas BETWEEN 0 AND 100000000000000),
 motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 400),criado_por uuid NOT NULL,criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,id),UNIQUE(empresa_id,mes,versao));
ALTER TABLE ew_financeiro_interna.plano_caixa ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.plano_caixa FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.ew_plano_caixa_salvar(p_empresa_id uuid,p_operacao_id uuid,p_mes date,p_versao integer,p_entradas bigint,p_saidas bigint,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a ew_financeiro_interna.plano_caixa%ROWTYPE;v int;
BEGIN
 PERFORM ew_financeiro_interna.exigir(p_empresa_id);
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa_id,'compras.consultar_valores') OR NOT public.ew_pode(p_empresa_id,'financeiro.despesas') OR NOT public.ew_pode(p_empresa_id,'financeiro.faturar') THEN RAISE EXCEPTION 'Sem permissão para planejar caixa.';END IF;
 IF p_operacao_id IS NULL OR p_mes IS NULL OR extract(day from p_mes)<>1 OR extract(year from p_mes) NOT BETWEEN 2000 AND 2100 OR p_versao IS NULL OR p_versao<0 OR p_entradas IS NULL OR p_entradas NOT BETWEEN 0 AND 100000000000000 OR p_saidas IS NULL OR p_saidas NOT BETWEEN 0 AND 100000000000000 OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400 THEN RAISE EXCEPTION 'Plano inválido.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_empresa_id::text||'|PLANO_CAIXA',0));
 SELECT * INTO a FROM ew_financeiro_interna.plano_caixa WHERE empresa_id=p_empresa_id AND id=p_operacao_id;
 IF FOUND THEN
 IF (a.mes,a.versao,a.entradas,a.saidas,a.motivo) IS DISTINCT FROM (p_mes,p_versao+1,p_entradas,p_saidas,btrim(p_motivo)) THEN RAISE EXCEPTION 'Operação reutilizada.';END IF;
 RETURN jsonb_build_object('repetido',true,'versao',a.versao);END IF;
 SELECT coalesce(max(versao),0) INTO v FROM ew_financeiro_interna.plano_caixa WHERE empresa_id=p_empresa_id AND mes=p_mes;
 IF v<>p_versao THEN RAISE EXCEPTION 'Plano alterado; consulte novamente.';END IF;
 INSERT INTO ew_financeiro_interna.plano_caixa(empresa_id,id,mes,versao,entradas,saidas,motivo,criado_por) VALUES(p_empresa_id,p_operacao_id,p_mes,v+1,p_entradas,p_saidas,btrim(p_motivo),auth.uid());
 RETURN jsonb_build_object('repetido',false,'versao',v+1);
END $$;
CREATE FUNCTION public.ew_plano_caixa_consultar(p_empresa_id uuid,p_ano integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r jsonb;
BEGIN
 PERFORM ew_financeiro_interna.exigir(p_empresa_id);
 IF auth.uid() IS NULL OR NOT public.ew_pode(p_empresa_id,'compras.consultar_valores') THEN RAISE EXCEPTION 'Sem acesso ao plano.';END IF;
 IF p_ano IS NULL OR p_ano NOT BETWEEN 2000 AND 2100 THEN RAISE EXCEPTION 'Ano inválido.';END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY mes),'[]') INTO r FROM (SELECT DISTINCT ON(mes) mes,versao,entradas,saidas,motivo FROM ew_financeiro_interna.plano_caixa WHERE empresa_id=p_empresa_id AND mes BETWEEN make_date(p_ano,1,1) AND make_date(p_ano,12,31) ORDER BY mes,versao DESC)p;
 RETURN r;
END $$;
REVOKE ALL ON FUNCTION public.ew_plano_caixa_salvar(uuid,uuid,date,integer,bigint,bigint,text),public.ew_plano_caixa_consultar(uuid,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ew_plano_caixa_salvar(uuid,uuid,date,integer,bigint,bigint,text),public.ew_plano_caixa_consultar(uuid,integer) TO authenticated;
COMMIT;
