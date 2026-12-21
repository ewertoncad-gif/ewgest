\set ON_ERROR_STOP on
-- Casos negativos são revertidos individualmente; mantém a amostra para restauração.
BEGIN;
UPDATE ew_compras_interna.lotes_aquisicao_evidencias SET custo_centavos=99999;
SELECT public.test_esperar('DIVERGENCIA');
ROLLBACK;
BEGIN;
UPDATE ew_compras_interna.custo_fragmentos SET inicio=3 WHERE inicio=2;
SELECT public.test_esperar('DIVERGENCIA');
ROLLBACK;
BEGIN;
UPDATE ew_compras_interna.custo_eventos SET custo_centavos=custo_centavos+1;
SELECT public.test_esperar('DIVERGENCIA');
DO $evento$BEGIN IF (SELECT eventos_sem_conservacao FROM public.test_preflight)<>1 THEN RAISE EXCEPTION 'Evento com centavo divergente não detectado';END IF;END$evento$;
ROLLBACK;
BEGIN;
UPDATE ew_compras_interna.custo_eventos SET fragmento_origem=gen_random_uuid();
SELECT public.test_esperar('DIVERGENCIA');
ROLLBACK;
BEGIN;
UPDATE ew_compras_interna.custo_eventos SET quantidade=3;
SELECT public.test_esperar('DIVERGENCIA');
ROLLBACK;
BEGIN;
UPDATE ew_compras_interna.custo_eventos SET destino_galpao='IMBIRIBEIRA';
SELECT public.test_esperar('DIVERGENCIA');
ROLLBACK;
BEGIN;
UPDATE public.ew_estoque_obras_movimentos SET empresa_id=gen_random_uuid() WHERE origem='PLANO_CORTE';
SELECT public.test_esperar('DIVERGENCIA');
ROLLBACK;
BEGIN;
UPDATE ew_compras_interna.custo_eventos SET estornado_em=now();
UPDATE ew_compras_interna.custo_consumos_integrados SET estornado_em=now();
INSERT INTO public.ew_estoque_obras_movimentos SELECT gen_random_uuid(),empresa_id,obra_id,2,'ESTORNO',local_estoque FROM public.ew_estoque_obras_movimentos WHERE origem='PLANO_CORTE';
SELECT public.test_esperar('SEM_AMOSTRA_COMPLETA');
ROLLBACK;
DO $$BEGIN
 IF (SELECT sum(custo_centavos) FROM ew_compras_interna.custo_saldos_fragmentos)<>100000 OR
 (SELECT sum(custo_centavos) FROM ew_compras_interna.custo_saldos_fragmentos WHERE tipo='PRODUCAO')<>20000 OR
 (SELECT sum(custo_centavos) FROM ew_compras_interna.custo_saldos_fragmentos WHERE tipo='OBRA')<>80000
 THEN RAISE EXCEPTION 'Conservação de custo incorreta';END IF;
END$$;
SELECT public.test_esperar('SEM_DIVERGENCIAS_NOS_CRITERIOS');
SELECT 'PASS: amostra, divergências, estorno simulado e conservação de centavos' resultado;
