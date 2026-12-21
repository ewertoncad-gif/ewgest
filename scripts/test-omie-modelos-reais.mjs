import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import path from 'node:path';
import {
  OMIE_MODELOS_EMBUTIDOS,
  inspecionarModeloOmie,
  injetarNoModeloOmie,
  montarLinhasOmie,
  montarPacoteObraOmie,
  gerarPacoteZipObraOmie,
  unzipAll,
} from '../assets/omie-xlsx.mjs';
import {
  buildPayloadPedidoVendaOmie,
  resumirConferenciaObraOmie,
} from '../assets/omie-api-core.mjs';

const ROOT = process.cwd();
const decodeUtf8 = b => new TextDecoder('utf-8').decode(b);

function lerCelulasAba(sheetXml) {
  const map = new Map();
  for (const rm of sheetXml.matchAll(/<row\b([^>]*?)(?:\/>|>([\s\S]*?)<\/row>)/g)) {
    const inner = rm[2] || '';
    for (const cm of inner.matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
      const attrs = cm[1];
      const cInner = cm[2] || '';
      const ref = attrs.match(/\br="([A-Z]+\d+)"/)?.[1];
      if (!ref) continue;
      const t = attrs.match(/\bt="([^"]+)"/)?.[1] || '';
      let val = '';
      if (t === 'inlineStr') {
        val = [...cInner.matchAll(/<t(?:\s[^>]*)?>([\s\S]*?)<\/t>/g)].map(m => m[1]).join('');
      } else {
        val = cInner.match(/<v>([\s\S]*?)<\/v>/)?.[1] || '';
      }
      map.set(ref, val);
    }
  }
  return map;
}

const ctxObraCompleta = {
  empresaNome: 'GVG ESQUADRIAS TESTE',
  obra: {
    id: 'obra-modelos-reais-001',
    codigo: 'OB-MOD-2026',
    nome: 'Residencial Modelos Oficiais',
    cliente: 'Cliente Ficticio Modelos Ltda',
    prazo_previsto: '2026-12-30',
  },
  configEmpresa: {
    local_estoque_padrao: 'PADRAO',
    categoria_venda_padrao: 'Vendas de Mercadorias',
    categoria_servico_padrao: 'Clientes - Serviços Prestados',
    categoria_compra_padrao: 'Compra de Mercadorias',
    tributacao_servico_padrao: 'Exigível',
    codigo_servico_municipal_padrao: '070201',
    codigo_servico_lc116_padrao: '07.02',
    unidade_padrao: 'UN',
    parcelas_padrao: 1,
    ncm_esquadria_padrao: '',
    origem_mercadoria_padrao: '',
  },
  obraDados: {
    cliente_cnpj_cpf: '123.456.789-01',
    cliente_razao_social: 'Cliente Ficticio Modelos Ltda',
    cliente_nome_fantasia: 'Cliente Modelos',
    cliente_cidade: 'São Paulo',
    cliente_uf: 'SP',
    omie_conta_corrente: 'Banco Teste OMIE',
    omie_projeto_nome: 'OB-MOD-2026 - Residencial Modelos Oficiais',
  },
  fornecedores: [
    { id: 'forn-1', nome: 'PerfilSul Aluminio' },
  ],
  fornecedoresDados: [
    { fornecedor_id: 'forn-1', cnpj_cpf: '11.222.333/0001-81', razao_social: 'PerfilSul Aluminio Ltda', nome_fantasia: 'PerfilSul' },
  ],
  esquadrias: [
    { id: 'e1', codigo: 'EA2', descricao: 'Janela Correr 2 Folhas', localizacao: 'Sala', largura_mm: 1500, altura_mm: 1200, quantidade: 4 },
    { id: 'e2', codigo: 'PT1', descricao: 'Porta Balcão 3 Folhas', localizacao: 'Varanda', largura_mm: 2400, altura_mm: 2100, quantidade: 3 },
  ],
  precificacaoItens: [
    { esquadria_id: 'e1', categoria_nome_snapshot: 'Janelas', fabricacao_centavos: 1200000, instalacao_centavos: 300000 },
    { esquadria_id: 'e2', categoria_nome_snapshot: 'Portas', fabricacao_centavos: 1000000, instalacao_centavos: 250000 },
  ],
  perfis: [
    { id: 'p1', codigo: 'SUP-01', descricao: 'Marco Inferior Suprema', fabricante: 'Hydro', comprimento_comercial_mm: 6000 },
    { id: 'p2', codigo: 'SUP-02', descricao: 'Folha Lateral Suprema', fabricante: 'Hydro', comprimento_comercial_mm: 6000 },
  ],
  acessorios: [
    { id: 'a1', codigo: 'FEC-10', descricao: 'Fecho Concha Preto', fabricante: 'Udinese', unidade_item: 'UN', unidade_embalagem: 'UN' },
  ],
  variacoes: [
    { id: 'v1', perfil_id: 'p1', tipo: 'perfil', cor: 'Preto', acabamento: 'Pintura' },
    { id: 'v2', perfil_id: 'p2', tipo: 'perfil', cor: 'Preto', acabamento: 'Pintura' },
    { id: 'v3', acessorio_id: 'a1', tipo: 'acessorio', cor: 'Preto', acabamento: '' },
  ],
  materiaisObra: [
    {
      id: 'm1', tipo: 'perfil', perfil_id: 'p1', variacao_id: 'v1',
      quantidade_prevista: 24, unidade_prevista: 'CORTE', comprimento_total_m: 38.4,
      barras_planejadas: [{ quantidade: 7, comprimento_mm: 6000 }],
    },
    {
      id: 'm2', tipo: 'perfil', perfil_id: 'p2', variacao_id: 'v2',
      quantidade_prevista: 18, unidade_prevista: 'CORTE', comprimento_total_m: 25.2,
      barras_planejadas: null,
    },
    {
      id: 'm3', tipo: 'acessorio', acessorio_id: 'a1', variacao_id: 'v3',
      quantidade_prevista: 14, unidade_prevista: 'UN',
    },
  ],
  comprasPedidos: [
    { id: 'pc-aprov', numero: 'PC-2026-01', status: 'aprovado', criado_em: '2026-12-20', fornecedor_nome: 'PerfilSul Aluminio', observacoes: 'Barras 6m aprovadas' },
    { id: 'pc-rasc', numero: 'PC-2026-02', status: 'rascunho', criado_em: '2026-12-20', fornecedor_nome: 'PerfilSul Aluminio', observacoes: 'Rascunho não deve exportar' },
  ],
  comprasPedidosItens: [
    { id: 'pci-1', pedido_id: 'pc-aprov', codigo: 'SUP-01-Preto', descricao: 'Marco Inferior Suprema 6m', unidade: 'BARRA', quantidade: 7, valor_unitario: 185.5, valor_desconto: 0 },
    { id: 'pci-2', pedido_id: 'pc-aprov', codigo: 'FEC-10-Preto', descricao: 'Fecho Concha Preto', unidade: 'UN', quantidade: 14, valor_unitario: 22.0, valor_desconto: 0 },
    { id: 'pci-3', pedido_id: 'pc-rasc', codigo: 'NAO-EXPORTAR', descricao: 'Item de rascunho', unidade: 'UN', quantidade: 99, valor_unitario: 10.0, valor_desconto: 0 },
  ],
};

// 1. Carrega os 5 modelos oficiais reais de assets/omie-templates/
const templates = {};
for (const [tipoId, spec] of Object.entries(OMIE_MODELOS_EMBUTIDOS)) {
  if (!spec) {
    assert.equal(tipoId, 'produtos', 'Apenas produtos deve estar pendente (Omie_Produtos_v1_9_9.xlsx)');
    continue;
  }
  const absPath = path.join(ROOT, spec.url.replace(/^\//, ''));
  const buf = await fs.readFile(absPath);
  const bytes = new Uint8Array(buf.buffer, buf.byteOffset, buf.byteLength);
  const info = await inspecionarModeloOmie(bytes, tipoId);
  assert.equal(info.obrigatoriosFaltandoNoModelo.length, 0, `Modelo oficial ${spec.arquivo} teve colunas obrigatórias faltando: ${info.obrigatoriosFaltandoNoModelo.join(', ')}`);
  templates[tipoId] = { bytes, filename: spec.arquivo, info };
}

// 2. Valida layout multi-seção detectado exatamente para Pedido de Venda e Pedido de Compra
assert.equal(templates.pedido_venda.info.layout, 'multi_secao', 'Omie_Pedido_Venda_v1_3_9.xlsx deve ser detectado como multi_secao');
assert.equal(templates.pedido_venda.info.linhaDadosCab, 7);
assert.equal(templates.pedido_venda.info.primeiraLinhaDados, 22);

assert.equal(templates.pedido_compra.info.layout, 'multi_secao', 'Omie_Pedido_Compra_v1_1_3.xlsx deve ser detectado como multi_secao');
assert.equal(templates.pedido_compra.info.linhaDadosCab, 7);
assert.equal(templates.pedido_compra.info.primeiraLinhaDados, 17);

// 3. Testa injeção real e reabertura de cada um dos 5 modelos oficiais

// 3.1 Clientes e Fornecedores v1.5.19
{
  const linhas = montarLinhasOmie('clientes_fornecedores', ctxObraCompleta);
  assert.equal(linhas.length, 2, 'Deve gerar cliente da obra + fornecedor do pedido aprovado');
  const { blob } = await injetarNoModeloOmie(templates.clientes_fornecedores.bytes, 'clientes_fornecedores', linhas);
  const files = await unzipAll(new Uint8Array(await blob.arrayBuffer()));
  const xml = decodeUtf8(files.get(templates.clientes_fornecedores.info.abaPath));
  assert.ok(files.has('xl/worksheets/sheet2.xml'), 'Aba oculta Config deve ser preservada em Clientes/Fornecedores');
  const cells = lerCelulasAba(xml);
  assert.equal(cells.get('C6'), 'Cliente Ficticio Modelos Ltda');
  assert.equal(cells.get('D6'), '12345678901');
  assert.equal(cells.get('F6'), 'Sim');
  assert.equal(cells.get('G6'), 'Não');
  assert.equal(cells.get('D7'), '11222333000181');
  assert.equal(cells.get('G7'), 'Sim');
}

// 3.2 Serviços v1.1.0
{
  const linhas = montarLinhasOmie('servicos', ctxObraCompleta);
  assert.equal(linhas.length, 1);
  const { blob } = await injetarNoModeloOmie(templates.servicos.bytes, 'servicos', linhas);
  const files = await unzipAll(new Uint8Array(await blob.arrayBuffer()));
  const xml = decodeUtf8(files.get(templates.servicos.info.abaPath));
  assert.ok(/<sheetProtection\b/.test(xml), 'Proteção da aba deve ser preservada em Omie_Servicos');
  const cells = lerCelulasAba(xml);
  assert.equal(cells.get('E6'), 'Exigível');
  assert.equal(cells.get('F6'), '070201');
  assert.equal(cells.get('G6'), '07.02');
  assert.equal(Number(cells.get('I6')), 5500);
}

// 3.3 Pedido de Venda v1.3.9 (MULTI-SEÇÃO)
{
  const linhas = montarLinhasOmie('pedido_venda', ctxObraCompleta);
  assert.equal(linhas.length, 2);
  const { blob } = await injetarNoModeloOmie(templates.pedido_venda.bytes, 'pedido_venda', linhas);
  const files = await unzipAll(new Uint8Array(await blob.arrayBuffer()));
  const xml = decodeUtf8(files.get(templates.pedido_venda.info.abaPath));
  assert.ok(/<sheetProtection\b/.test(xml), 'Proteção da aba deve ser preservada em Omie_Pedido_Venda');
  const cells = lerCelulasAba(xml);
  // Cabeçalho na R7
  assert.equal(cells.get('D7'), '12345678901', 'Cliente CPF deve ir em D7');
  assert.equal(cells.get('E7'), '30/12/2026', 'Previsão de faturamento deve ir em E7');
  assert.equal(cells.get('F7'), 'Vendas de Mercadorias', 'Categoria deve ir em F7');
  assert.equal(cells.get('G7'), 'A Vista', 'Parcelas deve ir em G7');
  assert.equal(cells.get('I7'), 'OB-MOD-2026 - Residencial Modelos Oficiais', 'Projeto deve ir em I7');
  assert.equal(cells.get('J7'), 'Banco Teste OMIE', 'Conta Corrente deve ir em J7');
  // Linhas limite preservadas (sharedStrings presentes na linha 8/13/18)
  assert.ok(/<row\b[^>]*\br="8"/.test(xml), 'Linha limite R8 deve ser preservada');
  assert.ok(/<row\b[^>]*\br="13"/.test(xml), 'Linha limite R13 deve ser preservada');
  assert.ok(/<row\b[^>]*\br="18"/.test(xml), 'Linha limite R18 deve ser preservada');
  // Itens na R22 e R23 com numeração # Item
  assert.equal(cells.get('B22'), '1', '# Item 1 em B22');
  assert.equal(cells.get('D22'), 'OB-MOD-2026-EA2', 'Produto 1 em D22');
  assert.equal(cells.get('E22'), 'PADRAO', 'Local estoque em E22');
  assert.equal(Number(cells.get('F22')), 4, 'Quantidade exata em F22');
  assert.equal(Number(cells.get('G22')), 3000, 'Unitário exato em G22');
  assert.equal(cells.get('B23'), '2', '# Item 2 em B23');
  assert.equal(cells.get('D23'), 'OB-MOD-2026-PT1', 'Produto 2 em D23');
  // R$ 10.000,00 / 3 não é divisível em centavos -> qtd=1, unit=10000 para total exato sem arredondamento
  assert.equal(Number(cells.get('F23')), 1);
  assert.equal(Number(cells.get('G23')), 10000);
}

// 3.4 Ordens de Serviço v1.3.2
{
  const linhas = montarLinhasOmie('ordem_servico', ctxObraCompleta);
  assert.equal(linhas.length, 2);
  assert.equal(linhas[0].codigo_integracao, linhas[1].codigo_integracao, 'Itens da obra devem ficar agrupados na mesma OS');
  const { blob } = await injetarNoModeloOmie(templates.ordem_servico.bytes, 'ordem_servico', linhas);
  const files = await unzipAll(new Uint8Array(await blob.arrayBuffer()));
  const xml = decodeUtf8(files.get(templates.ordem_servico.info.abaPath));
  assert.ok(/<sheetProtection\b/.test(xml), 'Proteção da aba deve ser preservada em Omie_Ordens_Servico');
  const cells = lerCelulasAba(xml);
  assert.ok(cells.get('B6')?.startsWith('EWOS-'), 'Código de integração OS deve ir em B6');
  assert.equal(cells.get('B6'), cells.get('B7'), 'Mesmo código OS em B6 e B7');
  assert.equal(cells.get('C6'), '12345678901');
}

// 3.5 Pedido de Compra v1.1.3 (MULTI-SEÇÃO — somente pedidos aprovados)
{
  const linhas = montarLinhasOmie('pedido_compra', ctxObraCompleta);
  assert.equal(linhas.length, 2, 'Deve exportar somente os 2 itens do pedido aprovado (ignorar rascunho e necessidades)');
  assert.ok(linhas.every(l => l.produto !== 'NAO-EXPORTAR'), 'Pedido em rascunho jamais deve ser exportado');
  const { blob } = await injetarNoModeloOmie(templates.pedido_compra.bytes, 'pedido_compra', linhas);
  const files = await unzipAll(new Uint8Array(await blob.arrayBuffer()));
  const xml = decodeUtf8(files.get(templates.pedido_compra.info.abaPath));
  assert.ok(/<sheetProtection\b/.test(xml), 'Proteção da aba deve ser preservada em Omie_Pedido_Compra');
  const cells = lerCelulasAba(xml);
  assert.equal(cells.get('D7'), '11222333000181', 'Fornecedor CNPJ deve ir em D7');
  assert.equal(cells.get('F7'), 'Compra de Mercadorias', 'Categoria de Compra em F7');
  assert.equal(cells.get('I7'), 'OB-MOD-2026 - Residencial Modelos Oficiais', 'Projeto em I7');
  assert.equal(cells.get('J7'), 'Banco Teste OMIE', 'Conta Corrente em J7');
  assert.ok(/<row\b[^>]*\br="8"/.test(xml), 'Linha limite R8 preservada');
  assert.ok(/<row\b[^>]*\br="13"/.test(xml), 'Linha limite R13 preservada');
  assert.equal(cells.get('B17'), '1', '# Item 1 em B17');
  assert.equal(cells.get('D17'), 'SUP-01-Preto', 'Produto 1 em D17');
  assert.equal(Number(cells.get('F17')), 7, 'Quantidade 7 barras em F17');
  assert.equal(Number(cells.get('G17')), 185.5, 'Preço unitário em G17');
  assert.equal(cells.get('B18'), '2', '# Item 2 em B18');
  assert.equal(cells.get('D18'), 'FEC-10-Preto', 'Produto 2 em D18');
}

// 4. Pacote ZIP completo com os 5 modelos oficiais + verificação de Produtos pendente
{
  const pacote = montarPacoteObraOmie(ctxObraCompleta, templates);
  const itemProd = pacote.itens.find(i => i.tipoId === 'produtos');
  assert.ok(itemProd?.limitacao?.includes('Omie_Produtos_v1_9_9.xlsx'), 'Pendência do modelo de Produtos deve estar sinalizada claramente');

  const zipRes = await gerarPacoteZipObraOmie(ctxObraCompleta, templates);
  const zipFiles = await unzipAll(new Uint8Array(await zipRes.blob.arrayBuffer()));
  assert.ok(zipFiles.has('00_LEIA_ME_ORDEM_IMPORTACAO.txt'));
  const oficiaisNoZip = zipRes.arquivos.filter(a => a.modo === 'oficial_omie').map(a => a.tipoId).sort();
  assert.deepEqual(
    oficiaisNoZip,
    ['clientes_fornecedores', 'ordem_servico', 'pedido_compra', 'pedido_venda', 'servicos'],
    'Todos os 5 modelos oficiais devem ser gerados no ZIP em modo oficial_omie'
  );
  const guia = decodeUtf8(zipFiles.get('00_LEIA_ME_ORDEM_IMPORTACAO.txt'));
  assert.ok(guia.includes('06_Omie_Pedido_Compra_Aprovados'), 'Guia deve listar Pedido de Compra na ordem 06');
  assert.ok(guia.includes('Omie_Produtos_v1_9_9.xlsx'), 'Guia deve mencionar pendência do modelo de Produtos');
}

// 5. Paridade exata de valores entre planilhas Excel e payloads da API direta
{
  const pvRows = montarLinhasOmie('pedido_venda', ctxObraCompleta);
  const totalFabExcel = Math.round(pvRows.reduce((s, r) => s + Number(r.quantidade) * Number(r.preco_unitario), 0) * 100);
  const pvApi = buildPayloadPedidoVendaOmie(ctxObraCompleta, { omie_id: 1001 }, { omie_id: 2002 });
  const totalFabApi = Math.round(pvApi.param.det.reduce((s, d) => s + Number(d.produto.quantidade) * Number(d.produto.valor_unitario), 0) * 100);
  assert.equal(totalFabExcel, 2200000);
  assert.equal(totalFabApi, totalFabExcel, 'Total de fabricação deve ser idêntico em centavos entre Excel e API');

  const osRows = montarLinhasOmie('ordem_servico', ctxObraCompleta);
  const totalInstExcel = Math.round(osRows.reduce((s, r) => s + Number(r.quantidade) * Number(r.valor_unitario), 0) * 100);
  const conf = resumirConferenciaObraOmie(ctxObraCompleta);
  assert.equal(totalInstExcel, 550000);
  assert.equal(Math.round(conf.totalInstalacao * 100), totalInstExcel, 'Total de instalação deve ser idêntico em centavos entre Excel e conferência API');
  assert.equal(Math.round(conf.totalFabricacao * 100), totalFabExcel, 'Total de fabricação deve ser idêntico na conferência API');
}

console.log('OK: test-omie-modelos-reais — 5 modelos oficiais reais OMIE (incl. multi-seção PV/PC), ZIP completo e paridade Excel↔API validados!');
