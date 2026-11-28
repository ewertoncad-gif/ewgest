-- Somente consulta de integridade; executar exclusivamente no projeto piloto.
-- Contagem zero de vínculos não equivale a teste operacional concluído.
SELECT 'esquadrias/obras' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.esquadrias c LEFT JOIN public.obras p ON p.id=c.obra_id WHERE c.obra_id IS NOT NULL
UNION ALL
SELECT 'locais/obras' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.ew_estoques_locais c LEFT JOIN public.obras p ON p.id=c.obra_id WHERE c.obra_id IS NOT NULL
UNION ALL
SELECT 'solicitacoes/obras' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.ew_compras_solicitacoes c LEFT JOIN public.obras p ON p.id=c.obra_id WHERE c.obra_id IS NOT NULL
UNION ALL
SELECT 'cotacoes/solicitacoes' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.ew_compras_cotacoes c LEFT JOIN public.ew_compras_solicitacoes p ON p.id=c.solicitacao_id WHERE c.solicitacao_id IS NOT NULL
UNION ALL
SELECT 'pedidos/obras' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.ew_compras_pedidos c LEFT JOIN public.obras p ON p.id=c.obra_id WHERE c.obra_id IS NOT NULL
UNION ALL
SELECT 'pedidos/cotacoes' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.ew_compras_pedidos c LEFT JOIN public.ew_compras_cotacoes p ON p.id=c.cotacao_id WHERE c.cotacao_id IS NOT NULL
UNION ALL
SELECT 'recebimentos/pedidos' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.ew_compras_recebimentos c LEFT JOIN public.ew_compras_pedidos p ON p.id=c.pedido_id WHERE c.pedido_id IS NOT NULL
UNION ALL
SELECT 'recebimentos/movimentos' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.ew_compras_recebimentos_movimentos c LEFT JOIN public.ew_compras_recebimentos p ON p.id=c.recebimento_id WHERE c.recebimento_id IS NOT NULL
UNION ALL
SELECT 'movimentos/obras' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.ew_estoque_obras_movimentos c LEFT JOIN public.obras p ON p.id=c.obra_id WHERE c.obra_id IS NOT NULL
UNION ALL
SELECT 'lotes/obras' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.ew_liberacoes_lotes c LEFT JOIN public.obras p ON p.id=c.obra_id WHERE c.obra_id IS NOT NULL
UNION ALL
SELECT 'romaneios/obras' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.romaneios c LEFT JOIN public.obras p ON p.id=c.obra_id WHERE c.obra_id IS NOT NULL
UNION ALL
SELECT 'faturamentos/obras' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.ew_obra_faturamentos c LEFT JOIN public.obras p ON p.id=c.obra_id WHERE c.obra_id IS NOT NULL
UNION ALL
SELECT 'itens/faturamentos' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.ew_obra_faturamentos_itens c LEFT JOIN public.ew_obra_faturamentos p ON p.id=c.faturamento_id WHERE c.faturamento_id IS NOT NULL
UNION ALL
SELECT 'itens/esquadrias' AS verificacao, count(*) AS vinculos, count(*) FILTER (WHERE p.id IS NULL OR c.empresa_id IS DISTINCT FROM p.empresa_id) AS inconsistencias FROM public.ew_obra_faturamentos_itens c LEFT JOIN public.esquadrias p ON p.id=c.esquadria_id WHERE c.esquadria_id IS NOT NULL
ORDER BY 1;
