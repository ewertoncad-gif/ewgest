-- Histórico de conferências explicitamente registradas. Não altera dados operacionais.
CREATE TABLE ew_auditoria_interna.historico (
 empresa_id uuid NOT NULL, operacao_id uuid NOT NULL, usuario_id uuid NOT NULL,
 consultado_em timestamptz NOT NULL, verificacoes jsonb NOT NULL CHECK (jsonb_typeof(verificacoes)='array'),
 PRIMARY KEY(empresa_id,operacao_id)
);
ALTER TABLE ew_auditoria_interna.historico ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ew_auditoria_interna.historico FROM PUBLIC,anon,authenticated;
CREATE INDEX ew_audit_historico_empresa_data ON ew_auditoria_interna.historico(empresa_id,consultado_em DESC,operacao_id);
CREATE INDEX ew_audit_historico_usuario_data ON ew_auditoria_interna.historico(empresa_id,usuario_id,consultado_em DESC);
CREATE FUNCTION ew_auditoria_interna.registrar(p_empresa_id uuid,p_operacao_id uuid)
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
 r:=ew_auditoria_interna.conferir(p_empresa_id);
 IF jsonb_array_length(r->'verificacoes')=0 THEN RAISE EXCEPTION 'Nenhuma verificação setorial autorizada.'; END IF;
 INSERT INTO ew_auditoria_interna.historico(empresa_id,operacao_id,usuario_id,consultado_em,verificacoes)
 VALUES(p_empresa_id,p_operacao_id,uid,(r->>'consultado_em')::timestamptz,r->'verificacoes');
 RETURN jsonb_build_object('empresa_id',p_empresa_id,'operacao_id',p_operacao_id,'consultado_em',r->'consultado_em','repetida',false);
END; $audit$;
CREATE FUNCTION ew_auditoria_interna.listar(p_empresa_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $audit$
DECLARE uid uuid:=auth.uid(); gestor boolean; permitidas text[]; dados jsonb;
BEGIN
 IF uid IS NULL OR p_empresa_id IS NULL THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 PERFORM public.ew_exigir_sessao_atual();
 IF NOT coalesce(public.ew_pode(p_empresa_id,'auditoria.consultar'),false) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 gestor:=coalesce(public.ew_pode(p_empresa_id,'usuarios.gerenciar'),false);
 permitidas:=ARRAY(SELECT chave FROM (VALUES
 ('esquadrias_obra',(coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('movimento_obra',(coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('saldo_negativo',(coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false))),
 ('estorno_movimento',(coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false))),
 ('lote_obra',(coalesce(public.ew_pode(p_empresa_id,'liberacoes.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('romaneio_obra',(coalesce(public.ew_pode(p_empresa_id,'romaneios.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('romaneio_esquadria',(coalesce(public.ew_pode(p_empresa_id,'romaneios.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('horas_duplicadas',(coalesce(public.ew_pode(p_empresa_id,'rh.consultar'),false))),
 ('custodia_duplicada',(coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false))),
 ('custodia_vinculos',(coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false))),
 ('devolucao_vinculo',(coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false))),
 ('entrega_funcionario',(coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'rh.consultar'),false))),
 ('baixa_titulo',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false))),
 ('baixa_excedente',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false))),
 ('apropriacao_vinculo',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('manutencao_titulo',(coalesce(public.ew_pode(p_empresa_id,'ferramentas.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false))),
 ('consumo_estoque',(coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) AND coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false))),
 ('transferencia_custo',(coalesce(public.ew_pode(p_empresa_id,'estoque.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'compras.consultar_valores'),false) AND coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false))),
 ('faturamento_esquadria',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false))),
 ('previsao_obra',(coalesce(public.ew_pode(p_empresa_id,'financeiro.consultar'),false) AND coalesce(public.ew_pode(p_empresa_id,'relatorios.financeiros'),false) AND coalesce(public.ew_pode(p_empresa_id,'obras.consultar'),false)))
 ) AS v(chave,permitida) WHERE permitida);
 SELECT coalesce(jsonb_agg(jsonb_build_object('operacao_id',h.operacao_id,'usuario_id',h.usuario_id,'consultado_em',h.consultado_em,'verificacoes',h.visiveis) ORDER BY h.consultado_em DESC,h.operacao_id),'[]'::jsonb) INTO dados
 FROM (
 SELECT a.operacao_id,a.usuario_id,a.consultado_em,v.visiveis
 FROM ew_auditoria_interna.historico a
 CROSS JOIN LATERAL (SELECT jsonb_agg(x ORDER BY x->>'chave') AS visiveis FROM jsonb_array_elements(a.verificacoes) x WHERE x->>'chave'=ANY(permitidas)) v
 WHERE a.empresa_id=p_empresa_id AND (gestor OR a.usuario_id=uid) AND v.visiveis IS NOT NULL
 ORDER BY a.consultado_em DESC,a.operacao_id LIMIT 30
 ) h;
 RETURN jsonb_build_object('empresa_id',p_empresa_id,'historico',dados,'escopo',CASE WHEN gestor THEN 'empresa' ELSE 'proprio' END);
END; $audit$;
REVOKE ALL ON FUNCTION ew_auditoria_interna.registrar(uuid,uuid),ew_auditoria_interna.listar(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION ew_auditoria_interna.registrar(uuid,uuid),ew_auditoria_interna.listar(uuid) TO authenticated;
CREATE FUNCTION public.ew_auditoria_registrar(p_empresa_id uuid,p_operacao_id uuid)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path TO '' AS $audit$ SELECT ew_auditoria_interna.registrar(p_empresa_id,p_operacao_id); $audit$;
CREATE FUNCTION public.ew_auditoria_historico(p_empresa_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $audit$ SELECT ew_auditoria_interna.listar(p_empresa_id); $audit$;
REVOKE ALL ON FUNCTION public.ew_auditoria_registrar(uuid,uuid),public.ew_auditoria_historico(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ew_auditoria_registrar(uuid,uuid),public.ew_auditoria_historico(uuid) TO authenticated;
