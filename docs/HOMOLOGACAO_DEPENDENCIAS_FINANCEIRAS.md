# Homologação GVG — dependências financeiras e expedição

Diagnóstico de 28/11/2026. Produção consultada somente por catálogo; nenhuma migração aplicada.

## Evidência

O preflight `scripts/homologacao-financeira-preflight.sql` encontrou 23/23 objetos selecionados na produção e 8/23 na restauração. São ausentes 15 objetos: 11 no esquema interno financeiro, a configuração física legada de saídas de esquadrias e as três RPCs de cancelamento financeiro, rateio industrial e rentabilidade. Presença de um objeto não comprova definição, privilégios, constraints ou comportamento idêntico.

## Ordem de reconciliação proposta

| Bloco | Referência versionada | Gate |
|---|---|---|
| Numeração e expedição | PR #186, proposta 20261125_numeracao_romaneios_por_obra_v4627.sql | Ensaio de duas obras, agrupamento, reserva de números cancelados, histórico e permissões; expedição por RPC real. |
| Faturamento | 20261128_faturamento_flexivel_v462937.sql | Antes: completar configuração de saída, esquema de cabeçalho/itens, revisões de preços e cancelamento; validar composição, m² e limites contratuais. |
| Financeiro empresarial | 20261128_financeiro_empresarial_v462939.sql | Títulos, baixas, origem, isolamento e duplicidade. |
| Resultados | 20261128_resultados_gerenciais_v462940.sql | Conciliação de consumo e faturamento por competência. |
| DRE | 20261128_dre_classificacao_v462941.sql | Reconhecimento de custo, classificação e estornos. |
| Rateio | 20261128_rateio_industrial_v462942.sql | Apropriação industrial sem dupla contagem. |
| Rentabilidade | 20261128_apropriacao_obras_v462966.sql | Apropriação de instalação/despesas, classificação e estornos. |
| Fechamento | 20261128_fechamento_dre_v462969.sql | Fechamento por competência e snapshots. |

Os arquivos acima são referências para investigação, **não** uma sequência pronta para reaplicação. Conferir dependências e migrações intermediárias v46.29.38–.69, autorização e correções posteriores até .92; não copiar dados de produção nem recriar funções de segurança com stubs.

## Integridade do ensaio

A interpolação antiga com String.replace e replacement string corrompia delimitadores com cifrões. O teste Node versionado preserva o texto por concatenação literal e verifica uma transação externa, delimitadores e rollback final. Foi reproduzido o defeito e verificada a preservação literal sem execução de SQL. O ensaio operacional continua bloqueado pelo executor; não confundir análise estática com execução PostgreSQL. Nenhuma nova migração foi aplicada. Não integrar o PR #186 enquanto faltar validação operacional.

## Cenário financeiro a executar após os gates

Obra sintética: duas esquadrias de 1,38 m² (2,76 m² total), composição 50% marco/50% duas folhas. Expedir três folhas: 1,035 m²; faturar fabricação a R$ 100/m²: R$ 103,50; tentar excesso e duplicidade; tentar estornar expedição com fatura ativa (bloquear); cancelar faturamento via RPC real, estornar saída e conferir recomposição do saldo. Repetir 40% folha + 10% vidro: 0,69 m², R$ 69,00. Registrar custos fictícios e conciliar DRE/rentabilidade sem dupla apropriação. Esses valores são critérios esperados, não resultados obtidos.
