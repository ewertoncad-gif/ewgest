-- Proposta versionada (NÃO aplicada em produção): amplia o reconhecimento exato do CEM
-- para equivalência segura de código + descrição, identificação automática da modulação única
-- em famílias com múltiplas variações (ex.: SPLITNATV02, EA2/EA5 ESSENCE) e prevenção de duplicidades.
-- Mantém bloqueio rigoroso de códigos locais ^EA[0-9], ambiguidade, conflito histórico e outras empresas.
-- Reversão: restaurar ew_tipologias_interna.par_exato de database/proposals/20261220_tipologia_cem_exata.sql.
BEGIN;
SET LOCAL lock_timeout='3s';

CREATE OR REPLACE FUNCTION ew_tipologias_interna.normalizar_texto_cem(p_texto text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT pg_catalog.btrim(
  pg_catalog.regexp_replace(
   pg_catalog.regexp_replace(
    pg_catalog.regexp_replace(
     pg_catalog.translate(
      pg_catalog.upper(coalesce(p_texto,'')),
      'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ',
      'AAAAAEEEEIIIIOOOOOUUUUC'
     ),
     '[^A-Z0-9]+', ' ', 'g'
    ),
    '\mMODULO[[:space:]]+S\M|\mMODULOS\M', 'MODULO', 'g'
   ),
   '[[:space:]]+', ' ', 'g'
  )
 );
$$;

CREATE OR REPLACE FUNCTION ew_tipologias_interna.par_exato(
 emp uuid, local_obra text, referencia text, texto text, qtd integer
) RETURNS TABLE(t_id uuid,m_id uuid) LANGUAGE sql STABLE SET search_path='' AS $$
 WITH entrada AS (
  SELECT
   pg_catalog.upper(pg_catalog.btrim(coalesce(local_obra,''))) AS local_norm,
   pg_catalog.upper(pg_catalog.btrim(coalesce(referencia,''))) AS ref_norm,
   pg_catalog.btrim(coalesce(texto,'')) AS texto_trim,
   ew_tipologias_interna.normalizar_texto_cem(texto) AS desc_norm,
   coalesce(qtd, ew_tipologias_interna.modulos_explicitos(texto)) AS qtd_efetiva
 ),
 candidatos AS (
  SELECT t.id AS t_id, m.id AS m_id, t.descricao AS t_desc, m.descricao AS m_desc,
         t.quantidade_modulos AS t_qtd, m.quantidade_modulos AS m_qtd, e.desc_norm, e.texto_trim, e.ref_norm, e.qtd_efetiva
  FROM entrada e
  JOIN public.tipologias t
    ON t.empresa_id=emp AND t.tipologia_principal_id IS NULL AND NOT t.provisoria
   AND pg_catalog.upper(pg_catalog.btrim(t.codigo))=e.ref_norm
  JOIN public.tipologias_modulacoes m
    ON m.empresa_id=t.empresa_id AND m.tipologia_principal_id=t.id
  WHERE e.ref_norm<>'' AND e.desc_norm<>''
    AND e.ref_norm<>e.local_norm
    AND e.ref_norm !~* '^EA[0-9]'
    -- Código técnico único na empresa (sem duplicidade de cadastro principal)
    AND NOT EXISTS (
      SELECT 1 FROM public.tipologias x
      WHERE x.empresa_id=emp AND x.id<>t.id AND x.tipologia_principal_id IS NULL AND NOT x.provisoria
        AND pg_catalog.upper(pg_catalog.btrim(x.codigo))=e.ref_norm
    )
    -- Descrição equivalente (direta ou adaptada pela quantidade explícita de módulos da tipologia principal)
    AND (
      ew_tipologias_interna.normalizar_texto_cem(m.descricao)=e.desc_norm
      OR (
        e.qtd_efetiva IS NOT NULL
        AND ew_tipologias_interna.descricao_padronizada(t.descricao, e.qtd_efetiva) IS NOT NULL
        AND ew_tipologias_interna.normalizar_texto_cem(ew_tipologias_interna.descricao_padronizada(t.descricao, e.qtd_efetiva))=e.desc_norm
        AND ew_tipologias_interna.normalizar_texto_cem(m.descricao)=e.desc_norm
      )
    )
    AND (
      ew_tipologias_interna.normalizar_texto_cem(t.descricao)=e.desc_norm
      OR (
        e.qtd_efetiva IS NOT NULL
        AND ew_tipologias_interna.descricao_padronizada(t.descricao, e.qtd_efetiva) IS NOT NULL
        AND ew_tipologias_interna.normalizar_texto_cem(ew_tipologias_interna.descricao_padronizada(t.descricao, e.qtd_efetiva))=e.desc_norm
      )
    )
    -- Quantidade de módulos compatível (nunca deduz de folhas e nunca mistura quantidades divergentes)
    AND (
      SELECT count(DISTINCT n)<=1 AND coalesce(bool_and(n BETWEEN 1 AND 100),true)
      FROM unnest(ARRAY[
        qtd,
        m.quantidade_modulos,
        ew_tipologias_interna.modulos_explicitos(texto),
        ew_tipologias_interna.modulos_explicitos(m.descricao)
      ]) n
    )
    -- Sem outra tipologia principal distinta com a mesma descrição equivalente
    AND NOT EXISTS (
      SELECT 1 FROM public.tipologias x
      WHERE x.empresa_id=emp AND x.id<>t.id AND x.tipologia_principal_id IS NULL AND NOT x.provisoria
        AND ew_tipologias_interna.normalizar_texto_cem(x.descricao)=e.desc_norm
    )
    -- Sem outra modulação equivalente cadastrada na empresa (bloqueia ambiguidade/duplicidade real)
    AND NOT EXISTS (
      SELECT 1 FROM public.tipologias_modulacoes outra_m
      WHERE outra_m.empresa_id=emp AND outra_m.id<>m.id
        AND ew_tipologias_interna.normalizar_texto_cem(outra_m.descricao)=e.desc_norm
    )
    -- Uma autorização anterior, inclusive revogada, nunca é contornada
    AND NOT EXISTS (
      SELECT 1 FROM ew_tipologias_interna.regras_cem r
      WHERE r.empresa_id=emp AND ew_tipologias_interna.normalizar_texto_cem(r.descricao_origem)=e.desc_norm
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.esquadrias esq
      WHERE esq.empresa_id=emp AND ew_tipologias_interna.normalizar_texto_cem(esq.descricao)=e.desc_norm
        AND (esq.modulacao_id<>m.id OR esq.tipologia_id<>t.id)
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.classificacoes_tipologias_auditoria a
      WHERE a.empresa_id=emp AND ew_tipologias_interna.normalizar_texto_cem(a.descricao_origem)=e.desc_norm
        AND a.modulacao_id<>m.id
    )
 )
 SELECT c.t_id, c.m_id
 FROM candidatos c
 -- Só vincula automaticamente quando exatamente 1 modulação da família corresponde (zero ambiguidade/duplicidade)
 WHERE (SELECT count(*) FROM candidatos)=1;
$$;

REVOKE ALL ON FUNCTION ew_tipologias_interna.normalizar_texto_cem(text),
 ew_tipologias_interna.par_exato(uuid,text,text,text,integer) FROM PUBLIC,anon,authenticated;

COMMIT;
