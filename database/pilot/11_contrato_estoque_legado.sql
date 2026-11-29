-- Somente projeto piloto evvoqgkldmpesmyyivzt. Nunca produção.
-- Completa o contrato legado com os tipos e restrições do catálogo oficial.
-- Não inventa dados históricos nem altera políticas, grants ou flags.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $guard$
BEGIN
 IF (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas p JOIN public.empresas e ON e.id=p.empresa_id WHERE (p.codigo='A' AND e.nome='EWGEST PILOTO SINTETICO A') OR (p.codigo='B' AND e.nome='EWGEST PILOTO SINTETICO B'))<>2
 OR EXISTS (SELECT 1 FROM public.usuarios_login l WHERE NOT EXISTS (SELECT 1 FROM ew_financeiro_interna.piloto_empresas_sinteticas p WHERE p.empresa_id=l.empresa_id))
 OR EXISTS (SELECT 1 FROM public.ew_estoque_movimentacoes)
 THEN RAISE EXCEPTION 'Estado piloto divergente; nenhum dado será alterado'; END IF;
END $guard$;
ALTER TABLE public.ew_estoque_movimentacoes
 ADD COLUMN tipo text NOT NULL CHECK (tipo IN ('INVENTARIO_INICIAL','ENTRADA','SAIDA','AJUSTE')),
 ADD COLUMN unidade text NOT NULL CHECK (unidade IN ('M','PC','MT','PR','CJ','KG','UN')),
 ADD COLUMN observacao text NOT NULL DEFAULT '',
 ADD COLUMN criado_por uuid NOT NULL REFERENCES auth.users(id),
 ADD COLUMN criado_em timestamptz NOT NULL DEFAULT now(),
 ALTER COLUMN quantidade_delta SET NOT NULL,
 ADD CHECK (quantidade_delta<>0);
NOTIFY pgrst,'reload schema';
COMMIT;
