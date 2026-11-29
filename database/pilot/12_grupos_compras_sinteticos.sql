-- Somente piloto evvoqgkldmpesmyyivzt; grupos padrão sintéticos.
-- Inserção de catálogo por migração, sem atribuir autoria a um usuário real.
BEGIN;
SET LOCAL lock_timeout='5s';
DO $guard$
BEGIN
 IF (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas)<>2
 OR (SELECT count(*) FROM ew_financeiro_interna.piloto_empresas_sinteticas p JOIN public.empresas e ON e.id=p.empresa_id WHERE (p.codigo='A' AND e.nome='EWGEST PILOTO SINTETICO A') OR (p.codigo='B' AND e.nome='EWGEST PILOTO SINTETICO B'))<>2
 OR EXISTS(SELECT 1 FROM public.usuarios_login l WHERE NOT EXISTS(SELECT 1 FROM ew_financeiro_interna.piloto_empresas_sinteticas p WHERE p.empresa_id=l.empresa_id))
 THEN RAISE EXCEPTION 'Empresas sintéticas não confirmadas'; END IF;
END $guard$;
INSERT INTO ew_compras_interna.grupos_compra(empresa_id,codigo,nome,ativo)
SELECT p.empresa_id,g.codigo,g.nome,true
FROM ew_financeiro_interna.piloto_empresas_sinteticas p
CROSS JOIN (VALUES ('PERFIS','Perfis'),('ACESSORIOS','Acessórios'),('FERRAMENTAS','Ferramentas'),('EPI','EPI'),('DIVERSOS','Diversos')) g(codigo,nome)
ON CONFLICT(empresa_id,codigo) DO NOTHING;
DO $verify$
BEGIN
 IF (SELECT count(*) FROM ew_compras_interna.grupos_compra g JOIN ew_financeiro_interna.piloto_empresas_sinteticas p ON p.empresa_id=g.empresa_id WHERE g.ativo AND g.codigo IN ('PERFIS','ACESSORIOS','FERRAMENTAS','EPI','DIVERSOS'))<>10
 THEN RAISE EXCEPTION 'Catálogo sintético incompleto ou grupo existente desativado'; END IF;
END $verify$;
COMMIT;
