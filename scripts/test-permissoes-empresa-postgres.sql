\set ON_ERROR_STOP on
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE TABLE public.obras(id uuid PRIMARY KEY,empresa_id uuid NOT NULL);
INSERT INTO public.obras VALUES('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000022','00000000-0000-0000-0000-000000000002');
CREATE FUNCTION public.ew_pode(uuid,text) RETURNS boolean LANGUAGE sql AS $$ SELECT $1='00000000-0000-0000-0000-000000000001'::uuid AND current_setting('test.flag',true)=$2 $$;
CREATE FUNCTION public.ew_exigir_permissao(text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF current_setting('test.flag',true) IS DISTINCT FROM $1 THEN RAISE EXCEPTION 'Sem flag'; END IF; END $$;
CREATE FUNCTION public.ew_cadastrar_material_manual_estoque(p_empresa_id uuid,p_arg1 uuid,p_arg2 text,p_arg3 text,p_arg4 text,p_arg5 text,p_arg6 text,p_arg7 text,p_arg8 integer,p_arg9 text,p_arg10 numeric,p_arg11 text,p_arg12 text,p_arg13 uuid) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $stub$ BEGIN PERFORM public.ew_exigir_permissao('estoque.receber'); RETURN 'ew_cadastrar_material_manual_estoque'; END; $stub$;
REVOKE ALL ON FUNCTION public.ew_cadastrar_material_manual_estoque(uuid,uuid,text,text,text,text,text,text,integer,text,numeric,text,text,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_cadastrar_material_manual_estoque(uuid,uuid,text,text,text,text,text,text,integer,text,numeric,text,text,uuid) TO authenticated;
CREATE FUNCTION public.ew_cadastrar_material_manual_estoque_local(p_empresa_id uuid,p_arg1 uuid,p_arg2 text,p_arg3 text,p_arg4 text,p_arg5 text,p_arg6 text,p_arg7 text,p_arg8 integer,p_arg9 text,p_arg10 numeric,p_arg11 text,p_arg12 text,p_arg13 uuid,p_arg14 text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $stub$ BEGIN PERFORM public.ew_exigir_permissao('estoque.receber'); RETURN 'ew_cadastrar_material_manual_estoque_local'; END; $stub$;
REVOKE ALL ON FUNCTION public.ew_cadastrar_material_manual_estoque_local(uuid,uuid,text,text,text,text,text,text,integer,text,numeric,text,text,uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_cadastrar_material_manual_estoque_local(uuid,uuid,text,text,text,text,text,text,integer,text,numeric,text,text,uuid,text) TO authenticated;
CREATE FUNCTION public.ew_cancelar_saidas_avulsas_obra(p_obra_id uuid,p_arg1 text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $stub$ BEGIN PERFORM public.ew_exigir_permissao('romaneios.cancelar'); RETURN 'ew_cancelar_saidas_avulsas_obra'; END; $stub$;
REVOKE ALL ON FUNCTION public.ew_cancelar_saidas_avulsas_obra(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_cancelar_saidas_avulsas_obra(uuid,text) TO authenticated;
CREATE FUNCTION public.ew_criar_obra_estoque(p_empresa_id uuid,p_arg1 text,p_arg2 text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $stub$ BEGIN PERFORM public.ew_exigir_permissao('obras.importar'); RETURN 'ew_criar_obra_estoque'; END; $stub$;
REVOKE ALL ON FUNCTION public.ew_criar_obra_estoque(uuid,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_criar_obra_estoque(uuid,text,text) TO authenticated;
CREATE FUNCTION public.ew_estornar_recebimento_nfe(p_empresa_id uuid,p_arg1 uuid,p_arg2 text,p_arg3 uuid) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $stub$ BEGIN PERFORM public.ew_exigir_permissao('estoque.estornar'); RETURN 'ew_estornar_recebimento_nfe'; END; $stub$;
REVOKE ALL ON FUNCTION public.ew_estornar_recebimento_nfe(uuid,uuid,text,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_estornar_recebimento_nfe(uuid,uuid,text,uuid) TO authenticated;
CREATE FUNCTION public.ew_importar_obra_cem_precificacao(p_empresa_id uuid,p_arg1 text,p_arg2 text,p_arg3 text,p_arg4 jsonb,p_arg5 jsonb,p_arg6 jsonb,p_arg7 uuid,p_arg8 jsonb,p_arg9 jsonb,p_arg10 jsonb) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $stub$ BEGIN PERFORM public.ew_exigir_permissao('obras.importar'); RETURN 'ew_importar_obra_cem_precificacao'; END; $stub$;
REVOKE ALL ON FUNCTION public.ew_importar_obra_cem_precificacao(uuid,text,text,text,jsonb,jsonb,jsonb,uuid,jsonb,jsonb,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_importar_obra_cem_precificacao(uuid,text,text,text,jsonb,jsonb,jsonb,uuid,jsonb,jsonb,jsonb) TO authenticated;
CREATE FUNCTION public.ew_listar_niveis(p_empresa_id uuid) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $stub$ BEGIN PERFORM public.ew_exigir_permissao('niveis.gerenciar'); RETURN 'ew_listar_niveis'; END; $stub$;
REVOKE ALL ON FUNCTION public.ew_listar_niveis(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_listar_niveis(uuid) TO authenticated;
CREATE FUNCTION public.ew_salvar_nivel(p_empresa_id uuid,p_arg1 smallint,p_arg2 text[]) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $stub$ BEGIN PERFORM public.ew_exigir_permissao('niveis.gerenciar'); RETURN 'ew_salvar_nivel'; END; $stub$;
REVOKE ALL ON FUNCTION public.ew_salvar_nivel(uuid,smallint,text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_salvar_nivel(uuid,smallint,text[]) TO authenticated;
CREATE FUNCTION public.ew_submeter_nfe_almox(p_empresa_id uuid,p_arg1 uuid,p_arg2 text,p_arg3 numeric,p_arg4 text,p_arg5 text,p_arg6 date,p_arg7 text,p_arg8 jsonb,p_arg9 text,p_arg10 uuid) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $stub$ BEGIN PERFORM public.ew_exigir_permissao('estoque.receber'); RETURN 'ew_submeter_nfe_almox'; END; $stub$;
REVOKE ALL ON FUNCTION public.ew_submeter_nfe_almox(uuid,uuid,text,numeric,text,text,date,text,jsonb,text,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.ew_submeter_nfe_almox(uuid,uuid,text,numeric,text,text,date,text,jsonb,text,uuid) TO authenticated;
\ir ../database/proposals/20261128_permissoes_empresa_v462981.sql
SET ROLE authenticated;
DO $$
DECLARE r record; a uuid; b uuid; resultado text; negado boolean;
BEGIN
 FOR r IN SELECT * FROM (VALUES
('ew_cadastrar_material_manual_estoque','estoque.receber',false,',NULL::uuid,NULL::text,NULL::text,NULL::text,NULL::text,NULL::text,NULL::text,NULL::integer,NULL::text,NULL::numeric,NULL::text,NULL::text,NULL::uuid'),
('ew_cadastrar_material_manual_estoque_local','estoque.receber',false,',NULL::uuid,NULL::text,NULL::text,NULL::text,NULL::text,NULL::text,NULL::text,NULL::integer,NULL::text,NULL::numeric,NULL::text,NULL::text,NULL::uuid,NULL::text'),
('ew_cancelar_saidas_avulsas_obra','romaneios.cancelar',true,',NULL::text'),
('ew_criar_obra_estoque','obras.importar',false,',NULL::text,NULL::text'),
('ew_estornar_recebimento_nfe','estoque.estornar',false,',NULL::uuid,NULL::text,NULL::uuid'),
('ew_importar_obra_cem_precificacao','obras.importar',false,',NULL::text,NULL::text,NULL::text,NULL::jsonb,NULL::jsonb,NULL::jsonb,NULL::uuid,NULL::jsonb,NULL::jsonb,NULL::jsonb'),
('ew_listar_niveis','niveis.gerenciar',false,''),
('ew_salvar_nivel','niveis.gerenciar',false,',NULL::smallint,NULL::text[]'),
('ew_submeter_nfe_almox','estoque.receber',false,',NULL::uuid,NULL::text,NULL::numeric,NULL::text,NULL::text,NULL::date,NULL::text,NULL::jsonb,NULL::text,NULL::uuid')
 ) AS v(nome,flag,por_obra,extras) LOOP
  a:=CASE WHEN r.por_obra THEN '00000000-0000-0000-0000-000000000011'::uuid ELSE '00000000-0000-0000-0000-000000000001'::uuid END;
  b:=CASE WHEN r.por_obra THEN '00000000-0000-0000-0000-000000000022'::uuid ELSE '00000000-0000-0000-0000-000000000002'::uuid END;
  PERFORM set_config('test.flag',r.flag,false);
  EXECUTE format('SELECT public.%I($1%s)',r.nome,r.extras) INTO resultado USING a;
  IF resultado<>r.nome THEN RAISE EXCEPTION 'Operação permitida falhou: %',r.nome; END IF;
  negado:=false; BEGIN EXECUTE format('SELECT public.%I($1%s)',r.nome,r.extras) USING b; EXCEPTION WHEN insufficient_privilege THEN negado:=true; END;
  IF NOT negado THEN RAISE EXCEPTION 'Flag de outra empresa utilizada: %',r.nome; END IF;
  PERFORM set_config('test.flag','',false);
  negado:=false; BEGIN EXECUTE format('SELECT public.%I($1%s)',r.nome,r.extras) USING a; EXCEPTION WHEN insufficient_privilege THEN negado:=true; END;
  IF NOT negado THEN RAISE EXCEPTION 'Sem flag: %',r.nome; END IF;
 END LOOP;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('ew_cadastrar_material_manual_estoque','ew_cadastrar_material_manual_estoque_local','ew_cancelar_saidas_avulsas_obra','ew_criar_obra_estoque','ew_estornar_recebimento_nfe','ew_importar_obra_cem_precificacao','ew_listar_niveis','ew_salvar_nivel','ew_submeter_nfe_almox') AND (has_function_privilege('anon',p.oid,'EXECUTE') OR NOT p.prosecdef)) THEN RAISE EXCEPTION 'ACL ou execução privilegiada alterada'; END IF;
END $$;
