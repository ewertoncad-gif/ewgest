# Roteiro de homologação operacional — GVG

Status: proposta de execução, não evidência de aprovação. Complementa as suítes automatizadas das versões 46.29.94–96. Executar apenas em ambiente isolado, com dados fictícios; não criar obras, usuários ou movimentações na produção para testar.

## Pré-condições e segurança

- Registrar SHA do aplicativo, versão exibida, identificação do projeto de homologação (sem credenciais), migrações instaladas e data da última restauração testada.
- Usar projeto de banco e autenticação distintos da produção, credenciais próprias e nenhuma chave privilegiada no navegador. Não copiar dados pessoais de RH ou clientes.
- Criar duas empresas fictícias A/B, oito contas por empresa conforme níveis 01–08, dois dispositivos para sessão substituída e dois galpões. Conferir que flags configuradas, e não somente o número do nível, governam cada ação.
- Confirmar RLS, permissões das RPCs, isolamento do Storage, logs de auditoria e backup restaurável. Não usar credenciais de administrador para provar bloqueios de usuários comuns.
- Registrar cada cenário com ator, empresa, horário, SHA, operação, identificadores de teste, resultado esperado/obtido e evidência sanitizada.

## Caso numérico reproduzível H01

Fixture proposta: obra A1, estoque empresarial A, galpões AFOGADOS/IMBIRIBEIRA; 4 esquadrias idênticas de 2 m² cada. Contrato fictício R$ 10.000, fabricação R$ 4.000, instalação R$ 2.000, material e demais parcelas R$ 4.000. Para efeito deste cenário, a categoria única de 8 m² resulta em R$ 500/m² de fabricação e R$ 250/m² de instalação. Material de teste: 10 barras de 6.000 mm, R$ 100 por barra, sem frete/descontos/impostos adicionais. Custos complementares devem ser lançados separadamente, sem duplicar o custo do material. Ajustar os pré-requisitos do cadastro para tornar a fixture válida.

| ID | Operação | Critério de aceite |
|---|---|---|
| H01-01 | Solicitar, cotar, aprovar pedido de 10 barras para estoque empresarial | Compromisso de R$ 1.000, sem entrada física; fornecedor e histórico preservados. |
| H01-02 | Receber 6 barras; repetir a mesma chave de operação; receber 4 | Saldos 6 e depois 10, nunca 16; pedido atendido sem duplicidade financeira; compromisso/realizado conciliados conforme regra vigente. |
| H01-03 | Transferir 4 barras para A1/AFOGADOS | Origem 6, destino 4, valor transferido R$ 400; custo total de materiais da empresa permanece R$ 1.000. |
| H01-04 | Transferir 1 barra de A1 para estoque empresarial e estornar na ordem inversa | Antes do estorno da transferência de retorno: A1 3, empresa 7; depois: A1 4, empresa 6. Estorno da transferência anterior deve ser bloqueado se houver dependência ativa. |
| H01-05 | Liberar 2 esquadrias completas | 4 m² liberados; componentes isolados rejeitados; saldo de 2 esquadrias. |
| H01-06 | Registrar consumo/saída para fabricação de 2 barras conforme regra vigente, registrar produção e expedir 2 esquadrias | Material debitado exatamente uma vez: A1 2 barras remanescentes. Produção e expedição não excedem liberação nem duplicam consumo. Romaneio identifica motorista/placa e fábrica. |
| H01-07 | Faturar fabricação de 4 m² e instalação de 2 m² | R$ 2.000 e R$ 500 respectivamente; saldo a faturar das duas parcelas R$ 3.500. Não abater novamente o custo de material. |
| H01-08 | Apropriar horas pelo RH, custos industriais e outras despesas reais fictícias | Conciliação por fábrica/obra e período; DRE distingue faturamento, custo apropriado e projeção. Valor de estoque não deve virar despesa duplicada. |
| H01-09 | Estornar faturamento de instalação, expedição, consumo e liberação na ordem de dependência permitida | Histórico preservado e saldos restaurados por operação. Uma tentativa fora de ordem não altera nenhuma tabela. Não estornar movimentação usada por outra ativa. |
| H01-10 | Tentar executar as operações com empresa B, nível sem flag, sessão substituída e usuário inativo | Nenhum registro ou custo da A deve ser consultado/alterado indevidamente, inclusive via chamada direta de RPC. |

## Casos complementares obrigatórios

| ID | Verificação | Critério de aceite |
|---|---|---|
| H02 | Transferência obra–obra e transferência entre galpões | Romaneio correto, origem e destino conciliados, estorno retorna ao local original. |
| H03 | Duas sessões concorrentes recebem o saldo final do mesmo pedido | Sem excesso de recebimento; apenas operações compatíveis com o saldo são aceitas. |
| H04 | Duas sessões disputam o último saldo de estoque e número de romaneio | Sem estoque negativo ou duplicação do número dentro do escopo da obra. |
| H05 | Recarregar página, reenviar e interromper conexão durante operações críticas | Idempotência, mensagens claras, histórico consistente, nenhuma escrita parcial. |
| H06 | Oito níveis, consulta geral, consulta sem financeiro, nível 08 e flags alteradas | Restrições coerentes no menu, acesso direto, consultas e RPCs; relatório financeiro não vaza por exportação. |
| H07 | Ferramentas: furadeira com bateria, carregador e maleta; entrega parcial e devolução incompleta | Romaneio discrimina componentes, custódia e pendências; assinatura/recebimento e estorno rastreáveis. |
| H08 | RH: horas, folha, rateio entre fábricas e estorno | RH responsável pelos lançamentos; custo não duplicado na DRE. |
| H09 | Carga fictícia de 10 obras simultâneas e pesquisa/relatórios | Registrar tempos p50/p95, erros, tamanho do dataset e dispositivo; acordar limites com responsáveis antes de liberar. |
| H10 | Restauração de backup e retorno à versão anterior em ambiente isolado | Restaurar dados e autenticação conforme procedimento validado; registrar RPO/RTO obtidos. |
| H11 | Importação CEM, reimportação, equivalências, modulações e material desmarcado | Sem duplicação, sem perda de histórico, sem inclusão de itens desmarcados. |
| H12 | Transferências físicas com motor de custo real e falha transacional | Conferir valor conservado, razão de estoque, DRE e rollback no mesmo banco; teste separado com mock não comprova esta integração. |

## Responsabilidade proposta e aceite

- Técnico: importação CEM, liberação completa e expedição.
- Almoxarifado: recebimento, transferências, ferramentas e estornos autorizados.
- Compras: solicitações, cotações, pedidos e divergências.
- RH: horas, folha e pendências de funcionário.
- Financeiro: conciliação, faturamento, custos, rentabilidade e DRE.
- Administração: isolamento, permissões, backup, restauração e implantação.

Responsáveis nominais e datas serão definidos pela GVG. Status por cenário: NÃO EXECUTADO / APROVADO / REPROVADO / BLOQUEADO. Nenhum cenário passa apenas por existir uma suíte automatizada semelhante.

**Bloqueio de implantação:** qualquer falha de autorização, integridade, duplicidade, saldo, faturamento, restauração ou exposição de dados impede a entrada em produção. Aprovação automatizada não substitui homologação de navegador autenticado nem aceite operacional dos setores. Não alterar dados reais para corrigir um teste.
