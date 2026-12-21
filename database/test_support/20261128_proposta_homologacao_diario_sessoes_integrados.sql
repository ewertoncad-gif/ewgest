-- Proposta de integração privada para ensaio. Dependências: PRs #195 e #196 e coordenação de sessões.
-- Nenhum efeito externo, nenhuma nova API, nenhum grant.
CREATE FUNCTION ew_acesso_interna.recuperacao_travar_contexto(p_empresa uuid,p_usuario uuid)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE a uuid:=auth.uid(); x uuid; v jsonb;
BEGIN
 IF a IS NULL OR p_empresa IS NULL OR p_usuario IS NULL OR a=p_usuario THEN RAISE EXCEPTION 'Contexto inválido';END IF;
 FOR x IN SELECT DISTINCT id FROM unnest(ARRAY[a,p_usuario]) id ORDER BY id LOOP
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(x::text,776661));
 END LOOP;
 -- Revalidar sessão real no catálogo, além da sessão única e flag já existentes.
 v:=ew_acesso_interna.controlar_sessao_coordenada('validar');
 IF (v->>'autorizado')::boolean IS DISTINCT FROM true OR NOT public.ew_pode(p_empresa,'usuarios.gerenciar') THEN RAISE EXCEPTION 'Administração não autorizada';END IF;
END;$fn$;
CREATE FUNCTION ew_acesso_interna.recuperacao_reservar_coordenada(p_empresa uuid,p_operacao uuid,p_usuario uuid,p_acao text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
BEGIN
 PERFORM ew_acesso_interna.recuperacao_travar_contexto(p_empresa,p_usuario);
 RETURN ew_acesso_interna.recuperacao_reservar(p_empresa,p_operacao,p_usuario,p_acao);
END;$fn$;
CREATE FUNCTION ew_acesso_interna.recuperacao_avancar_coordenada(p_empresa uuid,p_operacao uuid,p_revisao integer,p_evento text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $fn$
DECLARE alvo uuid;
BEGIN
 -- Ler a identidade imutável da operação sem adquirir o lock de linha antes dos locks de usuário.
 SELECT usuario_id INTO alvo FROM ew_acesso_interna.recuperacoes_auth WHERE empresa_id=p_empresa AND operacao_id=p_operacao AND ator_id=auth.uid();
 IF NOT FOUND THEN RAISE EXCEPTION 'Operação não autorizada';END IF;
 PERFORM ew_acesso_interna.recuperacao_travar_contexto(p_empresa,alvo);
 -- O diário revalida escopo, revisão, alvo e flag; a etapa local e histórico continuam atômicos.
 RETURN ew_acesso_interna.recuperacao_avancar(p_empresa,p_operacao,p_revisao,p_evento);
END;$fn$;
REVOKE ALL ON FUNCTION ew_acesso_interna.recuperacao_travar_contexto(uuid,uuid),ew_acesso_interna.recuperacao_reservar_coordenada(uuid,uuid,uuid,text),ew_acesso_interna.recuperacao_avancar_coordenada(uuid,uuid,integer,text) FROM PUBLIC,anon,authenticated,service_role;
