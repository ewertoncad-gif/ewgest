-- PROPOSTA para fixture. Registro privado de operações do banco, não do Auth.
CREATE TABLE ew_acesso_interna.operacoes_usuario(
 empresa_id uuid NOT NULL REFERENCES public.empresas(id),
 operacao_id uuid NOT NULL,
 ator_id uuid NOT NULL,
 usuario_id uuid NOT NULL,
 acao text NOT NULL CHECK (acao IN ('desativar','reativar','excluir')),
 resultado text NOT NULL CHECK (resultado IN ('APLICADO','JA_APLICADO')),
 registrado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,operacao_id)
);
ALTER TABLE ew_acesso_interna.operacoes_usuario ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_acesso_interna.operacoes_usuario FROM PUBLIC,anon,authenticated,service_role;
-- Somente chamada interna privilegiada revisada; não expor como RPC.
CREATE FUNCTION ew_acesso_interna.transicao_usuario_registrada(p_empresa uuid,p_operacao uuid,p_usuario uuid,p_acao text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $op$
DECLARE v_actor uuid:=auth.uid(); v_result text; v_old ew_acesso_interna.operacoes_usuario%ROWTYPE;
BEGIN
 IF v_actor IS NULL OR p_empresa IS NULL OR p_operacao IS NULL OR p_usuario IS NULL OR p_acao IS NULL OR p_acao NOT IN ('desativar','reativar','excluir') THEN RAISE EXCEPTION 'Parâmetros inválidos';END IF;
 -- Serializa a chave no mesmo escopo, inclusive quando ainda não existe linha.
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_empresa::text||':'||p_operacao::text,0));
 IF NOT public.ew_pode(p_empresa,'usuarios.gerenciar') OR NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE empresa_id=p_empresa AND usuario_id=v_actor AND nivel_acesso IN (1,2)) THEN RAISE EXCEPTION 'Administração de usuários não autorizada';END IF;
 SELECT * INTO v_old FROM ew_acesso_interna.operacoes_usuario WHERE empresa_id=p_empresa AND operacao_id=p_operacao;
 IF FOUND THEN
  IF v_old.ator_id IS DISTINCT FROM v_actor OR v_old.usuario_id IS DISTINCT FROM p_usuario OR v_old.acao IS DISTINCT FROM p_acao THEN RAISE EXCEPTION 'Identificador de operação conflitante';END IF;
  RETURN 'REPETICAO_REGISTRADA';
 END IF;
 v_result:=ew_acesso_interna.transicao_usuario_atomica(p_empresa,p_usuario,p_acao);
 INSERT INTO ew_acesso_interna.operacoes_usuario(empresa_id,operacao_id,ator_id,usuario_id,acao,resultado) VALUES(p_empresa,p_operacao,v_actor,p_usuario,p_acao,v_result);
 RETURN v_result;
END;$op$;
REVOKE ALL ON FUNCTION ew_acesso_interna.transicao_usuario_registrada(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
