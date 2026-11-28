-- Proposta de ensaio, NÃO aplicar no Supabase. Depende da estrutura do PR #195.
-- Função privada: nenhum novo acesso concedido a papéis da API.
CREATE SCHEMA ew_acesso_interna;
REVOKE ALL ON SCHEMA ew_acesso_interna FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION ew_acesso_interna.editar_usuario_atomico(p_empresa uuid,p_usuario uuid,p_login text,p_nome text,p_nivel integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $editar$
DECLARE v_actor uuid:=auth.uid(); a public.usuarios_login%ROWTYPE; t public.usuarios_login%ROWTYPE; m public.usuarios_empresas%ROWTYPE; am public.usuarios_empresas%ROWTYPE; v_perfil text; v_adm boolean;
BEGIN
 IF v_actor IS NULL OR p_empresa IS NULL OR p_usuario IS NULL OR p_nivel IS NULL OR p_nivel NOT BETWEEN 1 AND 8 THEN RAISE EXCEPTION 'Parâmetros inválidos';END IF;
 -- Ordem determinística para as duas contas e os vínculos.
 PERFORM 1 FROM public.usuarios_login WHERE empresa_id=p_empresa AND usuario_id IN (v_actor,p_usuario) ORDER BY usuario_id FOR UPDATE;
 PERFORM 1 FROM public.usuarios_empresas WHERE empresa_id=p_empresa AND usuario_id IN (v_actor,p_usuario) ORDER BY usuario_id FOR UPDATE;
 SELECT * INTO a FROM public.usuarios_login WHERE empresa_id=p_empresa AND usuario_id=v_actor;
 SELECT * INTO am FROM public.usuarios_empresas WHERE empresa_id=p_empresa AND usuario_id=v_actor;
 IF a.usuario_id IS NULL OR am.usuario_id IS NULL OR NOT a.ativo OR a.excluido_em IS NOT NULL OR a.nivel_acesso NOT IN(1,2)
 OR a.nivel_acesso IS DISTINCT FROM am.nivel_acesso OR a.perfil IS DISTINCT FROM am.perfil OR NOT public.ew_pode(p_empresa,'usuarios.gerenciar') THEN RAISE EXCEPTION 'Administração de usuários não autorizada';END IF;
 v_adm:=a.nivel_acesso=1 AND a.perfil='administrador';
 SELECT * INTO t FROM public.usuarios_login WHERE empresa_id=p_empresa AND usuario_id=p_usuario;
 IF t.usuario_id IS NULL OR t.excluido_em IS NOT NULL THEN RAISE EXCEPTION 'Usuário não disponível nesta empresa';END IF;
 SELECT * INTO m FROM public.usuarios_empresas WHERE empresa_id=p_empresa AND usuario_id=p_usuario;
 IF (t.ativo AND (m.usuario_id IS NULL OR m.perfil IS DISTINCT FROM t.perfil OR m.nivel_acesso IS DISTINCT FROM t.nivel_acesso)) OR (NOT t.ativo AND m.usuario_id IS NOT NULL) THEN RAISE EXCEPTION 'Cadastro divergente: reconciliação necessária';END IF;
 IF NOT v_adm AND (t.perfil='administrador' OR t.nivel_acesso<=2 OR p_nivel<=2) THEN RAISE EXCEPTION 'Nível protegido';END IF;
 IF p_usuario=v_actor AND p_nivel<>a.nivel_acesso THEN RAISE EXCEPTION 'Alteração do próprio nível não permitida';END IF;
 v_perfil:=CASE p_nivel WHEN 1 THEN 'administrador' WHEN 2 THEN 'gerenciador' WHEN 3 THEN 'tecnico' WHEN 4 THEN 'almoxarife' ELSE 'consulta' END;
 UPDATE public.usuarios_login SET login=p_login,nome=p_nome,perfil=v_perfil,nivel_acesso=p_nivel,atualizado_em=now() WHERE usuario_id=p_usuario AND empresa_id=p_empresa;
 IF NOT FOUND THEN RAISE EXCEPTION 'Cadastro não atualizado';END IF;
 IF t.ativo THEN
  UPDATE public.usuarios_empresas SET perfil=v_perfil,nivel_acesso=p_nivel WHERE usuario_id=p_usuario AND empresa_id=p_empresa;
  IF NOT FOUND THEN RAISE EXCEPTION 'Vínculo não atualizado';END IF;
 END IF;
END;$editar$;
REVOKE ALL ON FUNCTION ew_acesso_interna.editar_usuario_atomico(uuid,uuid,text,text,integer) FROM PUBLIC,anon,authenticated,service_role;
