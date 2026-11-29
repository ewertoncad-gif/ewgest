-- Second manual administrator, exclusively isolated project evvoqgkldmpesmyyivzt.
-- Operator creates and confirms piloto.admin.b@example.com in Auth first.
-- No Auth writes. Existing account A, historical memberships and flags untouched.
BEGIN;
LOCK TABLE public.usuarios_login,public.usuarios_empresas IN SHARE ROW EXCLUSIVE MODE;
DO $pilot$
DECLARE a uuid; b uuid; ua uuid; ub uuid;
BEGIN
 IF (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas)<>2
 OR (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas p JOIN public.empresas e ON e.id=p.empresa_id WHERE (p.codigo='A' AND e.nome='EWGEST PILOTO SINTETICO A') OR (p.codigo='B' AND e.nome='EWGEST PILOTO SINTETICO B'))<>2
 OR EXISTS(SELECT 1 FROM public.obras) OR EXISTS(SELECT 1 FROM storage.objects)
 THEN RAISE EXCEPTION 'Ambiente piloto não corresponde ao estado autorizado'; END IF;
 SELECT empresa_id INTO STRICT a FROM ew_financeiro_interna.piloto_empresas_sinteticas WHERE codigo='A';
 SELECT empresa_id INTO STRICT b FROM ew_financeiro_interna.piloto_empresas_sinteticas WHERE codigo='B';
 SELECT id INTO STRICT ua FROM auth.users WHERE email='piloto.admin@example.com' AND email_confirmed_at IS NOT NULL;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=ua AND empresa_id=a AND ativo AND excluido_em IS NULL AND nivel_acesso=1 AND perfil='administrador' AND login='piloto.admin')
 OR (SELECT count(*) FROM public.usuarios_empresas WHERE usuario_id=ua)<>1
 OR NOT EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=ua AND empresa_id=a AND perfil='administrador' AND nivel_acesso=1)
 THEN RAISE EXCEPTION 'Administrador A divergente'; END IF;
 SELECT id INTO ub FROM auth.users WHERE email='piloto.admin.b@example.com' AND email_confirmed_at IS NOT NULL;
 IF ub IS NULL OR ub=ua THEN RAISE EXCEPTION 'Conta Auth B ainda não criada e confirmada'; END IF;
 IF (SELECT count(*) FROM public.ew_niveis_acesso WHERE empresa_id=b)<>10
 OR NOT EXISTS(SELECT 1 FROM public.ew_niveis_permissoes WHERE empresa_id=b AND nivel=1 AND chave='usuarios.gerenciar' AND permitido)
 OR EXISTS(SELECT 1 FROM public.ew_niveis_permissoes WHERE empresa_id=b AND nivel IN(9,10) AND permitido)
 OR EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id NOT IN(ua,ub))
 OR EXISTS(SELECT 1 FROM public.usuarios_empresas m JOIN ew_financeiro_interna.piloto_empresas_sinteticas p ON p.empresa_id=m.empresa_id WHERE m.usuario_id NOT IN(ua,ub))
 OR EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=ub AND empresa_id<>b)
 THEN RAISE EXCEPTION 'Níveis ou vínculos divergentes; conciliar antes de continuar'; END IF;
 IF EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=ub) OR EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=ub) THEN
 IF EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=ub AND empresa_id=b AND ativo AND excluido_em IS NULL AND nivel_acesso=1 AND perfil='administrador' AND login='piloto.admin.b')
 AND EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=ub AND empresa_id=b AND perfil='administrador' AND nivel_acesso=1) THEN RETURN; END IF;
 RAISE EXCEPTION 'Vínculo B preexistente divergente';
 END IF;
 INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,nivel_acesso,ativo,nome,login)
 VALUES(ub,b,'administrador',1,true,'Administrador sintético B','piloto.admin.b');
 INSERT INTO public.usuarios_empresas(usuario_id,empresa_id,perfil,nivel_acesso)
 VALUES(ub,b,'administrador',1);
END $pilot$;
COMMIT;
