// EWGEST — Motor puro OpenXML para integração OMIE por planilhas oficiais (.xlsx).
// Sem dependências externas. Preserva 100% da estrutura original dos modelos baixados do OMIE
// (abas ocultas, proteção por senha, estilos, cabeçalhos, validações e metadados).

const NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const PKG = 'http://schemas.openxmlformats.org/package/2006/relationships';
const MAX_XLSX_COMPRESSED_BYTES = 20 * 1024 * 1024;
const MAX_XLSX_ENTRY_UNPACKED_BYTES = 40 * 1024 * 1024;
const MAX_XLSX_TOTAL_UNPACKED_BYTES = 48 * 1024 * 1024;
const MAX_COMPRESSION_RATIO = 120;
// O arquivo oficial v1.9.9 baixado em 21/12/2026 tem uma referência antiga à v1.7.8.
// A exceção é exclusiva aos bytes validados, nunca a outros arquivos ou nomes.
const OMIE_PRODUTOS_V199_SHA256 = 'e7a6af5140832369386a7e7275841be2950b3869bfd19a9202a238d42fb1dfa5';

// Modelos oficiais originais do OMIE embutidos no repositório (preservam abas ocultas, proteções e validações).

export const OMIE_MODELOS_EMBUTIDOS = {
  clientes_fornecedores: {
    arquivo: 'Omie_Clientes_Fornecedores_v1_5_19.xlsx',
    url: '/assets/omie-templates/Omie_Clientes_Fornecedores_v1_5_19.xlsx',
  },
  servicos: {
    arquivo: 'Omie_Servicos_v1_1_0.xlsx',
    url: '/assets/omie-templates/Omie_Servicos_v1_1_0.xlsx',
  },
  pedido_venda: {
    arquivo: 'Omie_Pedido_Venda_v1_3_9.xlsx',
    url: '/assets/omie-templates/Omie_Pedido_Venda_v1_3_9.xlsx',
  },
  ordem_servico: {
    arquivo: 'Omie_Ordens_Servico_v1_3_2.xlsx',
    url: '/assets/omie-templates/Omie_Ordens_Servico_v1_3_2.xlsx',
  },
  pedido_compra: {
    arquivo: 'Omie_Pedido_Compra_v1_1_3.xlsx',
    url: '/assets/omie-templates/Omie_Pedido_Compra_v1_1_3.xlsx',
  },
  produtos: { arquivo: 'Omie_Produtos_v1_9_9.xlsx', url: '/assets/omie-templates/Omie_Produtos_v1_9_9.xlsx' },
};

export const OMIE_TIPOS = {
  pedido_venda: {
    id: 'pedido_venda',
    titulo: 'Pedido de Venda — Omie_Pedido_Venda_v1_3_9.xlsx (Fabricação / NF-e)',
    modeloOficial: 'Omie_Pedido_Venda_v1_3_9.xlsx',
    abaPreferida: ['omie_pedido_venda', 'pedido_venda', 'pedidos', 'vendas'],
    camposCabecalho: ['codigo_integracao', 'cliente', 'previsao_faturamento', 'categoria', 'numero_parcelas', 'vendedor', 'projeto', 'conta_corrente', 'numero_pedido', 'observacoes'],
    camposItens: ['codigo_integracao_item', 'produto', 'local_estoque', 'quantidade', 'preco_unitario', 'valor_desconto', 'categoria_item', 'dados_adicionais_nf', 'observacoes_item'],
    campos: [
      { key: 'codigo_integracao', label: 'Código de Integração', obrigatorio: false, tipo: 'texto', aliases: ['codigo de integracao', 'codigo integracao'] },
      { key: 'cliente', label: 'Cliente (Razão Social, Nome Fantasia, CNPJ ou CPF)', obrigatorio: true, tipo: 'texto', aliases: ['cliente', 'cliente razao social nome fantasia cnpj ou cpf', 'razao social nome fantasia cnpj ou cpf', 'cnpj cpf cliente'] },
      { key: 'previsao_faturamento', label: 'Previsão de Faturamento', obrigatorio: true, tipo: 'data', aliases: ['previsao de faturamento', 'data de previsao', 'previsao faturamento'] },
      { key: 'categoria', label: 'Categoria', obrigatorio: true, tipo: 'texto', aliases: ['categoria', 'categoria do pedido'] },
      { key: 'numero_parcelas', label: 'Número de Parcelas', obrigatorio: true, tipo: 'texto', aliases: ['numero de parcelas', 'parcelas', 'qtd parcelas', 'quantidade de parcelas'] },
      { key: 'produto', label: 'Produto (Código ou Descrição)', obrigatorio: true, tipo: 'texto', aliases: ['produto', 'produto codigo ou descricao', 'codigo do produto', 'codigo produto'] },
      { key: 'local_estoque', label: 'Local de Estoque (Código ou Descrição)', obrigatorio: true, tipo: 'texto', aliases: ['local de estoque', 'local de estoque codigo ou descricao', 'estoque'] },
      { key: 'quantidade', label: 'Quantidade', obrigatorio: true, tipo: 'numero', aliases: ['quantidade', 'qtd'] },
      { key: 'preco_unitario', label: 'Preço Unitário de Venda', obrigatorio: true, tipo: 'moeda', aliases: ['preco unitario de venda', 'preco unitario', 'valor unitario'] },
      { key: 'valor_desconto', label: 'Valor do Desconto', obrigatorio: true, tipo: 'moeda', aliases: ['valor do desconto', 'desconto'] },
      { key: 'categoria_item', label: 'Categoria do Item', obrigatorio: true, tipo: 'texto', aliases: ['categoria do item', 'categoria item'] },
      { key: 'conta_corrente', label: 'Conta Corrente', obrigatorio: false, tipo: 'texto', aliases: ['conta corrente', 'nome da conta'] },
      { key: 'numero_pedido', label: 'Nº do Pedido do Cliente', obrigatorio: false, tipo: 'texto', aliases: ['n do pedido do cliente', 'numero do pedido do cliente', 'numero do pedido', 'pedido do cliente', 'numero pedido'] },
      { key: 'projeto', label: 'Projeto', obrigatorio: false, tipo: 'texto', aliases: ['projeto', 'nome do projeto'] },
      { key: 'departamento', label: 'Departamento', obrigatorio: false, tipo: 'texto', aliases: ['departamento', 'departamento 100'] },
      { key: 'vendedor', label: 'Vendedor', obrigatorio: false, tipo: 'texto', aliases: ['vendedor'] },
      { key: 'cfop', label: 'CFOP', obrigatorio: false, tipo: 'texto', aliases: ['cfop'] },
      { key: 'unidade', label: 'Unidade', obrigatorio: false, tipo: 'texto', aliases: ['unidade', 'unidade comercial'] },
      { key: 'dados_adicionais_nf', label: 'Informações para a Nota Fiscal', obrigatorio: false, tipo: 'texto', aliases: ['informacoes para a nota fiscal', 'dados adicionais para a nota fiscal', 'dados adicionais nf'] },
      { key: 'codigo_integracao_item', label: 'Código de Integração do Item', obrigatorio: false, tipo: 'texto', aliases: ['codigo de integracao do item', 'codigo de integracao'] },
      { key: 'observacoes', label: 'Observações do Pedido', obrigatorio: false, tipo: 'texto', aliases: ['observacoes do pedido', 'observacoes', 'observacoes da venda', 'dados adicionais', 'informacoes adicionais'] },
      { key: 'observacoes_item', label: 'Observações do Item', obrigatorio: false, tipo: 'texto', aliases: ['observacoes do item'] },
    ],
  },
  pedido_compra: {
    id: 'pedido_compra',
    titulo: 'Pedido de Compra — Omie_Pedido_Compra_v1_1_3.xlsx (Somente Pedidos Aprovados)',
    modeloOficial: 'Omie_Pedido_Compra_v1_1_3.xlsx',
    abaPreferida: ['omie_pedido_compra', 'pedido_compra', 'compras'],
    camposCabecalho: ['codigo_integracao', 'fornecedor', 'previsao_entrega', 'categoria', 'numero_parcelas', 'comprador', 'projeto', 'conta_corrente', 'numero_pedido', 'contato', 'observacoes', 'observacao_interna'],
    camposItens: ['codigo_integracao_item', 'produto', 'local_estoque', 'quantidade', 'preco_unitario', 'valor_desconto', 'observacoes_item'],
    campos: [
      { key: 'codigo_integracao', label: 'Código de Integração', obrigatorio: false, tipo: 'texto', aliases: ['codigo de integracao', 'codigo integracao'] },
      { key: 'fornecedor', label: 'Fornecedor (Razão Social, Nome Fantasia, CNPJ ou CPF)', obrigatorio: true, tipo: 'texto', aliases: ['fornecedor', 'fornecedor razao social nome fantasia cnpj ou cpf', 'razao social nome fantasia cnpj ou cpf'] },
      { key: 'previsao_entrega', label: 'Previsão de Entrega', obrigatorio: true, tipo: 'data', aliases: ['previsao de entrega', 'data de previsao'] },
      { key: 'categoria', label: 'Categoria de Compra', obrigatorio: true, tipo: 'texto', aliases: ['categoria de compra', 'categoria'] },
      { key: 'numero_parcelas', label: 'Número de Parcelas', obrigatorio: true, tipo: 'texto', aliases: ['numero de parcelas', 'parcelas', 'condicao de pagamento'] },
      { key: 'comprador', label: 'Comprador', obrigatorio: false, tipo: 'texto', aliases: ['comprador'] },
      { key: 'projeto', label: 'Projeto', obrigatorio: false, tipo: 'texto', aliases: ['projeto', 'nome do projeto'] },
      { key: 'conta_corrente', label: 'Conta Corrente', obrigatorio: true, tipo: 'texto', aliases: ['conta corrente', 'nome da conta'] },
      { key: 'numero_pedido', label: 'Nº do Pedido do Fornecedor', obrigatorio: false, tipo: 'texto', aliases: ['n do pedido do fornecedor', 'numero do pedido do fornecedor', 'numero do pedido'] },
      { key: 'contato', label: 'Contato', obrigatorio: false, tipo: 'texto', aliases: ['contato'] },
      { key: 'observacoes', label: 'Observações do Pedido', obrigatorio: false, tipo: 'texto', aliases: ['observacoes do pedido', 'observacoes'] },
      { key: 'observacao_interna', label: 'Observação Interna', obrigatorio: false, tipo: 'texto', aliases: ['observacao interna'] },
      { key: 'codigo_integracao_item', label: 'Código de Integração do Item', obrigatorio: false, tipo: 'texto', aliases: ['codigo de integracao do item', 'codigo de integracao'] },
      { key: 'produto', label: 'Produto (Código ou Descrição)', obrigatorio: true, tipo: 'texto', aliases: ['produto', 'produto codigo ou descricao', 'codigo do produto'] },
      { key: 'local_estoque', label: 'Local de Estoque (Código ou Descrição)', obrigatorio: true, tipo: 'texto', aliases: ['local de estoque', 'local de estoque codigo ou descricao'] },
      { key: 'quantidade', label: 'Quantidade', obrigatorio: true, tipo: 'numero', aliases: ['quantidade', 'qtd'] },
      { key: 'preco_unitario', label: 'Preço Unitário', obrigatorio: true, tipo: 'moeda', aliases: ['preco unitario', 'valor unitario'] },
      { key: 'valor_desconto', label: 'Valor do Desconto', obrigatorio: false, tipo: 'moeda', aliases: ['valor do desconto', 'desconto'] },
      { key: 'observacoes_item', label: 'Observações do Item', obrigatorio: false, tipo: 'texto', aliases: ['observacoes do item'] },
    ],
  },
  remessa_produto: {
    id: 'remessa_produto',
    titulo: 'Remessa de Produto (Romaneios / Expedição)',
    abaPreferida: ['omie_remessa', 'remessa', 'produtos'],
    campos: [
      { key: 'cliente', label: 'Cliente (Razão Social, Nome Fantasia, CNPJ ou CPF)', obrigatorio: true, tipo: 'texto', aliases: ['cliente', 'cliente razao social nome fantasia cnpj ou cpf'] },
      { key: 'previsao_faturamento', label: 'Previsão de Faturamento', obrigatorio: true, tipo: 'data', aliases: ['previsao de faturamento', 'data de previsao', 'data de saida'] },
      { key: 'categoria', label: 'Categoria', obrigatorio: true, tipo: 'texto', aliases: ['categoria'] },
      { key: 'produto', label: 'Produto (Código ou Descrição)', obrigatorio: true, tipo: 'texto', aliases: ['produto', 'produto codigo ou descricao', 'codigo do produto'] },
      { key: 'local_estoque', label: 'Local de Estoque (Código ou Descrição)', obrigatorio: true, tipo: 'texto', aliases: ['local de estoque', 'local de estoque codigo ou descricao'] },
      { key: 'quantidade', label: 'Quantidade', obrigatorio: true, tipo: 'numero', aliases: ['quantidade', 'qtd'] },
      { key: 'preco_unitario', label: 'Preço Unitário de Venda', obrigatorio: true, tipo: 'moeda', aliases: ['preco unitario de venda', 'preco unitario', 'valor unitario'] },
      { key: 'valor_desconto', label: 'Valor do Desconto', obrigatorio: true, tipo: 'moeda', aliases: ['valor do desconto', 'desconto'] },
      { key: 'unidade_tributavel', label: 'Unidade Tributável', obrigatorio: false, tipo: 'texto', aliases: ['unidade tributavel', 'unidade'] },
      { key: 'quantidade_tributavel', label: 'Quantidade Tributável', obrigatorio: false, tipo: 'numero', aliases: ['quantidade tributavel'] },
      { key: 'projeto', label: 'Projeto', obrigatorio: false, tipo: 'texto', aliases: ['projeto'] },
      { key: 'departamento', label: 'Departamento', obrigatorio: false, tipo: 'texto', aliases: ['departamento'] },
      { key: 'cfop', label: 'CFOP', obrigatorio: false, tipo: 'texto', aliases: ['cfop'] },
      { key: 'observacoes', label: 'Observações', obrigatorio: false, tipo: 'texto', aliases: ['observacoes', 'dados adicionais', 'informacoes adicionais'] },
    ],
  },
  contas_receber: {
    id: 'contas_receber',
    titulo: 'Contas a Receber (Faturamentos da Obra)',
    abaPreferida: ['omie_contas_receber', 'contas_receber', 'contas a receber'],
    campos: [
      { key: 'cliente', label: 'Cliente (Razão Social, Nome Fantasia, CNPJ ou CPF)', obrigatorio: true, tipo: 'texto', aliases: ['cliente', 'cliente razao social nome fantasia cnpj ou cpf', 'cliente fornecedor'] },
      { key: 'categoria', label: 'Categoria', obrigatorio: true, tipo: 'texto', aliases: ['categoria'] },
      { key: 'conta_corrente', label: 'Conta Corrente', obrigatorio: true, tipo: 'texto', aliases: ['conta corrente', 'nome da conta'] },
      { key: 'valor_conta', label: 'Valor da Conta', obrigatorio: true, tipo: 'moeda', aliases: ['valor da conta', 'valor'] },
      { key: 'data_registro', label: 'Data de Registro', obrigatorio: true, tipo: 'data', aliases: ['data de registro', 'data registro'] },
      { key: 'data_vencimento', label: 'Data de Vencimento', obrigatorio: true, tipo: 'data', aliases: ['data de vencimento', 'vencimento'] },
      { key: 'data_previsao', label: 'Data de Previsão', obrigatorio: false, tipo: 'data', aliases: ['data de previsao', 'previsao'] },
      { key: 'parcela', label: 'Parcela', obrigatorio: false, tipo: 'texto', aliases: ['parcela', 'numero da parcela'] },
      { key: 'nota_fiscal', label: 'Nota Fiscal', obrigatorio: false, tipo: 'texto', aliases: ['nota fiscal', 'numero da nota fiscal', 'numero do documento', 'documento'] },
      { key: 'projeto', label: 'Projeto', obrigatorio: false, tipo: 'texto', aliases: ['projeto'] },
      { key: 'departamento', label: 'Departamento (100%)', obrigatorio: false, tipo: 'texto', aliases: ['departamento 100', 'departamento'] },
      { key: 'observacoes', label: 'Observações', obrigatorio: false, tipo: 'texto', aliases: ['observacoes', 'historico'] },
    ],
  },
  contas_pagar: {
    id: 'contas_pagar',
    titulo: 'Contas a Pagar (Despesas e Notas da Obra)',
    abaPreferida: ['omie_contas_pagar', 'contas_pagar', 'contas a pagar'],
    campos: [
      { key: 'fornecedor', label: 'Fornecedor (Razão Social, Nome Fantasia, CNPJ ou CPF)', obrigatorio: true, tipo: 'texto', aliases: ['fornecedor', 'fornecedor razao social nome fantasia cnpj ou cpf', 'cliente fornecedor'] },
      { key: 'categoria', label: 'Categoria', obrigatorio: true, tipo: 'texto', aliases: ['categoria'] },
      { key: 'conta_corrente', label: 'Conta Corrente', obrigatorio: true, tipo: 'texto', aliases: ['conta corrente', 'nome da conta'] },
      { key: 'valor_conta', label: 'Valor da Conta', obrigatorio: true, tipo: 'moeda', aliases: ['valor da conta', 'valor'] },
      { key: 'data_registro', label: 'Data de Registro', obrigatorio: true, tipo: 'data', aliases: ['data de registro', 'data registro'] },
      { key: 'data_vencimento', label: 'Data de Vencimento', obrigatorio: true, tipo: 'data', aliases: ['data de vencimento', 'vencimento'] },
      { key: 'data_emissao', label: 'Data de Emissão', obrigatorio: false, tipo: 'data', aliases: ['data de emissao', 'emissao'] },
      { key: 'parcela', label: 'Parcela', obrigatorio: false, tipo: 'texto', aliases: ['parcela', 'numero da parcela'] },
      { key: 'nota_fiscal', label: 'Nota Fiscal', obrigatorio: false, tipo: 'texto', aliases: ['nota fiscal', 'numero da nota fiscal', 'numero do documento', 'documento'] },
      { key: 'chave_nfe', label: 'Chave da NF-e', obrigatorio: false, tipo: 'texto', aliases: ['chave da nf e', 'chave nfe', 'chave de acesso'] },
      { key: 'projeto', label: 'Projeto', obrigatorio: false, tipo: 'texto', aliases: ['projeto'] },
      { key: 'departamento', label: 'Departamento (100%)', obrigatorio: false, tipo: 'texto', aliases: ['departamento 100', 'departamento'] },
      { key: 'observacoes', label: 'Observações', obrigatorio: false, tipo: 'texto', aliases: ['observacoes', 'historico'] },
    ],
  },
  clientes_fornecedores: {
    id: 'clientes_fornecedores',
    titulo: 'Clientes e Fornecedores — Omie_Clientes_Fornecedores_v1_5_19.xlsx',
    modeloOficial: 'Omie_Clientes_Fornecedores_v1_5_19.xlsx',
    abaPreferida: ['omie_clientes', 'clientes_fornecedores', 'clientes'],
    campos: [
      { key: 'codigo_integracao', label: 'Código de Integração', obrigatorio: false, tipo: 'texto', aliases: ['codigo de integracao', 'codigo integracao'] },
      { key: 'cnpj_cpf', label: 'CNPJ/CPF', obrigatorio: true, tipo: 'texto', aliases: ['cnpj cpf', 'cpf cnpj', 'cnpj ou cpf'] },
      { key: 'razao_social', label: 'Razão Social / Nome Completo', obrigatorio: true, tipo: 'texto', aliases: ['razao social nome completo', 'razao social', 'nome'] },
      { key: 'nome_fantasia', label: 'Nome Fantasia / Nome Abreviado', obrigatorio: true, tipo: 'texto', aliases: ['nome fantasia nome abreviado', 'nome fantasia'] },
      { key: 'e_cliente', label: 'É um Cliente?', obrigatorio: false, tipo: 'texto', aliases: ['e um cliente', 'cliente'] },
      { key: 'e_fornecedor', label: 'É um Fornecedor?', obrigatorio: false, tipo: 'texto', aliases: ['e um fornecedor', 'fornecedor'] },
      { key: 'tags', label: 'Tags', obrigatorio: false, tipo: 'texto', aliases: ['tags', 'tag', 'tipo'] },
      { key: 'ie', label: 'Inscrição Estadual', obrigatorio: false, tipo: 'texto', aliases: ['inscricao estadual', 'ie'] },
      { key: 'endereco', label: 'Endereço', obrigatorio: false, tipo: 'texto', aliases: ['endereco', 'logradouro'] },
      { key: 'numero', label: 'Número', obrigatorio: false, tipo: 'texto', aliases: ['numero'] },
      { key: 'bairro', label: 'Bairro', obrigatorio: false, tipo: 'texto', aliases: ['bairro'] },
      { key: 'complemento', label: 'Complemento', obrigatorio: false, tipo: 'texto', aliases: ['complemento'] },
      { key: 'cidade', label: 'Cidade', obrigatorio: false, tipo: 'texto', aliases: ['cidade', 'municipio'] },
      { key: 'uf', label: 'Estado', obrigatorio: false, tipo: 'texto', aliases: ['estado', 'uf'] },
      { key: 'cep', label: 'CEP', obrigatorio: false, tipo: 'texto', aliases: ['cep'] },
      { key: 'email', label: 'E-mail', obrigatorio: false, tipo: 'texto', aliases: ['e mail', 'email'] },
      { key: 'telefone', label: 'Telefone', obrigatorio: false, tipo: 'texto', aliases: ['telefone', 'telefone 1', 'celular', 'telefone comercial'] },
      { key: 'observacoes', label: 'Observações', obrigatorio: false, tipo: 'texto', aliases: ['observacoes'] },
    ],
  },
  produtos: {
    id: 'produtos',
    titulo: 'Produtos / Esquadrias — Omie_Produtos_v1_9_9.xlsx',
    modeloOficial: 'Omie_Produtos_v1_9_9.xlsx',
    abaPreferida: ['omie_produtos', 'produtos'],
    campos: [
      { key: 'codigo_integracao', label: 'Código de Integração', obrigatorio: false, tipo: 'texto', aliases: ['codigo de integracao', 'codigo integracao'] },
      { key: 'codigo', label: 'Código do Produto', obrigatorio: true, tipo: 'texto', aliases: ['codigo do produto', 'codigo', 'codigo produto'] },
      { key: 'descricao', label: 'Descrição do Produto', obrigatorio: true, tipo: 'texto', aliases: ['descricao do produto', 'descricao'] },
      { key: 'ncm', label: 'Código NCM', obrigatorio: true, tipo: 'texto', aliases: ['codigo ncm', 'ncm'] },
      { key: 'unidade', label: 'Unidade', obrigatorio: true, tipo: 'texto', aliases: ['unidade', 'unidade de medida'] },
      { key: 'local_estoque', label: 'Local de Estoque', obrigatorio: true, tipo: 'texto', aliases: ['local de estoque', 'local de estoque padrao'] },
      { key: 'tipo_bloco_k', label: 'Tipo do Produto (Bloco K)', obrigatorio: false, tipo: 'texto', aliases: ['tipo do produto bloco k', 'tipo do produto', 'bloco k'] },
      { key: 'origem', label: 'Origem da Mercadoria', obrigatorio: false, tipo: 'texto', aliases: ['origem da mercadoria', 'origem'] },
      { key: 'preco_unitario', label: 'Preço Unitário de Venda', obrigatorio: false, tipo: 'moeda', aliases: ['preco unitario de venda', 'preco unitario', 'valor unitario'] },
      { key: 'observacoes', label: 'Observações', obrigatorio: false, tipo: 'texto', aliases: ['observacoes', 'caracteristicas', 'observacao interna'] },
    ],
  },
  servicos: {
    id: 'servicos',
    titulo: 'Serviços — Omie_Servicos_v1_1_0.xlsx (Cadastro Prévio de Instalação)',
    modeloOficial: 'Omie_Servicos_v1_1_0.xlsx',
    abaPreferida: ['omie_servicos', 'servicos'],
    campos: [
      { key: 'codigo_integracao', label: 'Código de Integração', obrigatorio: false, tipo: 'texto', aliases: ['codigo de integracao', 'codigo integracao'] },
      { key: 'codigo_servico', label: 'Código do Serviço', obrigatorio: true, tipo: 'texto', aliases: ['codigo do servico', 'codigo servico'] },
      { key: 'descricao_resumida', label: 'Descrição Resumida', obrigatorio: true, tipo: 'texto', aliases: ['descricao resumida'] },
      { key: 'tributacao_servico', label: 'Tributação do Serviço', obrigatorio: true, tipo: 'texto', aliases: ['tributacao do servico', 'tributacao'] },
      { key: 'codigo_servico_municipal', label: 'Código do Serviço Municipal', obrigatorio: true, tipo: 'texto', aliases: ['codigo do servico municipal', 'codigo servico municipal'] },
      { key: 'codigo_servico_lc116', label: 'Código do Serviço LC116', obrigatorio: true, tipo: 'texto', aliases: ['codigo do servico lc116', 'codigo servico lc116'] },
      { key: 'codigo_nbs', label: 'Código NBS', obrigatorio: false, tipo: 'texto', aliases: ['codigo nbs', 'nbs'] },
      { key: 'preco_unitario', label: 'Preço Unitário do Serviço', obrigatorio: false, tipo: 'moeda', aliases: ['preco unitario do servico', 'preco unitario'] },
      { key: 'descricao_completa', label: 'Descrição Completa do Serviço', obrigatorio: false, tipo: 'texto', aliases: ['descricao completa do servico', 'descricao completa'] },
      { key: 'aliquota_iss', label: '% Alíquota do ISS', obrigatorio: false, tipo: 'numero', aliases: ['aliquota do iss', 'aliquota iss'] },
      { key: 'reter_iss', label: 'Reter ISS', obrigatorio: false, tipo: 'texto', aliases: ['reter iss'] },
    ],
  },
  ordem_servico: {
    id: 'ordem_servico',
    titulo: 'Ordens de Serviço — Omie_Ordens_Servico_v1_3_2.xlsx (Serviços e NFS-e)',
    modeloOficial: 'Omie_Ordens_Servico_v1_3_2.xlsx',
    abaPreferida: ['omie_ordens_servico', 'ordens_servico', 'ordem_servico', 'omie_os', 'os', 'servicos'],
    campos: [
      { key: 'codigo_integracao', label: 'Código de Integração', obrigatorio: false, tipo: 'texto', aliases: ['codigo de integracao', 'codigo integracao', 'cod integracao'] },
      { key: 'cliente', label: 'Cliente (Razão Social, Nome Fantasia, CNPJ ou CPF)', obrigatorio: true, tipo: 'texto', aliases: ['cliente', 'cliente razao social nome fantasia cnpj ou cpf', 'razao social nome fantasia cnpj ou cpf', 'cnpj cpf cliente'] },
      { key: 'previsao_faturamento', label: 'Previsão de Faturamento', obrigatorio: true, tipo: 'data', aliases: ['previsao de faturamento', 'data de previsao', 'previsao faturamento'] },
      { key: 'numero_parcelas', label: 'Número de Parcelas', obrigatorio: true, tipo: 'texto', aliases: ['numero de parcelas', 'parcelas', 'condicao de pagamento'] },
      { key: 'categoria', label: 'Categoria', obrigatorio: true, tipo: 'texto', aliases: ['categoria', 'categoria da os'] },
      { key: 'conta_corrente', label: 'Conta Corrente', obrigatorio: true, tipo: 'texto', aliases: ['conta corrente', 'nome da conta'] },
      { key: 'tributacao_servico', label: 'Tributação do Serviço', obrigatorio: true, tipo: 'texto', aliases: ['tributacao do servico', 'tributacao servico', 'tributacao'] },
      { key: 'codigo_servico_municipal', label: 'Código do Serviço Municipal', obrigatorio: true, tipo: 'texto', aliases: ['codigo do servico municipal', 'codigo servico municipal', 'servico municipal'] },
      { key: 'codigo_servico_lc116', label: 'Código do Serviço LC116', obrigatorio: true, tipo: 'texto', aliases: ['codigo do servico lc116', 'codigo servico lc116', 'codigo lc116', 'lc116'] },
      { key: 'quantidade', label: 'Quantidade', obrigatorio: true, tipo: 'numero', aliases: ['quantidade', 'qtd'] },
      { key: 'valor_unitario', label: 'Valor Unitário', obrigatorio: true, tipo: 'moeda', aliases: ['valor unitario', 'preco unitario', 'valor unitario do servico'] },
      { key: 'descricao_servico', label: 'Descrição do Serviço', obrigatorio: false, tipo: 'texto', aliases: ['descricao do servico', 'descricao servico', 'discriminacao do servico'] },
      { key: 'categoria_item', label: 'Categoria do Item', obrigatorio: false, tipo: 'texto', aliases: ['categoria do item', 'categoria item'] },
      { key: 'projeto', label: 'Projeto', obrigatorio: false, tipo: 'texto', aliases: ['projeto', 'nome do projeto'] },
      { key: 'vendedor', label: 'Vendedor', obrigatorio: false, tipo: 'texto', aliases: ['vendedor'] },
      { key: 'numero_pedido', label: 'Nº do Pedido do Cliente', obrigatorio: false, tipo: 'texto', aliases: ['n do pedido do cliente', 'numero do pedido do cliente', 'pedido do cliente', 'numero pedido'] },
      { key: 'codigo_obra', label: 'Código da Obra', obrigatorio: false, tipo: 'texto', aliases: ['codigo da obra', 'codigo obra'] },
      { key: 'cidade_prestacao', label: 'Cidade de Prestação do Serviço', obrigatorio: false, tipo: 'texto', aliases: ['cidade de prestacao do servico', 'cidade prestacao', 'municipio de prestacao'] },
      { key: 'dados_adicionais_nf', label: 'Dados Adicionais para a Nota Fiscal', obrigatorio: false, tipo: 'texto', aliases: ['dados adicionais para a nota fiscal', 'dados adicionais nf', 'dados adicionais'] },
      { key: 'observacoes', label: 'Observações', obrigatorio: false, tipo: 'texto', aliases: ['observacoes', 'observacoes da os'] },
      { key: 'codigo_integracao_item', label: 'Código de Integração do Item', obrigatorio: false, tipo: 'texto', aliases: ['codigo de integracao do item', 'codigo integracao item'] },
      { key: 'codigo_nbs', label: 'Código NBS', obrigatorio: false, tipo: 'texto', aliases: ['codigo nbs', 'nbs'] },
      { key: 'nao_gerar_conta_receber', label: 'Não gerar conta a receber para este item?', obrigatorio: false, tipo: 'texto', aliases: ['nao gerar conta a receber para este item', 'nao gerar conta a receber'] },
      { key: 'aliquota_iss', label: '% Alíquota do ISS', obrigatorio: false, tipo: 'numero', aliases: ['aliquota do iss', 'aliquota iss'] },
      { key: 'reter_iss', label: 'Reter ISS', obrigatorio: false, tipo: 'texto', aliases: ['reter iss'] },
      { key: 'etapa', label: 'Etapa', obrigatorio: false, tipo: 'texto', aliases: ['etapa', 'etapa da os'] },
    ],
  },
};

export function normalizarTexto(v) {
  return String(v ?? '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
}

export function normalizarDocumento(v) {
  return String(v ?? '').replace(/\D+/g, '');
}

export function documentoValido(v) {
  const d = normalizarDocumento(v);
  if (d.length !== 11 && d.length !== 14) return false;
  if (/^(\d)\1+$/.test(d)) return false;
  return true;
}

export function formatarDataBR(isoOuBr, somarDias = 0) {
  if (!isoOuBr) return '';
  let dt = null;
  const s = String(isoOuBr).trim();
  const mIso = s.match(/^(\d{4})-(\d{2})-(\d{2})/);
  const mBr = s.match(/^(\d{2})\/(\d{2})\/(\d{4})/);
  if (mIso) dt = new Date(Date.UTC(Number(mIso[1]), Number(mIso[2]) - 1, Number(mIso[3])));
  else if (mBr) dt = new Date(Date.UTC(Number(mBr[3]), Number(mBr[2]) - 1, Number(mBr[1])));
  else return s;
  if (somarDias) dt.setUTCDate(dt.getUTCDate() + Number(somarDias));
  const dd = String(dt.getUTCDate()).padStart(2, '0');
  const mm = String(dt.getUTCMonth() + 1).padStart(2, '0');
  const yyyy = dt.getUTCFullYear();
  return `${dd}/${mm}/${yyyy}`;
}

export function arredondar2(n) {
  const v = Number(n || 0);
  return Number.isFinite(v) ? Math.round(v * 100) / 100 : 0;
}

export function formatarCpfCnpj(v) {
  const d = normalizarDocumento(v).slice(0, 14);
  if (!d) return '';
  if (d.length <= 11) {
    if (d.length <= 3) return d;
    if (d.length <= 6) return `${d.slice(0, 3)}.${d.slice(3)}`;
    if (d.length <= 9) return `${d.slice(0, 3)}.${d.slice(3, 6)}.${d.slice(6)}`;
    return `${d.slice(0, 3)}.${d.slice(3, 6)}.${d.slice(6, 9)}-${d.slice(9, 11)}`;
  }
  if (d.length <= 12) return `${d.slice(0, 2)}.${d.slice(2, 5)}.${d.slice(5, 8)}/${d.slice(8)}`;
  return `${d.slice(0, 2)}.${d.slice(2, 5)}.${d.slice(5, 8)}/${d.slice(8, 12)}-${d.slice(12, 14)}`;
}

export function formatarCep(v) {
  const d = normalizarDocumento(v).slice(0, 8);
  if (d.length <= 5) return d;
  return `${d.slice(0, 5)}-${d.slice(5, 8)}`;
}

export function formatarTelefoneBR(v) {
  const d = normalizarDocumento(v).slice(0, 11);
  if (!d) return '';
  if (d.length <= 2) return `(${d}`;
  if (d.length <= 6) return `(${d.slice(0, 2)}) ${d.slice(2)}`;
  if (d.length <= 10) return `(${d.slice(0, 2)}) ${d.slice(2, 6)}-${d.slice(6)}`;
  return `(${d.slice(0, 2)}) ${d.slice(2, 7)}-${d.slice(7, 11)}`;
}

export function parseMoedaBR(v) {
  if (typeof v === 'number') return Number.isFinite(v) ? arredondar2(v) : 0;
  const s = String(v ?? '').trim().replace(/[R$\s]/g, '');
  if (!s) return 0;
  const normalized = s.includes(',')
    ? s.replace(/\./g, '').replace(',', '.')
    : s;
  const n = Number(normalized);
  return Number.isFinite(n) ? arredondar2(n) : 0;
}

export function formatarMoedaBR(v, comSimbolo = false) {
  const n = parseMoedaBR(v);
  const txt = n.toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  return comSimbolo ? `R$ ${txt}` : txt;
}

function xmlEscape(s) {
  return String(s ?? '')
    .replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g, '')
    .replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&apos;' }[c]));
}

function xmlUnescape(s) {
  return String(s ?? '')
    .replace(/&apos;/g, "'")
    .replace(/&quot;/g, '"')
    .replace(/&gt;/g, '>')
    .replace(/&lt;/g, '<')
    .replace(/&amp;/g, '&');
}

export function colIndexToLetter(idx) {
  let n = idx + 1, out = '';
  while (n > 0) {
    const rem = (n - 1) % 26;
    out = String.fromCharCode(65 + rem) + out;
    n = Math.floor((n - 1) / 26);
  }
  return out;
}

export function colLetterToIndex(letters) {
  let idx = 0;
  for (const ch of String(letters || '').toUpperCase()) {
    idx = idx * 26 + (ch.charCodeAt(0) - 64);
  }
  return idx - 1;
}

const crc32 = bytes => {
  let c = 0xffffffff;
  for (const v of bytes) {
    c ^= v;
    for (let i = 0; i < 8; i++) c = (c >>> 1) ^ ((c & 1) ? 0xedb88320 : 0);
  }
  return (c ^ 0xffffffff) >>> 0;
};

export function zipEntries(entries) {
  const enc = new TextEncoder();
  const chunks = [], central = [];
  let offset = 0, size = 0;
  const list = entries instanceof Map ? [...entries.entries()] : Object.entries(entries);
  for (const [name, value] of list) {
    const n = enc.encode(name);
    let method = 0;
    let crc = 0;
    let packedBytes;
    let unpackedLen = 0;
    if (value && typeof value === 'object' && value.__rawZipEntry === true) {
      method = value.method;
      crc = value.crc >>> 0;
      packedBytes = value.packedBytes;
      unpackedLen = value.unpackedLength;
    } else {
      const b = value instanceof Uint8Array ? value : enc.encode(String(value));
      crc = crc32(b);
      packedBytes = b;
      unpackedLen = b.length;
    }

    const l = new Uint8Array(30 + n.length);
    const lv = new DataView(l.buffer);
    lv.setUint32(0, 0x04034b50, true);
    lv.setUint16(4, 20, true);
    lv.setUint16(8, method, true);
    lv.setUint32(14, crc, true);
    lv.setUint32(18, packedBytes.length, true);
    lv.setUint32(22, unpackedLen, true);
    lv.setUint16(26, n.length, true);
    l.set(n, 30);

    const h = new Uint8Array(46 + n.length);
    const hv = new DataView(h.buffer);
    hv.setUint32(0, 0x02014b50, true);
    hv.setUint16(4, 20, true);
    hv.setUint16(6, 20, true);
    hv.setUint16(10, method, true);
    hv.setUint32(16, crc, true);
    hv.setUint32(20, packedBytes.length, true);
    hv.setUint32(24, unpackedLen, true);
    hv.setUint16(28, n.length, true);
    hv.setUint32(42, offset, true);
    h.set(n, 46);

    chunks.push(l, packedBytes);
    central.push(h);
    offset += l.length + packedBytes.length;
    size += h.length;
  }
  const e = new Uint8Array(22);
  const ev = new DataView(e.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(8, central.length, true);
  ev.setUint16(10, central.length, true);
  ev.setUint32(12, size, true);
  ev.setUint32(16, offset, true);
  return new Blob([...chunks, ...central, e], {
    type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  });
}

async function inflateRawBytes(data, maxLen) {
  const reader = new Blob([data]).stream().pipeThrough(new DecompressionStream('deflate-raw')).getReader();
  const chunks = [];
  let used = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      used += value.length;
      if (used > maxLen || used > MAX_XLSX_ENTRY_UNPACKED_BYTES) throw Error('Planilha compactada excede limite de segurança.');
      chunks.push(value);
    }
  } catch (err) {
    await reader.cancel().catch(() => {});
    throw err;
  }
  const out = new Uint8Array(used);
  let at = 0;
  for (const c of chunks) {
    out.set(c, at);
    at += c.length;
  }
  return out;
}

async function parseZipIndex(input) {
  const buf = input instanceof Uint8Array
    ? input
    : input instanceof ArrayBuffer
      ? new Uint8Array(input)
      : new Uint8Array(await input.arrayBuffer());
  if (!buf.length || buf.length > MAX_XLSX_COMPRESSED_BYTES) {
    throw Error(`Arquivo XLSX vazio ou acima do limite suportado (${Math.round(MAX_XLSX_COMPRESSED_BYTES / (1024 * 1024))} MB).`);
  }
  const dec = new TextDecoder('utf-8', { fatal: false });
  const v = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
  let e = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 65557); i--) {
    if (v.getUint32(i, true) === 0x06054b50 && i + 22 + v.getUint16(i + 20, true) === buf.length) {
      e = i;
      break;
    }
  }
  if (e < 0 || v.getUint16(e + 4, true) || v.getUint16(e + 6, true)) throw Error('Arquivo XLSX inválido.');
  const count = v.getUint16(e + 10, true);
  const size = v.getUint32(e + 12, true);
  const start = v.getUint32(e + 16, true);
  if (count < 1 || count > 500 || start + size > e) throw Error('Estrutura ZIP do XLSX inválida.');

  const entries = new Map();
  let pos = start, total = 0;
  let externos = false;
  for (let i = 0; i < count; i++) {
    if (pos + 46 > e || v.getUint32(pos, true) !== 0x02014b50) throw Error('Diretório ZIP inválido.');
    const flag = v.getUint16(pos + 8, true);
    const method = v.getUint16(pos + 10, true);
    const crc = v.getUint32(pos + 16, true);
    const packed = v.getUint32(pos + 20, true);
    const unpacked = v.getUint32(pos + 24, true);
    const nl = v.getUint16(pos + 28, true);
    const xl = v.getUint16(pos + 30, true);
    const cl = v.getUint16(pos + 32, true);
    const off = v.getUint32(pos + 42, true);
    const end = pos + 46 + nl + xl + cl;
    if (end > e) throw Error('Diretório ZIP incompleto.');
    const name = dec.decode(buf.subarray(pos + 46, pos + 46 + nl));
    pos = end;

    if (/vbaProject/i.test(name)) throw Error('Arquivos com macros (VBA) não são aceitos.');
    if (/externalLinks/i.test(name)) externos = true;
    if ((flag & 1) || ![0, 8].includes(method)) {
      throw Error('Componente XLSX criptografado ou inválido: ' + name);
    }
    if (unpacked > MAX_XLSX_ENTRY_UNPACKED_BYTES || (total += unpacked) > MAX_XLSX_TOTAL_UNPACKED_BYTES) {
      throw Error('Planilha excede limite de segurança ao descompactar: ' + name);
    }
    if (unpacked > 1024 * 1024 && (packed === 0 || (unpacked / packed) > MAX_COMPRESSION_RATIO)) {
      throw Error('Razão de compactação suspeita (proteção anti-zip-bomb): ' + name);
    }
    if (off + 30 > start || v.getUint32(off, true) !== 0x04034b50) throw Error('Cabeçalho local ZIP inválido.');
    const dataOff = off + 30 + v.getUint16(off + 26, true) + v.getUint16(off + 28, true);
    if (dataOff + packed > start) throw Error('Componente XLSX incompleto.');
    if (entries.has(name)) throw Error('Componente XLSX duplicado.');
    entries.set(name, {
      __rawZipEntry: true,
      name,
      method,
      crc,
      packedBytes: buf.subarray(dataOff, dataOff + packed),
      unpackedLength: unpacked,
    });
  }
  if (externos) {
    const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', buf));
    const hash = [...digest].map(b => b.toString(16).padStart(2, '0')).join('');
    if (hash !== OMIE_PRODUTOS_V199_SHA256) throw Error('Arquivos com links externos não são aceitos. Use o modelo oficial de produtos validado.');
    // Só os quatro fragmentos identificados deste arquivo são normalizados.
    const ajustes = [
      ['xl/workbook.xml', '<externalReferences><externalReference r:id="rId14"/></externalReferences>'],
      ['xl/workbook.xml', '<definedName name="VERSAO8">[1]Config!$I$3</definedName>'],
      ['xl/_rels/workbook.xml.rels', '<Relationship Id="rId14" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/externalLink" Target="externalLinks/externalLink1.xml"/>'],
      ['[Content_Types].xml', '<Override PartName="/xl/externalLinks/externalLink1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.externalLink+xml"/>'],
    ];
    for (const [path, fragmento] of ajustes) {
      const data = await readZipEntry(entries, path);
      const xml = decodeUtf8(data);
      if (!xml.includes(fragmento)) throw Error('Modelo oficial de produtos incompatível.');
      entries.set(path, new TextEncoder().encode(xml.replace(fragmento, '')));
    }
    for (const path of [...entries.keys()]) if (/externalLinks/i.test(path)) entries.delete(path);
  } else {
    // Para arquivo não identificado pelo hash, validar a descompactação e o CRC real
    // de todas as entradas antes de permitir passthrough; metadados ZIP podem mentir.
    for (const name of entries.keys()) await readZipEntry(entries, name);
  }
  return entries;
}

async function readZipEntry(index, name) {
  const rec = index.get(name);
  if (!rec) return null;
  if (rec instanceof Uint8Array) return rec;
  let data = rec.packedBytes.slice();
  if (rec.method === 8) data = await inflateRawBytes(data, rec.unpackedLength);
  if (data.length !== rec.unpackedLength || crc32(data) !== rec.crc) {
    throw Error('Planilha XLSX corrompida em ' + name);
  }
  return data;
}

export async function unzipAll(input) {
  const index = await parseZipIndex(input);
  const files = new Map();
  for (const name of index.keys()) {
    files.set(name, await readZipEntry(index, name));
  }
  return files;
}

function decodeUtf8(bytes) {
  return new TextDecoder('utf-8').decode(bytes);
}

function parseSharedStrings(xmlText) {
  if (!xmlText) return [];
  const out = [];
  for (const m of xmlText.matchAll(/<si\b[^>]*>([\s\S]*?)<\/si>/g)) {
    const texts = [...m[1].matchAll(/<t(?:\s[^>]*)?>([\s\S]*?)<\/t>/g)].map(t => xmlUnescape(t[1]));
    out.push(texts.join(''));
  }
  return out;
}

function parseWorkbookSheets(wbXml, relsXml) {
  const relMap = new Map();
  for (const m of relsXml.matchAll(/<Relationship\b([^>]+?)\/?>/g)) {
    const attrs = m[1];
    const id = attrs.match(/\bId="([^"]+)"/)?.[1];
    const target = attrs.match(/\bTarget="([^"]+)"/)?.[1];
    if (id && target) {
      const clean = target.replace(/^\/+/, '');
      relMap.set(id, clean.startsWith('xl/') ? clean : 'xl/' + clean);
    }
  }
  const sheets = [];
  for (const m of wbXml.matchAll(/<sheet\b([^>]+?)\/?>/g)) {
    const attrs = m[1];
    const name = xmlUnescape(attrs.match(/\bname="([^"]+)"/)?.[1] || '');
    const rid = attrs.match(/\br:id="([^"]+)"/)?.[1] || attrs.match(/\bid="([^"]+)"/)?.[1];
    const state = attrs.match(/\bstate="([^"]+)"/)?.[1] || 'visible';
    const path = rid ? relMap.get(rid) : null;
    if (name && path) sheets.push({ name, rid, state, path });
  }
  return sheets;
}

function parseRowsPreview(sheetXml, sharedStrings, maxRow = 25) {
  const rows = [];
  for (const rm of sheetXml.matchAll(/<row\b([^>]*?)(?:\/>|>([\s\S]*?)<\/row>)/g)) {
    const rowAttrs = rm[1];
    const rowInner = rm[2] || '';
    const rNum = Number(rowAttrs.match(/\br="(\d+)"/)?.[1] || 0);
    if (!rNum || rNum > maxRow) continue;
    const cells = new Map();
    const styles = new Map();
    for (const cm of rowInner.matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
      const cAttrs = cm[1];
      const inner = cm[2] || '';
      const ref = cAttrs.match(/\br="([A-Z]+)\d+"/)?.[1];
      if (!ref) continue;
      const colIdx = colLetterToIndex(ref);
      const style = cAttrs.match(/\bs="(\d+)"/)?.[1];
      if (style != null) styles.set(colIdx, style);
      const type = cAttrs.match(/\bt="([^"]+)"/)?.[1] || '';
      let val = '';
      if (type === 's') {
        const si = Number(inner.match(/<v>(\d+)<\/v>/)?.[1] ?? -1);
        val = si >= 0 ? (sharedStrings[si] ?? '') : '';
      } else if (type === 'inlineStr') {
        val = [...inner.matchAll(/<t(?:\s[^>]*)?>([\s\S]*?)<\/t>/g)].map(t => xmlUnescape(t[1])).join('');
      } else if (type === 'str') {
        val = xmlUnescape(inner.match(/<v>([\s\S]*?)<\/v>/)?.[1] || '');
      } else {
        val = xmlUnescape(inner.match(/<v>([\s\S]*?)<\/v>/)?.[1] || '');
      }
      if (val !== '') cells.set(colIdx, val);
    }
    rows.push({ rowNumber: rNum, cells, styles });
  }
  return rows;
}

function matchHeaderToField(headerText, campos) {
  const norm = normalizarTexto(headerText);
  if (!norm) return null;
  const semParen = normalizarTexto(String(headerText).replace(/\([^)]*\)/g, ' ').replace(/\*/g, ' '));
  let best = null;
  for (const campo of campos) {
    const candidates = [normalizarTexto(campo.label), ...(campo.aliases || []).map(normalizarTexto)];
    for (const cand of candidates) {
      if (!cand) continue;
      if (norm === cand) return { key: campo.key, score: 100 };
      if (semParen && semParen === cand) best = !best || best.score < 90 ? { key: campo.key, score: 90 } : best;
      else if (norm.startsWith(cand + ' ') || norm.includes(' ' + cand + ' ') || norm.endsWith(' ' + cand)) {
        best = !best || best.score < 70 ? { key: campo.key, score: 70 } : best;
      }
    }
  }
  return best;
}

export async function inspecionarModeloOmie(input, tipoId) {
  const def = OMIE_TIPOS[tipoId];
  if (!def) throw Error('Tipo de planilha OMIE desconhecido: ' + tipoId);
  const index = await parseZipIndex(input);
  const wbBytes = await readZipEntry(index, 'xl/workbook.xml');
  const relsBytes = await readZipEntry(index, 'xl/_rels/workbook.xml.rels');
  if (!wbBytes || !relsBytes) throw Error('Arquivo XLSX não contém xl/workbook.xml válido.');

  const sheets = parseWorkbookSheets(decodeUtf8(wbBytes), decodeUtf8(relsBytes));
  const visiveis = sheets.filter(s => s.state === 'visible');
  if (!visiveis.length) throw Error('Nenhuma aba visível encontrada na planilha.');

  const sharedBytes = index.has('xl/sharedStrings.xml') ? await readZipEntry(index, 'xl/sharedStrings.xml') : null;
  const shared = sharedBytes ? parseSharedStrings(decodeUtf8(sharedBytes)) : [];

  const ignorarAba = name => /^(instruc|ajuda|listas|auxiliar|dominio|leia|orientac)/i.test(normalizarTexto(name));
  let alvo = visiveis.find(s => !ignorarAba(s.name) && def.abaPreferida.some(p => normalizarTexto(s.name).includes(normalizarTexto(p))));
  if (!alvo) alvo = visiveis.find(s => !ignorarAba(s.name) && normalizarTexto(s.name).includes('omie'));
  if (!alvo) alvo = visiveis.find(s => !ignorarAba(s.name)) || visiveis[0];

  const sheetBytes = await readZipEntry(index, alvo.path);
  if (!sheetBytes) throw Error('Aba selecionada ausente no XLSX: ' + alvo.path);
  const sheetXml = decodeUtf8(sheetBytes);
  const preview = parseRowsPreview(sheetXml, shared, 30);

  // Detecta layout oficial multi-seção do OMIE (ex.: Omie_Pedido_Venda_v1_3_9 e Omie_Pedido_Compra_v1_1_3),
  // onde há uma seção de cabeçalho (ex. R6 -> dados R7) separada por linhas "limite" de uma seção de itens (ex. R21/R16 -> dados R22+/R17+).
  if (Array.isArray(def.camposCabecalho) && Array.isArray(def.camposItens)) {
    const cabDefs = def.campos.filter(c => def.camposCabecalho.includes(c.key));
    const itemDefs = def.campos.filter(c => def.camposItens.includes(c.key));
    const temLinhaLimite = preview.some(r => [...r.cells.values()].some(v => normalizarTexto(v) === 'limite'));

    let melhorCab = null;
    let melhorCabScore = -1;
    let melhorItens = null;
    let melhorItensScore = -1;

    for (const row of preview) {
      let scCab = 0;
      const seenCab = new Set();
      let scIt = 0;
      const seenIt = new Set();
      for (const [, text] of row.cells.entries()) {
        const mc = matchHeaderToField(text, cabDefs);
        if (mc && !seenCab.has(mc.key)) { seenCab.add(mc.key); scCab += mc.score; }
        const mi = matchHeaderToField(text, itemDefs);
        if (mi && !seenIt.has(mi.key)) { seenIt.add(mi.key); scIt += mi.score; }
      }
      if (scCab > melhorCabScore) { melhorCabScore = scCab; melhorCab = row; }
      if (scIt > melhorItensScore) { melhorItensScore = scIt; melhorItens = row; }
    }

    if (
      temLinhaLimite &&
      melhorCab && melhorItens &&
      melhorItens.rowNumber > melhorCab.rowNumber + 2 &&
      melhorCabScore >= 200 && melhorItensScore >= 200
    ) {
      const mapaCabecalho = {};
      const mapaItens = {};
      const mapaCampos = {};
      const colunas = [];

      for (const [colIdx, text] of [...melhorCab.cells.entries()].sort((a, b) => a[0] - b[0])) {
        const colLetter = colIndexToLetter(colIdx);
        const m = matchHeaderToField(text, cabDefs);
        let campoKey = null;
        if (m && !mapaCabecalho[m.key]) {
          campoKey = m.key;
          mapaCabecalho[m.key] = { colIdx, colLetter, header: text, score: m.score };
          mapaCampos[m.key] = { colIdx, colLetter, header: text, score: m.score, secao: 'cabecalho' };
        }
        colunas.push({ colIdx, colLetter, header: text, campoKey, secao: 'cabecalho' });
      }

      let colNumeroItem = null;
      for (const [colIdx, text] of [...melhorItens.cells.entries()].sort((a, b) => a[0] - b[0])) {
        const colLetter = colIndexToLetter(colIdx);
        const normTxt = normalizarTexto(text);
        if (normTxt === 'item' || text.trim() === '# Item') {
          colNumeroItem = { colIdx, colLetter, header: text };
          continue;
        }
        const m = matchHeaderToField(text, itemDefs);
        let campoKey = null;
        if (m && !mapaItens[m.key]) {
          campoKey = m.key;
          mapaItens[m.key] = { colIdx, colLetter, header: text, score: m.score };
          if (!mapaCampos[m.key]) mapaCampos[m.key] = { colIdx, colLetter, header: text, score: m.score, secao: 'itens' };
        }
        colunas.push({ colIdx, colLetter, header: text, campoKey, secao: 'itens' });
      }

      const obrigatoriosFaltandoNoModelo = def.campos
        .filter(c => c.obrigatorio && !mapaCampos[c.key])
        .map(c => c.label);

      const linhaEstiloCab = preview.find(r => r.rowNumber === melhorCab.rowNumber + 1);
      const estilosCab = {};
      if (linhaEstiloCab) {
        for (const [colIdx, st] of linhaEstiloCab.styles.entries()) estilosCab[colIdx] = st;
      }

      const linhaEstiloItens = preview.find(r => r.rowNumber === melhorItens.rowNumber + 1);
      const estilosPorColuna = {};
      if (linhaEstiloItens) {
        for (const [colIdx, st] of linhaEstiloItens.styles.entries()) estilosPorColuna[colIdx] = st;
      }

      return {
        tipoId,
        layout: 'multi_secao',
        aba: alvo.name,
        abaPath: alvo.path,
        abasTotais: sheets.map(s => ({ name: s.name, state: s.state })),
        temProtecao: /<sheetProtection\b/.test(sheetXml),
        temAbasOcultas: sheets.some(s => s.state !== 'visible'),
        linhaCabecalho: melhorItens.rowNumber,
        linhaCabecalhoCab: melhorCab.rowNumber,
        linhaDadosCab: melhorCab.rowNumber + 1,
        linhaCabecalhoItens: melhorItens.rowNumber,
        primeiraLinhaDados: melhorItens.rowNumber + 1,
        colNumeroItem,
        colunas,
        mapaCabecalho,
        mapaItens,
        mapaCampos,
        estilosCab,
        estilosPorColuna,
        obrigatoriosMapeados: def.campos.filter(c => c.obrigatorio && mapaCampos[c.key]).length,
        obrigatoriosTotal: def.campos.filter(c => c.obrigatorio).length,
        obrigatoriosFaltandoNoModelo,
      };
    }
  }

  let melhorLinha = null;
  let melhorScore = -1;
  for (const row of preview) {
    let score = 0;
    const matchedKeys = new Set();
    for (const [, text] of row.cells.entries()) {
      const m = matchHeaderToField(text, def.campos);
      if (m && !matchedKeys.has(m.key)) {
        matchedKeys.add(m.key);
        score += m.score;
      }
    }
    if (score > melhorScore || (score === melhorScore && row.cells.size > (melhorLinha?.cells.size || 0))) {
      melhorScore = score;
      melhorLinha = row;
    }
  }
  if (!melhorLinha || melhorLinha.cells.size < 2) {
    throw Error('Não foi possível identificar a linha de cabeçalhos na aba "' + alvo.name + '".');
  }

  const colunas = [];
  const mapaCampos = {};
  const usedCols = new Set();
  for (const [colIdx, text] of [...melhorLinha.cells.entries()].sort((a, b) => a[0] - b[0])) {
    const colLetter = colIndexToLetter(colIdx);
    const m = matchHeaderToField(text, def.campos);
    let campoKey = null;
    if (m && !mapaCampos[m.key] && !usedCols.has(colIdx)) {
      campoKey = m.key;
      mapaCampos[m.key] = { colIdx, colLetter, header: text, score: m.score };
      usedCols.add(colIdx);
    }
    colunas.push({ colIdx, colLetter, header: text, campoKey });
  }

  const obrigatoriosFaltandoNoModelo = def.campos
    .filter(c => c.obrigatorio && !mapaCampos[c.key])
    .map(c => c.label);

  const linhaEstiloModelo = preview.find(r => r.rowNumber === melhorLinha.rowNumber + 1);
  const estilosPorColuna = {};
  if (linhaEstiloModelo) {
    for (const [colIdx, st] of linhaEstiloModelo.styles.entries()) estilosPorColuna[colIdx] = st;
  }

  return {
    tipoId,
    layout: 'linear',
    aba: alvo.name,
    abaPath: alvo.path,
    abasTotais: sheets.map(s => ({ name: s.name, state: s.state })),
    temProtecao: /<sheetProtection\b/.test(sheetXml),
    temAbasOcultas: sheets.some(s => s.state !== 'visible'),
    linhaCabecalho: melhorLinha.rowNumber,
    primeiraLinhaDados: melhorLinha.rowNumber + 1,
    colunas,
    mapaCampos,
    estilosPorColuna,
    obrigatoriosMapeados: def.campos.filter(c => c.obrigatorio && mapaCampos[c.key]).length,
    obrigatoriosTotal: def.campos.filter(c => c.obrigatorio).length,
    obrigatoriosFaltandoNoModelo,
  };
}

function renderCellXml(colLetter, rowNum, value, fieldType, styleId) {
  const ref = colLetter + rowNum;
  const sAttr = styleId != null && styleId !== '' ? ` s="${styleId}"` : '';
  if (value === null || value === undefined || value === '') {
    return sAttr ? `<c r="${ref}"${sAttr}/>` : '';
  }
  if (fieldType === 'numero' || fieldType === 'moeda' || fieldType === 'inteiro') {
    const num = Number(value);
    if (Number.isFinite(num)) {
      const clean = fieldType === 'inteiro' ? Math.round(num) : fieldType === 'moeda' ? arredondar2(num) : Math.round(num * 10000) / 10000;
      return `<c r="${ref}"${sAttr}><v>${clean}</v></c>`;
    }
  }
  return `<c r="${ref}"${sAttr} t="inlineStr"><is><t xml:space="preserve">${xmlEscape(String(value))}</t></is></c>`;
}

function mesclarCelulasNaLinhaXml(rowXmlOriginal, rowNum, novasCelulasPorColIdx) {
  // Preserva atributos originais da tag <row ...> e qualquer célula existente não sobrescrita.
  const m = rowXmlOriginal.match(/^<row\b([^>]*?)(?:\/>|>([\s\S]*?)<\/row>)$/);
  const rowAttrs = m ? m[1] : ` r="${rowNum}"`;
  const rowInner = m ? (m[2] || '') : '';
  const cellMap = new Map();
  for (const cm of rowInner.matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
    const ref = cm[1].match(/\br="([A-Z]+)\d+"/)?.[1];
    if (!ref) continue;
    cellMap.set(colLetterToIndex(ref), cm[0]);
  }
  for (const [colIdx, xml] of novasCelulasPorColIdx.entries()) {
    if (xml) cellMap.set(colIdx, xml);
  }
  const ordered = [...cellMap.entries()].sort((a, b) => a[0] - b[0]).map(([, xml]) => xml).join('');
  return `<row${rowAttrs}>${ordered}</row>`;
}

export async function injetarNoModeloOmie(templateInput, tipoId, rows, opcoes = {}) {
  const def = OMIE_TIPOS[tipoId];
  if (!def) throw Error('Tipo de planilha OMIE desconhecido.');
  if (!Array.isArray(rows) || !rows.length) throw Error('Nenhuma linha disponível para gerar a planilha.');

  if(tipoId==='produtos' && rows.length>10000) throw Error('O modelo de produtos aceita até 10.000 linhas.');
  const files = await parseZipIndex(templateInput);
  if(tipoId==='produtos') await preencherFornecedores(files, rows);
  const info = await inspecionarModeloOmie(templateInput, tipoId);
  if (info.obrigatoriosFaltandoNoModelo.length && !opcoes.permitirCabecalhoParcial) {
    throw Error(
      'O modelo XLSX enviado não corresponde ao layout de "' + def.titulo +
      '". Colunas obrigatórias não localizadas: ' + info.obrigatoriosFaltandoNoModelo.join(', ')
    );
  }

  const sheetXml = decodeUtf8(await readZipEntry(files, info.abaPath));
  const sdMatch = sheetXml.match(/<sheetData\b[^>]*>([\s\S]*?)<\/sheetData>/);
  if (!sdMatch) throw Error('Tag <sheetData> não localizada na aba "' + info.aba + '".');

  const fieldMeta = new Map(def.campos.map(c => [c.key, c]));
  let maxColIdx = Math.max(...info.colunas.map(c => c.colIdx), 0);
  let lastRowNum = info.primeiraLinhaDados + rows.length - 1;
  let updatedSheet = sheetXml;
  let camposPreenchidos = [];

  if (info.layout === 'multi_secao') {
    // Layout oficial multi-seção OMIE (Pedido de Venda v1.3.9 / Pedido de Compra v1.1.3):
    // 1. Mantém intactas todas as linhas de 1 até linhaCabecalhoItens (incluindo títulos, cenário fiscal/frete e linhas "limite").
    // 2. Atualiza cirurgicamente a linha de dados do cabeçalho (R7) usando os dados da primeira linha.
    // 3. Injeta todos os itens a partir de primeiraLinhaDados (R22+ / R17+) preservando numeração # Item na coluna B.
    const orderedCab = Object.entries(info.mapaCabecalho)
      .map(([key, m]) => ({ key, ...m, tipo: fieldMeta.get(key)?.tipo || 'texto' }))
      .sort((a, b) => a.colIdx - b.colIdx);
    const orderedItens = Object.entries(info.mapaItens)
      .map(([key, m]) => ({ key, ...m, tipo: fieldMeta.get(key)?.tipo || 'texto' }))
      .sort((a, b) => a.colIdx - b.colIdx);

    const headerRowData = rows[0] || {};
    const novasCab = new Map();
    for (const col of orderedCab) {
      if (col.colIdx > maxColIdx) maxColIdx = col.colIdx;
      const val = headerRowData[col.key];
      if (val !== undefined && val !== null && val !== '') {
        novasCab.set(col.colIdx, renderCellXml(col.colLetter, info.linhaDadosCab, val, col.tipo, info.estilosCab?.[col.colIdx]));
      }
    }

    const preservedRows = [];
    let cabRowFound = false;
    for (const rm of sdMatch[1].matchAll(/<row\b([^>]*?)(?:\/>|>([\s\S]*?)<\/row>)/g)) {
      const rNum = Number(rm[1].match(/\br="(\d+)"/)?.[1] || 0);
      if (rNum <= 0 || rNum > info.linhaCabecalhoItens) continue;
      if (rNum === info.linhaDadosCab) {
        cabRowFound = true;
        preservedRows.push(mesclarCelulasNaLinhaXml(rm[0], rNum, novasCab));
      } else {
        preservedRows.push(rm[0]);
      }
    }
    if (!cabRowFound && novasCab.size) {
      preservedRows.push(mesclarCelulasNaLinhaXml(`<row r="${info.linhaDadosCab}"/>`, info.linhaDadosCab, novasCab));
      preservedRows.sort((a, b) => Number(a.match(/\br="(\d+)"/)?.[1] || 0) - Number(b.match(/\br="(\d+)"/)?.[1] || 0));
    }

    const injectedRows = rows.map((rowObj, i) => {
      const rowNum = info.primeiraLinhaDados + i;
      const cellsXml = [];
      if (info.colNumeroItem) {
        const stItem = info.estilosPorColuna[info.colNumeroItem.colIdx];
        cellsXml.push(renderCellXml(info.colNumeroItem.colLetter, rowNum, i + 1, 'inteiro', stItem));
      }
      for (const col of orderedItens) {
        if (col.colIdx > maxColIdx) maxColIdx = col.colIdx;
        const val = col.key === 'observacoes_item'
          ? (rowObj.observacoes_item ?? rowObj.observacoes ?? '')
          : rowObj[col.key];
        const cell = renderCellXml(col.colLetter, rowNum, val, col.tipo, info.estilosPorColuna[col.colIdx]);
        if (cell) cellsXml.push(cell);
      }
      return `<row r="${rowNum}">${cellsXml.join('')}</row>`;
    });

    updatedSheet = sheetXml.replace(
      /<sheetData\b[^>]*>[\s\S]*?<\/sheetData>/,
      `<sheetData>${preservedRows.join('')}${injectedRows.join('')}</sheetData>`
    );
    camposPreenchidos = [
      ...orderedCab.map(c => ({ key: c.key, colLetter: c.colLetter, header: c.header, secao: 'cabecalho' })),
      ...orderedItens.map(c => ({ key: c.key, colLetter: c.colLetter, header: c.header, secao: 'itens' })),
    ];
  } else {
    // Mantém intactas todas as linhas de 1 até linhaCabecalho (títulos, instruções e cabeçalhos originais do OMIE).
    const preservedRows = [];
    for (const rm of sdMatch[1].matchAll(/<row\b([^>]*?)(?:\/>|>([\s\S]*?)<\/row>)/g)) {
      const rNum = Number(rm[1].match(/\br="(\d+)"/)?.[1] || 0);
      if (rNum > 0 && rNum <= info.linhaCabecalho) preservedRows.push(rm[0]);
    }

    const orderedCols = Object.entries(info.mapaCampos)
      .map(([key, m]) => ({ key, ...m, tipo: fieldMeta.get(key)?.tipo || 'texto' }))
      .sort((a, b) => a.colIdx - b.colIdx);

    const injectedRows = rows.map((rowObj, i) => {
      const rowNum = info.primeiraLinhaDados + i;
      const cellsXml = [];
      for (const col of orderedCols) {
        if (col.colIdx > maxColIdx) maxColIdx = col.colIdx;
        const valor = tipoId === 'produtos' && col.key === 'codigo_integracao' ? (rowObj.codigo_integracao || (rowObj.codigo?.length<=20 ? rowObj.codigo : '')) : rowObj[col.key];
        const cell = renderCellXml(col.colLetter, rowNum, valor, col.tipo, info.estilosPorColuna[col.colIdx]);
        if (cell) cellsXml.push(cell);
      }
      return `<row r="${rowNum}">${cellsXml.join('')}</row>`;
    });

    updatedSheet = sheetXml.replace(
      /<sheetData\b[^>]*>[\s\S]*?<\/sheetData>/,
      `<sheetData>${preservedRows.join('')}${injectedRows.join('')}</sheetData>`
    );
    camposPreenchidos = orderedCols.map(c => ({ key: c.key, colLetter: c.colLetter, header: c.header }));
  }

  const dimRef = `A1:${colIndexToLetter(maxColIdx)}${lastRowNum}`;
  if (/<dimension\b[^>]*\/>/.test(updatedSheet)) {
    updatedSheet = updatedSheet.replace(/<dimension\b[^>]*\/>/, `<dimension ref="${dimRef}"/>`);
  }

  files.set(info.abaPath, new TextEncoder().encode(updatedSheet));
  // Se o modelo continha calcChain, removê-lo evita aviso de cadeia de cálculo desatualizada no Excel
  // mantendo todas as fórmulas e abas ocultas intactas.
  if (files.has('xl/calcChain.xml')) {
    files.delete('xl/calcChain.xml');
    if (files.has('[Content_Types].xml')) {
      const ct = decodeUtf8(await readZipEntry(files, '[Content_Types].xml')).replace(/<Override[^>]*PartName="\/xl\/calcChain\.xml"[^>]*\/>/g, '');
      files.set('[Content_Types].xml', new TextEncoder().encode(ct));
    }
    if (files.has('xl/_rels/workbook.xml.rels')) {
      const wr = decodeUtf8(await readZipEntry(files, 'xl/_rels/workbook.xml.rels')).replace(/<Relationship[^>]*Target="calcChain\.xml"[^>]*\/>/g, '');
      files.set('xl/_rels/workbook.xml.rels', new TextEncoder().encode(wr));
    }
  }

  const blob = zipEntries(files);
  return {
    blob,
    report: {
      ...info,
      linhasInjetadas: rows.length,
      ultimaLinha: lastRowNum,
      dimensao: dimRef,
      camposPreenchidos,
    },
  };
}

function buildSimpleSheetXml(headers, rows, typesByCol = []) {
  const cols = headers.map((h, i) => `<col min="${i + 1}" max="${i + 1}" width="${Math.max(16, Math.min(44, String(h).length + 6))}" customWidth="1"/>`).join('');
  const headerXml = `<row r="1">${headers.map((h, i) => `<c r="${colIndexToLetter(i)}1" t="inlineStr"><is><t xml:space="preserve">${xmlEscape(h)}</t></is></c>`).join('')}</row>`;
  const bodyXml = rows.map((row, rIdx) => {
    const rNum = rIdx + 2;
    return `<row r="${rNum}">${row.map((val, cIdx) => renderCellXml(colIndexToLetter(cIdx), rNum, val, typesByCol[cIdx] || 'texto', null)).join('')}</row>`;
  }).join('');
  return `<worksheet xmlns="${NS}"><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" state="frozen"/></sheetView></sheetViews><cols>${cols}</cols><sheetData>${headerXml}${bodyXml}</sheetData></worksheet>`;
}

export function gerarPlanilhaConferenciaOmie(tipoId, meta, rows, pendencias = [], equivalencias = [], materiaisDetalhe = []) {
  const def = OMIE_TIPOS[tipoId];
  if (!def) throw Error('Tipo de planilha OMIE desconhecido.');
  const headers = def.campos.map(c => c.label + (c.obrigatorio ? ' *' : ''));
  const types = def.campos.map(c => c.tipo);
  const body = rows.map(r => def.campos.map(c => r[c.key] ?? ''));

  const tabs = [
    {
      name: 'Dados_OMIE',
      xml: buildSimpleSheetXml(headers, body, types),
    },
    {
      name: 'Resumo',
      xml: buildSimpleSheetXml(
        ['Campo', 'Valor'],
        [
          ['Aviso importante', 'Planilha de conferência EWGEST. Para importar diretamente no OMIE sem editar no Excel, carregue o arquivo .xlsx modelo original baixado do OMIE na tela Integração OMIE.'],
          ['Tipo de planilha OMIE', def.titulo],
          ['Empresa', meta.empresa || ''],
          ['Obra', meta.obra || ''],
          ['Linhas geradas', rows.length],
          ['Materiais/itens técnicos da obra', Array.isArray(materiaisDetalhe) ? materiaisDetalhe.length : 0],
          ['Pendências abertas', pendencias.length],
          ['Gerado em', new Date().toISOString()],
        ],
        ['texto', 'texto']
      ),
    },
    {
      name: 'Pendencias',
      xml: buildSimpleSheetXml(
        ['Severidade', 'Origem', 'Campo faltante', 'Ação recomendada'],
        pendencias.length ? pendencias.map(p => [p.severidade, p.origem, p.campo, p.acao]) : [['OK', 'Geral', 'Nenhuma pendência crítica', 'Pronto para injeção no modelo oficial OMIE']],
        ['texto', 'texto', 'texto', 'texto']
      ),
    },
    {
      name: 'Equivalencias',
      xml: buildSimpleSheetXml(
        ['Tipo', 'Chave EWGEST', 'Valor OMIE', 'Código OMIE', 'NCM', 'Unidade OMIE'],
        equivalencias.map(e => [e.tipo, e.chave_ewgest, e.valor_omie, e.codigo_omie, e.ncm, e.unidade_omie]),
        ['texto', 'texto', 'texto', 'texto', 'texto', 'texto']
      ),
    },
  ];

  if (Array.isArray(materiaisDetalhe) && materiaisDetalhe.length) {
    tabs.push({
      name: 'Materiais_Necessarios',
      xml: buildSimpleSheetXml(
        ['Grupo', 'Código', 'Descrição', 'Cor/Acabamento', 'Fabricante', 'Unidade', 'Quantidade Necessária', 'Valor Unitário (R$)', 'Valor Total (R$)', 'NCM Confirmado', 'Status Fiscal NCM'],
        materiaisDetalhe.map(m => [
          m.grupo || '',
          m.codigo || '',
          m.descricao || '',
          m.acabamento || '',
          m.fabricante || '',
          m.unidade || '',
          Number(m.quantidade || 0),
          arredondar2(m.valor_unitario || 0),
          arredondar2(m.valor_total || 0),
          m.ncm || '',
          m.ncm_status || (m.ncm_confirmado ? 'Confirmado' : 'Sem NCM confirmado'),
        ]),
        ['texto', 'texto', 'texto', 'texto', 'texto', 'texto', 'numero', 'moeda', 'moeda', 'texto', 'texto']
      ),
    });
  }

  const files = new Map();
  const rels = tabs.map((_, i) => `<Relationship Id="rId${i + 1}" Type="${REL}/worksheet" Target="worksheets/sheet${i + 1}.xml"/>`).join('');
  const overrides = tabs.map((_, i) => `<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>`).join('');
  const sheetsXml = tabs.map((t, i) => `<sheet name="${xmlEscape(t.name)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>`).join('');

  files.set('_rels/.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>`);
  files.set('[Content_Types].xml', `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>${overrides}</Types>`);
  files.set('xl/workbook.xml', `<workbook xmlns="${NS}" xmlns:r="${REL}"><sheets>${sheetsXml}</sheets><calcPr fullCalcOnLoad="1"/></workbook>`);
  files.set('xl/_rels/workbook.xml.rels', `<Relationships xmlns="${PKG}">${rels}</Relationships>`);
  tabs.forEach((t, i) => files.set(`xl/worksheets/sheet${i + 1}.xml`, t.xml));
  return zipEntries(files);
}

function buscarEquivalencia(equivalencias, tipo, chave) {
  const alvo = normalizarTexto(chave);
  if (!alvo) return null;
  return (equivalencias || []).find(e => e.tipo === tipo && normalizarTexto(e.chave_ewgest) === alvo) || null;
}

export function identificarClienteObra(obra, obraDados) {
  const doc = normalizarDocumento(obraDados?.cliente_cnpj_cpf);
  if (doc) return doc;
  return (obraDados?.cliente_razao_social || obraDados?.cliente_nome_fantasia || obra?.cliente || '').trim();
}

export function identificarProjetoObra(obra, obraDados) {
  if (obraDados?.omie_projeto_nome?.trim()) return obraDados.omie_projeto_nome.trim();
  const cod = obra?.codigo ? `${obra.codigo} - ` : '';
  return `${cod}${obra?.nome || ''}`.trim().slice(0, 80);
}

function garantirUnicidadeFinanceira(rows, campoEntidade) {
  const vistos = new Map();
  return rows.map(r => {
    const baseKey = [
      normalizarTexto(r.categoria),
      normalizarTexto(r.nota_fiscal),
      normalizarTexto(r[campoEntidade]),
      arredondar2(r.valor_conta).toFixed(2),
      normalizarTexto(r.parcela),
      normalizarTexto(r.data_vencimento),
    ].join('|');
    const seq = (vistos.get(baseKey) || 0) + 1;
    vistos.set(baseKey, seq);
    if (seq === 1) return r;
    const novaParcela = `${String(seq).padStart(3, '0')}/${String(seq).padStart(3, '0')}`;
    return {
      ...r,
      parcela: novaParcela,
      observacoes: `${r.observacoes || ''} [Unicidade OMIE #${seq}]`.trim(),
    };
  });
}

export function analisarProntidaoObra(ctx) {
  const {
    obra = {},
    configEmpresa = {},
    obraDados = {},
    fornecedoresDados = [],
    equivalencias = [],
    esquadrias = [],
    faturamentos = [],
    despesas = [],
    romaneios = [],
    fornecedores = [],
  } = ctx || {};

  const pendencias = [];
  const addPend = (severidade, origem, campo, acao, tipos = []) =>
    pendencias.push({ severidade, origem, campo, acao, tipos });

  const faturamentosAtivos = faturamentos.filter(f => String(f.status || 'emitido').toLowerCase() !== 'cancelado');
  const despesasAtivas = despesas.filter(d => String(d.status || '').toLowerCase() !== 'cancelada' && String(d.status || '').toLowerCase() !== 'estornada');
  const romaneiosAtivos = romaneios.filter(r => String(r.status || 'emitido').toLowerCase() !== 'cancelado');

  if (!documentoValido(obraDados.cliente_cnpj_cpf)) {
    addPend(
      'CRITICA',
      'Cliente da Obra',
      'CNPJ / CPF do cliente',
      'Informe o CNPJ/CPF do cliente na memória da sessão ou via Planilha Complementar Simplificada (nunca salvo em banco/navegador).',
      ['pedido_venda', 'remessa_produto', 'contas_receber', 'clientes_fornecedores', 'ordem_servico']
    );
  }
  if (!String(obraDados.cliente_razao_social || obra.cliente || '').trim()) {
    addPend('CRITICA', 'Cliente da Obra', 'Razão Social do cliente', 'Preencha a Razão Social em memória exatamente como no cadastro do OMIE.', ['clientes_fornecedores']);
  }
  if (!String(obraDados.omie_conta_corrente || configEmpresa.conta_corrente_padrao || '').trim()) {
    addPend('CRITICA', 'Dados da Sessão', 'Conta Corrente OMIE', 'Informe em memória (ou via planilha complementar) o nome exato da Conta Corrente cadastrada no OMIE.', ['contas_receber', 'contas_pagar', 'ordem_servico']);
  }
  if (!String(configEmpresa.local_estoque_padrao || '').trim()) {
    addPend('CRITICA', 'Parâmetros OMIE', 'Local de Estoque OMIE', 'Informe o código ou descrição exata do Local de Estoque no OMIE.', ['pedido_venda', 'remessa_produto', 'produtos']);
  }
  if (!String(obraDados.omie_categoria_venda || configEmpresa.categoria_venda_padrao || '').trim()) {
    addPend('CRITICA', 'Parâmetros OMIE', 'Categoria de Venda / Receita OMIE', 'Informe a descrição exata da Categoria de Receita/Venda no OMIE.', ['pedido_venda', 'contas_receber']);
  }
  if (!String(obraDados.omie_categoria_servico || configEmpresa.categoria_servico_padrao || obraDados.omie_categoria_venda || configEmpresa.categoria_venda_padrao || '').trim()) {
    addPend('CRITICA', 'Ordens de Serviço (v1.3.2)', 'Categoria de Serviço OMIE', 'Informe a Categoria de Serviço no OMIE (ex.: Clientes - Serviços Prestados).', ['ordem_servico']);
  }
  if (!String(obraDados.os_tributacao_servico || configEmpresa.tributacao_servico_padrao || '').trim()) {
    addPend('CRITICA', 'Ordens de Serviço (v1.3.2)', 'Tributação do Serviço', 'Informe a Tributação do Serviço (ex.: Exigível ou Operação tributável) conforme o contador.', ['ordem_servico']);
  }
  if (!String(obraDados.os_codigo_servico_municipal || configEmpresa.codigo_servico_municipal_padrao || '').trim()) {
    addPend('CRITICA', 'Ordens de Serviço (v1.3.2)', 'Código do Serviço Municipal', 'Informe o Código do Serviço Municipal validado pelo contador.', ['ordem_servico']);
  }
  if (!String(obraDados.os_codigo_servico_lc116 || configEmpresa.codigo_servico_lc116_padrao || '').trim()) {
    addPend('CRITICA', 'Ordens de Serviço (v1.3.2)', 'Código do Serviço LC116', 'Informe o Código do Serviço LC116 (ex.: 07.02) validado pelo contador.', ['ordem_servico']);
  }
  if (romaneiosAtivos.length && !String(configEmpresa.categoria_remessa_padrao || '').trim()) {
    addPend('CRITICA', 'Parâmetros OMIE', 'Categoria de Remessa OMIE', 'Informe a Categoria usada para Remessa de Produto no OMIE.', ['remessa_produto']);
  }
  if (despesasAtivas.length && !String(configEmpresa.categoria_despesa_padrao || '').trim()) {
    const categoriasDespesa = [...new Set(despesasAtivas.map(d => d.categoria).filter(Boolean))];
    const semEq = categoriasDespesa.filter(cat => !buscarEquivalencia(equivalencias, 'categoria_despesa', cat)?.valor_omie);
    if (semEq.length) {
      addPend('CRITICA', 'Equivalências', `Categoria de Despesa OMIE (${semEq.join(', ')})`, 'Mapeie as categorias de despesa da obra ou defina uma Categoria de Despesa padrão do OMIE.', ['contas_pagar']);
    }
  }
  const materiaisAnalise = montarMateriaisNecessariosObra(ctx);
  const itensSemNcm = materiaisAnalise.filter(m => !m.ncm_confirmado);
  const ncmAusente = materiaisAnalise.filter(m => !m.ncm);
  const ncmSugerido = materiaisAnalise.filter(m => m.ncm_sugerido);
  if (ncmAusente.length) {
    const amostra = ncmAusente.slice(0, 5).map(m => `${m.codigo} (${m.grupo})`).join(', ');
    addPend('ALERTA', 'Classificação Fiscal (NCM)',
      `${ncmAusente.length} item(ns) sem NCM: ${amostra}${ncmAusente.length > 5 ? '…' : ''}`,
      'Defina uma regra permanente em Cadastros do sistema → NCM e CFOP. Somente os itens sem código ficam retidos.',
      ['produtos']);
  }
  if (ncmSugerido.length) addPend('ALERTA', 'Classificação Fiscal (NCM)',
    `${ncmSugerido.length} código(s) NCM sugeridos, não revisados`,
    'Confira em Cadastros do sistema → NCM e CFOP antes de uso fiscal. O cadastro do catálogo pode continuar.',
    ['produtos']);

  // Checa fornecedores usados nas despesas da obra sem CNPJ/CPF
  const fornMapByName = new Map();
  for (const f of fornecedores) {
    const fd = fornecedoresDados.find(x => x.fornecedor_id === f.id);
    fornMapByName.set(normalizarTexto(f.nome), { ...f, ...(fd || {}) });
  }
  const fornUsados = [...new Set(despesasAtivas.map(d => String(d.fornecedor || '').trim()).filter(Boolean))];
  const fornSemDoc = fornUsados.filter(nome => !documentoValido(fornMapByName.get(normalizarTexto(nome))?.cnpj_cpf));
  if (fornSemDoc.length) {
    addPend(
      'ALERTA',
      'Fornecedores da Obra',
      `CNPJ/CPF ausente para ${fornSemDoc.length} fornecedor(es): ${fornSemDoc.slice(0, 4).join(', ')}${fornSemDoc.length > 4 ? '…' : ''}`,
      'Cadastre o CNPJ/CPF dos fornecedores para garantir vínculo exato no OMIE sem divergência de grafia.',
      ['contas_pagar', 'clientes_fornecedores']
    );
  }

  const prontoPorTipo = {};
  for (const tipoId of Object.keys(OMIE_TIPOS)) {
    const bloqueios = pendencias.filter(p => p.severidade === 'CRITICA' && p.tipos.includes(tipoId));
    prontoPorTipo[tipoId] = { pronto: bloqueios.length === 0, bloqueios: bloqueios.length };
  }

  return {
    pendencias,
    prontoPorTipo,
    resumo: {
      esquadrias: esquadrias.length,
      faturamentosAtivos: faturamentosAtivos.length,
      despesasAtivas: despesasAtivas.length,
      romaneiosAtivos: romaneiosAtivos.length,
      fornecedoresNaObra: fornUsados.length,
      fornecedoresSemCnpj: fornSemDoc.length,
      itensSemNcmConfirmado: itensSemNcm.length,
      itensNcmAusente: ncmAusente.length,
      itensNcmSugerido: ncmSugerido.length,
      pendenciasCriticas: pendencias.filter(p => p.severidade === 'CRITICA').length,
      alertas: pendencias.filter(p => p.severidade === 'ALERTA').length,
    },
  };
}

export function montarLinhasOmie(tipoId, ctx) {
  const {
    obra = {},
    configEmpresa = {},
    obraDados = {},
    fornecedoresDados = [],
    equivalencias = [],
    esquadrias = [],
    precificacaoItens = [],
    faturamentos = [],
    faturamentoItens = [],
    despesas = [],
    romaneios = [],
    romaneioItens = [],
    fornecedores = [],
    comprasPedidos = [],
    comprasPedidosItens = [],
  } = ctx || {};

  const cliente = identificarClienteObra(obra, obraDados);
  const projeto = identificarProjetoObra(obra, obraDados);
  const departamento = (obraDados.omie_departamento || projeto).trim();
  const contaCorrente = (obraDados.omie_conta_corrente || configEmpresa.conta_corrente_padrao || '').trim();
  const localEstoque = (configEmpresa.local_estoque_padrao || '').trim();
  const parcelas = Number(obraDados.omie_parcelas || configEmpresa.parcelas_padrao || 1);
  const parcelasTextoPv = parcelas === 1 ? 'A Vista' : `${parcelas} Parcelas`;
  const prazoDias = Number(configEmpresa.prazo_vencimento_dias ?? 30);
  const unidadePadrao = (configEmpresa.unidade_padrao || 'UN').trim();
  const origemPadrao = (configEmpresa.origem_mercadoria_padrao || '').trim();
  const prefixoObraCod = slugArquivoOmie(obra.codigo || '').slice(0, 16);

  const esqById = new Map(esquadrias.map(e => [e.id, e]));
  const precByEsq = new Map(precificacaoItens.map(p => [p.esquadria_id, p]));
  const fornByName = new Map();
  for (const f of fornecedores) {
    const fd = fornecedoresDados.find(x => x.fornecedor_id === f.id) || {};
    fornByName.set(normalizarTexto(f.nome), { ...f, ...fd });
  }

  const resolverProduto = (codigoEsq, fallbackCategoria = 'fabricacao') => {
    const eq = buscarEquivalencia(equivalencias, 'tipologia_produto', codigoEsq);
    if (eq?.codigo_omie) return eq.codigo_omie;
    if (eq?.valor_omie) return eq.valor_omie;
    if (fallbackCategoria === 'instalacao' && configEmpresa.codigo_produto_instalacao) return configEmpresa.codigo_produto_instalacao;
    if (configEmpresa.codigo_produto_fabricacao) return configEmpresa.codigo_produto_fabricacao;
    const codBase = String(codigoEsq || 'ESQUADRIA').trim();
    return prefixoObraCod ? `${prefixoObraCod}-${codBase}`.slice(0, 60) : codBase;
  };

  if (tipoId === 'pedido_venda') {
    const codIntPv = `EWPV-${slugArquivoOmie(obra.codigo || obra.id || 'OBRA')}`.slice(0, 20);
    const ativos = faturamentos.filter(f => String(f.status || 'emitido').toLowerCase() !== 'cancelado');
    const fabFats = ativos.filter(f => normalizarTexto(f.categoria) === 'fabricacao');
    const basePedidoFats = (ctx.detalharQuantidadesApi || fabFats.length) ? fabFats : ativos.filter(f => normalizarTexto(f.categoria) !== 'instalacao');
    const rows = [];
    for (const fat of basePedidoFats) {
      const catEq = buscarEquivalencia(equivalencias, 'categoria_faturamento', fat.categoria);
      const catOmie = (obraDados.omie_categoria_venda || catEq?.valor_omie || configEmpresa.categoria_venda_padrao || '').trim();
      const dataPrev = formatarDataBR(fat.data_faturamento || fat.criado_em);
      const itens = faturamentoItens.filter(it => it.faturamento_id === fat.id && Number(it.quantidade || 0) > 0);
      if (itens.length) {
        for (const it of itens) {
          const esq = esqById.get(it.esquadria_id) || {};
          const qtd = Number(it.quantidade || 1);
          const total = arredondar2(it.valor_total || 0);
          const unit = qtd > 0 ? arredondar2(total / qtd) : total;
          rows.push({
            codigo_integracao: codIntPv,
            codigo_integracao_item: `IT-${slugArquivoOmie(esq.codigo || String(rows.length + 1))}`.slice(0, 20),
            cliente,
            previsao_faturamento: dataPrev,
            categoria: catOmie,
            numero_parcelas: parcelasTextoPv,
            produto: resolverProduto(esq.codigo, fat.categoria),
            local_estoque: localEstoque,
            quantidade: qtd,
            preco_unitario: unit,
            valor_desconto: 0,
            categoria_item: catOmie,
            conta_corrente: contaCorrente,
            numero_pedido: String(fat.numero_documento || `${obra.codigo || 'OBRA'}-${fat.id?.slice(0, 6) || '1'}`).slice(0, 20),
            projeto,
            departamento,
            vendedor: obraDados.omie_vendedor || '',
            cfop: configEmpresa.cfop_venda_interna || '',
            unidade: unidadePadrao,
            dados_adicionais_nf: `Obra ${projeto}`,
            observacoes: `Obra ${projeto} · ${fat.observacoes || 'Fabricação de esquadrias'}`.replace(/\s+/g, ' ').trim(),
            observacoes_item: `Obra ${projeto} · ${esq.codigo || ''} ${esq.descricao || ''} · ${fat.observacoes || ''}`.replace(/\s+/g, ' ').trim(),
          });
        }
      } else {
        rows.push({
          codigo_integracao: codIntPv,
          codigo_integracao_item: `IT-${rows.length + 1}`,
          cliente,
          previsao_faturamento: dataPrev,
          categoria: catOmie,
          numero_parcelas: parcelasTextoPv,
          produto: resolverProduto(fat.categoria, fat.categoria),
          local_estoque: localEstoque,
          quantidade: 1,
          preco_unitario: arredondar2(fat.valor_total || 0),
          valor_desconto: 0,
          categoria_item: catOmie,
          conta_corrente: contaCorrente,
          numero_pedido: String(fat.numero_documento || `${obra.codigo || 'OBRA'}-FAT`).slice(0, 20),
          projeto,
          departamento,
          vendedor: obraDados.omie_vendedor || '',
          cfop: configEmpresa.cfop_venda_interna || '',
          unidade: unidadePadrao,
          dados_adicionais_nf: `Obra ${projeto}`,
          observacoes: `Obra ${projeto} · Faturamento ${fat.categoria || ''} · ${fat.observacoes || ''}`.replace(/\s+/g, ' ').trim(),
          observacoes_item: `Obra ${projeto} · Faturamento ${fat.categoria || ''}`.replace(/\s+/g, ' ').trim(),
        });
      }
    }
    // Se ainda não há faturamentos emitidos, permite pré-geração a partir das esquadrias precificadas da obra
    if (!rows.length && esquadrias.length) {
      const catOmie = (obraDados.omie_categoria_venda || configEmpresa.categoria_venda_padrao || '').trim();
      const dataPrev = formatarDataBR(obra.prazo_previsto || new Date().toISOString().slice(0, 10));
      for (const esq of esquadrias) {
        const prec = precByEsq.get(esq.id);
        const qtd = Number(esq.quantidade || 0);
        if (qtd <= 0) continue;
        const fabCent = Math.round(Number(prec?.fabricacao_centavos || 0));
        const divisivelExato = (fabCent % qtd) === 0;
        const qtdLinha = divisivelExato ? qtd : 1;
        const unit = divisivelExato ? (fabCent / qtd) / 100 : fabCent / 100;
        const qtdNota = divisivelExato ? '' : ` · ${qtd} un (total exato sem arredondamento)`;
        rows.push({
          codigo_integracao: codIntPv,
          codigo_integracao_item: `IT-${slugArquivoOmie(esq.codigo || String(rows.length + 1))}`.slice(0, 20),
          cliente,
          previsao_faturamento: dataPrev,
          categoria: catOmie,
          numero_parcelas: parcelasTextoPv,
          produto: resolverProduto(esq.codigo, 'fabricacao'),
          local_estoque: localEstoque,
          ...(ctx.detalharQuantidadesApi ? {pecasApi:qtd, totalCentavosApi:fabCent, descricaoApi:[esq.codigo,esq.descricao,esq.largura_mm && esq.altura_mm ? esq.largura_mm+'x'+esq.altura_mm+' mm' : ''].filter(Boolean).join(' · ')} : {}),
          quantidade: qtdLinha,
          preco_unitario: unit,
          valor_desconto: 0,
          categoria_item: catOmie,
          conta_corrente: contaCorrente,
          numero_pedido: String(obra.codigo || obra.nome || 'OBRA').slice(0, 20),
          projeto,
          departamento,
          vendedor: obraDados.omie_vendedor || '',
          cfop: configEmpresa.cfop_venda_interna || '',
          unidade: unidadePadrao,
          dados_adicionais_nf: `Obra ${projeto}`,
          observacoes: `Obra ${projeto} · Fabricação de esquadrias`,
          observacoes_item: `Obra ${projeto} · ${esq.codigo} ${esq.descricao || ''} (${esq.largura_mm || 0}x${esq.altura_mm || 0}mm)${qtdNota}`.trim(),
        });
      }
    }
    return rows;
  }

  if (tipoId === 'pedido_compra') {
    // Exporta EXCLUSIVAMENTE pedidos de compra efetivamente aprovados no EWGEST (nunca rascunhos/cancelados nem necessidades de materiais).
    const statusPermitidos = new Set(['aprovado', 'emitido', 'confirmado', 'enviado', 'autorizado', 'parcial', 'recebido']);
    const aprovados = (comprasPedidos || []).filter(p => statusPermitidos.has(normalizarTexto(p.status)));
    const catCompra = (obraDados.omie_categoria_compra || configEmpresa.categoria_compra_padrao || configEmpresa.categoria_despesa_padrao || '').trim();
    const rows = [];
    for (const ped of aprovados) {
      const fRec = fornByName.get(normalizarTexto(ped.fornecedor_nome || ped.fornecedor)) || {};
      const fornIdOmie = normalizarDocumento(fRec.cnpj_cpf) || (fRec.razao_social || ped.fornecedor_nome || ped.fornecedor || '').trim();
      const codIntPc = `EWPC-${slugArquivoOmie(ped.numero || ped.id || '1')}`.slice(0, 20);
      const dataPrev = formatarDataBR(ped.data_previsao || ped.previsao_entrega || ped.criado_em || new Date().toISOString().slice(0, 10), ped.data_previsao ? 0 : 15);
      const itensPed = (comprasPedidosItens || []).filter(it => it.pedido_id === ped.id && Number(it.quantidade || 0) > 0);
      if (itensPed.length) {
        for (const it of itensPed) {
          const codProd = String(it.codigo_omie || it.codigo || it.descricao || 'MATERIAL').trim();
          rows.push({
            codigo_integracao: codIntPc,
            fornecedor: fornIdOmie,
            previsao_entrega: dataPrev,
            categoria: catCompra,
            numero_parcelas: String(ped.condicao_pagamento || parcelasTextoPv),
            comprador: String(ped.comprador || ''),
            projeto,
            conta_corrente: contaCorrente,
            numero_pedido: String(ped.numero || ped.id || '').slice(0, 20),
            contato: String(ped.contato || ''),
            observacoes: `Obra ${projeto} · Pedido aprovado ${ped.numero || ''} · ${ped.observacoes || ''}`.replace(/\s+/g, ' ').trim(),
            observacao_interna: `Origem EWGEST (pedido aprovado; não gera Conta a Pagar automaticamente)`,
            codigo_integracao_item: `PCIT-${rows.length + 1}`,
            produto: codProd,
            local_estoque: localEstoque,
            quantidade: Number(it.quantidade || 0),
            preco_unitario: arredondar2(it.valor_unitario ?? it.preco_unitario ?? 0),
            valor_desconto: arredondar2(it.valor_desconto || 0),
            observacoes_item: `${it.descricao || codProd}${it.unidade ? ` (${it.unidade})` : ''}${it.observacoes ? ` · ${it.observacoes}` : ''}`.trim(),
          });
        }
      } else if (Number(ped.valor_total || 0) > 0) {
        rows.push({
          codigo_integracao: codIntPc,
          fornecedor: fornIdOmie,
          previsao_entrega: dataPrev,
          categoria: catCompra,
          numero_parcelas: String(ped.condicao_pagamento || parcelasTextoPv),
          comprador: String(ped.comprador || ''),
          projeto,
          conta_corrente: contaCorrente,
          numero_pedido: String(ped.numero || ped.id || '').slice(0, 20),
          contato: String(ped.contato || ''),
          observacoes: `Obra ${projeto} · Pedido aprovado ${ped.numero || ''} · ${ped.observacoes || ''}`.replace(/\s+/g, ' ').trim(),
          observacao_interna: `Origem EWGEST (pedido aprovado; não gera Conta a Pagar automaticamente)`,
          codigo_integracao_item: `PCIT-${rows.length + 1}`,
          produto: `PEDIDO-${String(ped.numero || ped.id || '1').slice(0, 20)}`,
          local_estoque: localEstoque,
          quantidade: 1,
          preco_unitario: arredondar2(ped.valor_total || 0),
          valor_desconto: 0,
          observacoes_item: `Pedido de compra aprovado ${ped.numero || ''} — Obra ${projeto}`.trim(),
        });
      }
    }
    return rows;
  }

  if (tipoId === 'servicos') {
    const trib = (obraDados.os_tributacao_servico || configEmpresa.tributacao_servico_padrao || 'Exigível').trim();
    const codMun = (obraDados.os_codigo_servico_municipal || configEmpresa.codigo_servico_municipal_padrao || '').trim();
    const codLc116 = (obraDados.os_codigo_servico_lc116 || configEmpresa.codigo_servico_lc116_padrao || '').trim();
    let totalInstCent = 0;
    for (const esq of esquadrias) {
      const prec = precByEsq.get(esq.id);
      if (prec) totalInstCent += Math.round(Number(prec.instalacao_centavos || 0));
    }
    if (totalInstCent <= 0 && !obraDados.os_descricao_servico) return [];
    const codServ = `INST-${slugArquivoOmie(obra.codigo || 'OBRA')}`.slice(0, 20);
    return [{
      codigo_integracao: `EWSV-${slugArquivoOmie(obra.codigo || obra.id || 'OBRA')}`.slice(0, 20),
      codigo_servico: codServ,
      descricao_resumida: `Instalação de esquadrias - ${obra.codigo || obra.nome || 'Obra'}`.slice(0, 120),
      tributacao_servico: trib,
      codigo_servico_municipal: codMun,
      codigo_servico_lc116: codLc116,
      codigo_nbs: obraDados.os_codigo_nbs || '',
      preco_unitario: arredondar2(totalInstCent / 100),
      descricao_completa: (obraDados.os_descricao_servico || `Serviços de instalação e montagem de esquadrias de alumínio — Obra ${projeto}`).trim(),
      aliquota_iss: obraDados.os_aliquota_iss ?? '',
      reter_iss: obraDados.os_reter_iss || 'Não',
    }];
  }

  if (tipoId === 'remessa_produto') {
    const ativos = romaneios.filter(r => String(r.status || 'emitido').toLowerCase() !== 'cancelado');
    const catOmie = (configEmpresa.categoria_remessa_padrao || configEmpresa.categoria_venda_padrao || '').trim();
    const rows = [];
    for (const rom of ativos) {
      const dataSaida = formatarDataBR(rom.data_saida || rom.criado_em);
      const itens = romaneioItens.filter(it => it.romaneio_id === rom.id && Number(it.quantidade || 0) > 0);
      for (const it of itens) {
        const prec = precByEsq.get(it.esquadria_id);
        const esq = esqById.get(it.esquadria_id);
        const qtdEsq = Number(esq?.quantidade || it.quantidade || 1);
        const unit = prec && qtdEsq > 0 ? arredondar2((Number(prec.fabricacao_centavos || 0) / 100) / qtdEsq) : 0;
        const localEq = buscarEquivalencia(equivalencias, 'local_estoque', it.fabrica);
        rows.push({
          cliente,
          previsao_faturamento: dataSaida,
          categoria: catOmie,
          produto: resolverProduto(it.codigo, 'fabricacao'),
          local_estoque: localEq?.valor_omie || localEq?.codigo_omie || localEstoque,
          quantidade: Number(it.quantidade || 0),
          preco_unitario: unit,
          valor_desconto: 0,
          unidade_tributavel: it.unidade || unidadePadrao,
          quantidade_tributavel: Number(it.quantidade || 0),
          projeto,
          departamento,
          cfop: configEmpresa.cfop_remessa || '',
          observacoes: `Romaneio #${rom.numero || ''} · Obra ${projeto} · ${it.localizacao || ''} · Motorista: ${rom.motorista || '-'} · Placa: ${rom.placa || '-'}`.replace(/\s+/g, ' ').trim(),
        });
      }
    }
    return rows;
  }

  if (tipoId === 'contas_receber') {
    const ativos = faturamentos.filter(f => String(f.status || 'emitido').toLowerCase() !== 'cancelado');
    const rows = ativos.map((fat, idx) => {
      const catEq = buscarEquivalencia(equivalencias, 'categoria_faturamento', fat.categoria);
      const catOmie = (obraDados.omie_categoria_venda || catEq?.valor_omie || configEmpresa.categoria_venda_padrao || '').trim();
      const baseData = fat.data_faturamento || fat.criado_em;
      return {
        cliente,
        categoria: catOmie,
        conta_corrente: contaCorrente,
        valor_conta: arredondar2(fat.valor_total || 0),
        data_registro: formatarDataBR(baseData),
        data_vencimento: formatarDataBR(baseData, prazoDias),
        data_previsao: formatarDataBR(baseData, prazoDias),
        parcela: `${String(idx + 1).padStart(3, '0')}/${String(ativos.length).padStart(3, '0')}`,
        nota_fiscal: String(fat.numero_documento || `FAT-${obra.codigo || 'OBRA'}-${idx + 1}`),
        projeto,
        departamento,
        observacoes: `Obra ${projeto} · ${fat.categoria || 'faturamento'} · ${fat.observacoes || ''}`.replace(/\s+/g, ' ').trim(),
      };
    });
    return garantirUnicidadeFinanceira(rows, 'cliente');
  }

  if (tipoId === 'contas_pagar') {
    const ativas = despesas.filter(d => !['cancelada', 'estornada', 'rejeitada'].includes(String(d.status || '').toLowerCase()));
    const rows = ativas.map((desp, idx) => {
      const fRec = fornByName.get(normalizarTexto(desp.fornecedor));
      const fornIdOmie = normalizarDocumento(fRec?.cnpj_cpf) || (fRec?.razao_social || desp.fornecedor || '').trim();
      const catEq = buscarEquivalencia(equivalencias, 'categoria_despesa', desp.categoria);
      const catOmie = (catEq?.valor_omie || fRec?.omie_categoria_padrao || configEmpresa.categoria_despesa_padrao || '').trim();
      const baseData = desp.data_documento || desp.criado_em;
      return {
        fornecedor: fornIdOmie,
        categoria: catOmie,
        conta_corrente: contaCorrente,
        valor_conta: arredondar2(desp.valor || 0),
        data_registro: formatarDataBR(baseData),
        data_vencimento: formatarDataBR(baseData, prazoDias),
        data_emissao: formatarDataBR(baseData),
        parcela: `${String(idx + 1).padStart(3, '0')}/${String(ativas.length).padStart(3, '0')}`,
        nota_fiscal: String(desp.numero_documento || `DESP-${idx + 1}`),
        chave_nfe: String(desp.chave_nfe || ''),
        projeto,
        departamento,
        observacoes: `Obra ${projeto} · ${desp.categoria || ''} · ${desp.observacoes || ''}`.replace(/\s+/g, ' ').trim(),
      };
    });
    return garantirUnicidadeFinanceira(rows, 'fornecedor');
  }

  if (tipoId === 'clientes_fornecedores') {
    const rows = [];
    const vistos = new Set();
    const cliKey = normalizarDocumento(obraDados.cliente_cnpj_cpf) || normalizarTexto(obraDados.cliente_razao_social || obra.cliente);
    if (cliKey) {
      vistos.add(cliKey);
      rows.push({
        codigo_integracao: `EWCLI-${slugArquivoOmie(obra.codigo || obra.id || 'OBRA')}`.slice(0, 60),
        cnpj_cpf: normalizarDocumento(obraDados.cliente_cnpj_cpf),
        razao_social: (obraDados.cliente_razao_social || obra.cliente || '').trim(),
        nome_fantasia: (obraDados.cliente_nome_fantasia || obraDados.cliente_razao_social || obra.cliente || '').trim(),
        e_cliente: 'Sim',
        e_fornecedor: 'Não',
        tags: 'Cliente',
        ie: obraDados.cliente_ie || '',
        endereco: obraDados.cliente_endereco || '',
        numero: obraDados.cliente_numero || '',
        bairro: obraDados.cliente_bairro || '',
        complemento: obraDados.cliente_complemento || '',
        cidade: obraDados.cliente_cidade || '',
        uf: (obraDados.cliente_uf || '').toUpperCase(),
        cep: normalizarDocumento(obraDados.cliente_cep),
        email: obraDados.cliente_email || '',
        telefone: obraDados.cliente_telefone || '',
        observacoes: `Cliente da obra ${projeto}`,
      });
    }
    const fornUsados = [...new Set([
      ...despesas.map(d => String(d.fornecedor || '').trim()),
      ...(comprasPedidos || []).map(p => String(p.fornecedor_nome || p.fornecedor || '').trim()),
    ].filter(Boolean))];
    for (const nomeForn of fornUsados) {
      const fRec = fornByName.get(normalizarTexto(nomeForn)) || {};
      const key = normalizarDocumento(fRec.cnpj_cpf) || normalizarTexto(fRec.razao_social || nomeForn);
      if (!key || vistos.has(key)) continue;
      vistos.add(key);
      rows.push({
        codigo_integracao: `EWFORN-${slugArquivoOmie(fRec.id || nomeForn)}`.slice(0, 60),
        cnpj_cpf: normalizarDocumento(fRec.cnpj_cpf),
        razao_social: (fRec.razao_social || nomeForn).trim(),
        nome_fantasia: (fRec.nome_fantasia || nomeForn).trim(),
        e_cliente: 'Não',
        e_fornecedor: 'Sim',
        tags: 'Fornecedor',
        ie: fRec.ie || '',
        endereco: fRec.endereco || '',
        numero: '',
        bairro: '',
        complemento: '',
        cidade: fRec.cidade || '',
        uf: (fRec.uf || '').toUpperCase(),
        cep: normalizarDocumento(fRec.cep),
        email: fRec.email || '',
        telefone: fRec.telefone || '',
        observacoes: `Fornecedor vinculado à obra ${projeto}`,
      });
    }
    return rows;
  }

  if (tipoId === 'produtos') {
    const porCodigo = new Map();
    const materiaisDet = montarMateriaisNecessariosObra(ctx);
    for (const item of materiaisDet) {
      const cod = item.codigo_omie || item.codigo;
      if (!cod || porCodigo.has(cod)) continue;
      porCodigo.set(cod, {
        codigo_integracao: cod.length <= 20 ? cod : undefined,
        compraFiscal: item.compraFiscal,
        codigo: cod,
        descricao: String(item.descricao || cod).slice(0, 120),
        ncm: item.ncm || '',
        unidade: item.unidade || unidadePadrao,
        local_estoque: localEstoque,
        tipo_bloco_k: item.grupo === 'Esquadria' ? '04 - Produto Acabado' : '01 - Matéria Prima',
        origem: origemPadrao,
        preco_unitario: arredondar2(item.valor_unitario || 0),
        observacoes: [
          `Cadastro catálogo (${item.grupo})`,
          item.codigo_visivel && item.codigo_visivel !== cod ? `Código na obra: ${item.codigo_visivel}` : '',
          item.acabamento ? `Acabamento: ${item.acabamento}` : '',
          item.fabricante ? `Fabricante: ${item.fabricante}` : '',
          !item.ncm_confirmado ? 'ATENÇÃO: NCM pendente de confirmação fiscal' : '',
          !origemPadrao ? 'ATENÇÃO: Origem fiscal pendente de confirmação' : '',
        ].filter(Boolean).join(' · ').slice(0, 240),
      });
    }
    return [...porCodigo.values()];
  }

  if (tipoId === 'ordem_servico') {
    const catServ = (
      obraDados.omie_categoria_servico
      || configEmpresa.categoria_servico_padrao
      || obraDados.omie_categoria_venda
      || configEmpresa.categoria_venda_padrao
      || ''
    ).trim();
    const trib = (obraDados.os_tributacao_servico || configEmpresa.tributacao_servico_padrao || 'Exigível').trim();
    const codMun = (obraDados.os_codigo_servico_municipal || configEmpresa.codigo_servico_municipal_padrao || '').trim();
    const codLc116 = (obraDados.os_codigo_servico_lc116 || configEmpresa.codigo_servico_lc116_padrao || '').trim();
    const condPagto = (obraDados.omie_parcelas_descricao || (parcelas === 1 ? 'À Vista' : `${parcelas} Parcelas`)).trim();
    // A coluna BF do modelo oficial pede o nome da etapa e é opcional. A API usa outro campo (cEtapa).
    const etapaOs = String(obraDados.os_etapa || '').trim();
    const cidadePrest = (obraDados.os_cidade_prestacao || obraDados.cliente_cidade || '').trim();
    const codObra = String(obra.codigo || '').trim();
    const itensManuais = Array.isArray(ctx?.itensOsManuais) ? ctx.itensOsManuais.filter(x => Number(x.quantidade || 0) > 0 || Number(x.valor_unitario || 0) > 0) : [];

    // O modelo 1.3.2 limita B e AC a 30 caracteres. Use a identidade integral da obra
    // e da referência para um identificador estável sem truncar prefixos iguais.
    const chaveOs = (prefixo, ref) => {
      const identificador = JSON.stringify([String(obra.id || codObra || projeto || 'OBRA'), String(ref)]);
      let hash = 0x6c62272e07bb014262b821756295c58dn;
      const mask = (1n << 128n) - 1n;
      for (const byte of new TextEncoder().encode(identificador)) {
        hash = ((hash ^ BigInt(byte)) * 0x1000000000000000000013bn) & mask;
      }
      return prefixo + hash.toString(36).toUpperCase().padStart(25, '0');
    };
    const makeOsRow = (ref, desc, qtd, unit, dataPrev, obsExtra = '', lc116Item = '', munItem = '') => ({
      codigo_integracao: chaveOs('EWOS-', ref),
      cliente,
      previsao_faturamento: formatarDataBR(dataPrev || obra.prazo_previsto || new Date().toISOString().slice(0, 10)),
      numero_parcelas: condPagto,
      categoria: catServ,
      conta_corrente: contaCorrente,
      tributacao_servico: trib,
      codigo_servico_municipal: munItem || codMun,
      codigo_servico_lc116: lc116Item || codLc116,
      quantidade: Number(qtd || 1),
      valor_unitario: arredondar2(unit || 0),
      descricao_servico: String(desc || obraDados.os_descricao_servico || `Serviços de instalação/montagem — Obra ${projeto}`).trim(),
      categoria_item: catServ,
      projeto,
      vendedor: obraDados.omie_vendedor || '',
      numero_pedido: codObra || obra.nome || '',
      codigo_obra: codObra,
      cidade_prestacao: cidadePrest,
      dados_adicionais_nf: `Obra ${projeto}${codObra ? ` (${codObra})` : ''}`.trim(),
      observacoes: [obraDados.os_observacoes, obsExtra, `Obra ${projeto}`].filter(Boolean).join(' · ').trim(),
      codigo_integracao_item: chaveOs('EWIT-', ref),
      codigo_nbs: obraDados.os_codigo_nbs || '',
      nao_gerar_conta_receber: 'Não',
      aliquota_iss: obraDados.os_aliquota_iss ?? '',
      reter_iss: obraDados.os_reter_iss || 'Não',
      etapa: etapaOs,
    });

    if (itensManuais.length) {
      return itensManuais.map((it, idx) =>
        makeOsRow(
          it.referencia || `MAN-${idx + 1}`,
          it.descricao_servico,
          it.quantidade || 1,
          it.valor_unitario || 0,
          it.previsao_faturamento,
          it.observacoes || '',
          it.codigo_servico_lc116 || '',
          it.codigo_servico_municipal || ''
        )
      );
    }

    const ativos = faturamentos.filter(f => String(f.status || 'emitido').toLowerCase() !== 'cancelado');
    const osFats = ativos.filter(f => normalizarTexto(f.categoria) === 'instalacao');
    if (osFats.length) {
      return osFats.map((fat, idx) =>
        makeOsRow(
          fat.numero_documento || `FAT-${idx + 1}`,
          obraDados.os_descricao_servico || `Serviço de instalação de esquadrias — Obra ${projeto}`,
          1,
          arredondar2(fat.valor_total || 0),
          fat.data_faturamento || fat.criado_em,
          fat.observacoes || ''
        )
      );
    }

    // Aproveita os valores de instalação já precificados por esquadria/categoria no EWGEST (sem exigir redigitação),
    // agrupando todos os itens na MESMA Ordem de Serviço da obra (mesmo codigo_integracao, item único EWIT por esquadria).
    const itensInstPrec = [];
    const codOsObraUnico = chaveOs('EWOS-', 'OBRA-INST');
    for (const esq of esquadrias) {
      const prec = precByEsq.get(esq.id);
      const qtd = Number(esq.quantidade || 0);
      const instCent = Math.round(Number(prec?.instalacao_centavos || 0));
      if (qtd <= 0 || instCent <= 0) continue;
      // Arredondamento exato em centavos: se divisível exatamente por qtd, usa valor unitário exato;
      // caso contrário mantém qtd=1 com o total exato da esquadria para evitar divergência de centavos.
      const divisivelExato = (instCent % qtd) === 0;
      const qtdLinha = divisivelExato ? qtd : 1;
      const unitLinha = divisivelExato ? (instCent / qtd) / 100 : instCent / 100;
      const catSnap = prec?.categoria_nome_snapshot ? ` [${prec.categoria_nome_snapshot}]` : '';
      const qtdInfo = divisivelExato ? '' : ` (${qtd} un — total exato sem arredondamento)`;
      const row = makeOsRow(
        `INST-${esq.codigo || esq.id}`,
        `Instalação ${esq.codigo || ''} - ${esq.descricao || 'Esquadria'}${catSnap}${qtdInfo}`.replace(/\s+/g, ' ').trim(),
        qtdLinha,
        unitLinha,
        obraDados.os_previsao_faturamento || obra.prazo_previsto,
        esq.localizacao ? `Local: ${esq.localizacao}` : ''
      );
      row.codigo_integracao = codOsObraUnico;
      itensInstPrec.push(row);
    }
    if (itensInstPrec.length) return itensInstPrec;

    if (ativos.length) {
      return ativos.map((fat, idx) =>
        makeOsRow(
          fat.numero_documento || `FAT-${idx + 1}`,
          obraDados.os_descricao_servico || `Serviço de ${fat.categoria || 'instalação'} de esquadrias — Obra ${projeto}`,
          1,
          arredondar2(fat.valor_total || 0),
          fat.data_faturamento || fat.criado_em,
          fat.observacoes || ''
        )
      );
    }

    // Fallback final: linha manual em memória somente quando a obra não possui instalação precificada nem faturamentos
    const valManual = arredondar2(obraDados.os_valor_unitario || 0);
    const qtdManual = Number(obraDados.os_quantidade || 1);
    if (valManual > 0 || obraDados.os_descricao_servico) {
      return [
        makeOsRow(
          obraDados.os_referencia || '001',
          obraDados.os_descricao_servico || `Serviços de instalação de esquadrias — Obra ${projeto}`,
          qtdManual > 0 ? qtdManual : 1,
          valManual,
          obraDados.os_previsao_faturamento || obra.prazo_previsto
        ),
      ];
    }
    return [];
  }

  throw Error('Tipo de planilha OMIE não suportado: ' + tipoId);
}

export const COMPLEMENTAR_CAMPOS = [
  ['cliente_cnpj_cpf', 'CNPJ ou CPF do cliente da obra (somente números ou formatado)'],
  ['cliente_razao_social', 'Razão Social / Nome Completo do cliente no OMIE'],
  ['cliente_nome_fantasia', 'Nome Fantasia / Nome Abreviado do cliente no OMIE'],
  ['cliente_ie', 'Inscrição Estadual (opcional)'],
  ['cliente_email', 'E-mail do cliente (opcional)'],
  ['cliente_telefone', 'Telefone do cliente (opcional)'],
  ['cliente_cep', 'CEP do cliente (opcional)'],
  ['cliente_endereco', 'Logradouro / Endereço (opcional)'],
  ['cliente_numero', 'Número do endereço (opcional)'],
  ['cliente_bairro', 'Bairro (opcional)'],
  ['cliente_cidade', 'Cidade (opcional)'],
  ['cliente_uf', 'UF / Estado (2 letras, opcional)'],
  ['omie_conta_corrente', 'Nome exato da Conta Corrente no OMIE (obrigatório para CR/CP/OS)'],
  ['omie_categoria_venda', 'Categoria de Venda / Receita no OMIE'],
  ['omie_categoria_servico', 'Categoria de Serviço no OMIE (ex.: Clientes - Serviços Prestados)'],
  ['omie_parcelas_descricao', 'Condição de pagamento na OS (ex.: À Vista, 2 Parcelas)'],
  ['omie_projeto_nome', 'Nome do Projeto no OMIE (padrão: código + nome da obra)'],
  ['omie_departamento', 'Departamento no OMIE (opcional)'],
  ['omie_vendedor', 'Vendedor no OMIE (opcional)'],
  ['os_tributacao_servico', 'Tributação do Serviço na OS v1.3.2 (ex.: Exigível, Operação tributável)'],
  ['os_codigo_servico_municipal', 'Código do Serviço Municipal na OS v1.3.2 (validar com contador)'],
  ['os_codigo_servico_lc116', 'Código do Serviço LC116 na OS v1.3.2 (ex.: 07.02)'],
  ['os_descricao_servico', 'Descrição padrão do serviço na OS'],
  ['os_cidade_prestacao', 'Cidade de prestação do serviço'],
  ['os_etapa', 'Etapa da OS (nome exato no OMIE, opcional)'],
  ['os_observacoes', 'Observações internas da OS'],
  ['ncm_esquadrias_sessao', 'NCM fiscal complementar (8 dígitos, apenas na sessão) para esquadrias sem NCM cadastrado'],
  ['ncm_perfis_sessao', 'NCM fiscal complementar (8 dígitos, apenas na sessão) para perfis de alumínio sem NCM cadastrado'],
  ['ncm_acessorios_sessao', 'NCM fiscal complementar (8 dígitos, apenas na sessão) para acessórios sem NCM cadastrado'],
];

export function gerarPlanilhaComplementarSimplificada({ empresa = '', obra = {}, fornecedores = [] } = {}) {
  const projetoPadrao = `${obra.codigo ? `${obra.codigo} - ` : ''}${obra.nome || ''}`.trim().slice(0, 80);
  const linhasCliente = COMPLEMENTAR_CAMPOS.map(([campo, orientacao]) => {
    let valor = '';
    if (campo === 'cliente_razao_social') valor = obra.cliente || '';
    else if (campo === 'omie_projeto_nome') valor = projetoPadrao;
    else if (campo === 'omie_parcelas_descricao') valor = 'À Vista';
    else if (campo === 'os_tributacao_servico') valor = 'Exigível';
    else if (campo === 'os_etapa') valor = '';
    return [campo, valor, orientacao];
  });

  const nomesFornecedores = [...new Set((fornecedores || []).map(f => String(typeof f === 'string' ? f : f?.nome || '').trim()).filter(Boolean))];
  const linhasFornecedores = (nomesFornecedores.length ? nomesFornecedores : ['Exemplo Fornecedor Ltda']).map(nome => [
    nome, '', '', '', '', '', '', '', '', '', '', '',
  ]);

  const tabs = [
    {
      name: 'Cliente_e_Parametros',
      xml: buildSimpleSheetXml(
        ['Campo', 'Valor', 'Orientacao'],
        [
          ['empresa_ewgest', empresa, 'Informativo (não sobrescreve empresa)'],
          ['obra_ewgest', projetoPadrao, 'Informativo (obra selecionada)'],
          ...linhasCliente,
        ],
        ['texto', 'texto', 'texto']
      ),
    },
    {
      name: 'Fornecedores',
      xml: buildSimpleSheetXml(
        ['Fornecedor_EWGEST', 'CNPJ_CPF', 'Razao_Social', 'Nome_Fantasia', 'IE', 'Email', 'Telefone', 'CEP', 'Endereco', 'Cidade', 'UF', 'Categoria_OMIE'],
        linhasFornecedores,
        Array(12).fill('texto')
      ),
    },
    {
      name: 'Itens_OS_Manuais',
      xml: buildSimpleSheetXml(
        ['Referencia', 'Descricao_Servico', 'Quantidade', 'Valor_Unitario', 'Previsao_Faturamento', 'Codigo_LC116', 'Codigo_Municipal', 'Observacoes'],
        [['', '', '', '', '', '', '', '']],
        ['texto', 'texto', 'numero', 'moeda', 'texto', 'texto', 'texto', 'texto']
      ),
    },
  ];

  const files = new Map();
  const rels = tabs.map((_, i) => `<Relationship Id="rId${i + 1}" Type="${REL}/worksheet" Target="worksheets/sheet${i + 1}.xml"/>`).join('');
  const overrides = tabs.map((_, i) => `<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>`).join('');
  const sheetsXml = tabs.map((t, i) => `<sheet name="${xmlEscape(t.name)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>`).join('');

  files.set('_rels/.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>`);
  files.set('[Content_Types].xml', `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>${overrides}</Types>`);
  files.set('xl/workbook.xml', `<workbook xmlns="${NS}" xmlns:r="${REL}"><sheets>${sheetsXml}</sheets><calcPr fullCalcOnLoad="1"/></workbook>`);
  files.set('xl/_rels/workbook.xml.rels', `<Relationships xmlns="${PKG}">${rels}</Relationships>`);
  tabs.forEach((t, i) => files.set(`xl/worksheets/sheet${i + 1}.xml`, t.xml));
  return zipEntries(files);
}

export async function lerPlanilhaComplementarSimplificada(input) {
  const files = await unzipAll(input);
  const wbBytes = files.get('xl/workbook.xml');
  const relsBytes = files.get('xl/_rels/workbook.xml.rels');
  if (!wbBytes || !relsBytes) throw Error('Planilha complementar inválida (xl/workbook.xml ausente).');

  const sheets = parseWorkbookSheets(decodeUtf8(wbBytes), decodeUtf8(relsBytes));
  const shared = files.has('xl/sharedStrings.xml') ? parseSharedStrings(decodeUtf8(files.get('xl/sharedStrings.xml'))) : [];

  const findSheet = alvo => sheets.find(s => normalizarTexto(s.name) === normalizarTexto(alvo));
  const readSheetRows = sheet => {
    if (!sheet || !files.has(sheet.path)) return [];
    return parseRowsPreview(decodeUtf8(files.get(sheet.path)), shared, 500);
  };

  const camposPermitidos = new Set(COMPLEMENTAR_CAMPOS.map(([k]) => k));
  const obraDados = {};
  const cliSheet = findSheet('Cliente_e_Parametros') || sheets[0];
  for (const row of readSheetRows(cliSheet).slice(1)) {
    const campo = String(row.cells.get(0) ?? '').trim();
    const valor = String(row.cells.get(1) ?? '').trim();
    if (camposPermitidos.has(campo) && valor !== '') {
      obraDados[campo] = valor;
    }
  }

  const fornecedoresDados = [];
  const fornSheet = findSheet('Fornecedores');
  for (const row of readSheetRows(fornSheet).slice(1)) {
    const nome = String(row.cells.get(0) ?? '').trim();
    if (!nome || nome === 'Exemplo Fornecedor Ltda') continue;
    const rec = {
      fornecedor_nome: nome,
      cnpj_cpf: String(row.cells.get(1) ?? '').trim(),
      razao_social: String(row.cells.get(2) ?? '').trim(),
      nome_fantasia: String(row.cells.get(3) ?? '').trim(),
      ie: String(row.cells.get(4) ?? '').trim(),
      email: String(row.cells.get(5) ?? '').trim(),
      telefone: String(row.cells.get(6) ?? '').trim(),
      cep: String(row.cells.get(7) ?? '').trim(),
      endereco: String(row.cells.get(8) ?? '').trim(),
      cidade: String(row.cells.get(9) ?? '').trim(),
      uf: String(row.cells.get(10) ?? '').trim().toUpperCase(),
      omie_categoria_padrao: String(row.cells.get(11) ?? '').trim(),
    };
    if (rec.cnpj_cpf || rec.razao_social || rec.omie_categoria_padrao) {
      fornecedoresDados.push(rec);
    }
  }

  const itensOsManuais = [];
  const osSheet = findSheet('Itens_OS_Manuais');
  for (const row of readSheetRows(osSheet).slice(1)) {
    const desc = String(row.cells.get(1) ?? '').trim();
    const qtd = Number(String(row.cells.get(2) ?? '').replace(',', '.')) || 0;
    const unit = Number(String(row.cells.get(3) ?? '').replace(',', '.')) || 0;
    if (!desc && qtd <= 0 && unit <= 0) continue;
    itensOsManuais.push({
      referencia: String(row.cells.get(0) ?? '').trim(),
      descricao_servico: desc,
      quantidade: qtd > 0 ? qtd : 1,
      valor_unitario: unit,
      previsao_faturamento: String(row.cells.get(4) ?? '').trim(),
      codigo_servico_lc116: String(row.cells.get(5) ?? '').trim(),
      codigo_servico_municipal: String(row.cells.get(6) ?? '').trim(),
      observacoes: String(row.cells.get(7) ?? '').trim(),
    });
  }

  return {
    obraDados,
    fornecedoresDados,
    itensOsManuais,
    resumo: {
      camposClientePreenchidos: Object.keys(obraDados).length,
      fornecedoresPreenchidos: fornecedoresDados.length,
      itensOsManuais: itensOsManuais.length,
    },
  };
}

export async function calcularHashLote(tipoId, obraId, rows) {
  const payload = JSON.stringify({ tipoId, obraId, rows });
  const bytes = new TextEncoder().encode(payload);
  if (globalThis.crypto?.subtle) {
    const digest = await globalThis.crypto.subtle.digest('SHA-256', bytes);
    return [...new Uint8Array(digest)].map(b => b.toString(16).padStart(2, '0')).join('').slice(0, 32);
  }
  return crc32(bytes).toString(16).padStart(8, '0');
}

export function montarMateriaisNecessariosObra(ctx = {}) {
  const {
    obra = {},
    obraDados = {},
    configEmpresa = {},
    equivalencias = [],
    esquadrias = [],
    precificacaoItens = [],
    materiaisObra = [],
    perfis = [],
    acessorios = [],
    variacoes = [],
    estoqueMovimentos = [],
  } = ctx || {};

  const normalizarNcm8 = v => {
    const d = String(v || '').replace(/\D+/g, '');
    return /^\d{8}$/.test(d) ? d : '';
  };
  const ncmEsquadriaCfg = normalizarNcm8(configEmpresa.ncm_esquadria_padrao);
  const ncmEsqSessao = normalizarNcm8(obraDados.ncm_esquadrias_sessao);
  const ncmPerfilSessao = normalizarNcm8(obraDados.ncm_perfis_sessao);
  const ncmAcessSessao = normalizarNcm8(obraDados.ncm_acessorios_sessao);
  const unidadePadrao = (configEmpresa.unidade_padrao || 'UN').trim();
  const prefixoObraCod = slugArquivoOmie(obra.codigo || '').slice(0, 16);
  const precByEsq = new Map(precificacaoItens.map(p => [p.esquadria_id, p]));
  const perfById = new Map(perfis.map(p => [p.id, p]));
  const acesById = new Map(acessorios.map(a => [a.id, a]));
  const varById = new Map(variacoes.map(v => [v.id, v]));

  // Recebimentos físicos já registrados na obra por variacao_id (somente entradas positivas)
  const recebidoPorVar = new Map();
  for (const mov of (estoqueMovimentos || [])) {
    const delta = Number(mov.quantidade_delta || 0);
    if (!mov.variacao_id || delta <= 0) continue;
    recebidoPorVar.set(mov.variacao_id, arredondar2((recebidoPorVar.get(mov.variacao_id) || 0) + delta));
  }

  const itens = [];

  // 1. Esquadrias da obra (código visível preservado; código OMIE escopado por obra se não houver equivalência confirmada)
  for (const esq of esquadrias) {
    const eq = buscarEquivalencia(equivalencias, 'tipologia_produto', esq.codigo);
    const prec = precByEsq.get(esq.id);
    const qtd = Number(esq.quantidade || 0);
    if (qtd <= 0) continue;
    const totalReais = prec
      ? arredondar2((Number(prec.fabricacao_centavos || 0) + Number(prec.instalacao_centavos || 0)) / 100)
      : 0;
    const unit = qtd > 0 ? arredondar2(totalReais / qtd) : 0;
    const ncmCadastroEsq = normalizarNcm8(eq?.ncm || esq.ncm || ncmEsquadriaCfg);
    const ncmEsq = ncmCadastroEsq || ncmEsqSessao;
    const ncmEsqStatus = ncmCadastroEsq ? 'Confirmado' : (ncmEsqSessao ? 'Confirmado na sessão' : 'Sem NCM confirmado');
    const codVisivel = String(esq.codigo || '').trim();
    const codOmie = eq?.codigo_omie
      || configEmpresa.codigo_produto_fabricacao
      || (prefixoObraCod ? `${prefixoObraCod}-${codVisivel}`.slice(0, 60) : (codVisivel || 'ESQUADRIA'));
    itens.push({
      grupo: 'Esquadria',
      codigo: codVisivel,
      codigo_visivel: codVisivel,
      codigo_omie: codOmie,
      descricao: (eq?.valor_omie || `${codVisivel} - ${esq.descricao || 'Esquadria de alumínio'}`).slice(0, 120),
      acabamento: esq.localizacao || '',
      fabricante: '',
      unidade: eq?.unidade_omie || unidadePadrao,
      quantidade: qtd,
      valor_unitario: unit,
      valor_total: totalReais,
      ncm: ncmEsq,
      ncm_confirmado: Boolean(ncmEsq),
      ncm_status: ncmEsqStatus,
    });
  }

  // 2. Perfis de alumínio e acessórios necessários (ew_cem_obras_materiais)
  // Para perfis: NUNCA confundir quantidade_prevista (cortes) com barras_planejadas (barras comerciais do CEM).
  const matPorChave = new Map();
  for (const m of materiaisObra) {
    const tipo = String(m.tipo || '').toLowerCase();
    const isPerfil = tipo === 'perfil' || Boolean(m.perfil_id);
    const base = isPerfil ? perfById.get(m.perfil_id) : acesById.get(m.acessorio_id);
    const vari = varById.get(m.variacao_id);
    const codBase = String(base?.codigo || m.codigo || (isPerfil ? 'PERFIL' : 'ACESSORIO')).trim();
    const acab = String(vari?.cor || vari?.acabamento || m.cor || m.acabamento || '').trim();
    const codComp = acab ? `${codBase}-${acab.replace(/[^A-Za-z0-9]+/g, '').slice(0, 12)}` : codBase;
    const cortesOuQtd = Number(m.quantidade_prevista ?? m.quantidade ?? 0);
    const metrosPrev = Number(m.comprimento_total_m ?? 0);
    const barrasArr = isPerfil && Array.isArray(m.barras_planejadas)
      ? m.barras_planejadas.filter(b => Number(b?.quantidade || 0) > 0 && Number(b?.comprimento_mm || 0) > 0)
      : [];
    const barrasQtd = barrasArr.length
      ? barrasArr.reduce((acc, b) => acc + Number(b.quantidade || 0), 0)
      : null;
    const barrasDetalhe = barrasArr.length
      ? barrasArr.map(b => `${Number(b.quantidade)}x ${Number(b.comprimento_mm)}mm`).join(' + ')
      : '';
    if (cortesOuQtd <= 0 && !barrasQtd) continue;

    const unidComercial = isPerfil
      ? (barrasQtd !== null ? 'BARRA' : String(m.unidade_prevista || 'CORTE').trim().toUpperCase())
      : String(base?.unidade_embalagem || base?.unidade_item || m.unidade_prevista || m.unidade || 'UN').trim().toUpperCase();
    const qtdRecebida = m.variacao_id ? (recebidoPorVar.get(m.variacao_id) || 0) : 0;

    const key = `${isPerfil ? 'P' : 'A'}|${codComp}|${unidComercial}`;
    const prev = matPorChave.get(key);
    if (prev) {
      prev.cortes_previstos = arredondar2((prev.cortes_previstos || 0) + cortesOuQtd);
      prev.metros_previstos = arredondar2((prev.metros_previstos || 0) + metrosPrev);
      if (barrasQtd !== null) {
        prev.barras_planejadas_qtd = arredondar2((prev.barras_planejadas_qtd || 0) + barrasQtd);
        prev.barras_detalhe = [prev.barras_detalhe, barrasDetalhe].filter(Boolean).join(' + ');
      }
      prev.qtd_recebida = arredondar2((prev.qtd_recebida || 0) + qtdRecebida);
      const baseCompra = isPerfil ? prev.barras_planejadas_qtd : prev.cortes_previstos;
      prev.quantidade = baseCompra !== null ? baseCompra : prev.cortes_previstos;
      prev.saldo_pendente_compra = baseCompra !== null ? Math.max(0, arredondar2(baseCompra - prev.qtd_recebida)) : null;
      continue;
    }

    const descBase = String(base?.descricao || m.descricao || codBase).trim();
    const compTxt = isPerfil && base?.comprimento_comercial_mm ? ` (${base.comprimento_comercial_mm}mm)` : '';
    const tipoEq = isPerfil ? 'perfil_produto' : 'acessorio_produto';
    const eqMat = buscarEquivalencia(equivalencias, tipoEq, codComp)
      || buscarEquivalencia(equivalencias, tipoEq, codBase)
      || buscarEquivalencia(equivalencias, 'tipologia_produto', codComp)
      || buscarEquivalencia(equivalencias, 'tipologia_produto', codBase);
    const ncmCadastroMat = normalizarNcm8(eqMat?.ncm || vari?.ncm || base?.ncm || m.ncm);
    const ncmSessaoMat = isPerfil ? ncmPerfilSessao : ncmAcessSessao;
    const ncmMat = ncmCadastroMat || ncmSessaoMat;
    const ncmStatusMat = ncmCadastroMat ? 'Confirmado' : (ncmSessaoMat ? 'Confirmado na sessão' : 'Sem NCM confirmado');
    const baseCompra = isPerfil ? barrasQtd : cortesOuQtd;
    const saldoPendente = baseCompra !== null ? Math.max(0, arredondar2(baseCompra - qtdRecebida)) : null;
    const statusCompra = isPerfil
      ? (barrasQtd !== null ? (saldoPendente === 0 ? 'Atendido pelo estoque' : 'Plano de barras CEM pronto para compra') : 'Sem plano de barras CEM (somente cortes/metragem — não inferir barras)')
      : (saldoPendente === 0 ? 'Atendido pelo estoque' : 'Pronto para cotação/compra');

    matPorChave.set(key, {
      grupo: isPerfil ? 'Perfil de Alumínio' : 'Acessório',
      codigo: codComp,
      codigo_visivel: codBase,
      codigo_omie: eqMat?.codigo_omie || codComp,
      descricao: (eqMat?.valor_omie || `${codBase} - ${descBase}${acab ? ' · ' + acab : ''}${compTxt}`).slice(0, 120),
      acabamento: acab,
      fabricante: String(base?.fabricante || '').trim(),
      unidade: eqMat?.unidade_omie || unidComercial,
      quantidade: baseCompra !== null ? arredondar2(baseCompra) : arredondar2(cortesOuQtd),
      cortes_previstos: arredondar2(cortesOuQtd),
      metros_previstos: arredondar2(metrosPrev),
      barras_planejadas_qtd: barrasQtd !== null ? arredondar2(barrasQtd) : null,
      barras_detalhe: barrasDetalhe,
      qtd_recebida: arredondar2(qtdRecebida),
      saldo_pendente_compra: saldoPendente,
      status_compra: statusCompra,
      valor_unitario: 0,
      valor_total: 0,
      ncm: ncmMat,
      ncm_confirmado: Boolean(ncmMat),
      ncm_status: ncmStatusMat,
    });
  }
  itens.push(...matPorChave.values());
  return aplicarFiscal(itens,ctx);
}

/**
 * Consolida os valores orçamentários por categoria da obra, separando estritamente:
 * - Receitas Faturáveis (ex.: fabricação, instalação quando faturar = true)
 * - Tetos Orçamentários de Gastos Não Faturáveis (perfis/alumínio, acessórios, vidros, outros insumos)
 * Jamais mistura tetos de gastos com receitas faturáveis ou gera contas a pagar/receber automaticamente.
 */
export function montarTetosOrcamentariosObra(ctx = {}) {
  const {
    niveisOrcamento = [],
    orcamento = null,
    despesas = [],
    faturamentos = [],
  } = ctx || {};

  const despesasAtivas = (despesas || []).filter(d => !['cancelada', 'estornada', 'rejeitada'].includes(String(d.status || '').toLowerCase()));
  const faturamentosAtivos = (faturamentos || []).filter(f => String(f.status || 'emitido').toLowerCase() !== 'cancelado');

  const somarDespPorCat = catBase => {
    const alvo = normalizarTexto(catBase);
    return arredondar2(despesasAtivas
      .filter(d => normalizarTexto(d.categoria) === alvo)
      .reduce((acc, d) => acc + Number(d.valor || 0), 0));
  };
  const somarFatPorCat = catBase => {
    const alvo = normalizarTexto(catBase);
    return arredondar2(faturamentosAtivos
      .filter(f => normalizarTexto(f.categoria) === alvo)
      .reduce((acc, f) => acc + Number(f.valor_total || 0), 0));
  };

  const itens = [];
  let origem = 'indisponivel';

  if (Array.isArray(niveisOrcamento) && niveisOrcamento.length) {
    origem = 'ew_obra_orcamento_niveis';
    for (const n of niveisOrcamento) {
      const valor = arredondar2(Number(n.valor || 0));
      const faturar = n.faturar === true;
      const catBase = String(n.categoria_base || '').trim() || 'outros';
      const realizado = faturar ? somarFatPorCat(catBase) : somarDespPorCat(catBase);
      itens.push({
        nivel_nome: String(n.nivel_nome || catBase).trim(),
        categoria_base: catBase,
        faturar,
        natureza: faturar ? 'Receita Faturável' : 'Teto Orçamentário de Gasto (Não Faturável)',
        empresa_faturamento: String(n.empresa_faturamento_nome || '').trim(),
        valor_previsto: valor,
        valor_realizado: realizado,
        saldo_disponivel: arredondar2(valor - realizado),
        orientacao_omie: faturar
          ? 'Receita contratual: seguir via Pedido de Venda (fabricação) ou Ordem de Serviço (instalação).'
          : 'Teto orçamentário de gasto (NÃO é receita faturável nem Conta a Pagar). Usar como referência de orçamento/compras no OMIE.',
      });
    }
  } else if (orcamento && typeof orcamento === 'object') {
    origem = 'ew_obra_orcamento';
    const defs = [
      { key: 'aluminio', nome: 'Perfis de Alumínio', faturar: false },
      { key: 'acessorios', nome: 'Acessórios', faturar: false },
      { key: 'vidros', nome: 'Vidros', faturar: false },
      { key: 'outros', nome: 'Outros Insumos / Materiais', faturar: false },
      { key: 'fabricacao', nome: 'Fabricação (Mão de Obra / Industrialização)', faturar: true },
      { key: 'instalacao', nome: 'Instalação / Montagem', faturar: true },
    ];
    for (const d of defs) {
      const valor = arredondar2(Number(orcamento[d.key] || 0));
      if (valor <= 0) continue;
      const realizado = d.faturar ? somarFatPorCat(d.key) : somarDespPorCat(d.key);
      itens.push({
        nivel_nome: d.nome,
        categoria_base: d.key,
        faturar: d.faturar,
        natureza: d.faturar ? 'Receita Faturável' : 'Teto Orçamentário de Gasto (Não Faturável)',
        empresa_faturamento: '',
        valor_previsto: valor,
        valor_realizado: realizado,
        saldo_disponivel: arredondar2(valor - realizado),
        orientacao_omie: d.faturar
          ? 'Receita contratual: seguir via Pedido de Venda (fabricação) ou Ordem de Serviço (instalação).'
          : 'Teto orçamentário de gasto (NÃO é receita faturável nem Conta a Pagar). Usar como referência de orçamento/compras no OMIE.',
      });
    }
  }

  const totalFaturavel = arredondar2(itens.filter(i => i.faturar).reduce((s, i) => s + i.valor_previsto, 0));
  const totalTetosGasto = arredondar2(itens.filter(i => !i.faturar).reduce((s, i) => s + i.valor_previsto, 0));
  const totalGeral = arredondar2(totalFaturavel + totalTetosGasto);

  return { itens, totalFaturavel, totalTetosGasto, totalGeral, origem };
}

export function resumirPacotePlanilhasOmie(ctx = {}) {
  const diag = analisarProntidaoObra(ctx);
  return Object.values(OMIE_TIPOS).map(def => {
    const linhas = montarLinhasOmie(def.id, ctx);
    const status = diag.prontoPorTipo[def.id] || { pronto: false, bloqueios: 0 };
    return {
      tipoId: def.id,
      titulo: def.titulo,
      modeloOficial: def.modeloOficial || `Modelo oficial OMIE (${def.id})`,
      linhas: linhas.length,
      pronto: status.pronto,
      bloqueios: status.bloqueios,
    };
  });
}

function slugArquivoOmie(texto) {
  return String(texto || 'OBRA')
    .normalize('NFD').replace(/[\u0300-\u036f]/g, '')
    .replace(/[^A-Za-z0-9_-]+/g, '_')
    .replace(/^_+|_+$/g, '')
    .slice(0, 48) || 'OBRA';
}

/**
 * Gera planilha técnico-operacional de apoio (arquivo 08) contendo identificação da obra/projeto,
 * esquadrias contratadas (fabricação x instalação), perfis de alumínio, acessórios, necessidades de compras
 * e solicitações/pedidos do EWGEST. NÃO é planilha oficial de importação do OMIE e NÃO gera Contas a Pagar.
 */
export function gerarPlanilhaApoioObraCompras(ctx = {}) {
  const {
    obra = {},
    obraDados = {},
    esquadrias = [],
    precificacaoItens = [],
    comprasSolicitacoes = [],
    comprasPedidos = [],
  } = ctx || {};

  const NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  const REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  const PKG = 'http://schemas.openxmlformats.org/package/2006/relationships';

  const projeto = identificarProjetoObra(obra, obraDados);
  const cliente = identificarClienteObra(obra, obraDados);
  const diag = analisarProntidaoObra(ctx);
  const materiais = montarMateriaisNecessariosObra(ctx);
  const precByEsq = new Map(precificacaoItens.map(p => [p.esquadria_id, p]));

  const esqRows = [];
  let totalFab = 0;
  let totalInst = 0;
  for (const esq of esquadrias) {
    const qtd = Number(esq.quantidade || 0);
    if (qtd <= 0) continue;
    const prec = precByEsq.get(esq.id);
    const fabTot = prec ? arredondar2(Number(prec.fabricacao_centavos || 0) / 100) : 0;
    const instTot = prec ? arredondar2(Number(prec.instalacao_centavos || 0) / 100) : 0;
    const tot = arredondar2(fabTot + instTot);
    totalFab = arredondar2(totalFab + fabTot);
    totalInst = arredondar2(totalInst + instTot);
    const matRef = materiais.find(m => m.grupo === 'Esquadria' && m.codigo === String(esq.codigo || '').trim());
    esqRows.push([
      String(esq.codigo || ''),
      String(esq.descricao || ''),
      String(prec?.categoria_nome_snapshot || ''),
      String(esq.localizacao || ''),
      `${Number(esq.largura_mm || 0)} x ${Number(esq.altura_mm || 0)}`,
      qtd,
      matRef?.unidade || 'UN',
      qtd > 0 ? arredondar2(fabTot / qtd) : 0,
      fabTot,
      qtd > 0 ? arredondar2(instTot / qtd) : 0,
      instTot,
      tot,
      matRef?.ncm || '',
      matRef?.ncm_status || 'Sem NCM confirmado',
    ]);
  }

  const perfisList = materiais.filter(m => m.grupo === 'Perfil de Alumínio');
  const acessList = materiais.filter(m => m.grupo === 'Acessório');
  const comprasNecList = [...perfisList, ...acessList];

  const resumoRows = [
    ['Obra / Projeto (identificação OMIE)', projeto],
    ['Código da Obra EWGEST', String(obra.codigo || '')],
    ['Cliente', String(obraDados.cliente_razao_social || obra.cliente || cliente || '')],
    ['CNPJ / CPF do Cliente', formatarCpfCnpj(obraDados.cliente_cnpj_cpf || '')],
    ['Prazo Previsto', obra.prazo_previsto ? formatarDataBR(obra.prazo_previsto) : ''],
    ['Total Esquadrias (tipos)', esqRows.length],
    ['Total Contratado Fabricação — NF-e / Pedido de Venda (R$)', formatarMoedaBR(totalFab)],
    ['Total Contratado Instalação — NFS-e / Ordem de Serviço (R$)', formatarMoedaBR(totalInst)],
    ['Total Geral Contratado da Obra (R$)', formatarMoedaBR(arredondar2(totalFab + totalInst))],
    ['Perfis de Alumínio Necessários (itens distintos)', perfisList.length],
    ['Acessórios Necessários (itens distintos)', acessList.length],
    ['Solicitações / Pedidos de Compra já no EWGEST', comprasSolicitacoes.length + comprasPedidos.length],
    ['Itens sem NCM Fiscal Confirmado', diag.resumo.itensSemNcmConfirmado || 0],
    ['LIMITAÇÃO OFICIAL OMIE (Projetos)', 'O OMIE não possui planilha Excel oficial para cadastrar Projetos; crie o Projeto manualmente no OMIE ou via API (/geral/projetos/) usando o nome exato acima antes de importar pedidos/OS.'],
    ['PEDIDOS DE COMPRA × NECESSIDADES', 'Pedidos de compra efetivamente aprovados são exportados no modelo oficial Omie_Pedido_Compra_v1_1_3.xlsx. Já as listas de necessidades de materiais (cortes/barras CEM e acessórios a cotar) permanecem apenas nesta planilha de apoio e NUNCA são convertidas em Pedidos ou Contas a Pagar automaticamente.'],
  ];

  const tetos = montarTetosOrcamentariosObra(ctx);
  const insumosList = Array.isArray(ctx?.insumos) ? ctx.insumos : [];
  const insumosMov = Array.isArray(ctx?.insumosMovimentos) ? ctx.insumosMovimentos : [];
  const insumoById = new Map(insumosList.map(i => [i.id, i]));
  const despVidrosOutros = (ctx?.despesas || []).filter(d =>
    ['vidros', 'outros'].includes(normalizarTexto(d.categoria))
    && !['cancelada', 'estornada', 'rejeitada'].includes(String(d.status || '').toLowerCase())
  );
  const vidrosInsumosRows = [];
  const movAgg = new Map();
  for (const m of insumosMov) {
    const id = m.insumo_id || m.codigo || m.descricao || '';
    if (!id) continue;
    const base = insumoById.get(m.insumo_id) || {};
    const prev = movAgg.get(id) || {
      categoria: String(base.categoria || m.categoria || 'vidros'),
      codigo: String(base.codigo || m.codigo || ''),
      descricao: String(base.descricao || base.nome || m.descricao || 'Insumo da obra'),
      unidade: String(m.unidade || base.unidade || 'UN'),
      qtd: 0,
    };
    prev.qtd = arredondar2(prev.qtd + Number(m.quantidade_delta ?? m.quantidade ?? 0));
    movAgg.set(id, prev);
  }
  for (const it of movAgg.values()) {
    vidrosInsumosRows.push([
      it.categoria === 'vidros' ? 'Vidros' : 'Outros Insumos',
      it.codigo,
      it.descricao,
      it.unidade,
      it.qtd,
      0,
      'Movimento físico EWGEST',
      'Teto de gasto / insumo (NÃO é receita faturável)',
    ]);
  }
  for (const d of despVidrosOutros) {
    vidrosInsumosRows.push([
      normalizarTexto(d.categoria) === 'vidros' ? 'Vidros' : 'Outros Insumos',
      String(d.numero_documento || ''),
      `${d.fornecedor || 'Fornecedor'} · ${d.observacoes || d.categoria || ''}`.trim(),
      'UN',
      1,
      arredondar2(d.valor || 0),
      `Despesa aprovada (${d.status || 'aprovada'})`,
      'Gasto realizado sob teto orçamentário (NÃO é receita)',
    ]);
  }
  // Também inclui os tetos de vidros/outros caso ainda não haja movimentações/despesas registradas
  for (const t of tetos.itens.filter(x => !x.faturar && ['vidros', 'outros'].includes(normalizarTexto(x.categoria_base)))) {
    if (!vidrosInsumosRows.length) {
      vidrosInsumosRows.push([
        t.nivel_nome,
        t.categoria_base.toUpperCase(),
        `Teto orçamentário previsto para ${t.nivel_nome}`,
        'VERBA',
        1,
        t.valor_previsto,
        'Orçamento da obra (EWGEST)',
        'Teto orçamentário de gasto (NÃO é receita faturável nem Conta a Pagar)',
      ]);
    }
  }

  const comprasEwgRows = [
    ...comprasSolicitacoes.map(s => [
      'Solicitação de Compra',
      String(s.numero || s.id || ''),
      String(s.status || ''),
      s.criado_em ? formatarDataBR(s.criado_em) : '',
      String(s.fornecedor_nome || s.fornecedor || ''),
      String(s.observacoes || s.descricao || ''),
    ]),
    ...comprasPedidos.map(p => [
      'Pedido de Compra',
      String(p.numero || p.id || ''),
      String(p.status || ''),
      p.criado_em ? formatarDataBR(p.criado_em) : '',
      String(p.fornecedor_nome || p.fornecedor || ''),
      String(p.observacoes || ''),
    ]),
  ];

  resumoRows.push(
    ['Total Receitas Faturáveis no Orçamento da Obra (R$)', formatarMoedaBR(tetos.totalFaturavel)],
    ['Total Tetos Orçamentários de Gastos — Perfis, Acessórios, Vidros e Outros (R$, NÃO faturáveis)', formatarMoedaBR(tetos.totalTetosGasto)],
    ['LIMITAÇÃO OFICIAL OMIE (Tetos Orçamentários por Categoria)', 'O OMIE não possui planilha oficial nem endpoint de API para importar tetos orçamentários por categoria de obra (perfis, acessórios, vidros e outros insumos). Esses valores constam na aba Tetos_Orcamentarios_Obra sem jamais se misturarem com receitas faturáveis ou Contas a Pagar.']
  );

  const tabs = [
    {
      name: 'Resumo_Obra_Projeto',
      xml: buildSimpleSheetXml(['Campo', 'Valor / Orientação'], resumoRows, ['texto', 'texto']),
    },
    {
      name: 'Esquadrias_Contratadas',
      xml: buildSimpleSheetXml(
        ['Código', 'Descrição', 'Categoria', 'Localização', 'Medidas (LxA mm)', 'Quantidade', 'Unidade', 'Fabricação Unit. (R$)', 'Fabricação Total (R$)', 'Instalação Unit. (R$)', 'Instalação Total (R$)', 'Total Contratado (R$)', 'NCM Confirmado', 'Status Fiscal NCM'],
        esqRows.length ? esqRows : [['', 'Nenhuma esquadria cadastrada nesta obra', '', '', '', 0, '', 0, 0, 0, 0, 0, '', '']],
        ['texto', 'texto', 'texto', 'texto', 'texto', 'numero', 'texto', 'moeda', 'moeda', 'moeda', 'moeda', 'moeda', 'texto', 'texto']
      ),
    },
    {
      name: 'Perfis_Aluminio',
      xml: buildSimpleSheetXml(
        ['Código', 'Descrição', 'Cor/Acabamento', 'Fabricante', 'Cortes Previstos (CEM)', 'Metros Previstos (m)', 'Barras Planejadas CEM', 'Plano de Comprimentos', 'Recebido (Estoque)', 'Saldo Pendente Compra', 'Status de Compra', 'NCM Confirmado', 'Status Fiscal NCM'],
        perfisList.length
          ? perfisList.map(m => [
              m.codigo, m.descricao, m.acabamento, m.fabricante,
              Number(m.cortes_previstos || 0), Number(m.metros_previstos || 0),
              m.barras_planejadas_qtd !== null ? Number(m.barras_planejadas_qtd) : '',
              m.barras_detalhe || 'Sem plano de barras CEM',
              Number(m.qtd_recebida || 0),
              m.saldo_pendente_compra !== null ? Number(m.saldo_pendente_compra) : '',
              m.status_compra || '',
              m.ncm || '', m.ncm_status,
            ])
          : [['', 'Nenhum perfil de alumínio previsto na obra', '', '', 0, 0, '', '', 0, '', '', '', '']],
        ['texto', 'texto', 'texto', 'texto', 'numero', 'numero', 'texto', 'texto', 'numero', 'texto', 'texto', 'texto', 'texto']
      ),
    },
    {
      name: 'Acessorios',
      xml: buildSimpleSheetXml(
        ['Código', 'Descrição', 'Cor/Acabamento', 'Fabricante', 'Unidade Comercial', 'Quantidade Necessária', 'Recebido (Estoque)', 'Saldo Pendente Compra', 'NCM Confirmado', 'Status Fiscal NCM'],
        acessList.length
          ? acessList.map(m => [
              m.codigo, m.descricao, m.acabamento, m.fabricante, m.unidade,
              Number(m.quantidade || 0), Number(m.qtd_recebida || 0),
              m.saldo_pendente_compra !== null ? Number(m.saldo_pendente_compra) : Number(m.quantidade || 0),
              m.ncm || '', m.ncm_status,
            ])
          : [['', 'Nenhum acessório previsto na obra', '', '', '', 0, 0, 0, '', '']],
        ['texto', 'texto', 'texto', 'texto', 'texto', 'numero', 'numero', 'numero', 'texto', 'texto']
      ),
    },
    {
      name: 'Necessidades_Compras',
      xml: buildSimpleSheetXml(
        ['Grupo', 'Código', 'Descrição', 'Cor/Acabamento', 'Fabricante', 'Unidade Compra', 'Qtd. a Comprar (Barras/Un)', 'Cortes/Obs. Técnica', 'Recebido (Estoque)', 'Saldo Pendente Compra', 'NCM Confirmado', 'Status Fiscal NCM', 'Natureza Operacional'],
        comprasNecList.length
          ? comprasNecList.map(m => [
              m.grupo, m.codigo, m.descricao, m.acabamento, m.fabricante, m.unidade,
              m.grupo === 'Perfil de Alumínio'
                ? (m.barras_planejadas_qtd !== null ? Number(m.barras_planejadas_qtd) : 'Pendente plano de barras CEM')
                : Number(m.quantidade || 0),
              m.grupo === 'Perfil de Alumínio' ? `${m.cortes_previstos || 0} cortes · ${m.barras_detalhe || 'sem otimização de barras'}` : '',
              Number(m.qtd_recebida || 0),
              m.saldo_pendente_compra !== null ? Number(m.saldo_pendente_compra) : 'Definir plano de barras',
              m.ncm || '', m.ncm_status,
              'Necessidade de compra/suprimento (NÃO é Conta a Pagar)',
            ])
          : [['', '', 'Nenhuma necessidade de material pendente', '', '', '', '', '', 0, '', '', '', '']],
        ['texto', 'texto', 'texto', 'texto', 'texto', 'texto', 'texto', 'texto', 'numero', 'texto', 'texto', 'texto', 'texto']
      ),
    },
    {
      name: 'Compras_EWGEST',
      xml: buildSimpleSheetXml(
        ['Tipo', 'Número / ID', 'Status', 'Data', 'Fornecedor', 'Observações'],
        comprasEwgRows.length ? comprasEwgRows : [['Aviso', '', '', '', '', 'Nenhuma solicitação ou pedido de compra registrado para esta obra no EWGEST']],
        ['texto', 'texto', 'texto', 'texto', 'texto', 'texto']
      ),
    },
    {
      name: 'Pendencias_e_NCM',
      xml: buildSimpleSheetXml(
        ['Severidade', 'Origem', 'Campo / Item', 'Ação Recomendada'],
        diag.pendencias.length ? diag.pendencias.map(p => [p.severidade, p.origem, p.campo, p.acao]) : [['OK', 'Geral', 'Nenhuma pendência', 'Dados técnicos conferidos']],
        ['texto', 'texto', 'texto', 'texto']
      ),
    },
    {
      name: 'Tetos_Orcamentarios_Obra',
      xml: buildSimpleSheetXml(
        ['Categoria / Nível', 'Categoria Base', 'Natureza', 'Empresa Faturamento', 'Valor Previsto / Teto (R$)', 'Realizado / Faturado (R$)', 'Saldo Disponível (R$)', 'Orientação OMIE'],
        tetos.itens.length
          ? tetos.itens.map(t => [
              t.nivel_nome,
              t.categoria_base,
              t.natureza,
              t.empresa_faturamento,
              t.valor_previsto,
              t.valor_realizado,
              t.saldo_disponivel,
              t.orientacao_omie,
            ])
          : [['Sem orçamento carregado', '', 'Informativo', '', 0, 0, 0, 'Consulte o módulo Financeiro da Obra (permissão financeiro.consultar) para carregar os tetos orçamentários.']],
        ['texto', 'texto', 'texto', 'texto', 'moeda', 'moeda', 'moeda', 'texto']
      ),
    },
    {
      name: 'Vidros_e_Outros_Insumos',
      xml: buildSimpleSheetXml(
        ['Categoria', 'Código / Doc.', 'Descrição', 'Unidade', 'Quantidade', 'Valor (R$)', 'Origem EWGEST', 'Natureza'],
        vidrosInsumosRows.length
          ? vidrosInsumosRows
          : [['Vidros / Outros', '', 'Nenhum vidro ou outro insumo movimentado/orçado nesta obra', '', 0, 0, 'EWGEST', 'Teto de gasto (NÃO é receita faturável)']],
        ['texto', 'texto', 'texto', 'texto', 'numero', 'moeda', 'texto', 'texto']
      ),
    },
  ];

  const files = new Map();
  const rels = tabs.map((_, i) => `<Relationship Id="rId${i + 1}" Type="${REL}/worksheet" Target="worksheets/sheet${i + 1}.xml"/>`).join('');
  const overrides = tabs.map((_, i) => `<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>`).join('');
  const sheetsXml = tabs.map((t, i) => `<sheet name="${xmlEscape(t.name)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>`).join('');

  files.set('_rels/.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>`);
  files.set('[Content_Types].xml', `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>${overrides}</Types>`);
  files.set('xl/workbook.xml', `<workbook xmlns="${NS}" xmlns:r="${REL}"><sheets>${sheetsXml}</sheets><calcPr fullCalcOnLoad="1"/></workbook>`);
  files.set('xl/_rels/workbook.xml.rels', `<Relationships xmlns="${PKG}">${rels}</Relationships>`);
  tabs.forEach((t, i) => files.set(`xl/worksheets/sheet${i + 1}.xml`, t.xml));
  return zipEntries(files);
}

/**
 * Monta o catálogo completo dos arquivos da obra na ordem exata de importação no OMIE,
 * distinguindo modelos oficiais OMIE (01..07) da planilha de apoio técnico/compras (08).
 */
export function montarPacoteObraOmie(ctx = {}, templatesPorTipo = {}) {
  const diag = analisarProntidaoObra(ctx);
  const materiais = montarMateriaisNecessariosObra(ctx);
  const slugObra = slugArquivoOmie(ctx?.obra?.codigo || ctx?.obra?.nome || 'OBRA');

  const ordemSpecs = [
    {
      ordem: 1,
      tipoId: 'clientes_fornecedores',
      prefixoArquivo: '01_Omie_Clientes_Fornecedores',
      naturezaFiscal: 'Cadastro base',
      finalidade: 'Cadastrar o cliente da obra e os fornecedores vinculados (modelo oficial v1.5.19).',
      suportadoOficialOmie: true,
      motivoVazio: 'Nenhum cliente ou fornecedor identificado para a obra.',
    },
    {
      ordem: 2,
      tipoId: 'produtos',
      prefixoArquivo: '02_Omie_Produtos_Catalogo',
      naturezaFiscal: 'Cadastro de catálogo',
      finalidade: 'Cadastrar códigos, descrições e unidades de esquadrias, perfis e acessórios (sem misturar quantidades da obra).',
      suportadoOficialOmie: true,
      motivoVazio: 'Nenhuma esquadria, perfil ou acessório cadastrado na obra.',
    },
    {
      ordem: 3,
      tipoId: 'servicos',
      prefixoArquivo: '03_Omie_Servicos_Instalacao',
      naturezaFiscal: 'Cadastro de serviços',
      finalidade: 'Cadastrar previamente o serviço de instalação de esquadrias da obra (modelo oficial v1.1.0).',
      suportadoOficialOmie: true,
      motivoVazio: 'Nenhum serviço de instalação precificado ou informado para a obra.',
    },
    {
      ordem: 4,
      tipoId: 'pedido_venda',
      prefixoArquivo: '04_Omie_Pedido_Venda_Fabricacao',
      naturezaFiscal: 'Fabricação · Produto (NF-e / ICMS)',
      finalidade: 'Lançar cabeçalho e itens contratados de fabricação por esquadria vinculados à obra/projeto (modelo oficial v1.3.9 multi-seção).',
      suportadoOficialOmie: true,
      motivoVazio: 'Nenhuma esquadria ou faturamento de fabricação encontrado na obra.',
    },
    {
      ordem: 5,
      tipoId: 'ordem_servico',
      prefixoArquivo: '05_Omie_Ordens_Servico_Instalacao',
      naturezaFiscal: 'Instalação · Serviço (NFS-e / ISS)',
      finalidade: 'Lançar serviços de instalação/montagem detalhados por esquadria ou faturamento (modelo oficial v1.3.2).',
      suportadoOficialOmie: true,
      motivoVazio: 'Nenhuma instalação precificada ou faturamento de serviço encontrado na obra.',
    },
    {
      ordem: 6,
      tipoId: 'pedido_compra',
      prefixoArquivo: '06_Omie_Pedido_Compra_Aprovados',
      naturezaFiscal: 'Compras · Pedidos aprovados (NÃO gera CP automático)',
      finalidade: 'Importar pedidos de compra efetivamente aprovados no EWGEST (modelo oficial v1.1.3 multi-seção). Necessidades de materiais não são convertidas automaticamente.',
      suportadoOficialOmie: true,
      motivoVazio: 'Nenhum pedido de compra aprovado registrado para esta obra (necessidades de materiais ficam na planilha de apoio).',
    },
    {
      ordem: 7,
      tipoId: 'remessa_produto',
      prefixoArquivo: '07_Omie_Remessa_Produto',
      naturezaFiscal: 'Expedição / Romaneios',
      finalidade: 'Emitir remessas de produtos expedidos nos romaneios ativos da obra.',
      suportadoOficialOmie: true,
      motivoVazio: 'Nenhum romaneio ativo emitido para esta obra.',
    },
    {
      ordem: 8,
      tipoId: 'contas_receber',
      prefixoArquivo: '08_Omie_Contas_Receber',
      naturezaFiscal: 'Financeiro · Faturamentos emitidos',
      finalidade: 'Importar títulos a receber somente quando já houver faturamentos emitidos no EWGEST.',
      suportadoOficialOmie: true,
      motivoVazio: 'Nenhum faturamento emitido ainda (títulos não são gerados automaticamente).',
    },
    {
      ordem: 9,
      tipoId: 'contas_pagar',
      prefixoArquivo: '09_Omie_Contas_Pagar',
      naturezaFiscal: 'Financeiro · Despesas aprovadas',
      finalidade: 'Importar títulos a pagar somente de notas/despesas já aprovadas (nunca de necessidades de compras).',
      suportadoOficialOmie: true,
      motivoVazio: 'Nenhuma nota/despesa aprovada. Necessidades de compras nunca viram Contas a Pagar automaticamente.',
    },
  ];

  const itens = ordemSpecs.map(spec => {
    const def = OMIE_TIPOS[spec.tipoId];
    const linhas = montarLinhasOmie(spec.tipoId, ctx);
    const status = diag.prontoPorTipo[spec.tipoId] || { pronto: false, bloqueios: 0 };
    const tpl = templatesPorTipo?.[spec.tipoId] || null;
    const temModeloOficialCarregado = Boolean(tpl?.bytes);
    const sufixo = temModeloOficialCarregado ? 'Oficial_OMIE' : 'Conferencia';
    const isProdutosPendente = spec.tipoId === 'produtos' && !temModeloOficialCarregado;
    return {
      ...spec,
      titulo: def.titulo,
      modeloOficial: def.modeloOficial || `Modelo oficial OMIE (${spec.tipoId})`,
      linhas: linhas.length,
      dados: linhas,
      pronto: status.pronto,
      bloqueios: status.bloqueios,
      temModeloOficialCarregado,
      aplicavel: linhas.length > 0,
      nomeArquivo: `${spec.prefixoArquivo}_${slugObra}_${sufixo}.xlsx`,
      limitacao: isProdutosPendente
        ? 'Modelo oficial Omie_Produtos_v1_9_9.xlsx indisponível. Verifique a conexão.'
        : null,
      fluxoAlternativo: temModeloOficialCarregado
        ? 'Modelo oficial OMIE carregado: pronto para importação direta no OMIE.'
        : (isProdutosPendente
          ? 'Carregue manualmente o arquivo original Omie_Produtos_v1_9_9.xlsx baixado do OMIE na seção "Modelos Oficiais" ou use a integração direta via API (/geral/produtos/).'
          : `Carregue o arquivo original ${def.modeloOficial || 'oficial do OMIE'} para gerar no layout protegido do OMIE, ou baixe agora em modo conferência.`),
    };
  });

  // Arquivo 10: Apoio técnico-operacional (Projeto + Materiais Necessários + Compras/Recebimentos)
  const totalLinhasApoio = materiais.length + (ctx?.comprasSolicitacoes?.length || 0) + (ctx?.comprasPedidos?.length || 0);
  itens.push({
    ordem: 10,
    tipoId: 'apoio_materiais_compras',
    prefixoArquivo: '10_EWGEST_Necessidades_Materiais_e_Compras',
    titulo: 'Obra/Projeto, Esquadrias, Perfis, Acessórios e Necessidades de Compras',
    modeloOficial: 'Apoio EWGEST (não importar no OMIE)',
    naturezaFiscal: 'Apoio técnico-operacional · Suprimentos e Cortes × Barras CEM',
    finalidade: 'Consolida identificação da obra/projeto, esquadrias contratadas, perfis (cortes vs barras planejadas CEM), acessórios, saldos pendentes e solicitações/pedidos do EWGEST.',
    suportadoOficialOmie: false,
    linhas: totalLinhasApoio || 1,
    dados: materiais,
    pronto: true,
    bloqueios: 0,
    temModeloOficialCarregado: false,
    aplicavel: true,
    nomeArquivo: `10_EWGEST_Necessidades_Materiais_e_Compras_${slugObra}.xlsx`,
    motivoVazio: '',
    limitacao: 'O OMIE não possui planilha oficial para cadastrar Projetos nem Lista de Necessidades de Materiais (cortes/barras CEM a cotar).',
    fluxoAlternativo: 'Cadastre o Projeto no OMIE manualmente ou via API (/geral/projetos/). Pedidos de compra efetivamente aprovados saem no item 06 (Omie_Pedido_Compra_v1_1_3.xlsx).',
  });

  return {
    obra: ctx?.obra || {},
    projeto: identificarProjetoObra(ctx?.obra, ctx?.obraDados),
    diagnostico: diag,
    materiais,
    itens,
  };
}

/**
 * Gera um arquivo individual (.xlsx) do pacote da obra.
 * Se o modelo oficial OMIE estiver carregado em `templatesPorTipo[tipoId]`, injeta preservando a estrutura oficial.
 */
export async function gerarArquivoPacoteOmie(itemPacote, ctx = {}, templatesPorTipo = {}) {
  if (!itemPacote) throw Error('Item do pacote OMIE não informado.');
  if (itemPacote.tipoId === 'apoio_materiais_compras') {
    return {
      nomeArquivo: itemPacote.nomeArquivo,
      blob: gerarPlanilhaApoioObraCompras(ctx),
      modo: 'apoio_tecnico',
      linhas: itemPacote.linhas,
    };
  }
  const tpl = templatesPorTipo?.[itemPacote.tipoId];
  const linhas = Array.isArray(itemPacote.dados) ? itemPacote.dados : montarLinhasOmie(itemPacote.tipoId, ctx);
  if (!linhas.length) throw Error(itemPacote.motivoVazio || 'Não há registros para exportar neste arquivo.');

  if (tpl?.bytes) {
    const { blob, report } = await injetarNoModeloOmie(tpl.bytes, itemPacote.tipoId, linhas);
    return {
      nomeArquivo: itemPacote.nomeArquivo,
      blob,
      modo: 'oficial_omie',
      linhas: report.linhasInjetadas,
      report,
    };
  }

  const diag = analisarProntidaoObra(ctx);
  const materiaisDet = montarMateriaisNecessariosObra(ctx);
  const blob = gerarPlanilhaConferenciaOmie(
    itemPacote.tipoId,
    { empresa: ctx?.empresaNome || '', obra: identificarProjetoObra(ctx?.obra, ctx?.obraDados) },
    linhas,
    diag.pendencias,
    ctx?.equivalencias || [],
    materiaisDet
  );
  return {
    nomeArquivo: itemPacote.nomeArquivo,
    blob,
    modo: 'conferencia',
    linhas: linhas.length,
  };
}

/**
 * Gera um único arquivo ZIP contendo o guia 00_LEIA_ME_ORDEM_IMPORTACAO.txt e todas as planilhas
 * aplicáveis da obra na ordem oficial de importação no OMIE.
 */
export async function gerarPacoteZipObraOmie(ctx = {}, templatesPorTipo = {}) {
  const pacote = montarPacoteObraOmie(ctx, templatesPorTipo);
  const slugObra = slugArquivoOmie(ctx?.obra?.codigo || ctx?.obra?.nome || 'OBRA');
  const entries = new Map();
  const arquivosGerados = [];

  const guiaLinhas = [
    'EWGEST -> OMIE — PACOTE COMPLETO DE PLANILHAS DA OBRA',
    '====================================================',
    `Obra / Projeto: ${pacote.projeto}`,
    `Cliente: ${identificarClienteObra(ctx?.obra, ctx?.obraDados) || '(não informado)'}`,
    `Gerado em: ${new Date().toISOString()}`,
    '',
    'ORDEM OFICIAL DE IMPORTACAO NO OMIE:',
    '------------------------------------',
  ];

  for (const item of pacote.itens) {
    if (!item.aplicavel) {
      guiaLinhas.push(`${String(item.ordem).padStart(2, '0')}. [NAO GERADO — 0 registros] ${item.titulo}`);
      guiaLinhas.push(`    Motivo: ${item.motivoVazio}`);
      continue;
    }
    const gerado = await gerarArquivoPacoteOmie(item, ctx, templatesPorTipo);
    const bytes = new Uint8Array(await gerado.blob.arrayBuffer());
    entries.set(gerado.nomeArquivo, bytes);
    arquivosGerados.push({ ...gerado, ordem: item.ordem, tipoId: item.tipoId, titulo: item.titulo });

    const selo = gerado.modo === 'oficial_omie'
      ? 'MODELO OFICIAL OMIE (pronto para importar)'
      : (gerado.modo === 'apoio_tecnico'
        ? 'APOIO TECNICO/COMPRAS (nao importar no OMIE)'
        : 'CONFERENCIA (carregue o modelo oficial OMIE para importacao direta)');
    guiaLinhas.push(`${String(item.ordem).padStart(2, '0')}. ${gerado.nomeArquivo} — ${gerado.linhas} linha(s) [${selo}]`);
    guiaLinhas.push(`    Finalidade: ${item.finalidade}`);
    if (item.limitacao) guiaLinhas.push(`    Limitacao OMIE: ${item.limitacao}`);
    if (item.fluxoAlternativo) guiaLinhas.push(`    Orientacao: ${item.fluxoAlternativo}`);
  }

  guiaLinhas.push('');
  guiaLinhas.push('REGRAS IMPORTANTES:');
  guiaLinhas.push('- Fabricacao de esquadrias (produto / NF-e) segue em 04_Omie_Pedido_Venda_Fabricacao (modelo oficial v1.3.9 multi-secao).');
  guiaLinhas.push('- Instalacao de esquadrias (servico / NFS-e) segue em 05_Omie_Ordens_Servico_Instalacao (modelo oficial v1.3.2).');
  guiaLinhas.push('- Pedidos de compra efetivamente aprovados seguem em 06_Omie_Pedido_Compra_Aprovados (modelo oficial v1.1.3 multi-secao).');
  guiaLinhas.push('- ANTI-DUPLICIDADE FINANCEIRA: nao importe 08_Omie_Contas_Receber para documentos ja gerados por 04 (Pedido de Venda) ou 05 (Ordem de Servico) no OMIE, nem 09_Omie_Contas_Pagar para notas ja lancadas por 06 (Pedido de Compra).');
  guiaLinhas.push('- Necessidades de perfis, acessorios, vidros, outros insumos e tetos orcamentarios por categoria seguem em 10_EWGEST_Necessidades_Materiais_e_Compras (abas Tetos_Orcamentarios_Obra e Vidros_e_Outros_Insumos) e NUNCA sao convertidas em receitas faturaveis, Pedidos de Compra ou Contas a Pagar automaticamente.');
  guiaLinhas.push('- LIMITACAO OFICIAL OMIE: o OMIE nao possui planilha oficial para importar tetos orcamentarios por categoria de obra; use a aba Tetos_Orcamentarios_Obra como referencia de controle orcamentario por projeto.');
  guiaLinhas.push('- Omie_Produtos_v1_9_9.xlsx: confira NCM em Produtos e CFOP de entrada em Fornecedores antes de importar.');
  guiaLinhas.push('- NCMs sugeridos sao preenchidos e sinalizados como nao revisados. A contabilidade deve validar antes de uso fiscal. Ajuste as regras permanentes em Cadastros do sistema.');

  entries.set('00_LEIA_ME_ORDEM_IMPORTACAO.txt', guiaLinhas.join('\n'));
  const zipBlob = zipEntries(entries);

  return {
    nomeZip: `EWGEST_OMIE_Pacote_${slugObra}.zip`,
    blob: zipBlob,
    arquivos: arquivosGerados,
    pacote,
  };
}


// Parâmetros técnicos versionados no namespace de equivalências por empresa.
// As sugestões preenchem o catálogo sem substituir regras revisadas da empresa.
export const familiasFiscais = [
  ['portas','Portas e janelas de alumínio, marcos e soleiras','76101000'],
  ['ocos','Perfis ocos de liga de alumínio','76042100'],
  ['outros','Outros perfis de liga de alumínio, não ocos','76042920'],
  ['ferragens','Ferragens de metal comum para construções (outras)','83024100'],
  ['temperado','Vidro de segurança temperado, não veicular','70071900'],
  ['laminado','Vidro de segurança laminado, não veicular','70072900'],
  ['grupo_esquadrias','Esquadrias · regra geral da empresa',''],
  ['grupo_perfis','Perfis de alumínio · regra geral da empresa',''],
  ['grupo_acessorios','Acessórios · regra geral da empresa',''],
];
export const prefixoFiscal = '@FISCAL1:';
export function regrasFiscais(eqs = []) {
  const mapa = new Map();
  for (const e of eqs) {
    if (e.tipo !== 'tipologia_produto' || !e.chave_ewgest?.startsWith(prefixoFiscal)) continue;
    try {
      const r = JSON.parse(e.observacao);
      if (r.ativo === true && /^[0-9]{8}$/.test(e.ncm) && !/^0+$/.test(e.ncm))
        mapa.set(e.chave_ewgest.slice(prefixoFiscal.length), {...r,ncm:e.ncm});
    } catch { /* registro incompleto nunca confirma classificação */ }
  }
  return mapa;
}
function familiaFiscal(item) {
  const d = normalizarTexto(item.descricao);
  if (/\b(pvc|madeira|aco|ferro)\b/.test(d)) return '';
  if (item.grupo === 'Esquadria' && /\b(janelas?|portas?|maxim ar|maximar)\b/.test(d) && !/\b(fachada|box|guarda corpo|kit)\b/.test(d)) return 'portas';
  if (item.grupo === 'Perfil de Alumínio' && /\b(liga|6060|6061|6063|6005)\b/.test(d)) {
    if (/\b(macico|nao oco|aberto)\b/.test(d)) return 'outros';
    if (/\b(oco|tubular)\b/.test(d)) return 'ocos';
  }
  if (/\bvidro\b/.test(d) && !/\b(kit|box|janela|porta|perfil|veicular|automotivo|puxador|fecho|dobradica)\b/.test(d)) {
    if (/\blaminado\b/.test(d)) return 'laminado';
    if (/\btemperado\b/.test(d)) return 'temperado';
  }
  // Ferragens e peças sem especificação técnica exigem correspondência explícita.
  return '';
}
export function aplicarFiscal(itens, ctx) {
  const regras = regrasFiscais(ctx.equivalencias);
  for (const item of itens) {
    const cod = String(item.codigo_omie || item.codigo).trim().toUpperCase();
    const regra = regras.get('P:'+cod);
    const familia = familiaFiscal(item);
    const grupo = ({'Esquadria':'grupo_esquadrias','Perfil de Alumínio':'grupo_perfis','Acessório':'grupo_acessorios'})[item.grupo];
    const padrao = regras.get('F:'+familia) || regras.get('F:'+grupo);
    const cfop = regra?.cfop || padrao?.cfop || '';
    // O CFOP parametrizado pode ser consultado sem vínculo. Só enviamos vínculo com fornecedor real.
    if (/^[123]\d{3}$/.test(cfop)) item.cfop_entrada = cfop;
    if (regra || (padrao && item.ncm_status !== 'Confirmado')) {
      item.ncm = (regra || padrao).ncm;
      item.ncm_confirmado = true;
      item.ncm_status = 'Revisado • ' + (regra ? 'produto' : 'família');
    }
    if (!item.ncm_confirmado) {
      // Só no aplicativo de teste preenche classificações amplas quando não há informação técnica suficiente.
      const ncmFamilia = familiasFiscais.find(f=>f[0]===familia)?.[2];
      const ncmTeste = ctx.homologacaoFiscal ? ({'Esquadria':'76101000','Perfil de Alumínio':'76042100','Acessório':'83024100'})[item.grupo] : '';
      const ncm = ncmFamilia || ncmTeste;
      if (ncm) {
        item.ncm = ncm;
        item.ncm_sugerido = true;
        item.ncm_status = 'Revisar NCM ' + ncm + ' (pendente de validação fiscal' + (!ncmFamilia ? ' · somente teste' : '') + ')';
      }
    }
    if (!regra?.forn || !regra.ref || !/^[123]\d{3}$/.test(regra.cfop)) continue;
    const f = ctx.fornecedores?.find(x => x.id === regra.forn && x.ativo !== false);
    if (f?.nome) item.compraFiscal = {nome:f.nome,ref:regra.ref,cfop:regra.cfop};
  }
  return itens;
}

async function preencherFornecedores(files, rows) {
  const lista = rows.filter(r=>r.compraFiscal);
  if (!lista.length) return;
  const path = 'xl/worksheets/sheet6.xml';
  if (!files.has(path)) throw Error('Use o modelo de Produtos 1.9.9 com a aba de fornecedores.');
  const xml = decodeUtf8(await readZipEntry(files,path));
  const shared = decodeUtf8(await readZipEntry(files,'xl/sharedStrings.xml'));
  const strings = parseSharedStrings(shared);

  const linha = xml.match(/<row\b[^>]*\br="5"[^>]*>[\s\S]*?<\/row>/)?.[0] || '';
  const col = letra => strings[Number(linha.match(new RegExp('<c r="'+letra+'5"[^>]*><v>([0-9]+)</v>'))?.[1])];
  if (!normalizarTexto(col('F')).startsWith('cfop de entrada') || !normalizarTexto(col('C')).includes('produto no fornecedor') || !normalizarTexto(col('D')).startsWith('fornecedor')) throw Error('Aba de fornecedores incompatível com o modelo 1.9.9.');
  const modelo = xml.match(/<row\b[^>]*\br="6"[^>]*>[\s\S]*?<\/row>/)?.[0] || '';
  const dados = lista.map(({codigo,compraFiscal:c},i)=>{
    const cells = Object.entries({B:codigo,C:c.ref,D:c.nome,F:c.cfop}).map(([l,v])=>{
      const style = modelo.match(new RegExp('<c r="'+l+'6"[^>]* s="(\\d+)"'))?.[1];
      return renderCellXml(l,i+6,v,'texto',style);
    });
    return '<row r="'+(i+6)+'">'+cells.join('')+'</row>';
  }).join('');
  files.set(path,new TextEncoder().encode(xml.replace(/(<sheetData[^>]*>[\s\S]*?<row\b[^>]*\br="5"[^>]*>[\s\S]*?<\/row>)[\s\S]*?<\/sheetData>/,(_,inicio)=>inicio+dados+'</sheetData>')));
}
