import assert from 'node:assert/strict';
import {
  COMPLEMENTAR_CAMPOS,
  documentoValido,
  formatarCpfCnpj,
  gerarPlanilhaApoioObraCompras,
  montarMateriaisNecessariosObra,
  montarTetosOrcamentariosObra,
  unzipAll,
} from '../assets/omie-xlsx.mjs';
import { prepararLoteProdutosObraOmie } from '../assets/omie-api-core.mjs';

const dec = new TextDecoder('utf-8');

// 1. Validação cadastral com CNPJ de teste informado (GVG) sem emitir documento fiscal
assert.equal(documentoValido('48.284.233/0001-90'), true, 'CNPJ GVG de teste deve ser válido');
assert.equal(formatarCpfCnpj('48284233000190'), '48.284.233/0001-90', 'Formatação BR de CNPJ deve estar correta');

// 2. Contexto sintético com níveis orçamentários (faturável vs tetos de gastos) e vidros/outros insumos
const ctxComNiveis = {
  obra: {
    id: 'obra-sintetica-gvg-01',
    codigo: 'OBRA-TESTE-TETOS',
    nome: 'Obra Sintética Tetos e Vidros',
    cliente: 'Cliente Sintético Teste',
  },
  obraDados: {
    cliente_cnpj_cpf: '48.284.233/0001-90',
    cliente_razao_social: 'GVG ESQUADRIAS TESTE LTDA',
  },
  esquadrias: [
    { id: 'esq-1', codigo: 'EA1', nome: 'Porta de Correr 2 Folhas', quantidade: 10 },
  ],
  precificacaoItens: [
    { codigo_esquadria: 'EA1', fabricacao_centavos: 3000000, instalacao_centavos: 800000, total_centavos: 3800000 },
  ],
  materiaisObra: [
    { id: 'p-1', tipo: 'perfil', codigo: 'SU-001', descricao: 'Marco Suprema', acabamento: 'PRETO', quantidade_prevista: 40, unidade: 'BR' },
    { id: 'a-1', tipo: 'acessorio', codigo: 'ROD-01', descricao: 'Roldana Dupla', unidade: 'UN', quantidade_prevista: 20, ncm: '83022000' },
    { id: 'a-2', tipo: 'acessorio', codigo: 'FEC-01', descricao: 'Fecho Concha', unidade: 'UN', quantidade_prevista: 10 },
  ],
  insumos: [
    { id: 'ins-v1', codigo: 'VID-TEMP-08', nome: 'Vidro Temperado 8mm Incolor', categoria: 'vidro', unidade: 'M2', quantidade_prevista: 42.5, estoque_atual: 10, custo_unitario: 220 },
    { id: 'ins-o1', codigo: 'SIL-NEU-01', nome: 'Silicone Neutro Estrutural', categoria: 'selante', unidade: 'UN', quantidade_prevista: 30, estoque_atual: 5, custo_unitario: 28 },
  ],
  insumosMovimentos: [
    { insumo_id: 'ins-v1', tipo: 'entrada', quantidade: 10 },
    { insumo_id: 'ins-o1', tipo: 'entrada', quantidade: 5 },
  ],
  niveisOrcamento: [
    { nivel_nome: 'Fabricação de Esquadrias', categoria_base: 'fabricacao', faturar: true, valor: 30000, empresa_faturamento_nome: 'GVG Indústria' },
    { nivel_nome: 'Instalação Técnica', categoria_base: 'instalacao', faturar: true, valor: 8000, empresa_faturamento_nome: 'GVG Serviços' },
    { nivel_nome: 'Perfis de Alumínio', categoria_base: 'aluminio', faturar: false, valor: 14500 },
    { nivel_nome: 'Acessórios e Ferragens', categoria_base: 'acessorios', faturar: false, valor: 3200 },
    { nivel_nome: 'Vidros Temperados e Laminados', categoria_base: 'vidros', faturar: false, valor: 9350 },
    { nivel_nome: 'Outros Insumos / Selantes', categoria_base: 'outros', faturar: false, valor: 1500 },
  ],
  despesas: [
    { categoria: 'aluminio', valor: 5000, status: 'aprovada' },
    { categoria: 'vidros', valor: 2200, status: 'aprovada' },
    { categoria: 'vidros', valor: 999, status: 'cancelada' },
  ],
};

const tetosNiveis = montarTetosOrcamentariosObra(ctxComNiveis);
assert.equal(tetosNiveis.origem, 'ew_obra_orcamento_niveis');
assert.equal(tetosNiveis.totalFaturavel, 38000, 'Total faturável deve ser R$ 38.000,00');
assert.equal(tetosNiveis.totalTetosGasto, 28550, 'Total tetos de gastos (não faturáveis) deve ser R$ 28.550,00');
assert.equal(tetosNiveis.totalGeral, 66550);
const faturaveis = tetosNiveis.itens.filter(t => t.faturar);
const tetosGastos = tetosNiveis.itens.filter(t => !t.faturar);
assert.equal(faturaveis.length, 2);
assert.equal(tetosGastos.length, 4);

const tetoVidros = tetosGastos.find(t => t.categoria_base === 'vidros');
assert.ok(tetoVidros, 'Deve conter teto de gastos para Vidros');
assert.equal(tetoVidros.faturar, false, 'Vidros não podem ser marcados como faturáveis');
assert.equal(tetoVidros.natureza, 'Teto Orçamentário de Gasto (Não Faturável)');
assert.equal(tetoVidros.valor_previsto, 9350);
assert.equal(tetoVidros.valor_realizado, 2200, 'Despesa cancelada não deve somar no realizado');
assert.equal(tetoVidros.saldo_disponivel, 7150);

// 3. Fallback via ew_obra_orcamento quando niveisOrcamento está vazio
const tetosFallback = montarTetosOrcamentariosObra({
  ...ctxComNiveis,
  niveisOrcamento: [],
  orcamento: {
    fabricacao: 30000,
    instalacao: 8000,
    aluminio: 14500,
    acessorios: 3200,
    vidros: 9350,
    outros: 1500,
  },
});
assert.equal(tetosFallback.origem, 'ew_obra_orcamento');
assert.equal(tetosFallback.totalFaturavel, 38000);
assert.equal(tetosFallback.totalTetosGasto, 28550);
assert.equal(tetosFallback.itens.filter(t => !t.faturar).length, 4);

// 4. Planilha de apoio 10_EWGEST_Necessidades_Materiais_e_Compras deve preservar abas 1..7 e incluir 8 e 9
const apoio = await gerarPlanilhaApoioObraCompras(ctxComNiveis);
const zipMap = await unzipAll(new Uint8Array(await (apoio.blob || apoio).arrayBuffer()));
const workbookXml = dec.decode(zipMap.get('xl/workbook.xml'));
assert.ok(workbookXml.includes('Resumo_Obra_Projeto'), 'Aba 1 deve existir');
assert.ok(workbookXml.includes('Tetos_Orcamentarios_Obra'), 'Aba 8 Tetos_Orcamentarios_Obra deve existir');
assert.ok(workbookXml.includes('Vidros_e_Outros_Insumos'), 'Aba 9 Vidros_e_Outros_Insumos deve existir');

const sheet1Xml = dec.decode(zipMap.get('xl/worksheets/sheet1.xml'));
assert.ok(sheet1Xml.includes('Total Tetos Orçamentários de Gastos'), 'Resumo deve trazer total de tetos');
assert.ok(sheet1Xml.includes('não possui planilha oficial nem endpoint de API para importar tetos orçamentários'), 'Resumo deve documentar limitação oficial do OMIE');

const sheet8Xml = dec.decode(zipMap.get('xl/worksheets/sheet8.xml'));
assert.ok(sheet8Xml.includes('Vidros Temperados e Laminados'), 'Aba 8 deve listar Vidros');
assert.ok(sheet8Xml.includes('Teto Orçamentário de Gasto (Não Faturável)'), 'Aba 8 deve explicitar natureza não faturável');
assert.ok(sheet8Xml.includes('NÃO é receita faturável nem Conta a Pagar'), 'Aba 8 deve conter aviso anti-duplicidade');

const sheet9Xml = dec.decode(zipMap.get('xl/worksheets/sheet9.xml'));
assert.ok(sheet9Xml.includes('VID-TEMP-08'), 'Aba 9 deve listar código do vidro');
assert.ok(sheet9Xml.includes('Vidro Temperado 8mm Incolor'), 'Aba 9 deve listar descrição do vidro');
assert.ok(sheet9Xml.includes('SIL-NEU-01'), 'Aba 9 deve listar outros insumos');

// 5. NCM opcional de sessão — nunca inventa NCM quando vazio ou inválido, prioriza cadastrado
assert.ok(COMPLEMENTAR_CAMPOS.some(([k]) => k === 'ncm_esquadrias_sessao'), 'Planilha complementar deve incluir ncm_esquadrias_sessao');
assert.ok(COMPLEMENTAR_CAMPOS.some(([k]) => k === 'ncm_perfis_sessao'), 'Planilha complementar deve incluir ncm_perfis_sessao');
assert.ok(COMPLEMENTAR_CAMPOS.some(([k]) => k === 'ncm_acessorios_sessao'), 'Planilha complementar deve incluir ncm_acessorios_sessao');

// 5a. Sem NCM de sessão: apenas o acessório com NCM cadastrado fica pronto; demais ficam bloqueados
const matSemSessao = montarMateriaisNecessariosObra(ctxComNiveis);
const esqSem = matSemSessao.find(m => m.grupo === 'Esquadria');
const perfSem = matSemSessao.find(m => m.grupo === 'Perfil de Alumínio');
const acesComCad = matSemSessao.find(m => m.codigo_visivel === 'ROD-01');
const acesSemCad = matSemSessao.find(m => m.codigo_visivel === 'FEC-01');
assert.equal(esqSem.ncm, '');
assert.equal(esqSem.ncm_status, 'Sem NCM confirmado');
assert.equal(perfSem.ncm, '');
assert.equal(perfSem.ncm_status, 'Sem NCM confirmado');
assert.equal(acesComCad.ncm, '83022000');
assert.equal(acesComCad.ncm_status, 'Confirmado');
assert.equal(acesSemCad.ncm, '');
assert.equal(acesSemCad.ncm_status, 'Sem NCM confirmado');

const loteSemSessao = prepararLoteProdutosObraOmie(ctxComNiveis);
assert.equal(loteSemSessao.prontos.length, 1, 'Somente 1 item com NCM cadastrado deve estar pronto');
assert.equal(loteSemSessao.pendentesNcm.length, 3, '3 itens sem NCM devem permanecer bloqueados');

// 5b. Com NCM inválido na sessão (< 8 dígitos): deve ignorar com segurança
const matInvalido = montarMateriaisNecessariosObra({
  ...ctxComNiveis,
  obraDados: { ...ctxComNiveis.obraDados, ncm_esquadrias_sessao: '7610', ncm_perfis_sessao: 'abc' },
});
assert.equal(matInvalido.find(m => m.grupo === 'Esquadria').ncm, '');
assert.equal(matInvalido.find(m => m.grupo === 'Perfil de Alumínio').ncm, '');

// 5c. Com NCM válido de 8 dígitos na sessão: libera envio e preserva NCM cadastrado existente
const ctxComNcmSessao = {
  ...ctxComNiveis,
  obraDados: {
    ...ctxComNiveis.obraDados,
    ncm_esquadrias_sessao: '7610.10.00',
    ncm_perfis_sessao: '76042100',
    ncm_acessorios_sessao: '83024100',
  },
};
const matComSessao = montarMateriaisNecessariosObra(ctxComNcmSessao);
assert.equal(matComSessao.find(m => m.grupo === 'Esquadria').ncm, '76101000');
assert.equal(matComSessao.find(m => m.grupo === 'Esquadria').ncm_status, 'Confirmado na sessão');
assert.equal(matComSessao.find(m => m.grupo === 'Perfil de Alumínio').ncm, '76042100');
assert.equal(matComSessao.find(m => m.grupo === 'Perfil de Alumínio').ncm_status, 'Confirmado na sessão');
assert.equal(matComSessao.find(m => m.codigo_visivel === 'ROD-01').ncm, '83022000', 'Deve priorizar NCM cadastrado sobre NCM de sessão');
assert.equal(matComSessao.find(m => m.codigo_visivel === 'ROD-01').ncm_status, 'Confirmado');
assert.equal(matComSessao.find(m => m.codigo_visivel === 'FEC-01').ncm, '83024100');
assert.equal(matComSessao.find(m => m.codigo_visivel === 'FEC-01').ncm_status, 'Confirmado na sessão');

const loteComSessao = prepararLoteProdutosObraOmie(ctxComNcmSessao);
assert.equal(loteComSessao.prontos.length, 4, 'Todos os 4 produtos devem estar prontos com NCM confirmado');
assert.equal(loteComSessao.pendentesNcm.length, 0);

console.log('PASS: test-omie-tetos-ncm (tetos orçamentários, vidros/insumos, NCM de sessão e CNPJ GVG de teste)');


// Sugestões automáticas em homologação não passam a ser revisadas e não contaminam a produção.
{
  const core = await import('../assets/omie-xlsx.mjs');
  const {resumirConferenciaObraOmie} = await import('../assets/omie-api-core.mjs');
  const ctx = {
    obra:{codigo:'TESTE-TREINAMENTO'}, homologacaoFiscal:true,
    esquadrias:Array.from({length:6},(_,i)=>({codigo:'EA'+i,descricao:'Esquadria',quantidade:5})),
    materiaisObra:[
      ...Array.from({length:49},(_,i)=>({tipo:'perfil',codigo:'P-'+i,descricao:'Perfil',quantidade_prevista:10})),
      ...Array.from({length:83},(_,i)=>({tipo:'acessorio',codigo:'A-'+i,descricao:'Acessório',quantidade_prevista:10})),
    ],
    equivalencias:[],
  };
  let itens=core.montarMateriaisNecessariosObra(ctx);
  assert.equal(itens.length,138);
  assert.equal(itens.filter(m=>m.ncm_sugerido && !m.ncm_confirmado).length,138);
  assert.equal(prepararLoteProdutosObraOmie(ctx).prontos.length,138);
  const conf=resumirConferenciaObraOmie(ctx);
  assert.equal(conf.itensNcmPreenchido,138);
  assert.equal(conf.itensNcmNaoRevisado,138);
  assert.equal(conf.itensNcmAusente,0);
  const reg=(id,ncm,extra={})=>({tipo:'tipologia_produto',chave_ewgest:core.prefixoFiscal+id,ncm,observacao:JSON.stringify({ativo:true,...extra})});
  ctx.equivalencias.push(reg('F:grupo_perfis','76042920',{cfop:'2101'}));
  const perfil=itens.find(m=>m.grupo==='Perfil de Alumínio');
  ctx.equivalencias.push(reg('P:'+perfil.codigo_omie,'76042100',{cfop:'1101'}));
  itens=core.montarMateriaisNecessariosObra(ctx);
  assert.equal(itens.find(m=>m.codigo_omie===perfil.codigo_omie).ncm,'76042100');
  assert.equal(itens.find(m=>m.codigo_omie===perfil.codigo_omie).cfop_entrada,'1101');
  assert.equal(itens.filter(m=>m.grupo==='Perfil de Alumínio' && m.ncm_confirmado).length,49);
  assert.equal(itens.filter(m=>m.cfop_entrada==='2101').length,48);
  assert.ok(itens.every(m=>!m.compraFiscal),'Não inferir vínculo com fornecedor');
  const real={...ctx,homologacaoFiscal:false};
  assert.equal(prepararLoteProdutosObraOmie(real).prontos.length,49);
  assert.equal(core.montarLinhasOmie('produtos',ctx).filter(r=>r.ncm).length,138);
  console.log('OK: 138 NCMs sugeridos automaticamente em teste; regras revisadas prevalecem; CFOP reutilizado; sem fallback genérico em produção.');
}

// Anexo Produtos 1.9.9, confirmação da família e precedência por produto
{
  const {readFileSync}=await import('node:fs');
  const core=await import('../assets/omie-xlsx.mjs');
  const ctx={obra:{codigo:'GVG'},esquadrias:[{codigo:'J1',descricao:'Janela de alumínio',quantidade:1},{codigo:'G1',descricao:'Guarda-corpo',quantidade:1}],fornecedores:[{id:'1',nome:'Fornecedor & Cia'}],equivalencias:[]};
  const itens=()=>core.montarLinhasOmie('produtos',ctx);
  const cod=itens()[0].codigo;
  assert.equal(itens()[0].ncm,'76101000');
  const matAntes=core.montarMateriaisNecessariosObra(ctx);
  assert.equal(matAntes[0].ncm_confirmado,false);
  assert.equal(matAntes[0].ncm_sugerido,true);
  assert.equal(prepararLoteProdutosObraOmie(ctx).prontos[0].payload.ncm_confirmado,false);
  assert.match(matAntes[0].ncm_status,/Revisar NCM 76101000.*pendente de validação fiscal/i);
  const regra=(chave,ncm,extra={})=>({tipo:'tipologia_produto',chave_ewgest:core.prefixoFiscal+chave,ncm,observacao:JSON.stringify({ativo:true,...extra})});
  ctx.equivalencias.push(regra('F:portas','76101000'));
  assert.deepEqual(itens().map(x=>x.ncm),['76101000','']);
  ctx.equivalencias.push(regra('P:'+cod,'76109000',{forn:'1',ref:'001',cfop:'2101'}));
  const lote=prepararLoteProdutosObraOmie(ctx);
  assert.equal(lote.prontos.length,1);
  assert.equal(lote.prontos[0].payload.param.ncm,'76109000');
  const bytes=readFileSync(new URL('../assets/omie-templates/Omie_Produtos_v1_9_9.xlsx',import.meta.url));
  const {blob}=await core.injetarNoModeloOmie(bytes,'produtos',itens());
  const files=await core.unzipAll(new Uint8Array(await blob.arrayBuffer()));
  const xml=n=>new TextDecoder().decode(files.get('xl/worksheets/sheet'+n+'.xml'));
  assert.match(xml(1),/r="E6"[^>]*><is><t[^>]*>76109000</);
  for(const [col,v] of Object.entries({B:cod,C:'001',D:'Fornecedor &amp; Cia',F:'2101'}))
    assert.ok(xml(6).match(new RegExp('r="'+col+'6"[^>]*><is><t[^>]*>([^<]+)'))?.[1]===v,col);
  assert.ok(xml(13).includes('B6:AT10005') || xml(13).includes('r="B4"'));
  ctx.fornecedores=[];
  assert.equal(itens()[0].compraFiscal,undefined);
  console.log('OK Produtos 1.9.9, CFOP por fornecedor e NCM Excel/API');
}
