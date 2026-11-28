-- Consulta somente de catálogo. Não lê linhas de negócio nem grava dados.
-- Executar com psql -X -A -t -v ON_ERROR_STOP=1 -f scripts/homologacao-catalogo.sql
WITH rotinas(nome) AS (
 VALUES ('ew_liberar_plano_corte_revisado'),('ew_liberar_lote_cem'),
 ('ew_confirmar_entrega_producao'),('ew_entregas_pendentes_producao'),
 ('registrar_liberacao_corte_fabrica'),('emitir_romaneio_com_saidas'),
 ('cancelar_romaneio_com_estorno'),('ew_registrar_faturamento_financeiro'),
 ('ew_cancelar_faturamento_financeiro'),('ew_rentabilidade_obra_consultar'),
 ('ew_compras_transferir_locais'),('ew_compras_estornar_transferencia'),
 ('ew_pode'),('ew_exigir_sessao_atual')
), tabelas(nome) AS (
 VALUES ('obras'),('esquadrias'),('liberacoes_corte'),('ew_planos_liberados'),
 ('ew_liberacoes_lotes'),('ew_estoque_obras_movimentos'),('romaneios'),
 ('romaneios_itens'),('saidas_producao'),('ew_obra_faturamentos'),
 ('ew_obra_faturamentos_itens'),('ew_niveis_permissoes')
), entradas AS (
 SELECT 'rpc:'||r.nome AS chave, coalesce((
   SELECT jsonb_agg(jsonb_build_object(
    'argumentos',pg_get_function_identity_arguments(p.oid),
    'hash',md5(pg_get_functiondef(p.oid)),
    'anon',has_function_privilege('anon',p.oid,'EXECUTE'),
    'authenticated',has_function_privilege('authenticated',p.oid,'EXECUTE'))
    ORDER BY pg_get_function_identity_arguments(p.oid))
   FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
   WHERE n.nspname='public' AND p.proname=r.nome AND p.prokind='f'
 ),'null'::jsonb) AS valor FROM rotinas r
 UNION ALL
 SELECT 'tabela:'||t.nome, coalesce((
  SELECT jsonb_build_object('rls',c.relrowsecurity,'force_rls',c.relforcerowsecurity,
   'colunas', (SELECT jsonb_agg(jsonb_build_array(a.attname,format_type(a.atttypid,a.atttypmod),a.attnotnull) ORDER BY a.attname)
    FROM pg_attribute a WHERE a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped),
   'politicas',coalesce((SELECT jsonb_agg(jsonb_build_array(p.policyname,p.permissive,p.roles,p.cmd,md5(coalesce(p.qual,'')),md5(coalesce(p.with_check,''))) ORDER BY p.policyname)
    FROM pg_policies p WHERE p.schemaname='public' AND p.tablename=t.nome),'[]'::jsonb))
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='public' AND c.relname=t.nome AND c.relkind IN ('r','p')
 ),'null'::jsonb) FROM tabelas t
)
SELECT jsonb_object_agg(chave,valor) AS catalogo FROM entradas;
