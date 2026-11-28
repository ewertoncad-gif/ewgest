\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA ew_financeiro_interna;
REVOKE ALL ON SCHEMA ew_financeiro_interna FROM PUBLIC,anon,authenticated,service_role;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('test.uid',true),'')::uuid$$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$BEGIN IF current_setting('test.session',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'Sessão inválida';END IF;END;$$;
CREATE TABLE public.test_flags(empresa_id uuid,nivel integer,chave text,permitido boolean,PRIMARY KEY(empresa_id,nivel,chave));
CREATE FUNCTION public.ew_pode(e uuid,k text) RETURNS boolean LANGUAGE sql STABLE AS $$SELECT coalesce((SELECT permitido FROM public.test_flags WHERE empresa_id=e AND chave=k AND nivel=nullif(current_setting('test.nivel',true),'')::integer),false)$$;
CREATE TABLE public.ew_locais_fisicos(empresa_id uuid,id uuid,nome text,ativo boolean,PRIMARY KEY(empresa_id,id));
\ir ../deps200/database/test_support/20261128_proposta_homologacao_rh_ferramentas_base.sql
\ir ../deps200/database/test_support/20261128_proposta_homologacao_rh_ferramentas_consultas.sql
SET LOCAL test.uid='00000000-0000-0000-0000-000000000010';
SET LOCAL test.session='yes';
SET LOCAL test.nivel='1';
-- O ramo de ativos não faz parte deste ensaio; recusar explicitamente.
CREATE FUNCTION ew_financeiro_interna.exigir_resultado(uuid,boolean,boolean) RETURNS void LANGUAGE plpgsql AS $$BEGIN IF NOT public.ew_pode($1,'financeiro.despesas') THEN RAISE EXCEPTION 'Sem acesso a ativos';END IF;END;$$;
\ir ../deps201/database/test_support/20261128_proposta_homologacao_rh_ferramentas_operacoes.sql
\ir ../deps202/database/test_support/20261128_proposta_homologacao_ativos_movimentos.sql
INSERT INTO public.test_flags SELECT '00000000-0000-0000-0000-000000000001',n,k,(n=1 OR (n=4 AND k IN ('ferramentas.consultar','ferramentas.entregar','ferramentas.devolver'))) FROM generate_series(1,8)n CROSS JOIN unnest(ARRAY['rh.consultar','rh.funcionarios','rh.folha','rh.horas','ferramentas.consultar','ferramentas.cadastrar','ferramentas.entregar','ferramentas.devolver','ferramentas.estornar','ferramentas.ocorrencias','financeiro.despesas'])k;
INSERT INTO public.ew_locais_fisicos VALUES('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000101','Fábrica A',true),('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000102','Fábrica B',true);
SELECT public.ew_industrial_cadastrar('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000201','FUNCIONARIO',jsonb_build_object('galpao_id','00000000-0000-0000-0000-000000000101','data',(now() AT TIME ZONE 'America/Recife')::date-10,'codigo','TESTE','nome','Funcionario sintético','funcao','Montagem'));
SELECT public.ew_ferramenta_cadastrar('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000301','F','Furadeira','MAQUINA','00000000-0000-0000-0000-000000000101');
SELECT public.ew_industrial_cadastrar('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000202','FUNCIONARIO',jsonb_build_object('galpao_id','00000000-0000-0000-0000-000000000101','data',(now() AT TIME ZONE 'America/Recife')::date-10,'codigo','TESTE-2','nome','Funcionario sintético 2','funcao','Montagem'));
SELECT public.ew_ferramenta_cadastrar('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000302','F2','Furadeira 2','MAQUINA','00000000-0000-0000-0000-000000000101');
COMMIT;
