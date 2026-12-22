-- Não aplicar ao Supabase. Dependência #215 corrigida.
CREATE OR REPLACE FUNCTION public.ew_fin_empresa_criar_titulo(p_empresa_id uuid, p_operacao_id uuid, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_tipo text:=p_dados->>'tipo';v_origem text:=coalesce(p_dados->>'origem_tipo','MANUAL');v_origem_id uuid;
 v_doc ew_financeiro_interna.documentos_origem%ROWTYPE;v_old ew_financeiro_interna.titulos%ROWTYPE;
 v_id uuid;v_valor bigint;v_desc text;v_contra text;v_num text;v_cat text;v_centro text;v_galpao uuid;v_comp date;v_venc date;
BEGIN
 PERFORM ew_financeiro_interna.exigir(p_empresa_id,v_tipo,false,v_origem);
 -- Mesmo contrato de autorização da função dedicada; inclusive em repetição.
 IF p_dados ? 'identidade_documental' AND NOT ew_financeiro_interna.documental_permitido(p_empresa_id) THEN
  RAISE EXCEPTION 'Sem acesso à identificação documental';
 END IF;
 IF p_operacao_id IS NULL OR jsonb_typeof(p_dados) IS DISTINCT FROM 'object' OR v_tipo IS NULL OR v_origem NOT IN ('MANUAL','FATURAMENTO_OBRA','DESPESA_OBRA','NOTA_ESTOQUE') THEN RAISE EXCEPTION 'Dados do título inválidos.';END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_empresa_id::text||'|fin-titulo|'||p_operacao_id::text,0));
 SELECT * INTO v_old FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
  IF v_old.dados_operacao<>p_dados OR v_old.cancelado_em IS NOT NULL THEN RAISE EXCEPTION 'Operação já utilizada ou cancelada.';END IF;
  RETURN jsonb_build_object('id',v_old.id,'valor_centavos',v_old.valor_centavos,'repetido',true);
 END IF;
 IF jsonb_typeof(p_dados->'valor_centavos') IS DISTINCT FROM 'number' OR (p_dados->>'valor_centavos')::numeric<>round((p_dados->>'valor_centavos')::numeric) THEN RAISE EXCEPTION 'Informe valor em centavos inteiros.';END IF;
 v_valor:=(p_dados->>'valor_centavos')::bigint;v_venc:=(p_dados->>'vencimento')::date;
 IF v_valor NOT BETWEEN 1 AND 100000000000000 OR v_venc IS NULL OR v_venc<'1900-01-01'::date OR v_venc>'2200-01-01'::date THEN RAISE EXCEPTION 'Valor ou vencimento inválido.';END IF;
 IF v_origem='MANUAL' THEN
  IF nullif(p_dados->>'origem_id','') IS NOT NULL THEN RAISE EXCEPTION 'Título manual não pode vincular documento.';END IF;
  v_desc:=btrim(coalesce(p_dados->>'descricao',''));v_contra:=btrim(coalesce(p_dados->>'contraparte',''));
  v_num:=btrim(coalesce(p_dados->>'numero_documento',''));v_cat:=btrim(coalesce(p_dados->>'categoria',''));
  v_comp:=(p_dados->>'competencia')::date;
  v_centro:=coalesce(nullif(p_dados->>'centro',''),'GERAL');
  IF v_centro NOT IN ('GERAL','ADMINISTRATIVO') THEN
   v_galpao:=v_centro::uuid;
   SELECT nome INTO v_centro FROM public.ew_locais_fisicos WHERE empresa_id=p_empresa_id AND id=v_galpao AND ativo;
   IF NOT FOUND THEN RAISE EXCEPTION 'Centro de custo não pertence à empresa.';END IF;
  END IF;
 ELSE
  v_origem_id:=(p_dados->>'origem_id')::uuid;
  v_doc:=ew_financeiro_interna.origem_conferir(p_empresa_id,v_origem,v_origem_id);
  IF v_doc.tipo<>v_tipo OR v_doc.valor_centavos<>v_valor THEN RAISE EXCEPTION 'Documento ou valor mudou. Atualize a consulta.';END IF;
  IF EXISTS(SELECT 1 FROM ew_financeiro_interna.titulos WHERE empresa_id=p_empresa_id AND origem_tipo=v_origem AND origem_id=v_origem_id AND cancelado_em IS NULL) THEN RAISE EXCEPTION 'Documento já programado no financeiro.';END IF;
  v_desc:=left(v_doc.descricao,200);v_contra:=left(v_doc.contraparte,200);v_num:=left(v_doc.numero_documento,120);v_cat:=left(v_doc.categoria,80);v_comp:=v_doc.competencia;v_centro:='GERAL';
 END IF;
 IF v_comp IS NULL OR v_comp<'1900-01-01'::date OR v_comp>'2200-01-01'::date OR length(v_desc) NOT BETWEEN 3 AND 200 OR length(v_contra) NOT BETWEEN 1 AND 200 OR length(v_num)>120 OR length(v_cat) NOT BETWEEN 1 AND 80 THEN RAISE EXCEPTION 'Informe descrição, contraparte, categoria e competência válidas.';END IF;
 INSERT INTO ew_financeiro_interna.titulos(empresa_id,operacao_id,dados_operacao,tipo,origem_tipo,origem_id,descricao,contraparte,numero_documento,categoria,centro_custo,galpao_id,competencia,vencimento,valor_centavos,criado_por)
 VALUES(p_empresa_id,p_operacao_id,p_dados,v_tipo,v_origem,v_origem_id,v_desc,v_contra,v_num,v_cat,v_centro,v_galpao,v_comp,v_venc,v_valor,auth.uid()) RETURNING id INTO v_id;
 RETURN jsonb_build_object('id',v_id,'valor_centavos',v_valor,'repetido',false);
END $function$;

-- Proposta em fixture. Mantém ACL da função vigente por CREATE OR REPLACE; nenhuma concessão adicional.
