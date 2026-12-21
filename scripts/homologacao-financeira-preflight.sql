-- Somente leitura; executar nos dois ambientes separadamente. Não consulta linhas de negócio.
WITH esperado(schema,nome,tipo) AS (VALUES
 ('public','ew_obra_faturamentos','r'),
 ('public','ew_obra_faturamentos_itens','r'),
 ('public','ew_obra_orcamento','r'),
 ('public','ew_precificacao_revisoes','r'),
 ('public','ew_precificacao_revisoes_itens','r'),
 ('public','romaneios','r'),
 ('public','romaneios_itens','r'),
 ('public','esquadrias_saida_config','r'),
 ('public','ew_registrar_faturamento_financeiro','f'),
 ('public','ew_cancelar_faturamento_financeiro','f'),
 ('public','ew_rentabilidade_obra_consultar','f'),
 ('public','ew_rateio_industrial_consultar','f'),
 ('ew_financeiro_interna','titulos','r'),
 ('ew_financeiro_interna','baixas','r'),
 ('ew_financeiro_interna','documentos_origem','v'),
 ('ew_financeiro_interna','classificacao_atual','v'),
 ('ew_financeiro_interna','classificacoes_resultado','r'),
 ('ew_financeiro_interna','consumo_comprovado','v'),
 ('ew_financeiro_interna','reconhecimento_material','r'),
 ('ew_financeiro_interna','rateios_industriais','r'),
 ('ew_financeiro_interna','apropriacoes_obra','r'),
 ('ew_financeiro_interna','fechamentos_dre','r'),
 ('ew_financeiro_interna','exigir_resultado','f')
), atual AS (
 SELECT n.nspname::text schema,c.relname::text nome,c.relkind::text tipo
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 UNION ALL SELECT n.nspname::text,p.proname::text,'f' FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE p.prokind='f'
)
SELECT e.*, EXISTS(SELECT 1 FROM atual a WHERE a.schema=e.schema AND a.nome=e.nome AND a.tipo=e.tipo) presente
FROM esperado e ORDER BY schema,nome;
