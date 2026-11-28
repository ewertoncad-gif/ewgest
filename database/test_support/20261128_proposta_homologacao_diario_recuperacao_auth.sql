-- PROPOSTA DE HOMOLOGAÇÃO. Não executar no Supabase.
-- Depende do esquema privado e das transições do PR #195.
-- Escopo: usuários já cadastrados. Criação exige reserva anterior por login e prova de identidade.
CREATE TABLE ew_acesso_interna.recuperacoes_auth (
 empresa_id uuid NOT NULL REFERENCES public.empresas(id),
 operacao_id uuid NOT NULL,
 ator_id uuid NOT NULL,
 usuario_id uuid NOT NULL,
 acao text NOT NULL CHECK (acao IN ('desativar','reativar','excluir')),
 estado text NOT NULL CHECK (estado IN ('RESERVADO','BANCO_PENDENTE','AUTH_PENDENTE','AUTH_INCERTO','RECONCILIACAO_MANUAL','CONCLUIDO')),
 revisao integer NOT NULL DEFAULT 0 CHECK (revisao>=0),
 criado_em timestamptz NOT NULL DEFAULT now(),
 atualizado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY (empresa_id,operacao_id),
 CHECK (ator_id<>usuario_id)
);
CREATE UNIQUE INDEX recuperacao_auth_usuario_pendente ON ew_acesso_interna.recuperacoes_auth(usuario_id) WHERE estado<>'CONCLUIDO';
CREATE TABLE ew_acesso_interna.recuperacoes_auth_eventos (
 empresa_id uuid NOT NULL,
 operacao_id uuid NOT NULL,
 revisao integer NOT NULL CHECK (revisao>=0),
 ator_id uuid NOT NULL,
 evento text NOT NULL CHECK (evento IN ('RESERVAR','INICIAR','BANCO_APLICADO','AUTH_INICIADO','AUTH_OBSERVADO','REVISAR')),
 estado text NOT NULL CHECK (estado IN ('RESERVADO','BANCO_PENDENTE','AUTH_PENDENTE','AUTH_INCERTO','RECONCILIACAO_MANUAL','CONCLUIDO')),
 registrado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY (empresa_id,operacao_id,revisao),
 FOREIGN KEY (empresa_id,operacao_id) REFERENCES ew_acesso_interna.recuperacoes_auth(empresa_id,operacao_id)
);
ALTER TABLE ew_acesso_interna.recuperacoes_auth ENABLE ROW LEVEL SECURITY;
ALTER TABLE ew_acesso_interna.recuperacoes_auth_eventos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_acesso_interna.recuperacoes_auth,ew_acesso_interna.recuperacoes_auth_eventos FROM PUBLIC,anon,authenticated,service_role;
-- Revalida alvo antes de qualquer passo, inclusive passos anteriores à chamada Auth.
CREATE FUNCTION ew_acesso_interna.recuperacao_alvo_autorizado(p_empresa uuid,p_usuario uuid,p_acao text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $check$
 SELECT EXISTS(
  SELECT 1 FROM public.usuarios_login a
  JOIN public.usuarios_login t ON t.empresa_id=a.empresa_id
  LEFT JOIN public.usuarios_empresas m ON m.empresa_id=t.empresa_id AND m.usuario_id=t.usuario_id
  WHERE a.usuario_id=auth.uid() AND a.empresa_id=p_empresa AND t.usuario_id=p_usuario AND a.usuario_id<>t.usuario_id
   AND a.ativo AND a.excluido_em IS NULL AND a.nivel_acesso IN(1,2)
   AND public.ew_pode(p_empresa,'usuarios.gerenciar')
   AND ((a.nivel_acesso=1 AND a.perfil='administrador') OR (t.nivel_acesso>2 AND t.perfil<>'administrador' AND (m.usuario_id IS NULL OR (m.nivel_acesso>2 AND m.perfil<>'administrador'))))
   AND (p_acao<>'excluir' OR (t.nivel_acesso<>1 AND t.perfil<>'administrador' AND (m.usuario_id IS NULL OR (m.nivel_acesso<>1 AND m.perfil<>'administrador'))))
   AND (p_acao='excluir' OR t.excluido_em IS NULL)
   AND ((t.ativo AND t.excluido_em IS NULL AND m.usuario_id IS NOT NULL AND m.perfil=t.perfil AND m.nivel_acesso=t.nivel_acesso) OR (NOT t.ativo AND m.usuario_id IS NULL))
 );
$check$;
REVOKE ALL ON FUNCTION ew_acesso_interna.recuperacao_alvo_autorizado(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
-- Somente rotina interna, nenhuma execução concedida a papéis da API.
CREATE FUNCTION ew_acesso_interna.recuperacao_reservar(p_empresa uuid,p_operacao uuid,p_usuario uuid,p_acao text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE a uuid:=auth.uid(); old ew_acesso_interna.recuperacoes_auth%ROWTYPE;
BEGIN
 IF a IS NULL OR p_empresa IS NULL OR p_operacao IS NULL OR p_usuario IS NULL OR a=p_usuario OR p_acao IS NULL OR p_acao NOT IN ('desativar','reativar','excluir') THEN RAISE EXCEPTION 'Parâmetros inválidos';END IF;
 IF NOT public.ew_pode(p_empresa,'usuarios.gerenciar') OR NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE empresa_id=p_empresa AND usuario_id=a AND nivel_acesso IN(1,2)) THEN RAISE EXCEPTION 'Administração não autorizada';END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_empresa::text||':'||p_operacao::text,917));
 SELECT * INTO old FROM ew_acesso_interna.recuperacoes_auth WHERE empresa_id=p_empresa AND operacao_id=p_operacao;
 IF FOUND THEN
  IF old.ator_id<>a OR old.usuario_id<>p_usuario OR old.acao<>p_acao THEN RAISE EXCEPTION 'Identificador conflitante';END IF;
  RETURN old.estado;
 END IF;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE empresa_id=p_empresa AND usuario_id=p_usuario AND excluido_em IS NULL) THEN RAISE EXCEPTION 'Alvo não disponível';END IF;
 IF NOT ew_acesso_interna.recuperacao_alvo_autorizado(p_empresa,p_usuario,p_acao) THEN RAISE EXCEPTION 'Alvo não autorizado ou divergente';END IF;
 -- A reserva sozinha não autoriza efeito Auth.
 INSERT INTO ew_acesso_interna.recuperacoes_auth(empresa_id,operacao_id,ator_id,usuario_id,acao,estado) VALUES(p_empresa,p_operacao,a,p_usuario,p_acao,'RESERVADO');
 INSERT INTO ew_acesso_interna.recuperacoes_auth_eventos(empresa_id,operacao_id,revisao,ator_id,evento,estado) VALUES(p_empresa,p_operacao,0,a,'RESERVAR','RESERVADO');
 RETURN 'RESERVADO';
END;$fn$;
CREATE FUNCTION ew_acesso_interna.recuperacao_avancar(p_empresa uuid,p_operacao uuid,p_revisao integer,p_evento text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE a uuid:=auth.uid(); s ew_acesso_interna.recuperacoes_auth%ROWTYPE; proximo text; bloquear boolean; r text;
BEGIN
 IF a IS NULL OR p_empresa IS NULL OR p_operacao IS NULL OR p_revisao IS NULL OR p_evento IS NULL THEN RAISE EXCEPTION 'Parâmetros inválidos';END IF;
 SELECT * INTO s FROM ew_acesso_interna.recuperacoes_auth WHERE empresa_id=p_empresa AND operacao_id=p_operacao FOR UPDATE;
 IF NOT FOUND OR s.ator_id<>a OR NOT public.ew_pode(p_empresa,'usuarios.gerenciar') OR NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE empresa_id=p_empresa AND usuario_id=a AND nivel_acesso IN(1,2)) THEN RAISE EXCEPTION 'Operação não autorizada';END IF;
 IF s.revisao<>p_revisao THEN RAISE EXCEPTION 'Revisão divergente';END IF;
 IF NOT ew_acesso_interna.recuperacao_alvo_autorizado(p_empresa,s.usuario_id,s.acao) THEN RAISE EXCEPTION 'Alvo não autorizado ou divergente';END IF;
 bloquear:=s.acao IN('desativar','excluir');
 IF s.estado='RESERVADO' AND p_evento='INICIAR' THEN
  proximo:=CASE WHEN bloquear THEN 'BANCO_PENDENTE' ELSE 'AUTH_PENDENTE' END;
 ELSIF s.estado='BANCO_PENDENTE' AND p_evento='BANCO_APLICADO' THEN
  -- Efeito local e diário na mesma transação. Sem aceitar confirmação do navegador.
  IF NOT bloquear AND NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=s.usuario_id AND u.deleted_at IS NULL AND (u.banned_until IS NULL OR u.banned_until<=now())) THEN RAISE EXCEPTION 'Estado Auth não confirmado';END IF;
  r:=ew_acesso_interna.transicao_usuario_registrada(p_empresa,p_operacao,s.usuario_id,s.acao);
  IF r NOT IN ('APLICADO','JA_APLICADO','REPETICAO_REGISTRADA') THEN RAISE EXCEPTION 'Resultado local desconhecido';END IF;
  proximo:=CASE WHEN bloquear THEN 'AUTH_PENDENTE' ELSE 'CONCLUIDO' END;
 ELSIF s.estado='AUTH_PENDENTE' AND p_evento='AUTH_INICIADO' THEN
  proximo:='AUTH_INCERTO';
 ELSIF s.estado='AUTH_INCERTO' AND p_evento='REVISAR' THEN
  proximo:='RECONCILIACAO_MANUAL';
 ELSIF s.estado IN ('AUTH_INCERTO','RECONCILIACAO_MANUAL') AND p_evento='AUTH_OBSERVADO' THEN
  -- Observação do catálogo, não prova causal de uma chamada externa.
  IF NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=s.usuario_id AND u.deleted_at IS NULL AND (CASE WHEN bloquear THEN u.banned_until>now() ELSE u.banned_until IS NULL OR u.banned_until<=now() END)) THEN RAISE EXCEPTION 'Estado Auth não confirmado';END IF;
  proximo:=CASE WHEN bloquear THEN 'CONCLUIDO' ELSE 'BANCO_PENDENTE' END;
 ELSE RAISE EXCEPTION 'Transição inválida';
 END IF;
 UPDATE ew_acesso_interna.recuperacoes_auth SET estado=proximo,revisao=s.revisao+1,atualizado_em=now() WHERE empresa_id=p_empresa AND operacao_id=p_operacao AND revisao=p_revisao;
 IF NOT FOUND THEN RAISE EXCEPTION 'Revisão divergente';END IF;
 INSERT INTO ew_acesso_interna.recuperacoes_auth_eventos(empresa_id,operacao_id,revisao,ator_id,evento,estado) VALUES(p_empresa,p_operacao,s.revisao+1,a,p_evento,proximo);
 RETURN proximo;
END;$fn$;
REVOKE ALL ON FUNCTION ew_acesso_interna.recuperacao_reservar(uuid,uuid,uuid,text),ew_acesso_interna.recuperacao_avancar(uuid,uuid,integer,text) FROM PUBLIC,anon,authenticated,service_role;
