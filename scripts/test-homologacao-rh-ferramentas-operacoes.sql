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
CREATE FUNCTION ew_financeiro_interna.exigir_resultado(uuid,boolean,boolean) RETURNS void LANGUAGE plpgsql AS $$BEGIN RAISE EXCEPTION 'Ativos fora deste ensaio';END;$$;
\ir ../database/test_support/20261128_proposta_homologacao_rh_ferramentas_operacoes.sql
DO $test$
DECLARE e uuid:=gen_random_uuid(); outra uuid:=gen_random_uuid(); g uuid:=gen_random_uuid(); f uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); x uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid(); ent uuid:=gen_random_uuid(); dev uuid:=gen_random_uuid(); est uuid:=gen_random_uuid(); h uuid:=gen_random_uuid(); folha uuid:=gen_random_uuid(); hor_est uuid:=gen_random_uuid(); folha_est uuid:=gen_random_uuid(); r jsonb; negado boolean; dia date:=(now() AT TIME ZONE 'America/Recife')::date; mes date:=date_trunc('month',dia)::date;
BEGIN
 INSERT INTO public.test_flags SELECT e,n,k,(n=1 OR (n=4 AND k IN ('ferramentas.consultar','ferramentas.cadastrar','ferramentas.entregar','ferramentas.devolver'))) FROM generate_series(1,8)n CROSS JOIN unnest(ARRAY['rh.consultar','rh.folha','rh.horas','rh.funcionarios','rh.estornar_folha','rh.estornar_horas','ferramentas.consultar','ferramentas.cadastrar','ferramentas.entregar','ferramentas.devolver','ferramentas.estornar','ferramentas.ocorrencias'])k;
 INSERT INTO public.ew_locais_fisicos VALUES(e,g,'Fábrica sintética',true);
 PERFORM public.ew_industrial_cadastrar(e,f,'FUNCIONARIO',jsonb_build_object('galpao_id',g,'data',dia,'codigo','TESTE','nome','Funcionario sintético','funcao','Montagem'));
 PERFORM public.ew_industrial_cadastrar(e,folha,'FOLHA',jsonb_build_object('galpao_id',g,'data',mes,'salarios',10000,'encargos',3000,'beneficios',2000,'referencia','Folha sintética'));
 PERFORM public.ew_industrial_registrar_horas(e,h,g,dia,120,'Registro sintético');
 r:=public.ew_industrial_registrar_horas(e,h,g,dia,120,'Registro sintético');
 IF (r->>'repetido')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'Horas repetidas';END IF;
 PERFORM public.ew_ferramenta_cadastrar(e,m,'M','Maleta','MALETA',g);
 PERFORM public.ew_ferramenta_cadastrar(e,x,'F','Furadeira','MAQUINA',g);
 PERFORM public.ew_ferramenta_cadastrar(e,b,'B','Bateria','BATERIA',g);
 PERFORM public.ew_ferramenta_cadastrar(e,c,'C','Carregador','CARREGADOR',g);
 PERFORM public.ew_ferramenta_compor_maleta(e,m,ARRAY[x,b,c]);
 PERFORM set_config('test.nivel','4',true);
 PERFORM public.ew_ferramenta_entregar(e,ent,f,ARRAY[x,b],'Entrega sintética');
 r:=public.ew_ferramenta_entregar(e,ent,f,ARRAY[b,x],'Entrega sintética');
 IF (r->>'repetido')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'Entrega repetida';END IF;
 negado:=false;BEGIN PERFORM public.ew_ferramenta_compor_maleta(e,m,ARRAY[c]);EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Devolva os componentes antes de alterar a composição.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Composição mudou durante custódia';END IF;
 PERFORM public.ew_ferramenta_devolver(e,dev,ent,jsonb_build_array(jsonb_build_object('id',x,'condicao','Avaria teste','estado_retorno','AVARIA')));
 IF ew_financeiro_interna.ferramenta_estado(e,x)<>'AVARIA' OR (SELECT count(*) FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=e AND devolucao_id IS NULL AND NOT cancelada)<>1 THEN RAISE EXCEPTION 'Devolução parcial';END IF;
 negado:=false;BEGIN PERFORM public.ew_ferramenta_entregar(e,gen_random_uuid(),f,ARRAY[x],'Nova entrega');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Ferramenta bloqueada por ocorrência operacional.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Avaria não bloqueada';END IF;
 PERFORM set_config('test.nivel','1',true);
 negado:=false;BEGIN PERFORM public.ew_ferramenta_estornar(e,gen_random_uuid(),'ENTREGA',ent,'Estorno teste');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Estorne primeiro as devoluções ativas.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado THEN RAISE EXCEPTION 'Estorno fora de ordem';END IF;
 PERFORM public.ew_ferramenta_estornar(e,est,'DEVOLUCAO',dev,'Estorno teste');
 IF ew_financeiro_interna.ferramenta_estado(e,x)<>'DISPONIVEL' OR (SELECT count(*) FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=e AND devolucao_id IS NULL AND NOT cancelada)<>2 THEN RAISE EXCEPTION 'Estorno devolução';END IF;
 PERFORM public.ew_ferramenta_estornar(e,gen_random_uuid(),'ENTREGA',ent,'Estorno teste');
 IF EXISTS(SELECT 1 FROM ew_financeiro_interna.ferramentas_custodia WHERE empresa_id=e AND NOT cancelada) THEN RAISE EXCEPTION 'Custódia residual';END IF;
 PERFORM public.ew_ferramenta_ocorrencia(e,gen_random_uuid(),x,'MANUTENCAO_PREVENTIVA','Manutenção teste',0);
 PERFORM public.ew_ferramenta_ocorrencia(e,gen_random_uuid(),x,'DISPONIVEL','Encerramento teste',500);
 IF ew_financeiro_interna.ferramenta_estado(e,x)<>'DISPONIVEL' OR (SELECT count(*) FROM ew_financeiro_interna.ferramentas_ocorrencias WHERE empresa_id=e)<>3 THEN RAISE EXCEPTION 'Histórico manutenção';END IF;
 PERFORM public.ew_industrial_estornar_horas(e,hor_est,h,'Estorno sintético');
 PERFORM public.ew_industrial_estornar_folha(e,folha_est,folha,'Estorno sintético');
 IF NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.horas_industriais WHERE empresa_id=e AND operacao_id=h AND estorno_operacao_id=hor_est AND minutos=120) OR NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.folhas_industriais WHERE empresa_id=e AND id=folha AND estorno_id=folha_est AND salarios=10000) THEN RAISE EXCEPTION 'Histórico RH';END IF;
 negado:=false;BEGIN PERFORM public.ew_ferramenta_entregar(outra,gen_random_uuid(),f,ARRAY[b],'Entrega indevida');EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'Sem acesso às ferramentas.' THEN RAISE;END IF;negado:=true;END;
 IF NOT negado OR (SELECT count(*) FROM ew_financeiro_interna.ferramentas_entregas WHERE empresa_id=e)<>1 OR (SELECT count(*) FROM ew_financeiro_interna.ferramentas_estornos WHERE empresa_id=e)<>2 THEN RAISE EXCEPTION 'Isolamento ou histórico';END IF;
END;$test$;
ROLLBACK;
SELECT 'PASS: funções vigentes de cadastro, maleta, entrega, devolução, avaria, estornos, manutenção, horas e folha' resultado;
