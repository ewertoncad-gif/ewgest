-- EWGEST — Rollback da proposta database/proposals/20261221_integracao_omie_api_bidirecional.sql
-- Uso exclusivo em ambiente de homologação/testes após autorização explícita.
-- Remove apenas objetos criados por esta proposta; preserva integralmente a camada de planilhas e tabelas operacionais do EWGEST.

BEGIN;

DROP FUNCTION IF EXISTS public.ew_omie_adquirir_lock_distribuido(uuid, text, text, text, uuid, integer, boolean);
DROP FUNCTION IF EXISTS public.ew_omie_api_status_consultar(uuid, uuid);

DROP TABLE IF EXISTS public.ew_omie_sync_historico;
DROP TABLE IF EXISTS public.ew_omie_ordens_servico_envios;
DROP TABLE IF EXISTS public.ew_omie_pedidos_compra_importados;
DROP TABLE IF EXISTS public.ew_omie_vinculos;
DROP TABLE IF EXISTS public.ew_omie_conexoes;

DELETE FROM public.ew_niveis_permissoes WHERE chave IN ('omie.sincronizar', 'omie.configurar_credenciais');
DELETE FROM public.ew_permissoes_catalogo WHERE chave IN ('omie.sincronizar', 'omie.configurar_credenciais');

COMMIT;
