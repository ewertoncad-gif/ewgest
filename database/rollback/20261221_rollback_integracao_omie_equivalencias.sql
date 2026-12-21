-- EWGEST — Rollback da proposta database/proposals/20261221_integracao_omie_equivalencias.sql
-- Uso exclusivo em ambiente de homologação/testes após autorização explícita.
-- Remove apenas objetos criados por esta proposta; preserva integralmente todas as demais tabelas do EWGEST.

BEGIN;

DROP FUNCTION IF EXISTS public.ew_omie_registrar_exportacao(uuid, uuid, uuid, text, text, text, integer, text, jsonb);
DROP FUNCTION IF EXISTS public.ew_omie_salvar_equivalencias(uuid, jsonb);
DROP FUNCTION IF EXISTS public.ew_omie_salvar_config_empresa(uuid, jsonb);
DROP FUNCTION IF EXISTS public.ew_omie_consultar(uuid, uuid);

DROP TABLE IF EXISTS public.ew_omie_exportacoes_log;
DROP TABLE IF EXISTS public.ew_omie_equivalencias;
DROP TABLE IF EXISTS public.ew_omie_config_empresa;

DELETE FROM public.ew_niveis_permissoes WHERE chave IN ('omie.consultar', 'omie.configurar', 'omie.exportar');
DELETE FROM public.ew_permissoes_catalogo WHERE chave IN ('omie.consultar', 'omie.configurar', 'omie.exportar');

COMMIT;
