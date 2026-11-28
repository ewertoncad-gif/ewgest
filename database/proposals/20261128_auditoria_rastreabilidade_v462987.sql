-- Captura referências individuais estáveis junto ao resumo na mesma visão MVCC.
-- Não captura chaves representativas de agrupamentos ou operações ambíguas.
CREATE FUNCTION ew_auditoria_interna.capturar(p_empresa_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $audit$
DECLARE r jsonb; x jsonb; d jsonb; refs jsonb; resultado jsonb:='[]'::jsonb; n integer;
BEGIN
 r:=ew_auditoria_interna.conferir(p_empresa_id);
 FOR x IN SELECT value FROM jsonb_array_elements(r->'verificacoes') LOOP
  n:=(x->>'divergencias')::integer;
  IF x->>'chave' IN ('esquadrias_obra','movimento_obra','estorno_movimento','lote_obra','romaneio_obra','romaneio_esquadria','custodia_vinculos','devolucao_vinculo','entrega_funcionario','baixa_titulo','baixa_excedente','apropriacao_vinculo','manutencao_titulo','faturamento_esquadria','previsao_obra','pedido_solicitacao','pedido_cotacao','recebimento_pedido','cotacao_solicitacao','quantidades_limites') THEN
   IF n=0 THEN
    x:=x||jsonb_build_object('evidencia_versao',1,'referencias','[]'::jsonb,'evidencia_completa',true);
   ELSIF n<=50 THEN
    d:=ew_auditoria_interna.detalhar(p_empresa_id,x->>'chave');
    SELECT coalesce(jsonb_agg(DISTINCT i->>'referencia' ORDER BY i->>'referencia'),'[]'::jsonb) INTO refs FROM jsonb_array_elements(d->'itens') i WHERE coalesce(i->>'referencia','')<>'';
    IF NOT coalesce((d->>'limitado')::boolean,true) AND jsonb_array_length(refs)=n THEN
     x:=x||jsonb_build_object('evidencia_versao',1,'referencias',refs,'evidencia_completa',true);
    ELSE
     x:=x||jsonb_build_object('evidencia_versao',1,'evidencia_completa',false);
    END IF;
   ELSE
    x:=x||jsonb_build_object('evidencia_versao',1,'evidencia_completa',false);
   END IF;
  END IF;
  resultado:=resultado||jsonb_build_array(x);
 END LOOP;
 RETURN r||jsonb_build_object('verificacoes',resultado);
END; $audit$;
REVOKE ALL ON FUNCTION ew_auditoria_interna.capturar(uuid) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION ew_auditoria_interna.registrar(p_empresa_id uuid,p_operacao_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $audit$
DECLARE uid uuid:=auth.uid(); r jsonb; h ew_auditoria_interna.historico%ROWTYPE;
BEGIN
 IF uid IS NULL OR p_empresa_id IS NULL OR p_operacao_id IS NULL THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 PERFORM public.ew_exigir_sessao_atual();
 IF NOT coalesce(public.ew_pode(p_empresa_id,'auditoria.consultar'),false) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_empresa_id::text||':'||uid::text,813920));
 SELECT * INTO h FROM ew_auditoria_interna.historico WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF FOUND THEN
  IF h.usuario_id<>uid THEN RAISE EXCEPTION 'Operação indisponível' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object('empresa_id',p_empresa_id,'operacao_id',p_operacao_id,'consultado_em',h.consultado_em,'repetida',true);
 END IF;
 IF EXISTS(SELECT 1 FROM ew_auditoria_interna.historico WHERE empresa_id=p_empresa_id AND usuario_id=uid AND consultado_em>clock_timestamp()-interval '30 seconds') THEN RAISE EXCEPTION 'Aguarde 30 segundos entre registros de auditoria.'; END IF;
 r:=ew_auditoria_interna.capturar(p_empresa_id);
 IF jsonb_array_length(r->'verificacoes')=0 THEN RAISE EXCEPTION 'Nenhuma verificação setorial autorizada.'; END IF;
 INSERT INTO ew_auditoria_interna.historico(empresa_id,operacao_id,usuario_id,consultado_em,verificacoes)
 VALUES(p_empresa_id,p_operacao_id,uid,(r->>'consultado_em')::timestamptz,r->'verificacoes');
 RETURN jsonb_build_object('empresa_id',p_empresa_id,'operacao_id',p_operacao_id,'consultado_em',r->'consultado_em','repetida',false);
END; $audit$;
