-- PROPOSTA PRIVADA, somente ensaio descartável. Depende das propostas de cadastro e edição.
-- Não cria identidade Auth, não altera senha, não desbloqueia Auth, não concede acesso API.
CREATE FUNCTION ew_acesso_interna.transicao_usuario_atomica(p_empresa uuid,p_usuario uuid,p_acao text,p_login text DEFAULT NULL,p_nome text DEFAULT NULL,p_nivel integer DEFAULT NULL)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $transicao$
DECLARE v_actor uuid:=auth.uid(); a public.usuarios_login%ROWTYPE; am public.usuarios_empresas%ROWTYPE; t public.usuarios_login%ROWTYPE; m public.usuarios_empresas%ROWTYPE; v_adm boolean; v_perfil text;
BEGIN
 IF v_actor IS NULL OR p_empresa IS NULL OR p_usuario IS NULL OR p_acao IS NULL OR p_acao NOT IN ('criar','desativar','reativar','excluir') THEN RAISE EXCEPTION 'Parâmetros inválidos';END IF;
 IF v_actor=p_usuario THEN RAISE EXCEPTION 'Transição da própria conta não permitida';END IF;
 PERFORM 1 FROM public.usuarios_login WHERE empresa_id=p_empresa AND usuario_id IN (v_actor,p_usuario) ORDER BY usuario_id FOR UPDATE;
 PERFORM 1 FROM public.usuarios_empresas WHERE empresa_id=p_empresa AND usuario_id IN (v_actor,p_usuario) ORDER BY usuario_id FOR UPDATE;
 SELECT * INTO a FROM public.usuarios_login WHERE empresa_id=p_empresa AND usuario_id=v_actor;
 SELECT * INTO am FROM public.usuarios_empresas WHERE empresa_id=p_empresa AND usuario_id=v_actor;
 IF a.usuario_id IS NULL OR am.usuario_id IS NULL OR NOT a.ativo OR a.excluido_em IS NOT NULL OR a.nivel_acesso NOT IN(1,2) OR a.perfil IS DISTINCT FROM am.perfil OR a.nivel_acesso IS DISTINCT FROM am.nivel_acesso OR NOT public.ew_pode(p_empresa,'usuarios.gerenciar') THEN RAISE EXCEPTION 'Administração de usuários não autorizada';END IF;
 v_adm:=a.perfil='administrador' AND a.nivel_acesso=1;
 SELECT * INTO t FROM public.usuarios_login WHERE empresa_id=p_empresa AND usuario_id=p_usuario;
 SELECT * INTO m FROM public.usuarios_empresas WHERE empresa_id=p_empresa AND usuario_id=p_usuario;
 IF p_acao='criar' THEN
  IF p_nivel IS NULL OR p_nivel NOT BETWEEN 1 AND 8 OR p_login IS NULL OR p_nome IS NULL THEN RAISE EXCEPTION 'Cadastro incompleto';END IF;
  IF NOT v_adm AND p_nivel<=2 THEN RAISE EXCEPTION 'Nível protegido';END IF;
  -- Identidade já provisionada pelo fluxo Auth autorizado; a função privada não provisiona nem adota identidades externas.
  v_perfil:=CASE p_nivel WHEN 1 THEN 'administrador' WHEN 2 THEN 'gerenciador' WHEN 3 THEN 'tecnico' WHEN 4 THEN 'almoxarife' ELSE 'consulta' END;
  IF t.usuario_id IS NOT NULL THEN
   IF t.ativo AND t.excluido_em IS NULL AND t.login=p_login AND t.nome=p_nome AND t.nivel_acesso=p_nivel AND t.perfil=v_perfil AND m.usuario_id IS NOT NULL AND m.perfil=v_perfil AND m.nivel_acesso=p_nivel THEN RETURN 'JA_APLICADO';END IF;
   RAISE EXCEPTION 'Cadastro já existente ou divergente';
  END IF;
  IF EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=p_usuario) OR EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=p_usuario) THEN RAISE EXCEPTION 'Identidade já vinculada';END IF;
  INSERT INTO public.usuarios_login(usuario_id,empresa_id,login,nome,perfil,nivel_acesso,ativo) VALUES(p_usuario,p_empresa,p_login,p_nome,v_perfil,p_nivel,true);
  INSERT INTO public.usuarios_empresas(empresa_id,usuario_id,perfil,nivel_acesso) VALUES(p_empresa,p_usuario,v_perfil,p_nivel);
  RETURN 'APLICADO';
 END IF;
 IF t.usuario_id IS NULL THEN RAISE EXCEPTION 'Usuário não disponível nesta empresa';END IF;
 IF NOT v_adm AND (t.perfil='administrador' OR t.nivel_acesso<=2 OR m.perfil='administrador' OR m.nivel_acesso<=2) THEN RAISE EXCEPTION 'Nível protegido';END IF;
 IF p_acao='excluir' AND (t.perfil='administrador' OR t.nivel_acesso=1 OR m.perfil='administrador' OR m.nivel_acesso=1) THEN RAISE EXCEPTION 'Conta ADM protegida';END IF;
 IF t.excluido_em IS NOT NULL THEN
  IF p_acao='excluir' AND NOT t.ativo AND m.usuario_id IS NULL THEN RETURN 'JA_APLICADO';END IF;
  RAISE EXCEPTION 'Cadastro excluído ou divergente';
 END IF;
 IF (t.ativo AND (m.usuario_id IS NULL OR m.perfil IS DISTINCT FROM t.perfil OR m.nivel_acesso IS DISTINCT FROM t.nivel_acesso)) OR (NOT t.ativo AND m.usuario_id IS NOT NULL) THEN RAISE EXCEPTION 'Cadastro divergente: reconciliação necessária';END IF;
 IF p_acao='reativar' THEN
  IF t.ativo THEN RETURN 'JA_APLICADO';END IF;
  -- Não reutilizar a sessão anterior; a nova sessão deverá ser estabelecida após Auth.
  DELETE FROM public.ew_sessoes_unicas WHERE usuario_id=p_usuario;
  INSERT INTO public.usuarios_empresas(empresa_id,usuario_id,perfil,nivel_acesso) VALUES(p_empresa,p_usuario,t.perfil,t.nivel_acesso);
  UPDATE public.usuarios_login SET ativo=true,atualizado_em=now() WHERE empresa_id=p_empresa AND usuario_id=p_usuario;
 ELSE
  IF p_acao='desativar' AND NOT t.ativo AND NOT EXISTS(SELECT 1 FROM public.ew_sessoes_unicas WHERE usuario_id=p_usuario) THEN RETURN 'JA_APLICADO';END IF;
  DELETE FROM public.ew_sessoes_unicas WHERE usuario_id=p_usuario;
  DELETE FROM public.usuarios_empresas WHERE empresa_id=p_empresa AND usuario_id=p_usuario;
  IF p_acao='excluir' THEN
   UPDATE public.usuarios_login SET ativo=false,excluido_em=now(),excluido_por=v_actor,atualizado_em=now() WHERE empresa_id=p_empresa AND usuario_id=p_usuario;
  ELSE
   UPDATE public.usuarios_login SET ativo=false,atualizado_em=now() WHERE empresa_id=p_empresa AND usuario_id=p_usuario;
  END IF;
 END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'Cadastro não atualizado';END IF;
 RETURN 'APLICADO';
END;$transicao$;
REVOKE ALL ON FUNCTION ew_acesso_interna.transicao_usuario_atomica(uuid,uuid,text,text,text,integer) FROM PUBLIC,anon,authenticated,service_role;
