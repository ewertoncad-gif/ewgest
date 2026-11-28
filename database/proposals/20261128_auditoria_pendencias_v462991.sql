-- Designações históricas de pendências, sem alterar os dados operacionais.
CREATE TABLE ew_auditoria_interna.designacoes (
 empresa_id uuid NOT NULL,auditoria_id uuid NOT NULL,chave text NOT NULL,operacao_id uuid NOT NULL,
 responsavel_id uuid NOT NULL,prazo date NOT NULL,usuario_id uuid NOT NULL,
 criado_em timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(empresa_id,operacao_id),
 FOREIGN KEY(empresa_id,auditoria_id) REFERENCES ew_auditoria_interna.historico(empresa_id,operacao_id)
);
ALTER TABLE ew_auditoria_interna.designacoes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_auditoria_interna.designacoes FROM PUBLIC,anon,authenticated;
CREATE INDEX ew_audit_designacao_caso_idx ON ew_auditoria_interna.designacoes(empresa_id,auditoria_id,chave,criado_em DESC,operacao_id);
CREATE INDEX ew_audit_designacao_resp_idx ON ew_auditoria_interna.designacoes(empresa_id,responsavel_id);
CREATE FUNCTION ew_auditoria_interna.flags_regra(p_chave text) RETURNS text[]
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path TO '' AS $audit$
 SELECT flags FROM (VALUES
('esquadrias_obra',ARRAY['auditoria.consultar','obras.consultar']),
('movimento_obra',ARRAY['auditoria.consultar','estoque.consultar','obras.consultar']),
('saldo_negativo',ARRAY['auditoria.consultar','estoque.consultar']),
('estorno_movimento',ARRAY['auditoria.consultar','estoque.consultar']),
('lote_obra',ARRAY['auditoria.consultar','liberacoes.consultar','obras.consultar']),
('romaneio_obra',ARRAY['auditoria.consultar','romaneios.consultar','obras.consultar']),
('romaneio_esquadria',ARRAY['auditoria.consultar','romaneios.consultar','obras.consultar']),
('horas_duplicadas',ARRAY['auditoria.consultar','rh.consultar']),
('custodia_duplicada',ARRAY['auditoria.consultar','ferramentas.consultar']),
('custodia_vinculos',ARRAY['auditoria.consultar','ferramentas.consultar']),
('devolucao_vinculo',ARRAY['auditoria.consultar','ferramentas.consultar']),
('entrega_funcionario',ARRAY['auditoria.consultar','ferramentas.consultar','rh.consultar']),
('baixa_titulo',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros']),
('baixa_excedente',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros']),
('apropriacao_vinculo',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','obras.consultar']),
('manutencao_titulo',ARRAY['auditoria.consultar','ferramentas.consultar','financeiro.consultar','relatorios.financeiros']),
('consumo_estoque',ARRAY['auditoria.consultar','estoque.consultar','compras.consultar_valores','financeiro.consultar','relatorios.financeiros']),
('transferencia_custo',ARRAY['auditoria.consultar','estoque.consultar','compras.consultar_valores','financeiro.consultar','relatorios.financeiros']),
('faturamento_esquadria',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','obras.consultar']),
('previsao_obra',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','obras.consultar']),
('pedido_solicitacao',ARRAY['auditoria.consultar','compras.consultar']),
('pedido_cotacao',ARRAY['auditoria.consultar','compras.consultar']),
('recebimento_pedido',ARRAY['auditoria.consultar','compras.consultar','estoque.consultar']),
('cotacao_solicitacao',ARRAY['auditoria.consultar','compras.consultar']),
('insumo_saldo_negativo',ARRAY['auditoria.consultar','estoque.consultar']),
('quantidades_limites',ARRAY['auditoria.consultar','liberacoes.consultar','obras.consultar']),
('rateio_liberacao',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','obras.consultar','liberacoes.consultar']),
('rateio_titulo',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros']),
('reconhecimento_faturamento',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','obras.consultar']),
('reconhecimento_movimento',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','estoque.consultar','obras.consultar']),
('faturamento_total_itens',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','obras.consultar']),
('consumo_quantidade_fisica',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','estoque.consultar','compras.consultar_valores']),
('consumo_quantidade_eventos',ARRAY['auditoria.consultar','financeiro.consultar','relatorios.financeiros','estoque.consultar','compras.consultar_valores'])
 ) v(chave,flags) WHERE chave=p_chave;
$audit$;
CREATE FUNCTION ew_auditoria_interna.elegiveis(p_empresa_id uuid,p_chave text) RETURNS TABLE(id uuid,nome text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $audit$
 SELECT ul.usuario_id,ul.nome FROM public.usuarios_login ul JOIN public.usuarios_empresas ue
 ON ue.usuario_id=ul.usuario_id AND ue.empresa_id=ul.empresa_id AND ue.nivel_acesso=ul.nivel_acesso AND ue.perfil=ul.perfil
 WHERE ul.empresa_id=p_empresa_id AND ul.ativo AND ul.excluido_em IS NULL
 AND ew_auditoria_interna.flags_regra(p_chave) IS NOT NULL
 AND NOT EXISTS(SELECT 1 FROM unnest(ew_auditoria_interna.flags_regra(p_chave)) f
 WHERE NOT EXISTS(SELECT 1 FROM public.ew_niveis_permissoes np WHERE np.empresa_id=ul.empresa_id AND np.nivel=ul.nivel_acesso AND np.chave=f AND np.permitido));
$audit$;
REVOKE ALL ON FUNCTION ew_auditoria_interna.flags_regra(text),ew_auditoria_interna.elegiveis(uuid,text) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION ew_auditoria_interna.designar(p_empresa_id uuid,p_auditoria_id uuid,p_chave text,p_operacao_id uuid,p_responsavel_id uuid,p_prazo date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $audit$
DECLARE uid uuid:=auth.uid(); r record; hoje date:=(clock_timestamp() AT TIME ZONE 'America/Recife')::date;
BEGIN
 IF uid IS NULL OR p_operacao_id IS NULL OR NOT coalesce(public.ew_pode(p_empresa_id,'usuarios.gerenciar'),false) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 PERFORM ew_auditoria_interna.regra_tratamento(p_empresa_id,p_auditoria_id,p_chave);
 SELECT * INTO r FROM ew_auditoria_interna.designacoes WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF NOT FOUND THEN
  IF p_prazo IS NULL OR p_prazo<hoje OR p_prazo>hoje+366 OR NOT EXISTS(SELECT 1 FROM ew_auditoria_interna.elegiveis(p_empresa_id,p_chave) e WHERE e.id=p_responsavel_id) THEN RAISE EXCEPTION 'Prazo ou responsável inválido' USING ERRCODE='22023';END IF;
  INSERT INTO ew_auditoria_interna.designacoes(empresa_id,auditoria_id,chave,operacao_id,responsavel_id,prazo,usuario_id)
  VALUES(p_empresa_id,p_auditoria_id,p_chave,p_operacao_id,p_responsavel_id,p_prazo,uid) ON CONFLICT(empresa_id,operacao_id) DO NOTHING;
  SELECT * INTO r FROM ew_auditoria_interna.designacoes WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 END IF;
 IF NOT FOUND OR r.usuario_id IS DISTINCT FROM uid OR r.auditoria_id IS DISTINCT FROM p_auditoria_id OR r.chave IS DISTINCT FROM p_chave OR r.responsavel_id IS DISTINCT FROM p_responsavel_id OR r.prazo IS DISTINCT FROM p_prazo THEN RAISE EXCEPTION 'Operação indisponível' USING ERRCODE='42501';END IF;
 RETURN jsonb_build_object('empresa_id',p_empresa_id,'auditoria_id',p_auditoria_id,'chave',p_chave,'operacao_id',p_operacao_id);
END; $audit$;
CREATE FUNCTION ew_auditoria_interna.opcoes_designacao(p_empresa_id uuid,p_auditoria_id uuid,p_chave text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $audit$
DECLARE dados jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT coalesce(public.ew_pode(p_empresa_id,'usuarios.gerenciar'),false) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501';END IF;
 PERFORM ew_auditoria_interna.regra_tratamento(p_empresa_id,p_auditoria_id,p_chave);
 SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.nome,e.id),'[]'::jsonb) INTO dados FROM ew_auditoria_interna.elegiveis(p_empresa_id,p_chave) e;
 RETURN jsonb_build_object('empresa_id',p_empresa_id,'auditoria_id',p_auditoria_id,'chave',p_chave,'usuarios',dados);
END; $audit$;
CREATE FUNCTION ew_auditoria_interna.pendencias(p_empresa_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $audit$
DECLARE uid uuid:=auth.uid(); gestor boolean; hist jsonb; dados jsonb; hoje date:=(statement_timestamp() AT TIME ZONE 'America/Recife')::date;
BEGIN
 IF uid IS NULL THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501';END IF;
 hist:=ew_auditoria_interna.listar(p_empresa_id);
 gestor:=coalesce(public.ew_pode(p_empresa_id,'usuarios.gerenciar'),false);
 WITH ultimas AS (
 SELECT DISTINCT ON (a.auditoria_id,a.chave) a.* FROM ew_auditoria_interna.designacoes a WHERE a.empresa_id=p_empresa_id
 ORDER BY a.auditoria_id,a.chave,a.criado_em DESC,a.operacao_id DESC
 ), casos AS (
 SELECT (h->>'operacao_id')::uuid auditoria_id,x->>'chave' chave FROM jsonb_array_elements(hist->'historico') h CROSS JOIN LATERAL jsonb_array_elements(h->'verificacoes') x WHERE (x->>'divergencias')::bigint>0
 UNION
 SELECT a.auditoria_id,a.chave FROM ultimas a WHERE gestor OR a.responsavel_id=uid
 ), linhas AS (
 SELECT c.auditoria_id,c.chave,x->>'descricao' descricao,
 CASE WHEN x->>'grupo'<>'integracao' THEN x->>'grupo' WHEN c.chave='entrega_funcionario' THEN 'ferramentas' ELSE 'financeiro' END setor,
 h.consultado_em,(x->>'divergencias')::bigint divergencias,a.responsavel_id,a.prazo,
 coalesce(t.situacao,'SEM_TRATAMENTO') situacao,
 a.prazo<hoje atrasada,
 CASE WHEN a.responsavel_id IS NULL THEN NULL ELSE EXISTS(SELECT 1 FROM ew_auditoria_interna.elegiveis(p_empresa_id,c.chave) e WHERE e.id=a.responsavel_id) END responsavel_elegivel,
 CASE WHEN a.responsavel_id=uid THEN 'Você' ELSE (SELECT min(e.nome) FROM ew_auditoria_interna.elegiveis(p_empresa_id,c.chave) e WHERE e.id=a.responsavel_id) END responsavel_nome
 FROM casos c JOIN ew_auditoria_interna.historico h ON h.empresa_id=p_empresa_id AND h.operacao_id=c.auditoria_id
 CROSS JOIN LATERAL jsonb_array_elements(h.verificacoes) x
 LEFT JOIN ultimas a ON a.auditoria_id=c.auditoria_id AND a.chave=c.chave
 LEFT JOIN LATERAL (SELECT z.situacao FROM ew_auditoria_interna.tratamentos z WHERE z.empresa_id=p_empresa_id AND z.auditoria_id=c.auditoria_id AND z.chave=c.chave ORDER BY z.criado_em DESC,z.operacao_id DESC LIMIT 1) t ON true
 WHERE x->>'chave'=c.chave AND (x->>'divergencias')::bigint>0
 AND ew_auditoria_interna.flags_regra(c.chave) IS NOT NULL
 AND NOT EXISTS(SELECT 1 FROM unnest(ew_auditoria_interna.flags_regra(c.chave)) f WHERE NOT coalesce(public.ew_pode(p_empresa_id,f),false))
 ORDER BY (a.prazo<hoje) DESC NULLS LAST,a.prazo NULLS LAST,h.consultado_em DESC,c.auditoria_id,c.chave LIMIT 101
 )
 SELECT coalesce(jsonb_agg(to_jsonb(linhas)),'[]'::jsonb) INTO dados FROM linhas;
 RETURN jsonb_build_object('empresa_id',p_empresa_id,'hoje',hoje,'pendencias',CASE WHEN jsonb_array_length(dados)>100 THEN dados-100 ELSE dados END,'limitado',jsonb_array_length(dados)>100);
END; $audit$;
REVOKE ALL ON FUNCTION ew_auditoria_interna.designar(uuid,uuid,text,uuid,uuid,date),ew_auditoria_interna.opcoes_designacao(uuid,uuid,text),ew_auditoria_interna.pendencias(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION ew_auditoria_interna.designar(uuid,uuid,text,uuid,uuid,date),ew_auditoria_interna.opcoes_designacao(uuid,uuid,text),ew_auditoria_interna.pendencias(uuid) TO authenticated;
CREATE FUNCTION public.ew_auditoria_designar(p_empresa_id uuid,p_auditoria_id uuid,p_chave text,p_operacao_id uuid,p_responsavel_id uuid,p_prazo date) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path TO '' AS $audit$ SELECT ew_auditoria_interna.designar(p_empresa_id,p_auditoria_id,p_chave,p_operacao_id,p_responsavel_id,p_prazo); $audit$;
CREATE FUNCTION public.ew_auditoria_opcoes_designacao(p_empresa_id uuid,p_auditoria_id uuid,p_chave text) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $audit$ SELECT ew_auditoria_interna.opcoes_designacao(p_empresa_id,p_auditoria_id,p_chave); $audit$;
CREATE FUNCTION public.ew_auditoria_pendencias(p_empresa_id uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $audit$ SELECT ew_auditoria_interna.pendencias(p_empresa_id); $audit$;
REVOKE ALL ON FUNCTION public.ew_auditoria_designar(uuid,uuid,text,uuid,uuid,date),public.ew_auditoria_opcoes_designacao(uuid,uuid,text),public.ew_auditoria_pendencias(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ew_auditoria_designar(uuid,uuid,text,uuid,uuid,date),public.ew_auditoria_opcoes_designacao(uuid,uuid,text),public.ew_auditoria_pendencias(uuid) TO authenticated;
