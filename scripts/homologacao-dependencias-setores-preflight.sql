-- Preflight somente leitura: executar separadamente em cada ambiente, comparar por assinatura.
SELECT n.nspname esquema,p.proname nome,pg_get_function_identity_arguments(p.oid) args,md5(pg_get_functiondef(p.oid)) hash
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE p.prokind='f' AND n.nspname='public' AND
(p.proname ~ '^ew_(rh_|ferramentas_|compras_|rateio_|dre_|rentabilidade_|registrar_faturamento|cancelar_faturamento|confirmar_entrega|liberar_lote)' OR p.proname IN ('emitir_romaneio_com_saidas','cancelar_romaneio_com_estorno','registrar_liberacao_corte_fabrica'))
ORDER BY 1,2,3;
SELECT n.nspname esquema,c.relname tabela,c.relrowsecurity rls,
 (SELECT count(*) FROM pg_attribute a WHERE a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped) colunas
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE c.relkind IN ('r','p') AND n.nspname='ew_financeiro_interna' AND c.relname ~ 'funcionarios|movimentacoes_industriais|horas_industriais|folhas_industriais|ferramentas|maleta'
ORDER BY 2;
-- Não exportar empresa, usuário ou dados pessoais. bool_or indica se ao menos uma empresa permite;
-- não é matriz individual de empresa e não deve ser usada para provisionar permissões.
SELECT chave,nivel,bool_or(permitido) permitido FROM public.ew_niveis_permissoes
WHERE chave LIKE 'rh.%' OR chave LIKE 'ferramentas.%' GROUP BY chave,nivel ORDER BY chave,nivel;
