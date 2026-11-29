-- Exclusivamente projeto de homologação evvoqgkldmpesmyyivzt.
-- Colunas verificadas no catálogo da produção em consulta somente leitura.
BEGIN;
DO $guard$ BEGIN
 IF to_regclass('ew_financeiro_interna.piloto_empresas_sinteticas') IS NULL
 OR (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas p JOIN public.empresas e ON e.id=p.empresa_id WHERE (p.codigo='A' AND e.nome='EWGEST PILOTO SINTETICO A') OR (p.codigo='B' AND e.nome='EWGEST PILOTO SINTETICO B'))<>2
 OR EXISTS(SELECT 1 FROM public.tipologias) OR EXISTS(SELECT 1 FROM public.obras)
 OR EXISTS(SELECT 1 FROM storage.objects) THEN RAISE EXCEPTION 'Ambiente não corresponde ao piloto vazio'; END IF;
END $guard$;
ALTER TABLE public.tipologias ADD COLUMN criado_em timestamptz NOT NULL DEFAULT now(),
 ADD COLUMN provisoria boolean NOT NULL DEFAULT false,
 ADD COLUMN quantidade_modulos integer,
 ADD CONSTRAINT tipologias_quantidade_modulos_check CHECK (quantidade_modulos BETWEEN 1 AND 100);
NOTIFY pgrst,'reload schema';
COMMIT;
