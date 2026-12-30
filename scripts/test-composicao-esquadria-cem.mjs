// EWGEST — Testes unitários e de contrato da Issue #280:
// composição individual por esquadria CEM, variantes internas determinísticas,
// vinculação legada sem ambiguidade, classificação de estoque físico e contratos SQL/UI.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  extrairComposicaoPorEsquadria,
  montarAssinaturaVarianteCanonica,
  vincularLegadoSemAmbiguidade,
  classificarEstoqueComposicao,
} from '../assets/composicao-esquadria-cem-core.mjs';

const root = resolve(fileURLToPath(new URL('..', import.meta.url)));
const read = (rel) => readFileSync(resolve(root, rel), 'utf8');

// 1. Extração individual: duas esquadrias de MESMA tipologia/dimensão com ITEMOBRA distintos e acabamentos/materiais diferentes
const parsedCem = {
  codigo: 'OBRA-280',
  valid: [
    { ITEMOBRA: '1', TIPO: 'EA01', CODESQD: 'GOLD-JCR2F', DESCRICAO: 'JANELA 2 FOLHAS', QTDE: '2', L: '1200', H: '1000', LOCALIZ: 'SALA' },
    { ITEMOBRA: '2', TIPO: 'EA01', CODESQD: 'GOLD-JCR2F', DESCRICAO: 'JANELA 2 FOLHAS', QTDE: '1', L: '1200', H: '1000', LOCALIZ: 'QUARTO' },
    { ITEMOBRA: '3', TIPO: 'EA02', CODESQD: 'SUP-FIXO', DESCRICAO: 'FIXO', QTDE: '1', L: '800', H: '800', LOCALIZ: 'HALL' },
  ],
  perfCatalog: [
    { CODPERF: 'CG1016', REF: 'HYDRO', DESCRICAO: 'MARCO SUPERIOR', LINHA: 'GOLD' },
    { CODPERF: 'CG2020', REF: 'HYDRO', DESCRICAO: 'FOLHA LATERAL', LINHA: 'GOLD' },
  ],
  acesCatalog: [
    { CODACES: 'AC001', REF: 'FERMAX', DESCRICAO: 'FECHO CONCHA', UNID: 'PC' },
    { CODACES: 'AC002', REF: 'FERMAX', DESCRICAO: 'ROLDANA DUPLA', UNID: 'PC' },
  ],
  profMovs: [
    // Esquadria ITEMOBRA=1 (PINTURA RAL 9005, 2 unidades -> 4 cortes de 1200mm => 2 por unidade)
    { ITEMOBRA: '1', CODPERF: 'CG1016', CODTRATEXT: 'PINTURA RAL 9005', QTDE: '2', TAM: '1200' },
    { ITEMOBRA: '1', CODPERF: 'CG1016', CODTRATEXT: 'PINTURA RAL 9005', QTDE: '2', TAM: '1200' },
    { ITEMOBRA: '1', CODPERF: 'CG2020', CODTRATEXT: 'PINTURA RAL 9005', QTDE: '4', TAM: '980' },
    // Esquadria ITEMOBRA=2 (NATURAL, 1 unidade -> perfil CG1016 diferente no acabamento!)
    { ITEMOBRA: '2', CODPERF: 'CG1016', CODTRATEXT: 'NATURAL', QTDE: '2', TAM: '1200' },
  ],
  aceMovs: [
    // Acessório AC001 compartilhado entre ITEMOBRA 1 e 2; AC002 exclusivo de ITEMOBRA 2
    { ITEMOBRA: '1', CODACES: 'AC001', PRENATA: 'PRETO', QTDE: '4', UNID: 'PC' },
    { ITEMOBRA: '2', CODACES: 'AC001', PRENATA: 'PRETO', QTDE: '2', UNID: 'PC' },
    { ITEMOBRA: '2', CODACES: 'AC002', PRENATA: 'NATURAL', QTDE: '4', UNID: 'PC' },
  ],
};

const comps = extrairComposicaoPorEsquadria(parsedCem);
assert.equal(comps.length, 3);

// Esquadria 1 (ITEMOBRA=1): fluxo CEM padrão (sem confirmação de vidros/outros componentes) -> PARCIAL,
// cortes preservados como CORTE (não BARRA), total vs unitário separados
assert.equal(comps[0].cem_itemobra, '1');
assert.equal(comps[0].composicao_status, 'PARCIAL', 'Sem confirmação de vidros/outros componentes deve ser PARCIAL');
assert.equal(comps[0].composicao_integral_confirmada, false);
const cg1016Item1 = comps[0].composicao.find((x) => x.codigo_cem === 'CG1016');
assert.equal(cg1016Item1.unidade, 'CORTE', 'Perfis do cálculo devem usar CORTE, nunca BARRA comercial');
assert.equal(cg1016Item1.acabamento, 'PINTURA');
assert.equal(cg1016Item1.cor, 'PINTURA RAL 9005');
assert.equal(cg1016Item1.comprimento_corte_mm, 1200);
assert.equal(cg1016Item1.quantidade_calculo_total, 4);
assert.equal(cg1016Item1.quantidade_calculo_unitaria, 2);
assert.equal(cg1016Item1.linhas_calculo, 2);
assert.equal(comps[0].composicao.some((x) => x.codigo_cem === 'AC002'), false, 'Não misturar acessório de outro ITEMOBRA');

// Esquadria 2 (ITEMOBRA=2): mesmo código EA01 e mesmas medidas, mas acabamento NATURAL + AC002
assert.equal(comps[1].cem_itemobra, '2');
assert.equal(comps[1].composicao_status, 'PARCIAL');
const cg1016Item2 = comps[1].composicao.find((x) => x.codigo_cem === 'CG1016');
assert.equal(cg1016Item2.acabamento, 'NATURAL');
assert.equal(cg1016Item2.cor, 'NATURAL');
assert.equal(comps[1].composicao.some((x) => x.codigo_cem === 'AC002'), true);

// Com confirmação explícita de cobertura integral do produto (vidros e demais componentes confirmados) -> COMPLETA
const compsIntegrais = extrairComposicaoPorEsquadria(parsedCem, { composicaoIntegralConfirmada: true });
assert.equal(compsIntegrais[0].composicao_status, 'COMPLETA');
assert.equal(compsIntegrais[0].composicao_integral_confirmada, true);
assert.equal(compsIntegrais[1].composicao_status, 'COMPLETA');

// Esquadria 3 (ITEMOBRA=3): sem linhas de cálculo -> NAO_IMPORTADA (sem inventar vidro ou dados ausentes)
assert.equal(comps[2].cem_itemobra, '3');
assert.equal(comps[2].composicao_status, 'NAO_IMPORTADA');
assert.deepEqual(comps[2].composicao, []);

// Desmarcar acessórios na importação mantém composição como PARCIAL mesmo com flag integral
const compsSemAces = extrairComposicaoPorEsquadria(parsedCem, { incluirPerfis: true, incluirAcessorios: false, composicaoIntegralConfirmada: true });
assert.equal(compsSemAces[0].composicao_status, 'PARCIAL');
assert.equal(compsSemAces[0].composicao_integral_confirmada, false);
assert.equal(compsSemAces[0].composicao.every((x) => x.tipo === 'perfil'), true);

// 2. Identidade interna determinística de variante
const baseEsqA = {
  referencia_tipologia: 'GOLD-JCR2F', tipologia_id: 'tip-1',
  largura_mm: 1200, altura_mm: 1000, quantidade_modulos: 2,
  composicao_status: 'COMPLETA', composicao_integral_confirmada: true,
};
const itensA1 = [
  { tipo: 'perfil', perfil_id: 'p-1', variacao_id: 'v-pint', acabamento: 'PINTURA', cor: 'PINTURA RAL 9005', codigo_cor: 'PINTURA RAL 9005', unidade: 'CORTE', comprimento_corte_mm: 1200, quantidade_calculo_unitaria: 2, status_vinculo: 'VINCULADO' },
  { tipo: 'acessorio', acessorio_id: 'a-1', variacao_id: 'v-ac1', acabamento: 'NÃO INFORMADO', cor: 'PRETO', codigo_cor: '', unidade: 'PC', comprimento_corte_mm: null, quantidade_calculo_unitaria: 2, status_vinculo: 'VINCULADO' },
];
const itensA1OrdemInvertida = [itensA1[1], itensA1[0]];
const itensA2OutroAcabamento = [
  { ...itensA1[0], variacao_id: 'v-nat', acabamento: 'NATURAL', cor: 'NATURAL', codigo_cor: '' },
  itensA1[1],
];

const objSig1 = montarAssinaturaVarianteCanonica(baseEsqA, itensA1);
const sig1 = JSON.stringify(objSig1);
const sig1Inv = JSON.stringify(montarAssinaturaVarianteCanonica(baseEsqA, itensA1OrdemInvertida));
const sig2 = JSON.stringify(montarAssinaturaVarianteCanonica(baseEsqA, itensA2OutroAcabamento));
assert.equal(objSig1.escopo_composicao, 'INTEGRAL');
assert.equal(sig1, sig1Inv, 'Assinatura interna deve ser determinística independentemente da ordem dos itens');
assert.notEqual(sig1, sig2, 'Acabamentos/variações distintos nunca podem gerar a mesma variante interna');

// Composição parcial, sem confirmação integral (faltando vidros/outros componentes) ou com item sem vínculo NUNCA gera variante integral
assert.equal(montarAssinaturaVarianteCanonica({ ...baseEsqA, composicao_status: 'PARCIAL' }, itensA1), null);
assert.equal(montarAssinaturaVarianteCanonica({ ...baseEsqA, composicao_integral_confirmada: false }, itensA1), null);
assert.equal(montarAssinaturaVarianteCanonica(baseEsqA, [{ ...itensA1[0], status_vinculo: 'SEM_VINCULO', variacao_id: null }]), null);

// 3. Recuperação segura de obra legada pelo ZIP original
assert.throws(
  () => vincularLegadoSemAmbiguidade('OUTRA-OBRA', [], parsedCem),
  /diferente da obra atual/,
  'Deve bloquear ZIP de obra diferente'
);

const legacyDb = [
  // Inequívoca (localização SALA distingue da outra EA01)
  { id: 'esq-1', codigo: 'EA01', largura_mm: 1200, altura_mm: 1000, quantidade: 2, localizacao: 'SALA', composicao_status: 'NAO_IMPORTADA' },
  // Já completa -> deve ser preservada sem sobrescrever
  { id: 'esq-2', codigo: 'EA01', largura_mm: 1200, altura_mm: 1000, quantidade: 1, localizacao: 'QUARTO', composicao_status: 'COMPLETA', cem_itemobra: '2' },
];
const resLegado = vincularLegadoSemAmbiguidade('OBRA-280', legacyDb, parsedCem);
assert.equal(resLegado.vinculados.length, 1);
assert.equal(resLegado.vinculados[0].esquadria_id, 'esq-1');
assert.equal(resLegado.vinculados[0].cem_itemobra, '1');
assert.equal(resLegado.vinculados[0].composicao_status, 'PARCIAL');
assert.equal(resLegado.vinculados[0].composicao_integral_confirmada, false);
assert.equal(resLegado.jaCompletos.length, 1);
assert.equal(resLegado.ambiguos.length, 0);

// Ambiguidade real: duas esquadrias idênticas sem ITEMOBRA no banco e no ZIP -> NÃO vincular arbitrariamente!
const zipAmbiguo = {
  ...parsedCem,
  valid: [
    { ITEMOBRA: '10', TIPO: 'EA99', CODESQD: 'T1', QTDE: '1', L: '1000', H: '1000', LOCALIZ: '' },
    { ITEMOBRA: '11', TIPO: 'EA99', CODESQD: 'T1', QTDE: '1', L: '1000', H: '1000', LOCALIZ: '' },
  ],
};
const dbAmbiguo = [
  { id: 'db-a', codigo: 'EA99', largura_mm: 1000, altura_mm: 1000, quantidade: 1, localizacao: '', composicao_status: 'NAO_IMPORTADA' },
  { id: 'db-b', codigo: 'EA99', largura_mm: 1000, altura_mm: 1000, quantidade: 1, localizacao: '', composicao_status: 'NAO_IMPORTADA' },
];
const resAmb = vincularLegadoSemAmbiguidade('OBRA-280', dbAmbiguo, zipAmbiguo);
assert.equal(resAmb.vinculados.length, 0, 'Nunca vincular esquadrias ambíguas sem ITEMOBRA');
assert.equal(resAmb.ambiguos.length, 2);

// 4. Classificação de estoque físico na liberação (obra + variação + galpão)
const compItensStock = [
  { tipo: 'perfil', variacao_id: 'var-zero', status_vinculo: 'VINCULADO', codigo: 'P-ZERO', descricao: 'Perfil Zerado', acabamento: 'PINTURA', cor: 'BRANCO', unidade: 'CORTE', quantidade_calculo_total: 4 },
  { tipo: 'perfil', variacao_id: 'var-outro', status_vinculo: 'VINCULADO', codigo: 'P-OUTRO', descricao: 'Perfil Outro Galpão', acabamento: 'NATURAL', cor: 'NATURAL', unidade: 'CORTE', quantidade_calculo_total: 2 },
  { tipo: 'acessorio', variacao_id: 'var-pos', status_vinculo: 'VINCULADO', codigo: 'A-POS', descricao: 'Fecho', acabamento: 'NÃO INFORMADO', cor: 'PRETO', unidade: 'PC', quantidade_calculo_total: 2 },
  { tipo: 'acessorio', variacao_id: 'var-qtd-zero', status_vinculo: 'VINCULADO', codigo: 'A-QTD0', descricao: 'Item Qtd Zero', acabamento: 'NÃO INFORMADO', cor: 'PRETO', unidade: 'PC', quantidade_calculo_total: 0 },
  { tipo: 'perfil', variacao_id: 'var-qtd-null', status_vinculo: 'VINCULADO', codigo: 'P-QTDNULL', descricao: 'Item Qtd Desconhecida', acabamento: 'NATURAL', cor: 'NATURAL', unidade: 'CORTE', quantidade_calculo_total: null },
  { tipo: 'acessorio', variacao_id: null, status_vinculo: 'SEM_VINCULO', codigo_cem: 'A-SEM', descricao_cem: 'Sem cadastro', acabamento: 'NÃO INFORMADO', cor: 'PRETO', unidade: 'PC', quantidade_calculo_total: 1 },
];
const movimentosObra = [
  // var-zero: +2 e -2 = 0 físico!
  { variacao_id: 'var-zero', local_estoque: 'AFOGADOS', unidade: 'BARRA', quantidade_delta: 2 },
  { variacao_id: 'var-zero', local_estoque: 'AFOGADOS', unidade: 'BARRA', quantidade_delta: -2 },
  // var-outro: 0 em AFOGADOS, mas +5 em IMBIRIBEIRA (mesma obra)
  { variacao_id: 'var-outro', local_estoque: 'IMBIRIBEIRA', unidade: 'BARRA', quantidade_delta: 5 },
  // var-pos: +3 em AFOGADOS
  { variacao_id: 'var-pos', local_estoque: 'AFOGADOS', unidade: 'PC', quantidade_delta: 3 },
];

// Antes de escolher galpão: escopo GERAL_OBRA
const resGeral = classificarEstoqueComposicao({
  composicao_status: 'PARCIAL',
  itens: compItensStock,
  movimentosFisicos: movimentosObra,
  localSelecionado: null,
});
assert.equal(resGeral.escopo_tipo, 'GERAL_OBRA');
assert.equal(resGeral.itens.find((i) => i.codigo === 'P-ZERO').status_estoque, 'ZERADO');
assert.equal(resGeral.itens.find((i) => i.codigo === 'P-OUTRO').status_estoque, 'SALDO_POSITIVO');
assert.equal(resGeral.itens.find((i) => i.codigo === 'P-OUTRO').suficiencia_confirmada, false);
assert.equal(resGeral.itens.find((i) => i.codigo === 'A-QTD0').status_estoque, 'SEM_NECESSIDADE_CONFIRMADA', 'Quantidade necessária zero nunca pode ser apontada como falta confirmada');
assert.equal(resGeral.itens.find((i) => i.codigo === 'P-QTDNULL').status_estoque, 'SEM_NECESSIDADE_CONFIRMADA', 'Quantidade necessária desconhecida nunca pode ser apontada como falta confirmada');
assert.equal(resGeral.itens.find((i) => i.codigo === 'P-QTDNULL').qtd_calculo_total, null);
assert.equal(resGeral.itens.find((i) => i.codigo === 'A-SEM').status_estoque, 'SEM_VINCULO');

// Após escolher AFOGADOS: P-OUTRO vira SOMENTE_OUTRO_GALPAO (indicando IMBIRIBEIRA) e QTD0/NULL continuam SEM_NECESSIDADE_CONFIRMADA
const resAfogados = classificarEstoqueComposicao({
  composicao_status: 'PARCIAL',
  itens: compItensStock,
  movimentosFisicos: movimentosObra,
  localSelecionado: 'AFOGADOS',
});
assert.equal(resAfogados.escopo_tipo, 'GALPAO_OBRA');
assert.equal(resAfogados.escopo_galpao, 'AFOGADOS');
assert.equal(resAfogados.itens.find((i) => i.codigo === 'P-ZERO').status_estoque, 'ZERADO');
assert.equal(resAfogados.itens.find((i) => i.codigo === 'A-QTD0').status_estoque, 'SEM_NECESSIDADE_CONFIRMADA');
assert.equal(resAfogados.itens.find((i) => i.codigo === 'P-QTDNULL').status_estoque, 'SEM_NECESSIDADE_CONFIRMADA');
const outro = resAfogados.itens.find((i) => i.codigo === 'P-OUTRO');
assert.equal(outro.status_estoque, 'SOMENTE_OUTRO_GALPAO');
assert.equal(outro.outros_galpoes_com_saldo[0].local_estoque, 'IMBIRIBEIRA');
assert.equal(outro.outros_galpoes_com_saldo[0].saldo, 5);
const pos = resAfogados.itens.find((i) => i.codigo === 'A-POS');
assert.equal(pos.status_estoque, 'SALDO_POSITIVO');
assert.equal(pos.suficiencia_confirmada, false, 'Saldo positivo não afirma suficiência');

// 5. Contratos estáticos (migração SQL, rollback, JS, app.html)
const migrationSql = read('database/proposals/20261230_composicao_esquadria_cem_v463017.sql');
const rollbackSql = read('database/proposals/20261230_composicao_esquadria_cem_v463017_rollback.sql');
const clientJs = read('assets/composicao-esquadria-cem.js');
const appHtml = read('app.html');

assert.doesNotThrow(() => new Function(clientJs), 'assets/composicao-esquadria-cem.js deve ser sintaticamente válido');
for (const sym of [
  'CREATE UNIQUE INDEX IF NOT EXISTS idx_esquadrias_empresa_obra_itemobra',
  'ew_esquadrias_variantes',
  'ew_esquadrias_composicao_itens',
  'ew_gravar_composicao_esquadrias_cem',
  'ew_recuperar_composicao_obra_cem',
  'ew_consultar_composicao_esquadria',
  'ew_consultar_estoque_composicao_esquadria',
  'SEM_NECESSIDADE_CONFIRMADA',
  'composicao_integral_confirmada',
  'já possui composição histórica completa e não pode ser sobrescrita',
  'já está vinculado a outra esquadria desta obra',
  'ENABLE ROW LEVEL SECURITY',
  "ew_pode(p_empresa_id, 'obras.importar')",
  "ew_pode(p_empresa_id, 'obras.consultar')",
  "ew_pode(p_empresa_id, 'liberacoes.criar')",
]) {
  assert.ok(migrationSql.includes(sym), `Migração SQL deve conter: ${sym}`);
}
assert.ok(rollbackSql.includes('DROP TABLE IF EXISTS public.ew_esquadrias_composicao_itens'));
assert.ok(rollbackSql.includes('DROP TABLE IF EXISTS public.ew_esquadrias_variantes'));
assert.ok(rollbackSql.includes('CREATE OR REPLACE FUNCTION public.ew_importar_obra_cem'));
assert.ok(appHtml.includes('/assets/composicao-esquadria-cem.css?v='));
assert.ok(appHtml.includes('/assets/composicao-esquadria-cem.js?v='));
assert.ok(appHtml.includes('id="releaseStockWarning"'));
assert.ok(appHtml.includes('id="detailRecoverComp"'));
assert.ok(appHtml.includes('Composição de materiais'));

console.log('OK: test-composicao-esquadria-cem validou extração parcial vs completa, variantes integrais, legado sem ambiguidade, estoque sem falso zero e contratos SQL/UI.');
