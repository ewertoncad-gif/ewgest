-- Exclusivo de ewgest-restauracao-teste, PR 219. Não aplicar em produção.
-- Retira apenas execução anônima de duas rotinas operacionais; preserva authenticated/service_role.
BEGIN;
DO $guard$ BEGIN
 IF (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas p JOIN public.empresas e ON e.id=p.empresa_id WHERE (p.codigo='A' AND e.nome='EWGEST PILOTO SINTETICO A') OR (p.codigo='B' AND e.nome='EWGEST PILOTO SINTETICO B'))<>2
 OR EXISTS(SELECT 1 FROM public.obras)
 OR EXISTS(SELECT 1 FROM public.usuarios_login l WHERE l.ativo AND NOT EXISTS (SELECT 1 FROM ew_financeiro_interna.piloto_empresas_sinteticas p WHERE p.empresa_id=l.empresa_id))
 THEN RAISE EXCEPTION 'Ambiente piloto divergente'; END IF;
END $guard$;
REVOKE EXECUTE ON FUNCTION public.ew_transferir_estoque_entre_obras(uuid,uuid,uuid,uuid,integer,text,numeric,text,text,text,uuid) FROM PUBLIC,anon;
REVOKE EXECUTE ON FUNCTION public.registrar_saida_producao(uuid,uuid,text,integer,date,integer) FROM PUBLIC,anon;
DO $check$ DECLARE f regprocedure; BEGIN
 FOREACH f IN ARRAY ARRAY['public.ew_transferir_estoque_entre_obras(uuid,uuid,uuid,uuid,integer,text,numeric,text,text,text,uuid)'::regprocedure,'public.registrar_saida_producao(uuid,uuid,text,integer,date,integer)'::regprocedure] LOOP
 IF has_function_privilege('anon',f,'EXECUTE') OR NOT has_function_privilege('authenticated',f,'EXECUTE') OR NOT has_function_privilege('service_role',f,'EXECUTE')
 THEN RAISE EXCEPTION 'ACL inesperada em %',f; END IF;
 END LOOP;
END $check$;
NOTIFY pgrst,'reload schema';
COMMIT;
