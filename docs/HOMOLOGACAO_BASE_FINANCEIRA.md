# Sincronização financeira da homologação — tarefa #189

Inventário de 28/11/2026, por leitura dos catálogos. Das 14 funções selecionadas anteriormente, somente a emissão de faturamento existe na homologação (definição divergente). As outras 13 não são independentes. Há ainda tabelas, views e funções auxiliares no esquema privado financeiro; o inventário das 14 funções não representa a totalidade do módulo. Não transportar dados reais.

| Bloco | Dependência / função a habilitar |
|---|---|
| 1 — base privada | titulos, baixas; nenhuma RPC pública |
| 2 — origem e autorização | documentos_origem, exigir, origem_conferir, exigir_resultado; verificar flags de despesas e compras, sem sobrescrever níveis |
| 3 — faturamento | PR #190, configuração legada de folhas, RPC de emissão e cancelamento, gatilhos e lastro PR #191 |
| 4 — resultados | resultados_gerenciais, consumo_comprovado, classificacoes_resultado/classificacao_atual, reconhecimento_material; DRE consultar/classificar/reconhecer/estornar |
| 5 — rateio | rateios_industriais, rateios_lotes, peso_liberacao, conservação de custos; quatro RPCs de rateio |
| 6 — rentabilidade | apropriacoes_obra, conciliadas com os títulos, DRE e rateio |
| 7 — fechamento | fechamentos_dre e duas RPCs de fechamento, somente após validação dos anteriores |

A base proposta extrai a estrutura de títulos e baixas da v46.29.39, conferida nas colunas, constraints e índices vigentes de produção. Diferenças deliberadas: revogação explícita de acesso direto de service_role e demais papéis de API; motivos de cancelamento e estorno explicitamente NOT NULL na condição do CHECK, pois UNKNOWN não rejeita uma linha em PostgreSQL. Não há alteração de flags, funções públicas, dados, ou operação do PR #186.

Teste em PostgreSQL descartável: vínculos entre empresas, origem ativa duplicada, centavos, motivos e RLS/privilégios. Não testa baixa superior ao saldo ou cancelamento de título com baixa ativa por RPC, nem DRE. Aplicação exige verificação de dependências, autorização, backup/restauração e teste de integração. Recuperação: rollback da transação antes de commit; após commit, não remover esquema se houver dados/dependências; restaurar snapshot validado ou migração reversa revisada. Nenhuma alteração em Supabase foi executada.

## Segundo bloco: origens documentais e baixas

`20261128_proposta_homologacao_origens_baixas.sql` usa as sete funções vigentes extraídas do catálogo de produção (somente leitura), a view de origem com referências qualificadas e ACL explícita. Cinco RPCs públicas ficam restritas a authenticated; dois auxiliares e a view ficam privados. A homologação já possui as colunas examinadas de despesas e notas de estoque; faturamentos ainda carecem dos sete campos tratados pelo PR #190. Não aplicar até validação dessa dependência e revisão de triggers e permissões. A fixture reaproveita o cenário sintético de contas a pagar/receber, origem cancelada, duplicidades, baixa acima do saldo, estorno e acesso cruzado; testa chamada de consulta como authenticated. Não certifica autenticação real, RLS completa nem concorrência de baixa. Nenhuma permissão configurada de usuários foi alterada. Recuperação: rollback antes do commit; após aplicação, restauração validada ou reversão específica sem eliminar títulos/baixas históricos.

## Terceiro bloco: DRE e reconhecimento de custos

Proposta `20261128_proposta_homologacao_dre_custos.sql`: duas tabelas privadas, duas views e cinco funções vigentes (quatro RPCs e auxiliar interno). A view de consumo exige evidência de aquisição, custo integrado, eventos de consumo e ausência de estorno. Comparação de catálogo das oito fontes de custo/liberação: nenhuma coluna ausente; `ew_estoque_obras_movimentos.quantidade_delta` é numeric(14,3) em produção e numeric na homologação; não converter sem avaliar histórico. Paridade de colunas não comprova constraints, dados, funções ou custos reais. O ensaio usa a base de títulos proposta, evidências sintéticas e auxiliares de sessão/permissão simulados; valida classificação, idempotência, reconhecimento limitado ao custo, incompatibilidade de fatura e estorno. Ainda não testa integração operacional de compras e produção. A rodada anterior falhou na consulta de privilégio de tabela por nome como authenticated (esquema inacessível); corrigido o teste para capturar insuficiência de privilégio numa tentativa de SELECT, sem alterar ACL. Rateio industrial, rentabilidade e fechamento dependem desta etapa; permanecem pendentes. Não aplicar no Supabase até homologação autorizada e revisão de recuperação.
