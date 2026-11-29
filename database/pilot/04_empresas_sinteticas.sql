-- Exclusivamente projeto ewgest-restauracao-teste, depois de 01/02/03.
-- Não cria usuários Auth nem abre endpoints; prepara duas empresas artificiais sem alterar a original.
BEGIN;
SET LOCAL lock_timeout='5s'; SET LOCAL statement_timeout='60s';
DO $guard$ BEGIN
 IF (SELECT count(*) FROM public.empresas)<>1 OR EXISTS(SELECT 1 FROM public.usuarios_login) OR EXISTS(SELECT 1 FROM public.obras) OR EXISTS(SELECT 1 FROM storage.objects)
 OR to_regclass('ew_financeiro_interna.rh_funcoes') IS NULL OR (SELECT count(*) FROM public.ew_niveis_acesso)<>10
 OR to_regclass('ew_financeiro_interna.piloto_empresas_sinteticas') IS NOT NULL THEN RAISE EXCEPTION 'Base piloto divergente';END IF;
END $guard$;
CREATE TEMP TABLE piloto_flags_originais ON COMMIT DROP AS SELECT * FROM public.ew_niveis_permissoes;
CREATE TEMP TABLE piloto_niveis_originais ON COMMIT DROP AS SELECT * FROM public.ew_niveis_acesso;
CREATE TABLE ew_financeiro_interna.piloto_empresas_sinteticas(
 empresa_id uuid PRIMARY KEY REFERENCES public.empresas(id),codigo text NOT NULL UNIQUE CHECK(codigo IN('A','B')),criado_em timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE ew_financeiro_interna.piloto_empresas_sinteticas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ew_financeiro_interna.piloto_empresas_sinteticas FROM PUBLIC,anon,authenticated,service_role;
WITH novas AS (
 INSERT INTO public.empresas(nome) VALUES('EWGEST PILOTO SINTETICO A'),('EWGEST PILOTO SINTETICO B') RETURNING id,nome
)
INSERT INTO ew_financeiro_interna.piloto_empresas_sinteticas(empresa_id,codigo) SELECT id,right(nome,1) FROM novas;
INSERT INTO public.ew_niveis_acesso(empresa_id,nivel,nome)
 SELECT e.empresa_id,n.nivel,n.nome FROM ew_financeiro_interna.piloto_empresas_sinteticas e CROSS JOIN piloto_niveis_originais n
 ON CONFLICT(empresa_id,nivel) DO NOTHING;
INSERT INTO public.ew_niveis_permissoes(empresa_id,nivel,chave,permitido)
 SELECT e.empresa_id,n.nivel,c.chave,
 CASE WHEN n.nivel IN(9,10) THEN false
 WHEN c.chave LIKE 'rh.%' THEN n.nivel IN(1,2,8)
 WHEN c.chave LIKE 'ferramentas.%' THEN n.nivel IN(1,2,4)
 ELSE coalesce(o.permitido,false) END
 FROM ew_financeiro_interna.piloto_empresas_sinteticas e CROSS JOIN piloto_niveis_originais n CROSS JOIN public.ew_permissoes_catalogo c
 LEFT JOIN piloto_flags_originais o ON o.nivel=n.nivel AND o.chave=c.chave
 ON CONFLICT(empresa_id,nivel,chave) DO NOTHING;
-- Use only synthetic locations and issuer labels; no real CNPJ.
INSERT INTO public.ew_locais_fisicos(id,empresa_id,nome,ativo)
 SELECT gen_random_uuid(),e.empresa_id,l.nome,true FROM ew_financeiro_interna.piloto_empresas_sinteticas e CROSS JOIN (VALUES('FABRICA TESTE'),('ALMOXARIFADO TESTE'))l(nome);
INSERT INTO public.ew_empresas_faturamento_catalogo(id,empresa_id,nome,ativo)
 SELECT gen_random_uuid(),e.empresa_id,l.nome,true FROM ew_financeiro_interna.piloto_empresas_sinteticas e CROSS JOIN (VALUES('GVG SINTETICA'),('ARTEFAL SINTETICA'))l(nome) ON CONFLICT(empresa_id,nome) DO NOTHING;
DO $verify$ BEGIN
 IF EXISTS(SELECT * FROM piloto_flags_originais EXCEPT SELECT * FROM public.ew_niveis_permissoes) OR EXISTS(SELECT * FROM piloto_niveis_originais EXCEPT SELECT * FROM public.ew_niveis_acesso) THEN RAISE EXCEPTION 'Flags originais alteradas';END IF;
 IF (SELECT count(*) FROM public.ew_niveis_acesso n JOIN ew_financeiro_interna.piloto_empresas_sinteticas p USING(empresa_id))<>20
 OR EXISTS(SELECT 1 FROM public.ew_niveis_permissoes n JOIN ew_financeiro_interna.piloto_empresas_sinteticas p USING(empresa_id) WHERE nivel IN(9,10) AND permitido)
 THEN RAISE EXCEPTION 'Matriz sintética inválida';END IF;
END $verify$;
COMMIT;
