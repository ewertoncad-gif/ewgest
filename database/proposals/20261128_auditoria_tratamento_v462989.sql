-- Acompanhamento consultivo de ocorrências de auditoria; nenhuma correção operacional automática.
CREATE TABLE ew_auditoria_interna.tratamentos (
 empresa_id uuid NOT NULL, auditoria_id uuid NOT NULL, chave text NOT NULL,
 operacao_id uuid NOT NULL, setor text NOT NULL, situacao text NOT NULL,
 observacao text NOT NULL, usuario_id uuid NOT NULL, criado_em timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(empresa_id,operacao_id),
 FOREIGN KEY(empresa_id,auditoria_id) REFERENCES ew_auditoria_interna.historico(empresa_id,operacao_id),
 CHECK (situacao IN ('EM_ANALISE','ENCAMINHADA','CORRECAO_INFORMADA')),
 CHECK (char_length(observacao) BETWEEN 3 AND 1000)
);
ALTER TABLE ew_auditoria_interna.tratamentos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ew_auditoria_interna.tratamentos FROM PUBLIC,anon,authenticated;
CREATE INDEX ew_audit_tratamentos_regra_data_idx ON ew_auditoria_interna.tratamentos(empresa_id,auditoria_id,chave,criado_em DESC,operacao_id);
CREATE FUNCTION ew_auditoria_interna.regra_tratamento(p_empresa_id uuid,p_auditoria_id uuid,p_chave text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $audit$
DECLARE r jsonb; x jsonb; setor text;
BEGIN
 -- listar valida sessão, empresa, autoria/gestão e flags setoriais atuais.
 r:=ew_auditoria_interna.listar(p_empresa_id);
 SELECT v INTO x FROM jsonb_array_elements(r->'historico') h CROSS JOIN LATERAL jsonb_array_elements(h->'verificacoes') v
 WHERE h->>'operacao_id'=p_auditoria_id::text AND v->>'chave'=p_chave AND (v->>'divergencias')::bigint>0;
 IF NOT FOUND THEN RAISE EXCEPTION 'Auditoria ou regra indisponível' USING ERRCODE='42501'; END IF;
 setor:=CASE WHEN x->>'grupo'<>'integracao' THEN x->>'grupo'
 WHEN p_chave='entrega_funcionario' THEN 'ferramentas'
 WHEN p_chave='manutencao_titulo' THEN 'financeiro'
 WHEN p_chave IN ('consumo_estoque','transferencia_custo','rateio_liberacao','reconhecimento_movimento') THEN 'financeiro'
 ELSE 'integracao' END;
 RETURN jsonb_build_object('setor',setor,'chave',p_chave,'descricao',x->>'descricao');
END; $audit$;
REVOKE ALL ON FUNCTION ew_auditoria_interna.regra_tratamento(uuid,uuid,text) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION ew_auditoria_interna.listar_tratamentos(p_empresa_id uuid,p_auditoria_id uuid,p_chave text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $audit$
DECLARE r jsonb; dados jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 r:=ew_auditoria_interna.regra_tratamento(p_empresa_id,p_auditoria_id,p_chave);
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.criado_em DESC,t.operacao_id),'[]'::jsonb) INTO dados
 FROM (SELECT operacao_id,setor,situacao,observacao,usuario_id,criado_em FROM ew_auditoria_interna.tratamentos
 WHERE empresa_id=p_empresa_id AND auditoria_id=p_auditoria_id AND chave=p_chave ORDER BY criado_em DESC,operacao_id LIMIT 50) t;
 RETURN r||jsonb_build_object('empresa_id',p_empresa_id,'auditoria_id',p_auditoria_id,'eventos',dados,'pode_registrar',coalesce(public.ew_pode(p_empresa_id,'usuarios.gerenciar'),false));
END; $audit$;
CREATE FUNCTION ew_auditoria_interna.registrar_tratamento(p_empresa_id uuid,p_auditoria_id uuid,p_chave text,p_operacao_id uuid,p_situacao text,p_observacao text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $audit$
DECLARE uid uuid:=auth.uid(); r jsonb; t ew_auditoria_interna.tratamentos%ROWTYPE; nota text:=btrim(p_observacao);
BEGIN
 IF uid IS NULL OR p_operacao_id IS NULL THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 r:=ew_auditoria_interna.regra_tratamento(p_empresa_id,p_auditoria_id,p_chave);
 IF NOT coalesce(public.ew_pode(p_empresa_id,'usuarios.gerenciar'),false) THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 IF p_situacao IS NULL OR p_situacao NOT IN ('EM_ANALISE','ENCAMINHADA','CORRECAO_INFORMADA') OR nota IS NULL OR char_length(nota) NOT BETWEEN 3 AND 1000 THEN RAISE EXCEPTION 'Situação ou observação inválida' USING ERRCODE='22023'; END IF;
 INSERT INTO ew_auditoria_interna.tratamentos(empresa_id,auditoria_id,chave,operacao_id,setor,situacao,observacao,usuario_id)
 VALUES(p_empresa_id,p_auditoria_id,p_chave,p_operacao_id,r->>'setor',p_situacao,nota,uid) ON CONFLICT(empresa_id,operacao_id) DO NOTHING;
 SELECT * INTO t FROM ew_auditoria_interna.tratamentos WHERE empresa_id=p_empresa_id AND operacao_id=p_operacao_id;
 IF NOT FOUND OR t.usuario_id<>uid OR t.auditoria_id<>p_auditoria_id OR t.chave<>p_chave OR t.situacao<>p_situacao OR t.observacao<>nota THEN RAISE EXCEPTION 'Operação indisponível' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('empresa_id',p_empresa_id,'auditoria_id',p_auditoria_id,'chave',p_chave,'operacao_id',p_operacao_id,'criado_em',t.criado_em);
END; $audit$;
REVOKE ALL ON FUNCTION ew_auditoria_interna.listar_tratamentos(uuid,uuid,text),ew_auditoria_interna.registrar_tratamento(uuid,uuid,text,uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION ew_auditoria_interna.listar_tratamentos(uuid,uuid,text),ew_auditoria_interna.registrar_tratamento(uuid,uuid,text,uuid,text,text) TO authenticated;
CREATE FUNCTION public.ew_auditoria_tratamentos(p_empresa_id uuid,p_auditoria_id uuid,p_chave text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO '' AS $audit$ SELECT ew_auditoria_interna.listar_tratamentos(p_empresa_id,p_auditoria_id,p_chave); $audit$;
CREATE FUNCTION public.ew_auditoria_tratar(p_empresa_id uuid,p_auditoria_id uuid,p_chave text,p_operacao_id uuid,p_situacao text,p_observacao text)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path TO '' AS $audit$ SELECT ew_auditoria_interna.registrar_tratamento(p_empresa_id,p_auditoria_id,p_chave,p_operacao_id,p_situacao,p_observacao); $audit$;
REVOKE ALL ON FUNCTION public.ew_auditoria_tratamentos(uuid,uuid,text),public.ew_auditoria_tratar(uuid,uuid,text,uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ew_auditoria_tratamentos(uuid,uuid,text),public.ew_auditoria_tratar(uuid,uuid,text,uuid,text,text) TO authenticated;
