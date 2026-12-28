-- Rollback da proposta 20261228_omie_produtos_pendencias.sql
-- ATENÇÃO: executar somente se a tabela ew_omie_produtos_pendencias foi aplicada e aprovada para reversão.
BEGIN;
DROP TABLE IF EXISTS public.ew_omie_produtos_pendencias;
COMMIT;
