-- PROPOSTA independente, somente homologação após o bloco estrutural #190.
-- Não aplicar sem validar dependências, recuperação e autorização do executor.
-- Não habilita a RPC legada de emissão; esta depende de expedição e precificação.
CREATE OR REPLACE FUNCTION public.ew_cancelar_faturamento_financeiro(p_empresa_id uuid, p_faturamento_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_uid uuid:=auth.uid();v_status text;v_obra uuid;v_categoria text;
BEGIN
 PERFORM public.ew_exigir_permissao('financeiro.cancelar_faturamento');
 PERFORM public.ew_exigir_sessao_atual();
 IF v_uid IS NULL OR NOT EXISTS(SELECT 1 FROM public.usuarios_empresas ue WHERE
  ue.usuario_id=v_uid AND ue.empresa_id=p_empresa_id AND public.ew_pode(p_empresa_id,'financeiro.cancelar_faturamento'))
 THEN RAISE EXCEPTION 'Somente ADM pode cancelar faturamento.';END IF;
 IF length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 5 AND 400
 THEN RAISE EXCEPTION 'Informe motivo de cancelamento entre 5 e 400 caracteres.';END IF;
 SELECT obra_id,categoria INTO v_obra,v_categoria FROM public.ew_obra_faturamentos WHERE id=p_faturamento_id AND empresa_id=p_empresa_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Faturamento não encontrado.';END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_empresa_id::text||'|'||v_obra::text||'|'||v_categoria,0));
 SELECT status INTO v_status FROM public.ew_obra_faturamentos
 WHERE id=p_faturamento_id AND empresa_id=p_empresa_id FOR UPDATE;
 IF NOT FOUND OR v_status<>'emitido' THEN RAISE EXCEPTION 'Faturamento não pode ser cancelado.';END IF;
 UPDATE public.ew_obra_faturamentos SET status='cancelado',cancelado_por=v_uid,
  cancelado_em=now(),observacoes=observacoes||' | Cancelado: '||btrim(p_motivo)
 WHERE id=p_faturamento_id AND empresa_id=p_empresa_id;
 RETURN jsonb_build_object('id',p_faturamento_id,'status','cancelado');
END;$function$;
-- Menor privilégio: consulta por flag, alterações por RPC.
-- Não copiar privilégios TRUNCATE existentes em produção.
REVOKE ALL ON public.ew_obra_faturamentos,public.ew_obra_faturamentos_itens FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.ew_obra_faturamentos,public.ew_obra_faturamentos_itens TO authenticated;
CREATE POLICY ew_flags_read ON public.ew_obra_faturamentos FOR SELECT TO authenticated USING (public.ew_pode(empresa_id,'financeiro.consultar') OR public.ew_pode(empresa_id,'relatorios.financeiros'));
CREATE POLICY ew_flags_read ON public.ew_obra_faturamentos_itens FOR SELECT TO authenticated USING (public.ew_pode(empresa_id,'financeiro.consultar') OR public.ew_pode(empresa_id,'relatorios.financeiros'));
REVOKE ALL ON FUNCTION public.ew_cancelar_faturamento_financeiro(uuid,uuid,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.ew_cancelar_faturamento_financeiro(uuid,uuid,text) TO authenticated;
