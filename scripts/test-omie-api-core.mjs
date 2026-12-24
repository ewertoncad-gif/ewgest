// EWGEST — Testes unitários do núcleo API OMIE (assets/omie-api-core.mjs)
// e verificação estática de segurança da Edge Function supabase/functions/ewgest-omie/index.ts.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {
  buildOmieEnvelope,
  buildPayloadClienteOmie,
  buildPayloadOrdemServicoOmie,
  buildPayloadPesquisarPedCompra,
  buildPayloadProjetoOmie,
  executarSimulacaoOmie,
  exigirMetodoPermitido,
  mascararChave,
  normalizarPedidoCompraOmie,
  reconciliarClientesFornecedores,
  traduzirErroOmie,
} from '../assets/omie-api-core.mjs';

// 1. Trava permanente contra métodos fiscais/financeiros proibidos
for (const bloqueado of ['FaturarOS', 'FaturarPedidoVenda', 'IncluirContaReceber', 'IncluirContaPagar', 'LancarPagamento', 'ExcluirCliente']) {
  assert.throws(() => exigirMetodoPermitido(bloqueado), /bloqueada por política de segurança/i, `Deve bloquear ${bloqueado}`);
}
assert.equal(exigirMetodoPermitido('ListarEmpresas'), 'ListarEmpresas');
assert.equal(exigirMetodoPermitido('UpsertClienteCpfCnpj'), 'UpsertClienteCpfCnpj');

// 2. Envelope de autenticação (App Key + App Secret e Bearer Token)
const envClassic = buildOmieEnvelope('ListarEmpresas', { pagina: 1 }, { auth_tipo: 'app_key_secret', app_key: 'K1', app_secret: 'S1' });
assert.equal(envClassic.body.call, 'ListarEmpresas');
assert.equal(envClassic.body.app_key, 'K1');
assert.equal(envClassic.body.app_secret, 'S1');
const envBearer = buildOmieEnvelope('ListarClientes', { pagina: 1 }, { auth_tipo: 'bearer_token', bearer_token: 'TOK123' });
assert.equal(envBearer.headers.Authorization, 'Bearer TOK123');
assert.equal(envBearer.body.app_key, undefined);
assert.equal(mascararChave('1234567890'), '1234••••890');

// 3. Payload oficial de Cliente (incluindo regra OMIE anti-prefixo "Cliente ")
const obra = { id: 'obra-uuid-001', codigo: 'OB-2026', nome: 'Residencial Essence', cliente: 'Cliente Alpha Ltda', prazo_previsto: '2026-12-30' };
const obraDados = {
  cliente_cnpj_cpf: '12.345.678/0001-99',
  cliente_razao_social: 'Cliente Construtora Alpha Ltda',
  cliente_nome_fantasia: 'Alpha',
  cliente_cidade: 'Recife',
  cliente_uf: 'PE',
  cliente_cep: '50010-000',
  cliente_telefone: '(81) 99999-1234',
  omie_projeto_nome: 'OB-2026 - Essence',
};
const reqCli = buildPayloadClienteOmie(obra, obraDados);
assert.equal(reqCli.call, 'UpsertClienteCpfCnpj');
assert.equal(reqCli.param.cnpj_cpf, '12345678000199');
assert.equal(reqCli.param.razao_social, 'Construtora Alpha Ltda', 'Regra OMIE: remover prefixo literal "Cliente"');
assert.equal(reqCli.param.cidade, 'Recife (PE)');
assert.equal(reqCli.param.telefone1_ddd, '81');
assert.equal(reqCli.param.telefone1_numero, '999991234');

// 4. Payload oficial de Projeto (Incluir vs Alterar idempotente)
const reqProjNovo = buildPayloadProjetoOmie(obra, obraDados, null);
assert.equal(reqProjNovo.call, 'IncluirProjeto');
assert.equal(reqProjNovo.param.codInt, 'EWGEST-OBRA-obra-uuid-001');
const reqProjAlt = buildPayloadProjetoOmie(obra, obraDados, { codigo_integracao: 'EWGEST-OBRA-obra-uuid-001', omie_id: 8801001 });
assert.equal(reqProjAlt.call, 'AlterarProjeto');
assert.equal(reqProjAlt.param.codigo, 8801001);

// 5. Pedidos de Compra (PesquisarPedCompra + normalização vinculada à obra)
const reqPc = buildPayloadPesquisarPedCompra({ pagina: 1, data_inicial: '2026-12-01' });
assert.equal(reqPc.call, 'PesquisarPedCompra');
assert.equal(reqPc.param.dDataInicial, '01/12/2026');
const pcNorm = normalizarPedidoCompraOmie(
  {
    cabecalho_consulta: { nCodPed: 9100501, cNumero: 'PC-41', nCodProj: 8801001, cNomeFornecedor: 'PerfilSul', cCnpjFornecedor: '98.765.432/0001-10', dDtPrevisao: '28/12/2026' },
    produtos_consulta: [{ cProduto: 'AL-01', cDescricao: 'Perfil 6m', cUnidade: 'BR', nQtde: 10, nValUnit: 120.5 }],
  },
  new Map([[8801001, 'obra-uuid-001']])
);
assert.equal(pcNorm.obra_id, 'obra-uuid-001');
assert.equal(pcNorm.valor_total_centavos, 120500);

// 6. Ordem de Serviço (exige nCodCli, força etapa 10 sem faturamento)
assert.throws(
  () => buildPayloadOrdemServicoOmie({ obra, obraDados, clienteOmieId: 0, osDados: { valor_unitario: 1000 } }),
  /nCodCli/i
);
const reqOs = buildPayloadOrdemServicoOmie({
  obra,
  obraDados,
  configEmpresa: { categoria_servico_padrao: '1.01.02', parcelas_padrao: 1 },
  clienteOmieId: 7001001,
  projetoOmieId: 8801001,
  osDados: { referencia: 'INST-01', descricao: 'Instalação de esquadrias', quantidade: 2, valor_unitario: 1500 },
});
assert.equal(reqOs.call, 'IncluirOS');
assert.equal(reqOs.param.Cabecalho.cEtapa, '10');
assert.equal(reqOs.param.InformacoesAdicionais.nCodProj, 8801001);

// 7. Reconciliação bidirecional anti-duplicidade e tradutor de erros OMIE
const rec = reconciliarClientesFornecedores({
  omieClientes: [
    { codigo_cliente_omie: 7001001, cnpj_cpf: '12.345.678/0001-99', razao_social: 'Construtora Alpha Ltda' },
    { codigo_cliente_omie: 7002001, cnpj_cpf: '98.765.432/0001-10', razao_social: 'PerfilSul SA' },
  ],
  obra,
  obraDados,
  fornecedores: [{ id: 'forn-1', nome: 'PerfilSul' }, { id: 'forn-2', nome: 'VidroNovo' }],
  fornecedoresDados: [{ fornecedor_id: 'forn-1', cnpj_cpf: '98.765.432/0001-10', razao_social: 'PerfilSul SA' }],
  vinculosAtuais: [{ entidade: 'cliente', omie_id: 7001001 }],
});
assert.equal(rec.vinculados.length, 2);
assert.equal(rec.duplicadosIgnorados, 1);
assert.equal(rec.pendentesCadastroOmie.length, 1);
assert.match(traduzirErroOmie({ faultcode: 'SOAP-ENV:Client-8020', faultstring: 'Limite de consumo' }), /rate limit/i);
assert.match(traduzirErroOmie({ faultcode: 'SOAP-ENV:Client-101', faultstring: 'APP_KEY invalida' }), /Credenciais OMIE inválidas/i);

// 8. Ciclo completo no motor simulado (incluindo controle de duplicidade em 2ª execução)
const ctxSim = {
  obra,
  obraDados,
  configEmpresa: { categoria_servico_padrao: 'Prestação de Serviços', parcelas_padrao: 1 },
  fornecedores: [{ id: 'forn-1', nome: 'PerfilSul' }],
  fornecedoresDados: [{ fornecedor_id: 'forn-1', cnpj_cpf: '98.765.432/0001-10', razao_social: 'PerfilSul SA' }],
  osDados: { referencia: 'INST-01', descricao: 'Instalação GVG', quantidade: 1, valor_unitario: 3500 },
};
let sim = {};
sim = executarSimulacaoOmie('testar_conexao', ctxSim, sim).estado;
assert.equal(sim.conexao.ultimo_teste_ok, true);
sim = executarSimulacaoOmie('cadastrar_cliente_obra', ctxSim, sim).estado;
sim = executarSimulacaoOmie('cadastrar_obra_projeto', ctxSim, sim).estado;
sim = executarSimulacaoOmie('sincronizar_clientes_fornecedores', ctxSim, sim).estado;
const pc1 = executarSimulacaoOmie('importar_pedidos_compra', ctxSim, sim);
sim = pc1.estado;
assert.equal(sim.pedidos_compra.length, 1);
const pc2 = executarSimulacaoOmie('importar_pedidos_compra', ctxSim, sim);
sim = pc2.estado;
assert.equal(sim.pedidos_compra.length, 1, 'Segunda importação não pode duplicar pedido de compra');
assert.equal(sim.historico[0].total_duplicados_ignorados, 1);
const os1 = executarSimulacaoOmie('enviar_ordem_servico', ctxSim, sim);
sim = os1.estado;
assert.equal(sim.ordens_servico.length, 1);
assert.equal(sim.ordens_servico[0].faturamento_bloqueado, true);
const os2 = executarSimulacaoOmie('enviar_ordem_servico', ctxSim, sim);
sim = os2.estado;
assert.equal(sim.ordens_servico.length, 1, 'Segunda OS com mesma referência deve atualizar sem duplicar');

// 9. Verificação estática de segurança na Edge Function supabase/functions/ewgest-omie/index.ts
const edgeCode = readFileSync(new URL('../supabase/functions/ewgest-omie/index.ts', import.meta.url), 'utf8');
assert.ok(edgeCode.includes('AES-GCM'), 'Edge Function deve usar AES-GCM para cifragem de credenciais');
assert.ok(edgeCode.includes('ew_sessoes_unicas'), 'Edge Function deve validar sessão única');
assert.ok(edgeCode.includes('ew_meu_nivel'), 'Edge Function deve validar permissões no servidor');
assert.ok(edgeCode.includes('BLOCKED_OMIE_METHODS') && edgeCode.includes("'ExcluirProduto'"), 'Edge Function deve manter lista de bloqueio fiscal incluindo ExcluirProduto');
assert.ok(edgeCode.includes("cab.cEtapa = '10'"), 'Edge Function deve forçar etapa inicial 10 em OS');
assert.ok(!edgeCode.includes('Access-Control-Allow-Origin\': \'*\''), 'CORS jamais pode ser wildcard *');
assert.ok(edgeCode.includes('validarSecretRefPorModo') && edgeCode.includes('permitir_escrita_omie !== true'), 'Edge Function deve segregar credenciais por modo (homologacao/producao) e exigir permitir_escrita_omie nas ações de escrita');
assert.ok(edgeCode.includes('ConsultarProjeto') && edgeCode.includes('ConsultarOS') && edgeCode.includes('reconciliado_idempotente'), 'Edge Function deve consultar OMIE/vínculo local antes de incluir para impedir duplicidade após timeout no navegador');

console.log('OK: test-omie-api-core validou builders oficiais OMIE, hard-guards fiscais, reconciliação anti-duplicidade, simulação completa e segurança da Edge Function.');

// 10. Builder de produtos (/geral/produtos/), exigência de NCM confirmado e recuperação segura de operações parciais
import { buildPayloadProdutoOmie, executarFluxoComRecuperacao } from '../assets/omie-api-core.mjs';

const prodInc = buildPayloadProdutoOmie({ codigo: 'SU-001', descricao: 'Marco Suprema', unidade: 'BARRA', ncm: '76042920', valor_unitario: 120.5 }, {});
assert.equal(prodInc.endpoint, '/geral/produtos/');
assert.equal(prodInc.call, 'IncluirProduto');
assert.equal(prodInc.ncm_confirmado, true);
assert.equal(prodInc.param.ncm, '76042920');

assert.throws(
  () => buildPayloadProdutoOmie({ codigo: 'ROLD-10', descricao: 'Roldana dupla', unidade: 'UN', grupo: 'Acessório' }, { ncm_esquadria_padrao: '76101000' }),
  /NCM fiscal não confirmado/i,
  'Acessório sem NCM cadastrado não pode herdar NCM genérico de esquadria'
);

const prodAlt = buildPayloadProdutoOmie({ codigo: 'SU-001', descricao: 'Marco Suprema', unidade: 'BARRA', ncm: '76042920' }, {}, { omie_id: 7788, codigo_integracao: 'EWGEST-PROD-SU-001' });
assert.equal(prodAlt.call, 'AlterarProduto');
assert.equal(prodAlt.param.codigo_produto, 7788);

let tentativas = 0;
const etapas = [
  { id: 'cliente', label: 'Cadastro de Cliente' },
  { id: 'esquadria', label: 'Cadastro de Esquadria' },
  { id: 'perfil', label: 'Cadastro de Perfil' },
  { id: 'projeto', label: 'Cadastro de Obra/Projeto' },
  { id: 'compras', label: 'Importação de Pedidos de Compra' },
  { id: 'os', label: 'Preparação de Faturamento (OS Etapa 10)' },
];
const exec1 = await executarFluxoComRecuperacao(etapas, async e => {
  tentativas++;
  if (e.id === 'projeto') throw new Error('TimeoutError: temporário');
  return { id: e.id, omie_id: 9000 + tentativas };
});
assert.equal(exec1.ok, false);
assert.equal(exec1.parcial, true);
assert.deepEqual(exec1.concluidas, ['cliente', 'esquadria', 'perfil']);

const executadasRetomada = [];
const exec2 = await executarFluxoComRecuperacao(etapas, async e => {
  executadasRetomada.push(e.id);
  return { id: e.id, omie_id: 9500 };
}, exec1.concluidas);
assert.equal(exec2.ok, true);
assert.deepEqual(executadasRetomada, ['projeto', 'compras', 'os'], 'Retomada deve pular etapas já concluídas sem duplicar');
console.log('OK: buildPayloadProdutoOmie (NCM confirmado obrigatório) e ciclo completo com recuperação segura validados.');

// 11. Comparativo integral API Direta x Planilhas Excel para a mesma obra fictícia + guards de servidor
import { montarLinhasOmie } from '../assets/omie-xlsx.mjs';
import {
  buildPayloadPedidoVendaOmie,
  prepararLoteProdutosObraOmie,
  resumirConferenciaObraOmie,
} from '../assets/omie-api-core.mjs';

assert.ok(edgeCode.includes('adquirirLockDistribuido') && edgeCode.includes('preservado_sem_sobrescrita'), 'Edge Function deve usar lock distribuído via ew_omie_vinculos e impedir sobrescrita indevida em reenvios');
assert.ok(edgeCode.includes('ConsultarProduto') && edgeCode.includes('ConsultarPedido') && edgeCode.includes('consultar_situacao_faturamentos'), 'Edge Function deve suportar Produtos, Pedido de Venda e Retorno OMIE -> EWGEST com idempotência');

const ctxComp = {
  obra: { id: 'obra-comp-1', codigo: 'OB-COMP', nome: 'Residencial Comparativo', cliente: 'Construtora Beta', prazo_previsto: '2027-03-10' },
  configEmpresa: { ncm_esquadria_padrao: '76101000', categoria_venda_padrao: 'Venda de Esquadrias', categoria_servico_padrao: 'Serviços de Instalação', local_estoque_padrao: 'Galpão 1' },
  obraDados: { cliente_cnpj_cpf: '12.345.678/0001-99', cliente_razao_social: 'Construtora Beta Ltda' },
  equivalencias: [
    { tipo: 'perfil_produto', chave_ewgest: 'SU-001', valor_omie: 'Marco Suprema', codigo_omie: 'SU-001-PRETO', ncm: '76042920', unidade_omie: 'BARRA' },
  ],
  esquadrias: [
    { id: 'e1', codigo: 'EA2', descricao: 'Janela 2F', quantidade: 4 },
    { id: 'e2', codigo: 'EA5', descricao: 'Porta 3F', quantidade: 2 },
  ],
  precificacaoItens: [
    { esquadria_id: 'e1', fabricacao_centavos: 800000, instalacao_centavos: 200000 },
    { esquadria_id: 'e2', fabricacao_centavos: 1000000, instalacao_centavos: 300000 },
  ],
  materiaisObra: [
    { tipo: 'perfil', perfil_id: 'p1', variacao_id: 'v1', quantidade_prevista: 20, unidade_prevista: 'BARRA' },
    { tipo: 'acessorio', acessorio_id: 'a1', variacao_id: 'v2', quantidade_prevista: 16, unidade_prevista: 'UN' },
  ],
  perfis: [{ id: 'p1', codigo: 'SU-001', descricao: 'Marco Suprema' }],
  acessorios: [{ id: 'a1', codigo: 'ROLD-10', descricao: 'Roldana' }],
  variacoes: [
    { id: 'v1', perfil_id: 'p1', tipo: 'perfil', cor: 'PRETO' },
    { id: 'v2', acessorio_id: 'a1', tipo: 'acessorio', acabamento: 'INOX' },
  ],
  osDados: { referencia: 'INST-COMP', descricao: 'Instalação Residencial Comparativo', quantidade: 1, valor_unitario: 5000 },
};

const confUnificada = resumirConferenciaObraOmie(ctxComp);
assert.equal(confUnificada.totalFabricacao, 18000);
assert.equal(confUnificada.totalInstalacao, 5000);
assert.equal(confUnificada.itensComNcm, 3, '2 esquadrias + 1 perfil com NCM confirmado');
assert.equal(confUnificada.itensSemNcm, 1, '1 acessório sem NCM confirmado deve ficar retido');

const linhasExcelPv = montarLinhasOmie('pedido_venda', ctxComp);
const loteProdsApi = prepararLoteProdutosObraOmie(ctxComp, []);
assert.equal(loteProdsApi.prontos.length, 3);
assert.equal(loteProdsApi.pendentesNcm.length, 1);

let stComp = {};
stComp = executarSimulacaoOmie('cadastrar_cliente_obra', ctxComp, stComp).estado;
stComp = executarSimulacaoOmie('cadastrar_obra_projeto', ctxComp, stComp).estado;
const resProds = executarSimulacaoOmie('cadastrar_produtos_obra', ctxComp, stComp);
stComp = resProds.estado;
assert.equal(resProds.enviados.length, 3);
assert.equal(resProds.pendentesNcm.length, 1);

const resPv = executarSimulacaoOmie('enviar_pedido_venda', ctxComp, stComp);
stComp = resPv.estado;
assert.equal(resPv.payload.param.cabecalho.etapa, '10', 'Pedido de venda via API deve travar em etapa 10');
assert.equal(resPv.payload.param.det.length, linhasExcelPv.length, 'API e Excel devem ter exatamente a mesma quantidade de itens de fabricação');
assert.equal(
  resPv.payload.param.det.reduce((a, d) => a + d.produto.quantidade * d.produto.valor_unitario, 0),
  linhasExcelPv.reduce((a, r) => a + r.quantidade * r.preco_unitario, 0),
  'Total financeiro de fabricação na API deve bater exatamente com a planilha Excel'
);

// Reenvio não pode duplicar
const resPv2 = executarSimulacaoOmie('enviar_pedido_venda', ctxComp, stComp);
stComp = resPv2.estado;
assert.equal(stComp.pedidos_venda.length, 1, 'Reenvio de Pedido de Venda não pode duplicar');

stComp = executarSimulacaoOmie('enviar_ordem_servico', ctxComp, stComp).estado;
const ret = executarSimulacaoOmie('consultar_situacao_faturamentos', ctxComp, stComp);
assert.equal(ret.pedidos_venda.length, 1);
assert.equal(ret.ordens_servico.length, 1);
assert.equal(ret.divergencias.length, 1, 'Retorno deve apontar divergência de 1 item sem NCM confirmado');
console.log('OK: comparativo API x Excel, Pedido de Venda, Produtos, Retorno OMIE -> EWGEST e lock de concorrência validados.');

// 12. Resultado apresentável do envio de produtos: enviados, preservados sem duplicar e retidos com motivo
import { montarResumoEnvioProdutos } from '../assets/omie-api-core.mjs';

const resumoEnvio = montarResumoEnvioProdutos(
  { pendentesNcm: [
    { codigo: 'ROLD-10', grupo: 'Acessório', descricao: 'Roldana dupla', motivo: 'Sem NCM fiscal confirmado (8 dígitos)' },
    { codigo: 'FEC-20', grupo: 'Acessório', descricao: 'Fecho alavanca', motivo: 'Sem NCM fiscal confirmado (8 dígitos)' },
  ] },
  [
    { codigo: 'SU-001', omie_id: 101, call: 'IncluirProduto' },
    { codigo: 'SU-002', omie_id: 102, call: 'Preservado' },
    { codigo: 'JAN-01', omie_id: 103, call: 'AlterarProduto' },
  ],
  1,
);
assert.deepEqual(resumoEnvio.enviados, ['SU-001', 'JAN-01']);
assert.deepEqual(resumoEnvio.preservados, ['SU-002'], 'Já existente deve constar como preservado, nunca como novo envio');
assert.equal(resumoEnvio.retidos.length, 2);
assert.equal(resumoEnvio.retidos[0].motivo, 'Sem NCM fiscal confirmado (8 dígitos)');
assert.match(resumoEnvio.mensagem, /Produtos confirmados pelo OMIE: 3 · vínculos fiscais: 1/);
assert.match(resumoEnvio.mensagem, /Já existentes, sem duplicar: SU-002/);
assert.match(resumoEnvio.mensagem, /- ROLD-10 — Sem NCM fiscal confirmado/);
assert.deepEqual(montarResumoEnvioProdutos({}, [], 0).retidos, [], 'Sem retidos, nada entra na fila de reenvio');
assert.match(montarResumoEnvioProdutos({}, [{ omie_id: 321 }], 0).mensagem, /Produtos confirmados pelo OMIE: 1/, 'Resultado sem código ainda conta como confirmado pelo OMIE');

// Fiação da interface: botão de reenvio só dos retidos e filtro por código no envio real
const integracaoCode = readFileSync(new URL('../assets/omie-integracao.js', import.meta.url), 'utf8');
assert.ok(integracaoCode.includes("el('omieBtnReenviarRetidos')") && integracaoCode.includes('somenteCodigos'), 'Interface deve permitir reenviar somente os retidos');
assert.ok(integracaoCode.includes('montarResumoEnvioProdutos(lote, resultadosTodos, vinculosConfirmados)'), 'Envio real deve apresentar o resumo por registro');
console.log('OK: resumo de envio por registro (enviados, preservados, retidos com motivo) e reenvio só dos retidos validados.');

