\set ON_ERROR_STOP on
\ir test-auditoria-valores-postgres.sql
CREATE TABLE public.usuarios_login(usuario_id uuid,empresa_id uuid,nome text,perfil text,nivel_acesso smallint,ativo boolean,excluido_em timestamptz);
CREATE TABLE public.usuarios_empresas(usuario_id uuid,empresa_id uuid,perfil text,nivel_acesso smallint);
CREATE TABLE public.ew_niveis_permissoes(empresa_id uuid,nivel smallint,chave text,permitido boolean);
\ir ../database/proposals/20261128_auditoria_pendencias_v462991.sql
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; b uuid:='00000000-0000-0000-0000-000000000002'; u uuid:='00000000-0000-0000-0000-000000000098'; v uuid:='00000000-0000-0000-0000-000000000097'; w uuid:='00000000-0000-0000-0000-000000000096';
BEGIN
 INSERT INTO public.usuarios_login VALUES(u,e,'Elegível','tecnico',3,true,null),(v,e,'Sem flag','tecnico',4,true,null),(w,b,'Outra empresa','tecnico',3,true,null);
 INSERT INTO public.usuarios_empresas VALUES(u,e,'tecnico',3),(v,e,'tecnico',4),(w,b,'tecnico',3);
 INSERT INTO public.ew_niveis_permissoes SELECT e,3,f,true FROM unnest(ew_auditoria_interna.flags_regra('consumo_quantidade_eventos')) f;
 INSERT INTO public.ew_niveis_permissoes VALUES(e,4,'auditoria.consultar',true);
END $$;
SET ROLE authenticated;
SET test.uid='00000000-0000-0000-0000-000000000099';
SET test.session='ok';
SET test.flags='all';
DO $$
DECLARE e uuid:='00000000-0000-0000-0000-000000000001'; b uuid:='00000000-0000-0000-0000-000000000002'; u uuid:='00000000-0000-0000-0000-000000000098'; v uuid:='00000000-0000-0000-0000-000000000097'; a uuid; op uuid:=gen_random_uuid(); r jsonb; negado boolean; hoje date:=(clock_timestamp() AT TIME ZONE 'America/Recife')::date;
BEGIN
 r:=public.ew_auditoria_historico(e);a:=(r->'historico'->0->>'operacao_id')::uuid;
 r:=public.ew_auditoria_opcoes_designacao(e,a,'consumo_quantidade_eventos');
 IF jsonb_array_length(r->'usuarios')<>1 OR r->'usuarios'->0->>'id'<>u::text THEN RAISE EXCEPTION 'Elegibilidade incorreta: %',r;END IF;
 PERFORM public.ew_auditoria_designar(e,a,'consumo_quantidade_eventos',op,u,hoje+3);
 PERFORM public.ew_auditoria_designar(e,a,'consumo_quantidade_eventos',op,u,hoje+3);
 negado:=false;BEGIN PERFORM public.ew_auditoria_designar(e,a,'consumo_quantidade_eventos',gen_random_uuid(),v,hoje+3);EXCEPTION WHEN invalid_parameter_value THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Responsável sem flag';END IF;
 negado:=false;BEGIN PERFORM public.ew_auditoria_designar(e,a,'consumo_quantidade_eventos',gen_random_uuid(),u,hoje-1);EXCEPTION WHEN invalid_parameter_value THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Prazo passado aceito';END IF;
 negado:=false;BEGIN PERFORM public.ew_auditoria_designar(e,a,'consumo_quantidade_eventos',op,u,hoje+5);EXCEPTION WHEN insufficient_privilege THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Reuso divergente';END IF;
 r:=public.ew_auditoria_pendencias(e);IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'pendencias') x WHERE x->>'chave'='consumo_quantidade_eventos' AND x->>'responsavel_id'=u::text AND x->>'prazo'=(hoje+3)::text) THEN RAISE EXCEPTION 'Designação não exibida';END IF;
 PERFORM set_config('test.uid',u::text,false);PERFORM set_config('test.flags','auditoria.consultar,financeiro.consultar,relatorios.financeiros,estoque.consultar,compras.consultar_valores',false);
 r:=public.ew_auditoria_pendencias(e);IF jsonb_array_length(r->'pendencias')<>1 OR r->'pendencias'->0->>'responsavel_id'<>u::text THEN RAISE EXCEPTION 'Escopo designado inválido';END IF;
 PERFORM set_config('test.flags','auditoria.consultar,obras.consultar',false);
 r:=public.ew_auditoria_pendencias(e);IF jsonb_array_length(r->'pendencias')<>0 THEN RAISE EXCEPTION 'Flag revogada ignorada';END IF;
 negado:=false;BEGIN PERFORM public.ew_auditoria_pendencias(b);EXCEPTION WHEN insufficient_privilege THEN negado:=true;END;IF NOT negado THEN RAISE EXCEPTION 'Outra empresa';END IF;
END $$;
RESET ROLE;
DO $$ BEGIN IF (SELECT count(*) FROM ew_auditoria_interna.designacoes)<>1 OR has_table_privilege('authenticated','ew_auditoria_interna.designacoes','SELECT') OR has_function_privilege('anon','public.ew_auditoria_pendencias(uuid)','EXECUTE') THEN RAISE EXCEPTION 'Acesso indevido ou duplicidade';END IF;END $$;
