# Integração EWGEST → OMIE via Planilhas Oficiais de Importação

**Status:** `implementado — aguardando validação` (SQL em `database/proposals/` — **não aplicado em produção**)  
**Branch:** `gemini/integracao-omie-planilhas`

---

## 1. Divisão de responsabilidades entre os sistemas

| Sistema | Papel oficial |
|---|---|
| **EWGEST** | Controle técnico (CEM, tipologias, modulações, esquadrias), estoque físico por galpão/obra, fabricação/liberações de corte, expedição/romaneios, compras operacionais e acompanhamento gerencial. |
| **OMIE** | Operações financeiras e fiscais oficiais: emissão de NF-e/NFS-e, faturamento fiscal, pedidos de venda/remessa, contas a receber, contas a pagar, conciliação bancária e contabilidade. |

A integração funciona por **geração automática de planilhas `.xlsx` por obra**, preservando o **formato original exigido pelo OMIE**, sem necessidade de edição ou preenchimento manual no Excel.

---

## 2. Auditoria dos cadastros existentes no EWGEST e lacunas identificadas

A leitura direta do código (`app.html`, `assets/*.js`) e das migrações (`database/`, `supabase/`) confirmou o estado real dos cadastros existentes hoje:

### 2.1 O que o EWGEST já possui
| Entidade / Tabela no EWGEST | Campos existentes aproveitáveis para o OMIE |
|---|---|
| `obras` | `id`, `empresa_id`, `codigo`, `nome`, `cliente` (texto livre), `situacao`, `prazo_previsto`, `cadastro_manual` |
| `empresas` / `ew_empresas_faturamento_catalogo` | `id`, `nome`, `ativo` (empresas de faturamento usadas no orçamento da obra) |
| `ew_obra_orcamento` / `ew_obra_orcamento_niveis` | `linha`, `nivel_nome`, `empresa_faturamento_nome`, `categoria_base`, `valor`, `percentual`, `faturar` |
| `esquadrias` / `tipologias` / `tipologias_modulacoes` | `codigo`, `descricao`, `localizacao`, `largura_mm`, `altura_mm`, `quantidade`, `qtd_liberada`, `qtd_fabricada`, `rotulo_tipologia_relatorio`, `quantidade_modulos` |
| `ew_precificacao_revisoes` / `_itens` / `_categorias` | `categoria_nome_snapshot`, `area_m2`, `quantidade`, `fabricacao_centavos`, `instalacao_centavos`, `preco_base_m2_centavos` |
| `ew_obra_faturamentos` / `ew_obra_faturamentos_itens` | `categoria` (`fabricacao`, `instalacao` etc.), `data_faturamento`, `numero_documento`, `valor_total`, `status`, `observacoes`, itens (`esquadria_id`, `quantidade`, `area_m2`, `valor_total`) |
| `romaneios` / `romaneios_itens` | `numero`, `data_saida`, `motorista`, `placa`, `status`, `observacoes`, itens (`codigo`, `descricao`, `localizacao`, `medida`, `quantidade`, `unidade`, `area_m2`, `tipo_saida`, `componente_nome`, `equivalente_expedido`) |
| `ew_fornecedores` | `id`, `empresa_id`, `nome`, `ativo` |
| `ew_obra_despesas` / `ew_obra_despesas_itens` | `categoria`, `fornecedor` (texto), `numero_documento`, `data_documento`, `valor`, `origem` (`nfe_xml` / `manual`), `chave_nfe`, `status`, itens (`codigo_fornecedor`, `descricao`, `unidade`, `quantidade`, `valor_unitario`, `valor_total`) |
| `ew_locais_fisicos` / `ew_compras_locais_empresa` | `id`, `nome`, `ativo` |
| `ew_perfis` / `ew_acessorios` / `ew_insumos_catalogo` | `codigo`, `descricao`, `fabricante`, `linha`, `unidade`, `comprimento_comercial_mm` |

### 2.2 Informações faltantes no EWGEST (exigidas pelo OMIE)

O levantamento identificou **zero colunas fiscais** nos cadastros atuais de `obras`, `ew_fornecedores`, `tipologias` e `ew_perfis`/`ew_acessorios` (não há CNPJ/CPF, Razão Social, Inscrição Estadual, Endereço/CEP, NCM, CFOP, Origem da Mercadoria, Conta Corrente OMIE nem Categoria OMIE):

| Lacuna no EWGEST | Onde o OMIE exige | Solução adotada (sem alterar tabelas legadas) |
|---|---|---|
| **CNPJ / CPF, Razão Social, Nome Fantasia, IE, Endereço, CEP, UF, E-mail e Telefone do Cliente da Obra** | `Clientes e Fornecedores`, `Pedido de Venda`, `Remessa de Produto`, `Contas a Receber` | Cadastro complementar por obra em `ew_omie_obras_dados` (identificação preferencial por **CNPJ/CPF**, evitando falhas de acentuação no OMIE). |
| **CNPJ / CPF, Razão Social, IE e Dados Cadastrais dos Fornecedores** | `Clientes e Fornecedores`, `Contas a Pagar`, `Pedido de Compra` | Cadastro complementar por fornecedor em `ew_omie_fornecedores_dados`. |
| **Categoria financeira exata do OMIE** (receita, remessa, compra, despesa) | Obrigatório em `Pedido de Venda`, `Remessa`, `Contas a Receber`, `Contas a Pagar` e `Pedido de Compra` | Padrões da empresa em `ew_omie_config_empresa` + tabela de equivalência `ew_omie_equivalencias` (`categoria_faturamento`, `categoria_despesa`). |
| **Conta Corrente exata do OMIE** | Obrigatório em `Contas a Receber`, `Contas a Pagar` e `Pedido de Compra` | Padrão da empresa em `ew_omie_config_empresa` + override opcional por obra ou por empresa de faturamento. |
| **Local de Estoque exato do OMIE** | Obrigatório em `Pedido de Venda`, `Remessa de Produto`, `Pedido de Compra` e `Produtos` | Padrão da empresa em `ew_omie_config_empresa` + equivalência por galpão em `ew_omie_equivalencias` (`local_estoque`). |
| **Código de Produto OMIE, NCM, Unidade OMIE e Origem da Mercadoria** | Obrigatório em `Produtos`, `Pedido de Venda`, `Remessa de Produto` e `Pedido de Compra` | Padrões da empresa (`codigo_produto_fabricacao`, `codigo_produto_instalacao`, `ncm_esquadria_padrao`, `origem_mercadoria_padrao`) + equivalências por tipologia/categoria em `ew_omie_equivalencias`. |
| **Número de Parcelas e Data de Vencimento** | Obrigatório em `Pedido de Venda` (parcelas), `Contas a Receber` e `Contas a Pagar` (data de registro + vencimento) | Prazo/parcelas padrão por obra/empresa + cálculo automático com regra explícita de unicidade do OMIE. |
| **Projeto / Departamento OMIE por obra** | Opcional altamente recomendado para DRE e centro de custo por obra no OMIE | Campo `omie_projeto_nome` / `omie_departamento` por obra (padrão sugerido: `codigo - nome` da obra). |

---

## 3. Equivalências EWGEST ↔ OMIE por tipo de planilha

### 3.1 Pedido de Venda (`pedido_venda`) — Vendas e NF-e (Faturamento / Esquadrias da obra)
| Coluna oficial OMIE | Obrigatoriedade OMIE | Origem / Regra no EWGEST |
|---|---|---|
| Cliente (Razão Social, Nome Fantasia, CNPJ ou CPF) | Obrigatório | `ew_omie_obras_dados.cliente_cnpj_cpf` (prioritário) ou `cliente_razao_social` / `obras.cliente` |
| Previsão de Faturamento | Obrigatório | `ew_obra_faturamentos.data_faturamento` (dd/mm/aaaa) ou data selecionada |
| Categoria | Obrigatório | `ew_omie_obras_dados.omie_categoria_venda` ou equivalência `categoria_faturamento` ou `categoria_venda_padrao` |
| Número de Parcelas | Obrigatório | `ew_omie_obras_dados.omie_condicao_pagamento` / `ew_omie_config_empresa.parcelas_padrao` (padrão `1`) |
| Produto (Código ou Descrição) | Obrigatório | Equivalência `tipologia_produto` (se cadastrada) ou `esquadrias.codigo` / `codigo_produto_fabricacao` |
| Local de Estoque (Código ou Descrição) | Obrigatório | Equivalência `local_estoque` ou `ew_omie_config_empresa.local_estoque_padrao` |
| Quantidade | Obrigatório | `ew_obra_faturamentos_itens.quantidade` (ou `area_m2`, conforme unidade configurada) |
| Preço Unitário de Venda | Obrigatório | `valor_total / quantidade` (arredondado em 2 casas decimais) |
| Valor do Desconto | Obrigatório | `0` (ou desconto explícito se informado) |
| Categoria do Item | Obrigatório | Mesma categoria OMIE do item/faturamento |
| Projeto / Departamento / Número do Pedido / Observações | Opcional | `omie_projeto_nome` / `omie_departamento`, `numero_documento`, `Obra <codigo> - <nome> · <observacoes>` |

### 3.2 Remessa de Produto (`remessa_produto`) — Expedição / Romaneios da obra
| Coluna oficial OMIE | Obrigatoriedade OMIE | Origem / Regra no EWGEST |
|---|---|---|
| Cliente (Razão Social, Nome Fantasia, CNPJ ou CPF) | Obrigatório | `ew_omie_obras_dados.cliente_cnpj_cpf` ou `cliente_razao_social` |
| Previsão de Faturamento | Obrigatório | `romaneios.data_saida` (dd/mm/aaaa) |
| Categoria | Obrigatório | `ew_omie_config_empresa.categoria_remessa_padrao` |
| Produto (Código ou Descrição) | Obrigatório | Equivalência `tipologia_produto` ou `romaneios_itens.codigo` / `codigo_produto_fabricacao` |
| Local de Estoque (Código ou Descrição) | Obrigatório | Equivalência `local_estoque` ou `ew_omie_config_empresa.local_estoque_padrao` |
| Quantidade | Obrigatório | `romaneios_itens.quantidade` |
| Preço Unitário de Venda | Obrigatório | Valor unitário da precificação aprovada da esquadria (`ew_precificacao_revisoes_itens`) |
| Valor do Desconto | Obrigatório | `0` |
| Observações / Dados Adicionais NF | Opcional | `Romaneio #<numero> · Obra <codigo> - <nome> · Motorista <motorista> · Placa <placa>` |

### 3.3 Contas a Receber (`contas_receber`) — Faturamentos / Parcelas da obra
Chave de unicidade do OMIE: `Categoria + Nota Fiscal + Cliente + Valor + Parcela + Vencimento`. O gerador preenche `Parcela` (`001/001`, `001/003` etc.) e `Número do Documento / Nota Fiscal` para evitar colisão silenciosa no OMIE.

| Coluna oficial OMIE | Obrigatoriedade OMIE | Origem / Regra no EWGEST |
|---|---|---|
| Cliente (Razão Social, Nome Fantasia, CNPJ ou CPF) | Obrigatório | `ew_omie_obras_dados.cliente_cnpj_cpf` ou `cliente_razao_social` |
| Categoria | Obrigatório | Equivalência de `ew_obra_faturamentos.categoria` ou `categoria_venda_padrao` |
| Conta Corrente | Obrigatório | `ew_omie_obras_dados.omie_conta_corrente` ou `ew_omie_config_empresa.conta_corrente_padrao` |
| Valor da Conta | Obrigatório | `ew_obra_faturamentos.valor_total` (valor bruto) |
| Data de Registro | Obrigatório | `ew_obra_faturamentos.data_faturamento` (dd/mm/aaaa) |
| Data de Vencimento | Obrigatório | Vencimento calculado a partir de `data_faturamento` + prazo padrão da obra/empresa |
| Parcela / Número do Documento / Projeto / Departamento / Observações | Opcional (unicidade) | `001/001`, `numero_documento`, `omie_projeto_nome`, `omie_departamento`, observações da obra |

### 3.4 Contas a Pagar (`contas_pagar`) — Despesas e Notas aprovadas da obra
Chave de unicidade do OMIE: `Categoria + Nota Fiscal + Fornecedor + Valor + Parcela + Vencimento`.

| Coluna oficial OMIE | Obrigatoriedade OMIE | Origem / Regra no EWGEST |
|---|---|---|
| Fornecedor (Razão Social, Nome Fantasia, CNPJ ou CPF) | Obrigatório | `ew_omie_fornecedores_dados.cnpj_cpf` (match por nome normalizado) ou `ew_obra_despesas.fornecedor` |
| Categoria | Obrigatório | Equivalência `categoria_despesa` para `ew_obra_despesas.categoria` ou `categoria_despesa_padrao` |
| Conta Corrente | Obrigatório | `ew_omie_config_empresa.conta_corrente_padrao` |
| Valor da Conta | Obrigatório | `ew_obra_despesas.valor` |
| Data de Registro | Obrigatório | `ew_obra_despesas.data_documento` ou `criado_em` (dd/mm/aaaa) |
| Data de Vencimento | Obrigatório | Vencimento calculado a partir da data do documento + prazo padrão |
| Nota Fiscal / Número do Documento / Chave NF-e / Projeto / Departamento | Opcional (unicidade) | `numero_documento`, `chave_nfe`, `omie_projeto_nome`, `omie_departamento` |

### 3.5 Cadastros prévios obrigatórios no OMIE
1. **Clientes e Fornecedores (`clientes_fornecedores`)**: gera as linhas do cliente da obra e de todos os fornecedores utilizados nas despesas/compras da obra (`CNPJ/CPF`, `Razão Social`, `Nome Fantasia`, `Inscrição Estadual`, `Endereço`, `Número`, `Bairro`, `CEP`, `Cidade`, `Estado`, `E-mail`, `Telefone`, `Tags: Cliente / Fornecedor`).
2. **Produtos (`produtos`)**: gera os produtos/esquadrias/tipologias da obra (`Código do Produto`, `Descrição do Produto`, `Código NCM`, `Unidade`, `Local de Estoque`, `Tipo do Produto (Bloco K)`, `Origem da Mercadoria`, `Preço Unitário de Venda`).

---

## 4. Como funciona a geração no formato original do OMIE (sem edição manual no Excel)

O OMIE valida rigidamente suas planilhas oficiais (protegidas por senha, com cabeçalhos exatos, estilos e metadados internos de versão). Por isso, o motor `assets/omie-xlsx.mjs` implementa **injeção preservadora de modelo OpenXML**:

1. O usuário baixa **uma única vez** o arquivo `.xlsx` modelo oficial diretamente no seu painel do OMIE (por tipo de planilha) e carrega na tela **Integração OMIE** do EWGEST (o modelo fica salvo no navegador via IndexedDB por empresa e tipo).
2. Ao gerar a planilha de qualquer obra, `assets/omie-xlsx.mjs`:
   - Descompacta o `.xlsx` original do OMIE;
   - Preserva **integralmente intactos** `[Content_Types].xml`, `_rels/`, `xl/workbook.xml`, `xl/styles.xml`, `xl/sharedStrings.xml`, abas ocultas de validação do OMIE, `sheetProtection`, `dataValidations`, `mergeCells`, `cols`, títulos e cabeçalhos originais;
   - Localiza automaticamente a aba principal e a linha exata de cabeçalhos do modelo oficial do OMIE;
   - Preenche cada coluna mapeada a partir dos dados reais da obra, validando obrigatoriedades e evitando perda de formatação;
   - Gera o `.xlsx` pronto para envio imediato ao **Painel de Importação de Planilha do OMIE**, sem abrir o Excel.
3. Caso o usuário ainda não tenha carregado o `.xlsx` oficial do OMIE, o módulo permite gerar uma **Planilha de Conferência OMIE** (com abas `Dados_OMIE`, `Pendencias` e `Equivalencias`) para auditoria prévia das colunas e lacunas.

---

## 5. Permissões e segurança (`AGENTS.md` §6.1)

Proposta SQL versionada em `database/proposals/20261221_integracao_omie_equivalencias.sql` (**não aplicada em produção**):

| Grupo | Chave | Efeito | Distribuição inicial (01–08) |
|---|---|---|---|
| `Integrações` | `omie.consultar` | Consultar diagnóstico, pendências, equivalências e prévia OMIE por obra | Níveis `01` (protegido), `02` (Gerência), `05` (Financeiro) marcados; demais (incluindo `08`) desmarcados |
| `Integrações` | `omie.configurar` | Alterar parâmetros fiscais, dados de cliente/fornecedor e equivalências OMIE | Níveis `01` (protegido) e `02` (Gerência) marcados; demais (incluindo `08`) desmarcados |
| `Integrações` | `omie.exportar` | Gerar planilhas oficiais de importação OMIE e registrar log de exportação | Níveis `01` (protegido), `02` (Gerência) e `05` (Financeiro) marcados; demais (incluindo `08`) desmarcados |

- **Sem alterar escolhas existentes:** o script usa `ON CONFLICT DO NOTHING` para preservar personalizações anteriores dos níveis 02–08.
- **Compatibilidade imediata antes da migração SQL:** enquanto a migração SQL não for aplicada em produção, a interface usa fallback seguro para `financeiro.consultar` (consulta) e `financeiro.faturar` / `cadastros.editar` (exportação/configuração) somente quando a chave `omie.*` ainda não estiver presente no objeto de flags do servidor — mantendo nível 08, almoxarife e demais perfis sem financeiro rigorosamente bloqueados.
- **Zero credenciais:** nenhuma chave de API, App Key ou App Secret do OMIE é solicitada ou armazenada.

---

## 6. Procedimento de implantação e rollback

1. **Validação em homologação:** executar `database/proposals/20261221_integracao_omie_equivalencias.sql` apenas no ambiente de testes/homologação (e no CI PostgreSQL 17 via `scripts/test-omie-equivalencias-postgres.sql`).
2. **Testes reais com planilha oficial do OMIE:** baixar os arquivos `.xlsx` originais da conta OMIE da empresa, carregar na tela **Integração OMIE**, gerar por obra e testar a importação no Painel de Importação de Planilha do OMIE.
3. **Rollback de código:** reverter o PR na `main` (nenhuma tabela existente do EWGEST foi modificada).
4. **Rollback de banco (caso a proposta SQL venha a ser aplicada):** remover apenas as 5 tabelas novas (`ew_omie_*`), suas 4 RPCs (`ew_omie_*`) e as 3 chaves `omie.*` de `ew_permissoes_catalogo` / `ew_niveis_permissoes`, sem impacto em nenhum registro operacional ou histórico do EWGEST.

---

## Atualização — Revisão técnica PR #238 (Privacidade e `Omie_Ordens_Servico_v1_3_2.xlsx`)

1. **Zero persistência de dados sensíveis:**
   - CNPJ/CPF, razão social, endereço, e-mail, telefone, conta corrente e modelos `.xlsx` **não são gravados** no Supabase, `localStorage`, `sessionStorage` nem `IndexedDB`.
   - O SQL proposto (`database/proposals/20261221_integracao_omie_equivalencias.sql`) mantém exclusivamente permissões, parâmetros técnicos neutros (NCM, CFOP, local de estoque, categorias e códigos de serviço), equivalências técnicas e log técnico de exportações (**sem `valor_total_centavos`**).
   - Os dados sensíveis em memória são **descartados automaticamente** logo após cada exportação e ao encerrar a sessão (`logout`, troca de tela, `pagehide`/`beforeunload`).
2. **Preenchimento manual na exportação + Planilha Complementar Simplificada (.xlsx):**
   - Os dados complementares podem ser preenchidos diretamente na tela de exportação (exclusivamente em memória volátil) ou via download/reimportação da **Planilha Complementar Simplificada (.xlsx)** (3 abas: `Cliente_e_Parametros`, `Fornecedores`, `Itens_OS_Manuais`), com botão imediato para limpar a memória.
3. **Suporte oficial a `Omie_Ordens_Servico_v1_3_2.xlsx`:**
   - Incluído o 7º layout oficial (`ordem_servico`) mapeando os campos obrigatórios e opcionais da versão `v1.3.2` (incluindo `Código de Integração` em `B5` → `B6` mesmo com `A5` vazia, Tributação do Serviço, Código Serviço Municipal, Código LC116, Condição de Pagamento e `Etapa` na coluna real **`BF`** (opcional, informar o nome exato da etapa cadastrada no OMIE; sem preencher por padrão)), preservando integralmente proteção por senha, abas ocultas, estilos e estrutura original.


### Revisão com o modelo original — 21/12/2026
- Conferência independente em arquivo original v1.3.2 (93 colunas B–CP, 4 abas), com dados sintéticos: B6 e AC6 recebem códigos determinísticos de 30 caracteres; a coluna BF permanece vazia sem nome de etapa informado. O código usa a identidade da obra e a referência integral, evitando colisões causadas pela truncagem de prefixos. A etapa numérica `10` permanece exclusiva do envio simulado/validado da API.
- Teste local do motor de planilhas e abertura do XLSX gerado aprovados; importação no OMIE real ainda não realizada. Não importar dados de demonstração no ambiente fiscal real.
