# Gate de implantação piloto GVG — custos e recuperação

## Evidências de 28/11/2026
- Projeto de homologação ativo (ACTIVE_HEALTHY), sem confirmação de restauração recente.
- Consulta agregada `scripts/homologacao-conciliacao-custos-preflight.sql` executada somente em homologação: 0 movimentos, 0 lotes ativos e 0 consumos integrados. Resultado SEM_AMOSTRA_COMPLETA, não aprovação.
- Workflow `.github/workflows/backup.yml` configura dump de papéis, esquema e dados, criptografia AES256, verificação de leitura do arquivo e retenção de 30 dias. A configuração não comprova execução recente ou restauração. A interface disponível não lista as execuções agendadas/push; nenhuma cópia foi baixada ou restaurada. Verificar no Actions do repositório e no painel Supabase, sem compartilhar segredos.
- PR #186 permanece bloqueado; não executar sua migração.

## Critérios mínimos para o piloto
1. Identificar backup da homologação anterior às mudanças: ambiente de origem, data/hora, execução concluída, artefato criptografado não expirado e responsável pela chave. Confirmar escopo de Auth e objetos do Storage separadamente; dump SQL não inclui necessariamente arquivos.
2. Restaurar em destino isolado autorizado, sem sobrescrever produção ou a homologação atual. Conferir schema, funções, ACL, RLS, contagens e fluxos essenciais; documentar tempo de recuperação e perda aceitável acordados com responsável. Nenhuma restauração realizada nesta etapa.
3. Aprovar PRs #190/#191/#192 no escopo real; resolver o gate #186 pelos meios autorizados. Comparar catálogo e dependências, sem copiar flags automaticamente.
4. Executar uma obra sintética: 10 barras a R$100; receber 6+4, transferir 4 e devolver 1, consumir 2, verificar conservação de R$1000, custo reconhecido R$200 quando houver evidência e faturamento correspondente. Confirmar que transferência não gera novo custo; estorno preserva histórico e restaura saldo correto. Em seguida, faturar e cancelar respeitando lastro, conciliar DRE e rentabilidade. Valores são critérios de ensaio, não dados GVG.
5. Executar o preflight antes/depois, exigindo amostra não vazia e zero divergências nos critérios. Verificar explicitamente estornos parciais e vínculos entre empresas, lotes e movimentos; o diagnóstico não prova todos os fluxos e não substitui testes de RPC, permissões ou conciliação de títulos.
6. Validar oito níveis com contas sintéticas, sem alterar configurações atuais; registrar os impedimentos dos níveis 05/06 para DRE. Obter aceite dos responsáveis antes de piloto com dados reais. Se houver falha, interromper implantação, preservar evidências e seguir recuperação autorizada.

Este PR contém apenas consulta de leitura e documentação, sem alteração de aplicação ou banco. Reversão: remover arquivos via revert; nenhuma migração a reverter.

## Ensaio automatizado de conciliação e recuperação

O workflow `homologacao-preflight-custos.yml` executa um banco PostgreSQL 17 descartável sem segredos do Supabase. A fixture reproduz a fórmula de fragmentos do catálogo e a consulta versionada, verifica amostra vazia, aquisição de 10 barras por R$ 1.000,00, consumo de 2 por R$ 200,00 e saldo de R$ 800,00. Casos negativos: evidência fiscal divergente, lacuna de fragmento, quantidade de consumo divergente, galpão incorreto, vínculo cruzado e estorno simulado. O script gera dump custom e restaura em outro banco descartável, repete os testes e compara resultado agregado. Não valida RPCs de compra/transferência, custos de eventos individualmente, ACL do backup (no-acl), Auth, Storage ou recuperação do projeto real. Não constitui comprovação de backup recente do Supabase. Nenhuma migração ou operação do PR #186 foi executada. Aguardando CI.

## Conferência dos eventos de custo

A função vigente `custo_mover_fragmento` calcula os centavos pela diferença entre arredondamentos nos limites do intervalo movimentado. O preflight agora verifica a mesma fórmula para cada evento ativo, a existência do fragmento e do lote e os limites da quantidade. Acrescidos casos de diferença de um centavo e referência de origem inválida; a fixture contém a consulta atualizada. Não altera o motor de custos, flags, dados ou schema. O estado sem amostra continua não aprovado. Recuperação sintética e CI ampliado ainda pendentes; a recuperação do backup real continua sem comprovação. PR #192: 33/33; #186 bloqueado. Nenhuma migração executada.

## Correção do CI e ensaio de estorno encadeado

Execução 46164732661 falhou antes dos testes: apt não encontrou postgresql-client-17. Corrigido workflow para usar pg_dump, pg_restore e psql do próprio serviço PostgreSQL 17, sem instalar cliente externo. Corrigido também delimitador SQL do caso de um centavo. O arquivo test-preflight-custos-fluxo.sql contém duas funções vigentes de homologação, custo_mover_fragmento e custo_estornar_evento, obtidas por leitura do catálogo. Testa transferência de 3 barras entre obras, consumo de uma delas, idempotência, bloqueio de estorno da transferência enquanto houver consumo dependente, estornos na ordem correta e retorno de R$800 ao estoque de origem, sem alterar o total do lote. O vínculo físico de consumo/estorno é simulado; não testa RPCs de transferência, autorização, recebimento nem gatilhos reais. Executa antes e depois da restauração sintética. CI pendente; nenhum banco Supabase foi modificado. Não executa operação bloqueada do PR #186. Backup real ainda não comprovado.

## Recuperação ampliada: conteúdo e autorização

O ensaio agora preserva ACL no dump, testa RLS e permissões de leitura/negação em dois papéis sintéticos e compara contagens e hashes das sete tabelas de amostra, além do resultado agregado. Os papéis são criados no servidor descartável antes do dump, e o segundo banco está no mesmo servidor; não prova recuperação de papéis globais, Auth, Storage, propriedade de objetos (no-owner), nem backup do Supabase. A comparação de conteúdo usa hash apenas como conferência de igualdade em amostra sintética, não como assinatura de segurança. CI da revisão anterior ainda em execução/na fila na última consulta. Não executa operações do PR #186, não altera flags ou bancos Supabase. Piloto permanece condicionado a evidência de recuperação real e homologação operacional.
