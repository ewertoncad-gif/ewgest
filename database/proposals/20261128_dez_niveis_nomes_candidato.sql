-- Candidate only. Do not apply directly in production.
BEGIN;
ALTER TABLE public.ew_niveis_acesso DROP CONSTRAINT ew_niveis_acesso_nivel_check, ADD CONSTRAINT ew_niveis_acesso_nivel_check CHECK(nivel BETWEEN 1 AND 10);
ALTER TABLE public.usuarios_login DROP CONSTRAINT usuarios_login_nivel_acesso_check, ADD CONSTRAINT usuarios_login_nivel_acesso_check CHECK(nivel_acesso BETWEEN 1 AND 10);
ALTER TABLE public.usuarios_empresas DROP CONSTRAINT usuarios_empresas_nivel_acesso_check, ADD CONSTRAINT usuarios_empresas_nivel_acesso_check CHECK(nivel_acesso BETWEEN 1 AND 10);
INSERT INTO public.ew_niveis_acesso(empresa_id,nivel,nome)
 SELECT e.empresa_id,v.nivel,v.nome FROM (SELECT DISTINCT empresa_id FROM public.ew_niveis_acesso) e
 CROSS JOIN (VALUES (9::smallint,'Reserva 09'),(10::smallint,'Reserva 10')) v(nivel,nome)
 ON CONFLICT (empresa_id,nivel) DO NOTHING;
INSERT INTO public.ew_niveis_permissoes(empresa_id,nivel,chave,permitido)
 SELECT n.empresa_id,n.nivel,c.chave,false FROM public.ew_niveis_acesso n CROSS JOIN public.ew_permissoes_catalogo c WHERE n.nivel IN (9,10)
 ON CONFLICT (empresa_id,nivel,chave) DO NOTHING;
CREATE TABLE public.ew_niveis_nomes_auditoria(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,nivel smallint NOT NULL CHECK(nivel BETWEEN 1 AND 10),usuario_id uuid NOT NULL,antes text NOT NULL,depois text NOT NULL,criado_em timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.ew_niveis_nomes_auditoria ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ew_niveis_nomes_auditoria FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_salvar_nivel(p_empresa_id uuid, p_nivel smallint, p_flags text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
 DECLARE v_old jsonb;v_new jsonb;v_unknown integer;
 BEGIN
 IF NOT coalesce(public.ew_pode(p_empresa_id,'niveis.gerenciar'),false) THEN RAISE EXCEPTION 'PERMISSAO_NEGADA: niveis.gerenciar' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_login ul
 WHERE ul.usuario_id=(SELECT auth.uid()) AND ul.empresa_id=p_empresa_id
 AND ul.nivel_acesso=1 AND ul.ativo AND ul.excluido_em IS NULL)
 THEN RAISE EXCEPTION 'Somente nível 01 pode editar níveis.';END IF;
 IF p_nivel IS NULL OR p_nivel NOT BETWEEN 2 AND 10 THEN
  RAISE EXCEPTION 'Nível 01 é protegido para evitar perda do acesso administrativo.';
 END IF;
 IF p_flags IS NULL THEN RAISE EXCEPTION 'Selecione as flags (ou lista vazia).';END IF;
 SELECT count(*) INTO v_unknown FROM unnest(p_flags) k
 WHERE NOT EXISTS(SELECT 1 FROM public.ew_permissoes_catalogo c WHERE c.chave=k);
 IF v_unknown>0 THEN RAISE EXCEPTION 'Existem flags de acesso desconhecidas.';END IF;
 PERFORM 1 FROM public.ew_niveis_acesso
 WHERE empresa_id=p_empresa_id AND nivel=p_nivel FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Nível inexistente.';END IF;
 SELECT coalesce(jsonb_object_agg(chave,permitido),'{}'::jsonb)
 INTO v_old FROM public.ew_niveis_permissoes WHERE empresa_id=p_empresa_id AND nivel=p_nivel;
 INSERT INTO public.ew_niveis_permissoes(empresa_id,nivel,chave,permitido)
 SELECT p_empresa_id,p_nivel,c.chave,c.chave=ANY(p_flags) FROM public.ew_permissoes_catalogo c
 ON CONFLICT (empresa_id,nivel,chave) DO UPDATE SET permitido=excluded.permitido;
 SELECT coalesce(jsonb_object_agg(chave,permitido),'{}'::jsonb)
 INTO v_new FROM public.ew_niveis_permissoes WHERE empresa_id=p_empresa_id AND nivel=p_nivel;
 INSERT INTO public.ew_niveis_auditoria(empresa_id,nivel,usuario_id,antes,depois)
 VALUES(p_empresa_id,p_nivel,(SELECT auth.uid()),v_old,v_new);
 RETURN jsonb_build_object('nivel',p_nivel,'flags',v_new);
 END;
$function$
;
CREATE OR REPLACE FUNCTION public.ew_listar_niveis(p_empresa_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 DECLARE v_levels jsonb;v_catalog jsonb;
 BEGIN
 IF NOT coalesce(public.ew_pode(p_empresa_id,'niveis.gerenciar'),false) THEN RAISE EXCEPTION 'PERMISSAO_NEGADA: niveis.gerenciar' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.usuarios_login
 WHERE usuario_id=(select auth.uid()) AND empresa_id=p_empresa_id AND nivel_acesso=1)
 THEN RAISE EXCEPTION 'Somente nível 01 configura a matriz de acesso.';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('nivel',n.nivel,'nome',n.nome,
   'flags',(SELECT coalesce(jsonb_object_agg(p.chave,p.permitido),'{}'::jsonb)
    FROM public.ew_niveis_permissoes p WHERE p.empresa_id=n.empresa_id AND p.nivel=n.nivel))
 ORDER BY n.nivel),'[]'::jsonb) INTO v_levels
 FROM public.ew_niveis_acesso n WHERE n.empresa_id=p_empresa_id;
 SELECT coalesce(jsonb_agg(jsonb_build_object('chave',chave,'grupo',grupo,
   'descricao',descricao,'ordem',ordem) ORDER BY ordem),'[]'::jsonb) INTO v_catalog
 FROM public.ew_permissoes_catalogo;
 RETURN jsonb_build_object('niveis',v_levels,'catalogo',v_catalog,'versao_niveis',2);
 END;
$function$
;
CREATE FUNCTION public.ew_niveis_rotulos(p_empresa_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $fn$
BEGIN
 IF auth.uid() IS NULL OR NOT (coalesce(public.ew_pode(p_empresa_id,'usuarios.gerenciar'),false) OR coalesce(public.ew_pode(p_empresa_id,'niveis.gerenciar'),false)) THEN RAISE EXCEPTION 'PERMISSAO_NEGADA' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('nivel',nivel,'nome',nome) ORDER BY nivel),'[]'::jsonb) FROM public.ew_niveis_acesso WHERE empresa_id=p_empresa_id);
END $fn$;
CREATE FUNCTION public.ew_renomear_nivel(p_empresa_id uuid,p_nivel smallint,p_nome text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE v_nome text;v_old text;
BEGIN
 IF auth.uid() IS NULL OR NOT coalesce(public.ew_pode(p_empresa_id,'niveis.gerenciar'),false)
 OR NOT EXISTS(SELECT 1 FROM public.usuarios_login l JOIN public.usuarios_empresas e ON e.usuario_id=l.usuario_id AND e.empresa_id=l.empresa_id WHERE l.usuario_id=auth.uid() AND l.empresa_id=p_empresa_id AND l.ativo AND l.excluido_em IS NULL AND l.nivel_acesso=1 AND e.nivel_acesso=1 AND l.perfil='administrador' AND e.perfil=l.perfil)
 THEN RAISE EXCEPTION 'PERMISSAO_NEGADA' USING ERRCODE='42501';END IF;
 v_nome:=btrim(p_nome);IF v_nome IS NULL OR char_length(v_nome) NOT BETWEEN 2 AND 80 OR v_nome ~ '[[:cntrl:]]' THEN RAISE EXCEPTION 'Nome inválido';END IF;
 SELECT nome INTO v_old FROM public.ew_niveis_acesso WHERE empresa_id=p_empresa_id AND nivel=p_nivel FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Nível inexistente';END IF;
 IF v_old IS DISTINCT FROM v_nome THEN
 UPDATE public.ew_niveis_acesso SET nome=v_nome WHERE empresa_id=p_empresa_id AND nivel=p_nivel;
 INSERT INTO public.ew_niveis_nomes_auditoria(empresa_id,nivel,usuario_id,antes,depois) VALUES(p_empresa_id,p_nivel,auth.uid(),v_old,v_nome);
 END IF;
 RETURN jsonb_build_object('nivel',p_nivel,'nome',v_nome);
END $fn$;
REVOKE ALL ON FUNCTION public.ew_niveis_rotulos(uuid),public.ew_renomear_nivel(uuid,smallint,text),public.ew_salvar_nivel(uuid,smallint,text[]),public.ew_listar_niveis(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ew_niveis_rotulos(uuid),public.ew_renomear_nivel(uuid,smallint,text),public.ew_salvar_nivel(uuid,smallint,text[]),public.ew_listar_niveis(uuid) TO authenticated;
COMMIT;
