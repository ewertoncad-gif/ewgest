// EWGEST — Testes unitários e de preservação OpenXML do motor assets/omie-xlsx.mjs
import assert from 'node:assert/strict';
import {
  OMIE_TIPOS,
  analisarProntidaoObra,
  gerarPlanilhaComplementarSimplificada,
  gerarPlanilhaConferenciaOmie,
  injetarNoModeloOmie,
  inspecionarModeloOmie,
  lerPlanilhaComplementarSimplificada,
  montarLinhasOmie,
  unzipAll,
  zipEntries,
} from '../assets/omie-xlsx.mjs';

const NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const REL = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const PKG = 'http://schemas.openxmlformats.org/package/2006/relationships';

function criarModeloOmieSimulado({ abaNome, headers, incluirMacro = false }) {
  const shared = ['INSTRUÇÕES OMIE — NÃO ALTERE AS COLUNAS', ...headers];
  const ssXml = `<sst xmlns="${NS}" count="${shared.length}" uniqueCount="${shared.length}">${shared.map(s => `<si><t>${s}</t></si>`).join('')}</sst>`;
  const colLetter = i => String.fromCharCode(65 + i);
  const headerRow = `<row r="5">${headers.map((_, i) => `<c r="${colLetter(i)}5" s="1" t="s"><v>${i + 1}</v></c>`).join('')}</row>`;
  // Linha 6 vazia com estilo desbloqueado s="2" (simulando células editáveis em planilha protegida do OMIE)
  const blankRow = `<row r="6">${headers.map((_, i) => `<c r="${colLetter(i)}6" s="2"/>`).join('')}</row>`;
  const sheet1 = `<worksheet xmlns="${NS}"><dimension ref="A1:${colLetter(headers.length - 1)}6"/><sheetViews><sheetView workbookViewId="0"/></sheetViews><sheetData><row r="1"><c r="A1" s="1" t="s"><v>0</v></c></row>${headerRow}${blankRow}</sheetData><sheetProtection sheet="1" password="ABCD" objects="1" scenarios="1"/><mergeCells count="1"><mergeCell ref="A1:D1"/></mergeCells><dataValidations count="1"><dataValidation type="list" sqref="C6:C100"><formula1>_OMIE_META!$A$1:$A$5</formula1></dataValidation></dataValidations></worksheet>`;
  const sheet2 = `<worksheet xmlns="${NS}"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>Instruções de preenchimento OMIE</t></is></c></row></sheetData></worksheet>`;
  const sheet3 = `<worksheet xmlns="${NS}"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>OMIE_VERSION_2026</t></is></c></row></sheetData></worksheet>`;
  const styles = `<styleSheet xmlns="${NS}"><cellXfs count="3"><xf/><xf><protection locked="1"/></xf><xf applyProtection="1"><protection locked="0"/></xf></cellXfs></styleSheet>`;

  const files = new Map([
    ['_rels/.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>`],
    ['[Content_Types].xml', `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/><Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet3.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>`],
    ['xl/workbook.xml', `<workbook xmlns="${NS}" xmlns:r="${REL}"><sheets><sheet name="Instrucoes" sheetId="2" r:id="rId2"/><sheet name="${abaNome}" sheetId="1" r:id="rId1"/><sheet name="_OMIE_META" sheetId="3" state="veryHidden" r:id="rId3"/></sheets></workbook>`],
    ['xl/_rels/workbook.xml.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="${REL}/worksheet" Target="worksheets/sheet2.xml"/><Relationship Id="rId3" Type="${REL}/worksheet" Target="worksheets/sheet3.xml"/><Relationship Id="rId4" Type="${REL}/styles" Target="styles.xml"/><Relationship Id="rId5" Type="${REL}/sharedStrings" Target="sharedStrings.xml"/></Relationships>`],
    ['xl/styles.xml', styles],
    ['xl/sharedStrings.xml', ssXml],
    ['xl/worksheets/sheet1.xml', sheet1],
    ['xl/worksheets/sheet2.xml', sheet2],
    ['xl/worksheets/sheet3.xml', sheet3],
  ]);
  if (incluirMacro) files.set('xl/vbaProject.bin', new Uint8Array([1, 2, 3, 4]));
  return zipEntries(files);
}

const obraBase = {
  obra: { id: 'obra-1', codigo: 'OB-2026', nome: 'Residencial Essence', cliente: 'Construtora Alpha', prazo_previsto: '2026-12-30' },
  esquadrias: [
    { id: 'e1', codigo: 'EA2', descricao: 'Janela Correr 2 Folhas', largura_mm: 1500, altura_mm: 1200, quantidade: 4 },
    { id: 'e2', codigo: 'EA5', descricao: 'Porta Balcão 3 Folhas', largura_mm: 2400, altura_mm: 2100, quantidade: 2 },
  ],
  precificacaoItens: [
    { esquadria_id: 'e1', fabricacao_centavos: 400000, instalacao_centavos: 100000 },
    { esquadria_id: 'e2', fabricacao_centavos: 520000, instalacao_centavos: 120000 },
  ],
  faturamentos: [
    { id: 'f1', categoria: 'fabricacao', data_faturamento: '2026-12-15', numero_documento: 'NF-101', valor_total: 4000, status: 'emitido', observacoes: 'Etapa 1 =Lote A' },
    { id: 'f2', categoria: 'fabricacao', data_faturamento: '2026-12-15', numero_documento: 'NF-101', valor_total: 4000, status: 'emitido', observacoes: 'Etapa 1 repetida p/ teste unicidade' },
  ],
  faturamentoItens: [
    { faturamento_id: 'f1', esquadria_id: 'e1', quantidade: 4, valor_total: 4000, area_m2: 7.2 },
  ],
  despesas: [
    { id: 'd1', categoria: 'aluminio', fornecedor: 'PerfilSul Alumínio', numero_documento: 'NFE-554', data_documento: '2026-12-10', valor: 1850.5, chave_nfe: '26261200000000000100550010000005541000005541', status: 'aprovada', observacoes: 'Perfis' },
    { id: 'd2', categoria: 'aluminio', fornecedor: 'PerfilSul Alumínio', numero_documento: 'NFE-554', data_documento: '2026-12-10', valor: 1850.5, status: 'aprovada', observacoes: 'Parcela 2' },
  ],
  romaneios: [
    { id: 'r1', numero: 42, data_saida: '2026-12-18', motorista: 'Carlos', placa: 'ABC1D23', status: 'emitido', observacoes: 'Entrega térreo' },
  ],
  romaneioItens: [
    { id: 'ri1', romaneio_id: 'r1', esquadria_id: 'e1', codigo: 'EA2', localizacao: 'Apto 101', quantidade: 2, unidade: 'UN', fabrica: 'AFOGADOS' },
  ],
  fornecedores: [{ id: 'forn-1', nome: 'PerfilSul Alumínio', ativo: true }],
};

// 1. Diagnóstico de pendências sem mapeamento
const diagSemCfg = analisarProntidaoObra({ ...obraBase });
assert.ok(diagSemCfg.resumo.pendenciasCriticas >= 4, 'Deve detectar CNPJ, Conta, Local e Categorias faltantes');
assert.equal(diagSemCfg.prontoPorTipo.pedido_venda.pronto, false);
assert.equal(diagSemCfg.prontoPorTipo.contas_receber.pronto, false);

// 2. Diagnóstico completo após preencher equivalências
const ctxCompleto = {
  ...obraBase,
  configEmpresa: {
    local_estoque_padrao: 'PADRAO',
    categoria_venda_padrao: 'Venda de Esquadrias',
    categoria_remessa_padrao: 'Remessa para Obra',
    categoria_servico_padrao: 'Clientes - Serviços Prestados',
    categoria_despesa_padrao: 'Compra de Matéria-Prima',
    tributacao_servico_padrao: 'Exigível',
    codigo_servico_municipal_padrao: '0702',
    codigo_servico_lc116_padrao: '07.02',
    ncm_esquadria_padrao: '76101000',
    origem_mercadoria_padrao: '0 - Nacional',
    cfop_venda_interna: '5.101',
    cfop_remessa: '5.949',
    unidade_padrao: 'UN',
    parcelas_padrao: 2,
    prazo_vencimento_dias: 30,
  },
  obraDados: {
    cliente_cnpj_cpf: '12.345.678/0001-99',
    cliente_razao_social: 'Construtora Alpha Ltda',
    cliente_nome_fantasia: 'Alpha',
    omie_conta_corrente: 'Banco Itaú',
    omie_projeto_nome: 'OB-2026 - Essence',
    omie_departamento: 'Obras',
  },
  fornecedoresDados: [
    { fornecedor_id: 'forn-1', cnpj_cpf: '98.765.432/0001-10', razao_social: 'PerfilSul Aluminio SA' },
  ],
  equivalencias: [
    { tipo: 'categoria_despesa', chave_ewgest: 'aluminio', valor_omie: 'Perfis de Alumínio' },
    { tipo: 'tipologia_produto', chave_ewgest: 'EA2', codigo_omie: 'ESQ-EA2', valor_omie: 'Janela Correr 2F EA2' },
  ],
};

const diagOk = analisarProntidaoObra(ctxCompleto);
assert.equal(diagOk.resumo.pendenciasCriticas, 0, 'Não deve haver pendências críticas após preenchimento');
assert.equal(diagOk.resumo.fornecedoresSemCnpj, 0);
for (const tipo of Object.keys(OMIE_TIPOS)) {
  assert.equal(diagOk.prontoPorTipo[tipo].pronto, true, `Tipo ${tipo} deve estar pronto`);
}

// 3. Mapeamento dos 6 tipos e garantia de unicidade OMIE em Contas a Receber / Pagar
const pvRows = montarLinhasOmie('pedido_venda', ctxCompleto);
assert.equal(pvRows.length, 2);
assert.equal(pvRows[0].cliente, '12345678000199');
assert.equal(pvRows[0].produto, 'ESQ-EA2');
assert.equal(pvRows[0].preco_unitario, 1000);
assert.equal(pvRows[0].previsao_faturamento, '15/12/2026');

const remRows = montarLinhasOmie('remessa_produto', ctxCompleto);
assert.equal(remRows.length, 1);
assert.equal(remRows[0].quantidade, 2);
assert.equal(remRows[0].preco_unitario, 1000);

const crRows = montarLinhasOmie('contas_receber', ctxCompleto);
assert.equal(crRows.length, 2);
assert.notEqual(crRows[0].parcela, crRows[1].parcela, 'Parcelas de Contas a Receber devem diferenciar chave de unicidade OMIE');
assert.equal(crRows[0].data_vencimento, '14/01/2027');

const cpRows = montarLinhasOmie('contas_pagar', ctxCompleto);
assert.equal(cpRows.length, 2);
assert.equal(cpRows[0].fornecedor, '98765432000110');
assert.equal(cpRows[0].categoria, 'Perfis de Alumínio');
assert.notEqual(cpRows[0].parcela, cpRows[1].parcela);

const cfRows = montarLinhasOmie('clientes_fornecedores', ctxCompleto);
assert.equal(cfRows.length, 2);
assert.equal(cfRows[0].tags, 'Cliente');
assert.equal(cfRows[1].tags, 'Fornecedor');

const prodRows = montarLinhasOmie('produtos', ctxCompleto);
assert.equal(prodRows.length, 2);
assert.equal(prodRows[0].codigo, 'ESQ-EA2');
assert.equal(prodRows[0].ncm, '76101000');

// 4. Injeção preservadora no modelo oficial simulado do OMIE (Pedido de Venda)
const headersPV = [
  'Cliente (Razão Social, Nome Fantasia, CNPJ ou CPF) *',
  'Previsão de Faturamento *',
  'Categoria *',
  'Número de Parcelas *',
  'Produto (Código ou Descrição) *',
  'Local de Estoque (Código ou Descrição) *',
  'Quantidade *',
  'Preço Unitário de Venda *',
  'Valor do Desconto *',
  'Categoria do Item *',
  'Projeto',
  'Observações',
];
const modeloPVBlob = criarModeloOmieSimulado({ abaNome: 'Omie_Pedido_Venda', headers: headersPV });
const modeloPVBytes = new Uint8Array(await modeloPVBlob.arrayBuffer());

const inspecao = await inspecionarModeloOmie(modeloPVBytes, 'pedido_venda');
assert.equal(inspecao.aba, 'Omie_Pedido_Venda');
assert.equal(inspecao.linhaCabecalho, 5);
assert.equal(inspecao.primeiraLinhaDados, 6);
assert.equal(inspecao.temProtecao, true);
assert.equal(inspecao.temAbasOcultas, true);
assert.equal(inspecao.obrigatoriosFaltandoNoModelo.length, 0);

const { blob: outBlob, report } = await injetarNoModeloOmie(modeloPVBytes, 'pedido_venda', pvRows);
assert.equal(report.linhasInjetadas, 2);
assert.equal(report.ultimaLinha, 7);

const outFiles = await unzipAll(new Uint8Array(await outBlob.arrayBuffer()));
const dec = b => new TextDecoder('utf-8').decode(b);
assert.ok(outFiles.has('xl/worksheets/sheet3.xml'), 'Aba oculta _OMIE_META deve ser preservada');
assert.ok(dec(outFiles.get('xl/worksheets/sheet3.xml')).includes('OMIE_VERSION_2026'), 'Conteúdo da aba oculta deve ficar intacto');
assert.ok(outFiles.has('xl/worksheets/sheet2.xml'), 'Aba Instrucoes deve ser preservada');
assert.ok(outFiles.has('xl/styles.xml'), 'Estilos originais devem ser preservados');

const outSheet1 = dec(outFiles.get('xl/worksheets/sheet1.xml'));
assert.ok(outSheet1.includes('<sheetProtection sheet="1" password="ABCD"'), 'Proteção por senha do OMIE deve ser preservada');
assert.ok(outSheet1.includes('<dataValidations count="1">'), 'Validações de dados do OMIE devem ser preservadas');
assert.ok(outSheet1.includes('<mergeCell ref="A1:D1"/>'), 'Células mescladas originais devem ser preservadas');
assert.ok(outSheet1.includes('<dimension ref="A1:L7"/>'), 'Dimensão da aba deve ser atualizada');
assert.ok(outSheet1.includes('<c r="A6" s="2" t="inlineStr"><is><t xml:space="preserve">12345678000199</t></is></c>'), 'Linha 6 deve herdar estilo desbloqueado s="2" e receber CNPJ');
assert.ok(outSheet1.includes('<c r="H6" s="2"><v>1000</v></c>'), 'Preço unitário deve ser numérico com estilo s="2"');
assert.ok(!outSheet1.includes('<f>'), 'Texto iniciado com = em observações jamais pode virar fórmula');

// 5. Rejeição de modelo incompatível e de arquivo com macros VBA
await assert.rejects(
  () => injetarNoModeloOmie(modeloPVBytes, 'contas_receber', crRows),
  /não corresponde ao layout/i,
  'Deve bloquear injeção quando o modelo OMIE é de outro tipo'
);

const modeloComMacro = criarModeloOmieSimulado({ abaNome: 'Omie_Pedido_Venda', headers: headersPV, incluirMacro: true });
await assert.rejects(
  async () => inspecionarModeloOmie(new Uint8Array(await modeloComMacro.arrayBuffer()), 'pedido_venda'),
  /macros/i,
  'Deve rejeitar planilhas contendo vbaProject.bin'
);

// 6. Planilha de conferência fallback
const confBlob = gerarPlanilhaConferenciaOmie('pedido_venda', { empresa: 'GVG', obra: 'OB-2026' }, pvRows, diagSemCfg.pendencias, ctxCompleto.equivalencias);
const confFiles = await unzipAll(new Uint8Array(await confBlob.arrayBuffer()));
assert.ok(dec(confFiles.get('xl/workbook.xml')).includes('Dados_OMIE'));
assert.ok(dec(confFiles.get('xl/workbook.xml')).includes('Pendencias'));
assert.ok(dec(confFiles.get('xl/workbook.xml')).includes('Equivalencias'));

// 7. Modelo real Omie_Ordens_Servico_v1_3_2.xlsx:
//    - A5 vazia auto-fechada (<c r="A5" s="1"/>) seguida de B5 = "Código de Integração"
//    - Coluna Etapa na posição real BF (colIdx 57)
//    - Valida que parseRowsPreview NÃO consome B5, que B6 recebe o código de integração e BF6 recebe Etapa
assert.equal(OMIE_TIPOS.ordem_servico.modeloOficial, 'Omie_Ordens_Servico_v1_3_2.xlsx');
const ctxOs = {
  ...ctxCompleto,
  obraDados: {
    ...ctxCompleto.obraDados,
    omie_conta_corrente: 'Caixinha',
    omie_categoria_servico: 'Clientes - Serviços Prestados',
    omie_parcelas_descricao: 'À Vista',
    os_tributacao_servico: 'Exigível',
    os_codigo_servico_municipal: '0702',
    os_codigo_servico_lc116: '07.02',
    os_etapa: '10',
  },
};
const diagOs = analisarProntidaoObra(ctxOs);
assert.equal(diagOs.prontoPorTipo.ordem_servico.pronto, true, 'ordem_servico deve estar pronto com campos obrigatórios preenchidos');
const osRows = montarLinhasOmie('ordem_servico', ctxOs);
assert.ok(osRows.length >= 1, 'Deve gerar ao menos 1 linha de Ordem de Serviço');
assert.equal(osRows[0].etapa, '10', 'Etapa explicitamente preenchida deve ser preservada');
assert.equal(osRows[0].codigo_servico_lc116, '07.02');
const ctxLonga = { ...ctxOs, itensOsManuais: [
  { referencia: 'PREFIXO-IGUAL-POR-MAIS-DE-20-CARACTERES-A', descricao_servico: 'Teste A', quantidade: 1, valor_unitario: 10 },
  { referencia: 'PREFIXO-IGUAL-POR-MAIS-DE-20-CARACTERES-B', descricao_servico: 'Teste B', quantidade: 1, valor_unitario: 10 },
] };
const osLongas = montarLinhasOmie('ordem_servico', ctxLonga);
assert.equal(osLongas.length, 2);
for (const linha of osLongas) {
  assert.match(linha.codigo_integracao, /^EWOS-[A-Z0-9]{25}$/);
  assert.match(linha.codigo_integracao_item, /^EWIT-[A-Z0-9]{25}$/);
}
assert.notEqual(osLongas[0].codigo_integracao, osLongas[1].codigo_integracao);
assert.deepEqual(osLongas.map(x => x.codigo_integracao), montarLinhasOmie('ordem_servico', ctxLonga).map(x => x.codigo_integracao));
assert.equal(montarLinhasOmie('ordem_servico', { ...ctxLonga, obraDados: { ...ctxLonga.obraDados, os_etapa: '' } })[0].etapa, '');


// Monta XML reproduzindo fielmente o modelo oficial Omie_Ordens_Servico_v1_3_2.xlsx (A5 vazia, B5..BF5)
const osColMap = [
  ['B', 'Código de Integração'],
  ['C', 'Cliente (Razão Social, Nome Fantasia, CNPJ ou CPF)'],
  ['D', 'Previsão de Faturamento'],
  ['E', 'Número de Parcelas'],
  ['F', 'Categoria'],
  ['G', 'Conta Corrente'],
  ['H', 'Tributação do Serviço'],
  ['I', 'Código do Serviço Municipal'],
  ['J', 'Código do Serviço LC116'],
  ['K', 'Quantidade'],
  ['L', 'Valor Unitário'],
  ['M', 'Descrição do Serviço'],
  ['N', 'Projeto'],
  ['O', 'Código da Obra'],
  ['BF', 'Etapa'],
];
const ssOs = ['INSTRUÇÕES OMIE_ORDENS_SERVICO_V1_3_2', ...osColMap.map(([, h]) => h)];
const ssOsXml = `<sst xmlns="${NS}" count="${ssOs.length}" uniqueCount="${ssOs.length}">${ssOs.map(s => `<si><t>${s}</t></si>`).join('')}</sst>`;
const row5Os = `<row r="5"><c r="A5" s="1"/>${osColMap.map(([col, ], i) => `<c r="${col}5" s="1" t="s"><v>${i + 1}</v></c>`).join('')}</row>`;
const row6Os = `<row r="6"><c r="A6" s="2"/>${osColMap.map(([col]) => `<c r="${col}6" s="2"/>`).join('')}</row>`;
const osSheet1 = `<worksheet xmlns="${NS}"><dimension ref="A1:BF6"/><sheetViews><sheetView workbookViewId="0"/></sheetViews><sheetData><row r="1"><c r="A1" s="1" t="s"><v>0</v></c></row><row r="4"/>${row5Os}${row6Os}</sheetData><sheetProtection sheet="1" password="ABCD" objects="1" scenarios="1"/></worksheet>`;
const osSheet2 = `<worksheet xmlns="${NS}"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>OMIE_VERSION_2026</t></is></c></row></sheetData></worksheet>`;
const osStyles = `<styleSheet xmlns="${NS}"><cellXfs count="3"><xf/><xf><protection locked="1"/></xf><xf applyProtection="1"><protection locked="0"/></xf></cellXfs></styleSheet>`;
const modeloOSBlob = zipEntries(new Map([
  ['_rels/.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>`],
  ['[Content_Types].xml', `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>`],
  ['xl/workbook.xml', `<workbook xmlns="${NS}" xmlns:r="${REL}"><sheets><sheet name="Omie_Ordens_Servico" sheetId="1" r:id="rId1"/><sheet name="_OMIE_META" sheetId="2" state="veryHidden" r:id="rId2"/></sheets></workbook>`],
  ['xl/_rels/workbook.xml.rels', `<Relationships xmlns="${PKG}"><Relationship Id="rId1" Type="${REL}/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="${REL}/worksheet" Target="worksheets/sheet2.xml"/><Relationship Id="rId3" Type="${REL}/sharedStrings" Target="sharedStrings.xml"/><Relationship Id="rId4" Type="${REL}/styles" Target="styles.xml"/></Relationships>`],
  ['xl/worksheets/sheet1.xml', osSheet1],
  ['xl/worksheets/sheet2.xml', osSheet2],
  ['xl/sharedStrings.xml', ssOsXml],
  ['xl/styles.xml', osStyles],
]));
const modeloOSBytes = new Uint8Array(await modeloOSBlob.arrayBuffer());
const inspOS = await inspecionarModeloOmie(modeloOSBytes, 'ordem_servico');
assert.equal(inspOS.temProtecao, true);
assert.equal(inspOS.temAbasOcultas, true);
assert.equal(inspOS.obrigatoriosFaltandoNoModelo.length, 0);
assert.equal(inspOS.mapaCampos.codigo_integracao?.colLetter, 'B', 'B5 (Código de Integração) NÃO pode ser consumida por A5 vazia');
assert.equal(inspOS.mapaCampos.etapa?.colLetter, 'BF', 'Etapa deve ser reconhecida na coluna real BF');

const outOS = await injetarNoModeloOmie(modeloOSBytes, 'ordem_servico', osRows);
assert.equal(outOS.report.linhasInjetadas, osRows.length);
const outOSFiles = await unzipAll(new Uint8Array(await outOS.blob.arrayBuffer()));
const outOSSheet1 = dec(outOSFiles.get('xl/worksheets/sheet1.xml'));
assert.ok(outOSSheet1.includes('<sheetProtection sheet="1" password="ABCD"'), 'Proteção original de Omie_Ordens_Servico_v1_3_2.xlsx preservada');
assert.ok(dec(outOSFiles.get('xl/worksheets/sheet2.xml')).includes('OMIE_VERSION_2026'), 'Aba oculta de Omie_Ordens_Servico_v1_3_2.xlsx preservada');
assert.ok(outOSSheet1.includes(`<c r="B6" s="2" t="inlineStr"><is><t xml:space="preserve">${osRows[0].codigo_integracao}</t></is></c>`), 'Código de integração deve ser exportado exatamente em B6');
assert.ok(outOSSheet1.includes('<c r="BF6" s="2" t="inlineStr"><is><t xml:space="preserve">10</t></is></c>'), 'Etapa deve ser exportada exatamente em BF6');
assert.ok(outOSSheet1.includes('12345678000199'), 'CNPJ injetado na OS v1.3.2');
assert.ok(outOSSheet1.includes('07.02'), 'Código LC116 injetado na OS v1.3.2');

// 8. Planilha Complementar Simplificada (.xlsx): geração e reimportação em memória
const compBlob = gerarPlanilhaComplementarSimplificada({
  empresa: 'GVG Esquadrias',
  obra: ctxCompleto.obra,
  fornecedores: [{ nome: 'Alumínio Brasil' }],
});
const compBytes = new Uint8Array(await compBlob.arrayBuffer());
const compLido = await lerPlanilhaComplementarSimplificada(compBytes);
assert.equal(compLido.obraDados.omie_parcelas_descricao, 'À Vista');
assert.equal(compLido.obraDados.os_etapa ?? '', '', 'A etapa da planilha é opcional e requer o nome real do OMIE');
assert.equal(compLido.obraDados.os_tributacao_servico, 'Exigível');

// Rejeita planilha complementar com macro VBA
await assert.rejects(
  async () => lerPlanilhaComplementarSimplificada(new Uint8Array(await modeloComMacro.arrayBuffer())),
  /macros/i,
  'Planilha complementar com VBA deve ser rejeitada'
);

console.log('OK: test-omie-xlsx validou 7 layouts OMIE (incluindo Omie_Ordens_Servico_v1_3_2.xlsx com A5 vazia -> B6 e BF6), Planilha Complementar Simplificada, unicidade financeira, proteção/abas ocultas preservadas, anti-macro e planilha de conferência.');

// 9. Formatadores BR, materiais necessários (esquadrias + perfis + acessórios) e pacote separado OMIE
import {
  formatarCpfCnpj,
  formatarCep,
  formatarTelefoneBR,
  formatarMoedaBR,
  parseMoedaBR,
  montarMateriaisNecessariosObra,
  resumirPacotePlanilhasOmie,
} from '../assets/omie-xlsx.mjs';

assert.equal(formatarCpfCnpj('12345678000199'), '12.345.678/0001-99');
assert.equal(formatarCpfCnpj('12345678901'), '123.456.789-01');
assert.equal(formatarCep('50010000'), '50010-000');
assert.equal(formatarTelefoneBR('81999887766'), '(81) 99988-7766');
assert.equal(parseMoedaBR('R$ 1.234,56'), 1234.56);
assert.equal(formatarMoedaBR(1234.56), '1.234,56');

const ctxMateriais = {
  ...ctxCompleto,
  equivalencias: [
    ...ctxCompleto.equivalencias,
    { tipo: 'perfil_produto', chave_ewgest: 'SU-001', valor_omie: 'Marco Suprema Preto', codigo_omie: 'SU-001-PRETO', ncm: '76042920', unidade_omie: 'BARRA' },
  ],
  materiaisObra: [
    { tipo: 'perfil', perfil_id: 'p1', variacao_id: 'v1', quantidade_prevista: 18, unidade_prevista: 'BARRA' },
    { tipo: 'acessorio', acessorio_id: 'a1', variacao_id: 'v2', quantidade_prevista: 40, unidade_prevista: 'UN' },
  ],
  perfis: [{ id: 'p1', codigo: 'SU-001', descricao: 'Marco Suprema', fabricante: 'Hydro', comprimento_comercial_mm: 6000 }],
  acessorios: [{ id: 'a1', codigo: 'ROLD-10', descricao: 'Roldana dupla', fabricante: 'Udinese', unidade_item: 'UN' }],
  variacoes: [
    { id: 'v1', perfil_id: 'p1', tipo: 'perfil', cor: 'PRETO' },
    { id: 'v2', acessorio_id: 'a1', tipo: 'acessorio', acabamento: 'INOX' },
  ],
};
const matList = montarMateriaisNecessariosObra(ctxMateriais);
const matPerf = matList.find(m => m.grupo === 'Perfil de Alumínio' && m.codigo.includes('SU-001'));
const matAces = matList.find(m => m.grupo === 'Acessório' && m.codigo.includes('ROLD-10'));
assert.ok(matList.some(m => m.grupo === 'Esquadria'), 'Materiais devem incluir esquadrias');
assert.ok(matPerf && matPerf.quantidade === 18 && matPerf.ncm === '76042920' && matPerf.ncm_confirmado === true, 'Perfil com NCM cadastrado deve priorizar o NCM efetivo (76042920)');
assert.ok(matAces && matAces.quantidade === 40 && matAces.ncm === '' && matAces.ncm_confirmado === false && matAces.ncm_status === 'Sem NCM confirmado', 'Acessório sem NCM cadastrado não pode receber NCM genérico e deve ser sinalizado');

const diagMat = analisarProntidaoObra(ctxMateriais);
assert.equal(diagMat.resumo.itensSemNcmConfirmado, 1, 'Diagnóstico deve contabilizar exatamente 1 item sem NCM confirmado');
assert.ok(diagMat.pendencias.some(p => p.origem === 'Classificação Fiscal (NCM)' && p.campo.includes('ROLD-10')), 'Diagnóstico deve sinalizar pendência fiscal do item sem NCM');

const prodComMateriais = montarLinhasOmie('produtos', ctxMateriais);
const prodPerf = prodComMateriais.find(p => p.codigo.includes('SU-001'));
const prodAces = prodComMateriais.find(p => p.codigo.includes('ROLD-10'));
assert.ok(prodPerf && prodPerf.ncm === '76042920', 'Produtos OMIE deve usar NCM confirmado do perfil');
assert.ok(prodAces && prodAces.ncm === '' && prodAces.observacoes.includes('NCM pendente de confirmação fiscal'), 'Produto sem NCM deve sair vazio e sinalizado');
assert.ok(!prodComMateriais.some(p => p.observacoes.includes('Qtd. necessária')), 'Cadastro de produtos não deve misturar quantidades contratadas da obra');

const confComMat = gerarPlanilhaConferenciaOmie('produtos', { empresa: 'GVG', obra: 'Essence' }, prodComMateriais, diagMat.pendencias, ctxMateriais.equivalencias, matList);
const confMatFiles = await unzipAll(new Uint8Array(await confComMat.arrayBuffer()));
const confMatXml = new TextDecoder().decode(confMatFiles.get('xl/worksheets/sheet5.xml'));
assert.ok(new TextDecoder().decode(confMatFiles.get('xl/workbook.xml')).includes('Materiais_Necessarios'), 'Conferência deve incluir aba Materiais_Necessarios');
assert.ok(confMatXml.includes('NCM Confirmado') && confMatXml.includes('Status Fiscal NCM') && confMatXml.includes('Sem NCM confirmado'), 'Aba Materiais_Necessarios deve diferenciar NCM confirmado de pendente');

const pacote = resumirPacotePlanilhasOmie(ctxMateriais);
assert.equal(pacote.length, 7, 'Pacote deve listar todos os 7 modelos separados oficiais OMIE');
console.log('OK: formatadores BR, NCMs sem atribuição genérica, separação catálogo vs quantidades da obra, aba Materiais_Necessarios e pacote separado validados.');
