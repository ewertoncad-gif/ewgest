-- EWGEST — Rollback versionado da proposta 20261221_integridade_faturamento_obras_arquivadas.sql.
-- Remove apenas os novos triggers, funções e constraint adicionados pela proposta, sem apagar dados ou históricos.
-- Nota: caso deseje restaurar também a versão anterior de ew_inspecionar_reversao_obra e documentos_origem,
-- reaplique database/proposals/20261128_permissoes_rpcs_v462979.sql e a view de 20261128_financeiro_empresarial_v462939.sql.

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.ew_obra_faturamentos_itens') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS ew_faturamento_item_validar_obra ON public.ew_obra_faturamentos_itens;
  END IF;
  IF to_regclass('public.ew_obra_faturamentos') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS ew_faturamento_bloquear_obra_arquivada ON public.ew_obra_faturamentos;
    ALTER TABLE public.ew_obra_faturamentos DROP CONSTRAINT IF EXISTS ew_fk_faturamento_obra_empresa;
  END IF;
END $$;

DROP FUNCTION IF EXISTS public.ew_faturamento_item_validar_obra();
DROP FUNCTION IF EXISTS public.ew_faturamento_bloquear_obra_arquivada();
DROP FUNCTION IF EXISTS public.ew_auditoria_faturamento_obras_arquivadas(uuid);

COMMIT;
