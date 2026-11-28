# Diagnóstico de paridade da homologação

Antes de executar o roteiro operacional, compare os catálogos de produção e restauração. A consulta usa apenas metadados, sem alterar o banco ou selecionar linhas de negócio. Configure localmente dois serviços PostgreSQL com acesso de leitura ao catálogo (nomes abaixo são exemplos), sem expor credenciais nem publicar snapshots.

```sh
psql "service=ewgest_prod_readonly" -X -A -t -v ON_ERROR_STOP=1 -f scripts/homologacao-catalogo.sql > producao.json
psql "service=ewgest_hom_readonly" -X -A -t -v ON_ERROR_STOP=1 -f scripts/homologacao-catalogo.sql > homologacao.json
node scripts/comparar-catalogos-homologacao.mjs producao.json homologacao.json
```

Saída 0: objetos selecionados coincidem; 1: ausência ou divergência; 2: erro de leitura/entrada. Mesmo saída 0 não certifica dados, índices, constraints, dependências indiretas, Storage, configuração de autenticação ou testes operacionais. Não versionar arquivos JSON gerados. Investigar diferenças antes de sincronizar; não restaurar produção sobre teste sem avaliar dados pessoais, segurança e impacto.

## Evidência em 28/11/2026

Consulta executada nos dois projetos ativos, sem alterações: 26 objetos críticos selecionados; 7 coincidentes, 17 divergentes, 2 ausentes na restauração (ew_rentabilidade_obra_consultar e ew_cancelar_faturamento_financeiro). Divergências incluem tabelas de obras/esquadrias/romaneios, liberação, estoque e faturamento e RPCs de emissão, liberação e faturamento. Diferenças de hash podem ser textuais ou semânticas; exigem revisão. Bloqueada a homologação integrada representativa de produção até alinhar o esquema e as rotinas relevantes. A entrega de materiais à produção coincide no catálogo consultado, mas isso não comprova seu comportamento integrado.

Próximo passo: inventariar migrações, preparar atualização exclusivamente do ambiente de teste, verificar novamente a paridade e executar cenários sintéticos do roteiro. Não executar testes transacionais na produção. Nenhum ajuste do aplicativo ou migração neste PR; reversão por revert do PR.
