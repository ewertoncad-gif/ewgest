# Compatibilidade estrutural do faturamento — tarefa #189

Proposta independente da numeração de romaneios (#186). Não resolve o bloqueio daquele PR nem executa suas funções. Comparação somente leitura: quantidade integer na restauração contra numeric(14,6) em produção; sete campos de cabeçalho ausentes; restrições de empresa, categoria/status e índices ausentes. RLS ativo nos dois ambientes, mas políticas e grants diferentes; este bloco não os altera.

Aplicação: somente em homologação, após verificar backup, revisão, catálogo atual, dependências e autorização do executor. Executar transacionalmente; o script exige tabelas vazias para evitar inventar autoria ou data de registros históricos. Se houver registros, parar e reconciliar. Nenhuma migração automática. Antes de disponibilizar o módulo, revisar RLS, grants, configuração de saídas e RPCs de faturamento/cancelamento.

Recuperação: antes do commit, rollback integral; após commit, restaurar snapshot validado ou preparar migração reversa revisada. Não converter numeric em integer se houver frações, nem descartar metadados de cancelamento. Não executar em produção.

Teste CI: fixture PostgreSQL mínima, sem credenciais externas. Testa armazenamento de 0,750000, área 1,035000 e R$103,50, vínculos entre empresas, índices de duplicidade e estado sintético de cancelamento. Não executa a RPC de cancelamento nem certifica DRE, RLS de usuários ou expedição ponta a ponta.

## Segundo bloco: cancelamento e consulta

A proposta adicional `20261128_proposta_homologacao_cancelamento_financeiro.sql` reproduz a RPC vigente de produção, com lock por obra/categoria, consulta por flags e privilégio SELECT restrito. Não copia TRUNCATE e não habilita emissão legada. Aplicação condicionada ao primeiro bloco, revisão de privilégios e backup; reversão por rollback antes do commit ou snapshot validado após commit. A fixture testa a função real com auxiliares de autorização sintéticos, não comprova sessões Supabase nem isolamento real da implantação. Não valida estorno de romaneio ou reconhecimento de custos. Nenhuma migração aplicada.
