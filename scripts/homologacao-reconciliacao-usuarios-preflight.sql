-- Somente leitura, sem identificadores ou dados pessoais na saída.
WITH cadastro AS (
 SELECT l.usuario_id,l.empresa_id,l.ativo,l.excluido_em,l.perfil,l.nivel_acesso,
 u.id AS auth_id,u.banned_until,u.deleted_at,m.usuario_id AS vinculo_id,m.perfil AS vinculo_perfil,m.nivel_acesso AS vinculo_nivel
 FROM public.usuarios_login l
 LEFT JOIN auth.users u ON u.id=l.usuario_id
 LEFT JOIN public.usuarios_empresas m ON m.usuario_id=l.usuario_id AND m.empresa_id=l.empresa_id
), c AS (
 SELECT count(*) cadastros,
 count(*) FILTER(WHERE ativo AND excluido_em IS NULL) ativos,
 count(*) FILTER(WHERE auth_id IS NULL OR deleted_at IS NOT NULL) identidade_ausente_ou_excluida,
 count(*) FILTER(WHERE ativo AND excluido_em IS NULL AND (vinculo_id IS NULL OR perfil IS DISTINCT FROM vinculo_perfil OR nivel_acesso IS DISTINCT FROM vinculo_nivel)) ativos_sem_vinculo_coerente,
 count(*) FILTER(WHERE (NOT ativo OR excluido_em IS NOT NULL) AND vinculo_id IS NOT NULL) inativos_com_vinculo,
 count(*) FILTER(WHERE ativo AND excluido_em IS NOT NULL) excluidos_ativos,
 count(*) FILTER(WHERE ativo AND excluido_em IS NULL AND banned_until>now()) ativos_bloqueados_auth
 FROM cadastro
), v AS (
 SELECT count(*) vinculos_sem_cadastro FROM public.usuarios_empresas m LEFT JOIN public.usuarios_login l ON l.usuario_id=m.usuario_id AND l.empresa_id=m.empresa_id WHERE l.usuario_id IS NULL
), s AS (
 SELECT count(*) sessoes,
 count(*) FILTER(WHERE l.usuario_id IS NULL OR NOT l.ativo OR l.excluido_em IS NOT NULL OR a.id IS NULL OR a.user_id IS DISTINCT FROM e.usuario_id OR a.not_after<=now()) sessoes_incoerentes
 FROM public.ew_sessoes_unicas e LEFT JOIN public.usuarios_login l ON l.usuario_id=e.usuario_id LEFT JOIN auth.sessions a ON a.id=e.sessao_auth_id
)
SELECT c.*,v.*,s.*,CASE
 WHEN identidade_ausente_ou_excluida+ativos_sem_vinculo_coerente+inativos_com_vinculo+excluidos_ativos+ativos_bloqueados_auth+vinculos_sem_cadastro+sessoes_incoerentes>0 THEN 'REVISAR_DIVERGENCIAS'
 WHEN cadastros=0 OR ativos=0 OR sessoes=0 THEN 'SEM_AMOSTRA_COMPLETA'
 ELSE 'SEM_DIVERGENCIAS_NOS_CRITERIOS' END resultado
FROM c CROSS JOIN v CROSS JOIN s;
