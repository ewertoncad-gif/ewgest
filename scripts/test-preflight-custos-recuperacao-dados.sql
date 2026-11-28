-- Somente fixture, compara conteúdo integral das sete tabelas, sem imprimir dados.
SELECT 'obras' AS tabela,count(*) AS linhas,md5(coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text)::text,'[]')) AS hash FROM public.obras t
UNION ALL SELECT 'movimentos',count(*),md5(coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text)::text,'[]')) FROM public.ew_estoque_obras_movimentos t
UNION ALL SELECT 'lotes',count(*),md5(coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text)::text,'[]')) FROM ew_compras_interna.custo_lotes t
UNION ALL SELECT 'evidencias',count(*),md5(coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text)::text,'[]')) FROM ew_compras_interna.lotes_aquisicao_evidencias t
UNION ALL SELECT 'fragmentos',count(*),md5(coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text)::text,'[]')) FROM ew_compras_interna.custo_fragmentos t
UNION ALL SELECT 'eventos',count(*),md5(coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text)::text,'[]')) FROM ew_compras_interna.custo_eventos t
UNION ALL SELECT 'consumos',count(*),md5(coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text)::text,'[]')) FROM ew_compras_interna.custo_consumos_integrados t
ORDER BY 1;
