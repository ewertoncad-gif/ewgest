-- Proposta de fixture após #210/#212; não aplicar no Supabase.
CREATE FUNCTION ew_financeiro_interna.documental_permitido(e uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $fn$
 SELECT auth.uid() IS NOT NULL AND coalesce(public.ew_pode(e,'financeiro.consultar'),false)
 AND coalesce(public.ew_pode(e,'relatorios.financeiros'),false)
 AND coalesce(public.ew_pode(e,'financeiro.despesas'),false)
 AND coalesce(public.ew_pode(e,'compras.consultar'),false)
 AND coalesce(public.ew_pode(e,'compras.consultar_valores'),false)
$fn$;
-- Adapter de contrato em fixture, sem privilégios API. Revisar a fronteira de execução antes da publicação.
CREATE FUNCTION public.ew_fin_empresa_criar_titulo_documental(p_empresa_id uuid,p_operacao_id uuid,p_dados jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE r jsonb;t ew_financeiro_interna.titulos%ROWTYPE;d jsonb;
BEGIN
 PERFORM public.ew_exigir_sessao_atual();
 IF NOT ew_financeiro_interna.documental_permitido(p_empresa_id) THEN RAISE EXCEPTION 'Sem acesso à identificação documental';END IF;
 d:=p_dados->'identidade_documental';
 IF p_operacao_id IS NULL OR p_dados->>'tipo' IS DISTINCT FROM 'PAGAR' OR p_dados->>'origem_tipo' IS DISTINCT FROM 'MANUAL'
 OR jsonb_typeof(d) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Identidade documental obrigatória';END IF;
 r:=public.ew_fin_empresa_criar_titulo(p_empresa_id,p_operacao_id,p_dados);
 SELECT * INTO t FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND id=(r->>'id')::uuid AND operacao_id=p_operacao_id AND cancelado_em IS NULL;
 IF NOT FOUND OR t.dados_operacao IS DISTINCT FROM p_dados OR t.documento_fornecedor_id IS NULL OR t.documento_parcela IS NULL
 OR t.documento_tipo IS NULL OR t.documento_serie IS NULL OR t.documento_numero_chave IS NULL
 OR t.documento_fornecedor_id IS DISTINCT FROM (d->>'fornecedor_id')::uuid
 OR t.documento_parcela IS DISTINCT FROM (d->>'parcela')::integer
 OR t.documento_chave_nfe IS DISTINCT FROM (CASE WHEN d ? 'chave_nfe' THEN btrim(d->>'chave_nfe') ELSE NULL END)
 THEN RAISE EXCEPTION 'Identidade documental não confirmada; operação revertida';END IF;
 RETURN r||jsonb_build_object('identidade_confirmada',true);
END;$fn$;
-- O contrato de consulta é testável, mas não substitui a RPC vigente.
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
REVOKE ALL ON FUNCTION ew_financeiro_interna.documental_permitido(uuid),public.ew_fin_empresa_criar_titulo_documental(uuid,uuid,jsonb),ew_financeiro_interna.fin_consulta_documental(uuid,date,date) FROM PUBLIC,anon,authenticated,service_role;
