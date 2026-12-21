-- PostgreSQL descartável, sem conexão com Supabase. Funções de autorização sintéticas.
\set ON_ERROR_STOP on
BEGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT '00000000-0000-0000-0000-000000000001'::uuid$$;
CREATE TABLE public.usuarios_empresas(empresa_id uuid,usuario_id uuid);
CREATE FUNCTION public.ew_exigir_permissao(k text) RETURNS void LANGUAGE plpgsql AS $$BEGIN IF current_setting('test.perm',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'Sem permissão';END IF;END$$;
CREATE FUNCTION public.ew_exigir_sessao_atual() RETURNS void LANGUAGE plpgsql AS $$BEGIN IF current_setting('test.session',true) IS DISTINCT FROM 'yes' THEN RAISE EXCEPTION 'Sessão inválida';END IF;END$$;
CREATE FUNCTION public.ew_pode(e uuid,k text) RETURNS boolean LANGUAGE sql STABLE AS $$SELECT e='00000000-0000-0000-0000-000000000010'::uuid AND current_setting('test.perm',true)='yes'$$;
CREATE TABLE public.romaneios(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,numero text,status text,cancelado_em timestamptz,cancelado_por uuid,motivo_cancelamento text);
CREATE TABLE public.esquadrias(id uuid PRIMARY KEY);
CREATE TABLE public.saidas_producao(id uuid PRIMARY KEY,esquadria_id uuid,tipo text,quantidade integer,composicao_revisao_id uuid,componente_id text,equivalente_expedido numeric,cancelado_em timestamptz,cancelado_por uuid);
CREATE TABLE public.romaneios_itens(romaneio_id uuid,esquadria_id uuid,natureza text,saida_producao_id uuid,tipo_saida text,quantidade integer,composicao_revisao_id uuid,componente_id text,equivalente_expedido numeric);
CREATE TABLE public.ew_obra_faturamentos(id uuid PRIMARY KEY,empresa_id uuid,obra_id uuid,status text,valor_total numeric);
CREATE TABLE public.ew_obra_faturamentos_itens(faturamento_id uuid,esquadria_id uuid,quantidade numeric);
CREATE TABLE public.ew_estoque_obras_movimentos(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid,obra_id uuid,variacao_id uuid,comprimento_mm integer,unidade text,quantidade_delta numeric,origem text,operacao_id uuid,observacao text,usuario_id uuid,local_estoque text,estorno_de_id uuid);
CREATE TABLE public.ew_romaneios_materiais_saidas(id uuid PRIMARY KEY,romaneio_id uuid,movimento_id uuid,estorno_movimento_id uuid);
INSERT INTO public.usuarios_empresas VALUES('00000000-0000-0000-0000-000000000010',auth.uid());
SET LOCAL test.perm='yes';
SET LOCAL test.session='yes';
CREATE FUNCTION public.test_lastro(legado boolean,proteger boolean) RETURNS void LANGUAGE plpgsql AS $test$
DECLARE e uuid:='00000000-0000-0000-0000-000000000010';o uuid:=gen_random_uuid();a uuid:=gen_random_uuid();r uuid:=gen_random_uuid();s uuid:=gen_random_uuid();f uuid:=gen_random_uuid();rev uuid;negado boolean:=false;ret jsonb;
BEGIN
 rev:=CASE WHEN legado THEN NULL ELSE gen_random_uuid() END;
 INSERT INTO public.esquadrias VALUES(a);
 INSERT INTO public.romaneios(id,empresa_id,obra_id,numero,status) VALUES(r,e,o,'RM001','emitido');
 INSERT INTO public.saidas_producao(id,esquadria_id,tipo,quantidade,composicao_revisao_id,componente_id,equivalente_expedido) VALUES(s,a,'completo',1,rev,NULL,1);
 INSERT INTO public.romaneios_itens VALUES(r,a,'esquadria',s,'completo',1,rev,NULL,1);
 INSERT INTO public.ew_obra_faturamentos VALUES(f,e,o,'emitido',100);
 INSERT INTO public.ew_obra_faturamentos_itens VALUES(f,a,1);
 BEGIN ret:=public.cancelar_romaneio_com_estorno(r,'Teste estorno de romaneio'); EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'Estorne os faturamentos ativos%' THEN RAISE;END IF;negado:=true;END;
 IF negado IS DISTINCT FROM proteger THEN RAISE EXCEPTION 'Comportamento inesperado: legado %, bloqueio esperado %, obtido %',legado,proteger,negado;END IF;
 IF proteger THEN
  IF (SELECT status FROM public.romaneios WHERE id=r)<>'emitido' OR (SELECT cancelado_em FROM public.saidas_producao WHERE id=s) IS NOT NULL THEN RAISE EXCEPTION 'Alteração parcial após bloqueio';END IF;
  -- Simula somente o estado após cancelamento autorizado da fatura.
  UPDATE public.ew_obra_faturamentos SET status='cancelado' WHERE id=f;
  ret:=public.cancelar_romaneio_com_estorno(r,'Teste estorno após fatura');
 END IF;
 IF (ret->>'saidas_estornadas')::integer<>1 OR (SELECT status FROM public.romaneios WHERE id=r)<>'cancelado' OR (SELECT cancelado_em FROM public.saidas_producao WHERE id=s) IS NULL THEN RAISE EXCEPTION 'Estorno não concluído';END IF;
 IF (SELECT valor_total FROM public.ew_obra_faturamentos WHERE id=f)<>100 OR (SELECT count(*) FROM public.ew_obra_faturamentos_itens WHERE faturamento_id=f)<>1 THEN RAISE EXCEPTION 'Histórico financeiro alterado';END IF;
END;$test$;
\ir ../database/test_support/20261128_fixture_cancelamento_romaneio_vigente.sql
SELECT public.test_lastro(true,false);
SELECT public.test_lastro(false,true);
\ir ../database/test_support/20261128_proposta_guard_romaneio_legado.sql
SELECT public.test_lastro(true,true);
SELECT public.test_lastro(false,true);
-- Adicionar as colunas necessárias ao cálculo do lastro alternativo.
ALTER TABLE public.esquadrias ADD COLUMN empresa_id uuid, ADD COLUMN obra_id uuid, ADD COLUMN quantidade integer, ADD COLUMN largura_mm numeric, ADD COLUMN altura_mm numeric;
ALTER TABLE public.ew_obra_faturamentos ADD COLUMN categoria text;
ALTER TABLE public.ew_obra_faturamentos_itens ADD COLUMN empresa_id uuid, ADD COLUMN area_m2 numeric;
CREATE TABLE public.esquadrias_saida_config(esquadria_id uuid PRIMARY KEY,folhas_por_unidade integer);
\ir ../database/test_support/20261128_proposta_guard_romaneio_lastro_alternativo.sql
CREATE FUNCTION public.test_alternativo(restante integer,modo text,fab numeric,inst numeric,permitir boolean,sem_config boolean DEFAULT false) RETURNS void LANGUAGE plpgsql AS $alt$
DECLARE e uuid:='00000000-0000-0000-0000-000000000010';o uuid:=gen_random_uuid();a uuid:=gen_random_uuid();r uuid:=gen_random_uuid();r2 uuid:=gen_random_uuid();s uuid:=gen_random_uuid();f uuid;negado boolean:=false;ret jsonb;rev uuid;eq numeric;
BEGIN
 INSERT INTO public.esquadrias VALUES(a,e,o,10,1000,1000);
 INSERT INTO public.romaneios(id,empresa_id,obra_id,numero,status) VALUES(r,e,o,'RM001','emitido'),(r2,e,o,'RM002','emitido');
 INSERT INTO public.saidas_producao(id,esquadria_id,tipo,quantidade,equivalente_expedido) VALUES(s,a,'completo',1,1);
 INSERT INTO public.romaneios_itens VALUES(r,a,'esquadria',s,'completo',1,NULL,NULL,1);
 rev:=CASE WHEN modo='componente' THEN gen_random_uuid() ELSE NULL END;
 eq:=CASE WHEN modo='componente' THEN restante::numeric/4 ELSE NULL END;
 IF modo='folha' AND NOT sem_config THEN INSERT INTO public.esquadrias_saida_config VALUES(a,2);END IF;
 INSERT INTO public.romaneios_itens VALUES(r2,a,'esquadria',gen_random_uuid(),modo,restante,rev,NULL,eq);
 IF fab>0 THEN
  f:=gen_random_uuid();INSERT INTO public.ew_obra_faturamentos VALUES(f,e,o,'emitido',fab*100,'fabricacao');
  INSERT INTO public.ew_obra_faturamentos_itens VALUES(f,a,fab,e,fab);
 END IF;
 IF inst>0 THEN
  f:=gen_random_uuid();INSERT INTO public.ew_obra_faturamentos VALUES(f,e,o,'emitido',inst*100,'instalacao');
  INSERT INTO public.ew_obra_faturamentos_itens VALUES(f,a,inst,e,inst);
 END IF;
 BEGIN ret:=public.cancelar_romaneio_com_estorno(r,'Teste lastro alternativo');EXCEPTION WHEN OTHERS THEN
  IF SQLERRM NOT LIKE 'Estorne os faturamentos ativos:%' AND SQLERRM NOT LIKE 'Lastro financeiro inconsistente:%' THEN RAISE;END IF;negado:=true;END;
 IF negado=permitir THEN RAISE EXCEPTION 'Resultado inesperado: %, %, %, %, %',restante,modo,fab,inst,permitir;END IF;
 IF permitir THEN
  IF (ret->>'saidas_estornadas')::int<>1 OR (SELECT status FROM public.romaneios WHERE id=r)<>'cancelado' THEN RAISE EXCEPTION 'Estorno ausente';END IF;
 ELSE
  IF (SELECT status FROM public.romaneios WHERE id=r)<>'emitido' OR (SELECT cancelado_em FROM public.saidas_producao WHERE id=s) IS NOT NULL THEN RAISE EXCEPTION 'Estorno parcial indevido';END IF;
 END IF;
 IF (SELECT coalesce(sum(valor_total),0) FROM public.ew_obra_faturamentos WHERE obra_id=o AND status='emitido')<>(fab+inst)*100 THEN RAISE EXCEPTION 'Faturas ativas alteradas';END IF;
END;$alt$;
SELECT public.test_alternativo(7,'completo',6,0,true);
SELECT public.test_alternativo(6,'completo',6,6,true);
SELECT public.test_alternativo(5,'completo',6,0,false);
SELECT public.test_alternativo(6,'completo',5,7,false);
SELECT public.test_alternativo(3,'folha',0.75,0.5,true);
SELECT public.test_alternativo(3,'folha',0.750001,0,false);
SELECT public.test_alternativo(3,'folha',0.5,0,false,true);
SELECT public.test_alternativo(3,'componente',0.75,0.75,true);
SELECT public.test_alternativo(3,'componente',0.76,0,false);
SELECT public.test_alternativo(2,'marco',1,0,true);

ROLLBACK;
SELECT 'PASS: comportamento original e proteção conservadora em fixture, sem triggers reais ou Supabase' resultado;
