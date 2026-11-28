# Homologação operacional GVG — roteiro de aceitação

**Ambiente obrigatório:** banco e aplicação de homologação atualizados para a mesma versão. Nunca inserir compras, notas, custos, romaneios, faturamentos ou dados fictícios em produção. O banco de restauração consultado tem schema desatualizado; a execução automatizada usa PostgreSQL descartável.

## Cenário controlado

Obra sintética com esquadria de 1 m², fabricação contratada de R$ 1.000 e instalação de R$ 200. Pedido de dez barras de R$ 100, recebimentos de seis e quatro barras, transferência de quatro da Imbiribeira para Afogados, consumo de duas. O valor em estoque deve passar de R$ 600 para R$ 1.000, permanecer R$ 1.000 na transferência e cair para R$ 800 após consumo. Material atribuído à obra: R$ 200. Receita de fabricação: R$ 1.000. Diferença R$ 800 **antes dos demais custos**; não chamar de lucro líquido.

| Etapa | Critério de aceite | Cobertura |
|---|---|---|
| Solicitação, cotação e pedido | Quantidades e preços coerentes, aprovar sem duplicar compromisso | Teste manual na aplicação |
| Recebimento parcial | 6 + 4 barras, saldo pendente 4 e depois 0; valor R$ 600 e R$ 1.000 | Fixture de entradas e resumo real; RPC/interface de recebimento pendentes |
| Transferência | Quatro barras; custo total inalterado; repetir mesma operação sem duplicar | Função interna real de fracionamento, movimentos físicos simulados |
| Liberação e consumo | Duas barras consumidas; saldo valorizado R$ 800; custo R$ 200 na obra | Função interna real e relatório real, liberação simulada |
| Romaneio | Sem expedição não faturar; após expedição, atribuição à fábrica correta | Faturamento real; romaneio simulado |
| Faturamento | R$ 1.000; respeitar limite e m²; instalação separada | RPC real e testes específicos existentes |
| Rentabilidade | Receita menos material = R$ 800 antes de mão de obra e demais custos | Relatório real; DRE completa a validar com RH, rateio e despesas |
| Estorno | Bloquear transferência com consumo dependente; cancelar faturamento sem alterar custo físico; desfazer consumo antes da transferência | Funções reais de custo e faturamento; movimentos físicos simulados |
| Perfis e empresas | Outra empresa e ausência de flag não podem consultar valores | Autorização simulada no SQL; autenticação real e interfaces pendentes |

## Critérios de liberação da implantação

- [ ] Sincronizar o schema de homologação e configurar usuários de teste nos níveis 01–08.
- [ ] Reexecutar o cenário pela aplicação e pelos RPCs operacionais reais, sem inserções diretas.
- [ ] Testar duas sessões concorrentes de recebimento, transferência, liberação e faturamento.
- [ ] Conferir saldo físico, custo, títulos, apropriações, faturamento e estornos sem duplicidade.
- [ ] Testar recebimento parcial, NF/estorno, permissões revogadas, dispositivos e navegadores.
- [ ] Validar os relatórios com RH, almoxarifado, compras, produção e financeiro.
- [ ] Confirmar deploy no domínio público e versão exibida; aprovar piloto com dados reais e backup/restauração testados.

O teste automatizado integrado não substitui a homologação da aplicação e não deve ser executado contra o banco de produção. As funções de fracionamento/estorno e a view de saldo foram capturadas do catálogo da 46.29.92; se mudarem, atualizar a fixture e revalidar. Os demais RPCs são carregados das migrações versionadas.
