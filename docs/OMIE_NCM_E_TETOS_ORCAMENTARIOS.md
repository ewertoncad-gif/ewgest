# Integração EWGEST × OMIE — NCM, Campos Fiscais e Tetos Orçamentários

> **Referência técnica operacional (v46.30.03)** — baseada nos layouts oficiais do OMIE e na API oficial (`https://developer.omie.com.br/service-list/`).

---

## 1. NCM e informações fiscais obrigatórias na importação do OMIE

O EWGEST **não é um sistema fiscal** e **não atribui NCMs ou origens fiscais genéricas automaticamente**. A responsabilidade pela validação tributária permanece na contabilidade e no OMIE.

| Entidade / Operação OMIE | Campos fiscais obrigatórios no OMIE | Pode ficar vazio na importação? | Como o EWGEST trata |
|---|---|---|---|
| **Produtos** (`Omie_Produtos_v1_9_9.xlsx` / `/geral/produtos/` `IncluirProduto`) | **Código NCM (8 dígitos)**, Unidade, Descrição, Código do Produto | **Não** — o OMIE exige NCM de 8 dígitos para criar o produto (ajustável depois via `AlterarProduto` no OMIE) | Prioriza NCM cadastrado nas equivalências (`ew_omie_equivalencias`) ou no item; permite informar **NCM complementar apenas em memória na sessão** (`ncm_esquadrias_sessao`, `ncm_perfis_sessao`, `ncm_acessorios_sessao`) na tela de conferência ou via Planilha Complementar Simplificada. Itens sem NCM confirmado ficam sinalizados e retidos na API sem inventar código. |
| **Serviços / Ordens de Serviço** (`Omie_Servicos_v1_1_0.xlsx`, `Omie_Ordens_Servico_v1_3_2.xlsx`, `/servicos/os/`) | Tributação do Serviço, Código do Serviço Municipal, Código LC116 (ex.: `07.02`), Categoria, Conta Corrente | **Não** na planilha oficial de OS/Serviços | Informados nos parâmetros técnicos da empresa ou em memória da sessão; OS enviada pela API sempre em **etapa `10`** (sem faturamento/NFS-e). |
| **Pedido de Venda — Fabricação** (`Omie_Pedido_Venda_v1_3_9.xlsx`, `/produtos/pedido/`) | Cliente, Produto (já cadastrado com NCM), Quantidade, Preço Unitário, Local de Estoque, Categoria | CFOP e cenário fiscal podem herdar do cadastro/cenário padrão do OMIE | Enviado pela API sempre em **etapa `10`** (sem emissão de NF-e). |
| **Pedido de Compra** (`Omie_Pedido_Compra_v1_1_3.xlsx`) | Fornecedor, Produto, Quantidade, Preço Unitário, Local de Estoque, Categoria, Conta Corrente | Tributos detalhados (ICMS/IPI/PIS/COFINS) são opcionais na importação | Exporta **exclusivamente** pedidos de compra efetivamente aprovados no EWGEST (nunca necessidades de materiais ou cortes de perfis). |

### Como o EWGEST evita duplicidade de cadastros fiscais
1. **Identificador de integração estável:** `codigo_produto_integracao` escopado por obra quando não há equivalência global confirmada (`<COD_OBRA>-<COD_ITEM>`), evitando colisão entre códigos homônimos (ex.: `EA2` de obras diferentes).
2. **Consulta prévia obrigatória:** antes de qualquer `IncluirProduto` / `IncluirProjeto` / `IncluirPedido` / `IncluirOS`, a Edge Function consulta o OMIE (`Consultar*`), distinguindo ausência confirmada de erro transitório/timeout.
3. **Vínculos persistidos + Lock atômico PostgreSQL:** tabela `ew_omie_vinculos` + RPC atômica `ew_omie_adquirir_lock_distribuido` impedem concorrência entre instâncias e preservam registros existentes sem sobrescrevê-los em reenvios.

---

## 2. Tetos orçamentários por categoria (Perfis, Acessórios, Vidros e Outros Insumos)

### Limitação oficial do OMIE
- O OMIE **não possui** planilha oficial de importação nem endpoint de API para importar **tetos orçamentários de gastos por categoria de obra** (ex.: teto de Perfis de Alumínio, teto de Acessórios, teto de Vidros, teto de Outros Insumos).
- **Regra inegociável:** tetos orçamentários de gastos **nunca** devem ser enviados como Pedido de Venda, Ordem de Serviço, Contas a Receber ou Contas a Pagar — pois não são receitas faturáveis nem títulos financeiros já devidos.

### Como o EWGEST disponibiliza essas informações com segurança
1. **Interface (abas Planilhas e API):** exibe o quadro **Orçamento da obra** separando explicitamente **Faturável** (ex.: Fabricação e Instalação) de **Tetos de gastos** (Perfis/Alumínio, Acessórios, Vidros, Outros Insumos).
2. **Planilha de apoio `10_EWGEST_Necessidades_Materiais_e_Compras_<OBRA>.xlsx` (dentro do ZIP e download individual):**
   - Aba **`Tetos_Orcamentarios_Obra`**: lista cada nível/categoria da obra com `Natureza` (`Receita Faturável` vs `Teto Orçamentário de Gasto (Não Faturável)`), `Valor Previsto / Teto (R$)`, `Realizado / Faturado (R$)` e `Saldo Disponível (R$)`, pronta para conferência e lançamento gerencial no controle orçamentário do OMIE.
   - Aba **`Vidros_e_Outros_Insumos`**: consolida vidros e demais insumos movimentados/aprovados ou com teto previsto na obra.
3. **API Direta:** envia apenas os registros suportados oficialmente pelo OMIE (Cliente, Projeto/Obra, Produtos com NCM confirmado, Pedido de Venda etapa 10 e Ordem de Serviço etapa 10), informando explicitamente na interface que tetos de gastos e níveis não faturáveis permanecem fora do envio comercial/fiscal automático.
