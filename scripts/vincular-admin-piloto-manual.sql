-- Manual alternative to the batch Auth provisioner; NEVER run in production.
-- Execute only using the isolated project evvoqgkldmpesmyyivzt.
-- Operator first creates and confirms piloto.admin@example.com in Auth dashboard.
-- In the same transaction, replace the empty string below with the verified Auth UID.
-- No Auth writes, no changes to flags, no changes to existing users.
BEGIN;
SELECT set_config('ewgest.pilot_manual_admin_uid', '', true);
DO $$
DECLARE
  v_uid uuid;
  v_empresa uuid;
BEGIN
  v_uid := nullif(current_setting('ewgest.pilot_manual_admin_uid', true), '')::uuid;
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Informe o UID confirmado pelo operador'; END IF;
  IF (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas) <> 2
     OR (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas p JOIN public.empresas e ON e.id=p.empresa_id
         WHERE (p.codigo='A' AND e.nome='EWGEST PILOTO SINTETICO A') OR (p.codigo='B' AND e.nome='EWGEST PILOTO SINTETICO B')) <> 2
  THEN RAISE EXCEPTION 'Marcadores sintéticos inválidos'; END IF;
  SELECT empresa_id INTO STRICT v_empresa FROM ew_financeiro_interna.piloto_empresas_sinteticas WHERE codigo='A';
  IF NOT EXISTS(SELECT 1 FROM public.ew_niveis_acesso WHERE empresa_id=v_empresa AND nivel=1)
     OR EXISTS(SELECT 1 FROM public.obras)
     OR EXISTS(SELECT 1 FROM storage.objects)
  THEN RAISE EXCEPTION 'Base não está vazia ou nível administrativo ausente'; END IF;
  IF NOT EXISTS(SELECT 1 FROM auth.users WHERE id=v_uid AND email='piloto.admin@example.com' AND email_confirmed_at IS NOT NULL)
  THEN RAISE EXCEPTION 'UID ou confirmação Auth não corresponde à conta autorizada'; END IF;
  LOCK TABLE public.usuarios_login, public.usuarios_empresas IN SHARE ROW EXCLUSIVE MODE;
  IF EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id<>v_uid)
     OR EXISTS(SELECT 1 FROM public.usuarios_empresas m JOIN ew_financeiro_interna.piloto_empresas_sinteticas e ON e.empresa_id=m.empresa_id WHERE m.usuario_id<>v_uid)
     OR EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=v_uid AND empresa_id<>v_empresa)
     OR EXISTS(SELECT 1 FROM auth.users WHERE email LIKE 'ewgest-pilot-%@example.com')
  THEN RAISE EXCEPTION 'Base já contém vínculos ou tentativa de lote; concilie antes de prosseguir'; END IF;
  IF EXISTS(SELECT 1 FROM public.usuarios_login WHERE usuario_id=v_uid)
     OR EXISTS(SELECT 1 FROM public.usuarios_empresas WHERE usuario_id=v_uid)
  THEN
    IF (SELECT count(*) FROM public.usuarios_login WHERE usuario_id=v_uid AND empresa_id=v_empresa AND perfil='administrador' AND nivel_acesso=1 AND ativo AND excluido_em IS NULL AND login='piloto.admin')=1
       AND (SELECT count(*) FROM public.usuarios_empresas WHERE usuario_id=v_uid AND empresa_id=v_empresa AND perfil='administrador' AND nivel_acesso=1)=1
       AND (SELECT count(*) FROM public.usuarios_empresas WHERE usuario_id=v_uid)=1
    THEN RETURN; END IF;
    RAISE EXCEPTION 'Vínculo preexistente divergente; nenhuma alteração aplicada';
  END IF;
  INSERT INTO public.usuarios_login(usuario_id,empresa_id,perfil,nivel_acesso,ativo,nome,login)
    VALUES(v_uid,v_empresa,'administrador',1,true,'Administrador sintético A','piloto.admin');
  INSERT INTO public.usuarios_empresas(usuario_id,empresa_id,perfil,nivel_acesso)
    VALUES(v_uid,v_empresa,'administrador',1);
END $$;
COMMIT;
-- The remaining accounts must be provisioned via a reconciled manual flow.
-- Do not run the original 11-account batch after linking this first administrator.
