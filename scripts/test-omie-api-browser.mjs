// EWGEST — Teste E2E em Chromium (desktop 1366px e mobile 375px) da aba API Direta OMIE:
// testa status da conexão, teste de conexão, sincronização de clientes/fornecedores,
// cadastro de cliente/projeto, importação anti-duplicidade de pedidos de compra, envio seguro de OS,
// bloqueio de credenciais no localStorage, permissões negadas e preservação das planilhas.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {chromium} from 'playwright';

const read = p => readFileSync(new URL('../' + p, import.meta.url), 'utf8');
const appHtml = read('app.html');
const htmlSemScripts = appHtml.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, '');
const omieCss = read('assets/omie-integracao.css');
const omieJs = read('assets/omie-integracao.js');
const omieXlsxMjs = read('assets/omie-xlsx.mjs');
const omieApiCoreMjs = read('assets/omie-api-core.mjs');

const fixtureScript = `
  const API_BASE = 'https://ewgest.local';
  const PUBLIC_KEY = 'mock-anon';
  let session = { access_token: 'mock-token' };
  let currentCompany = { id: 'emp-1', nome: 'GVG ESQUADRIAS' };
  let currentUser = { id: 'usr-1' };
  let currentAccessLevel = 1;
  let selectedWork = null;
  let currentAccessFlags = {
    'financeiro.consultar': true,
    'financeiro.faturar': true,
    'cadastros.editar': true, 'cadastros.consultar':true,
    'omie.consultar': true,
    'omie.configurar': true,
    'omie.exportar': true,
    'omie.sincronizar': true,
    'omie.configurar_credenciais': true
  };
  let accessReady = true;
  const temPermissao = k => accessReady && currentAccessFlags[k] === true;
  const ensureSession = async () => {};
  const works = [
    { id: 'obra-1', empresa_id: 'emp-1', codigo: 'OB-2026', nome: 'Residencial Essence', cliente: 'Construtora Alpha', prazo_previsto: '2026-12-30' }
  ];
  async function apiGet(table) {
    if (table === 'esquadrias') return [{ id: 'e1', codigo: 'EA2', descricao: 'Janela 2F', largura_mm: 1500, altura_mm: 1200, quantidade: 4 }];
    if (table === 'ew_cem_obras_materiais') return [
      {id:'m1',tipo:'perfil',perfil_id:'p1',quantidade_prevista:10,unidade_prevista:'CORTE'},
      {id:'m2',tipo:'acessorio',acessorio_id:'a1',quantidade_prevista:20,unidade_prevista:'UN'},
      {id:'m3',tipo:'acessorio',acessorio_id:'a2',quantidade_prevista:12,unidade_prevista:'UN'}
    ];
    if (table === 'ew_perfis') return [{id:'p1',codigo:'PERF-01',descricao:'Perfil tubular'}];
    if (table === 'ew_acessorios') return [
      {id:'a1',codigo:'ACC-01',descricao:'Fecho cadastrado'},
      {id:'a2',codigo:'ACC-02',descricao:'Roldana sugerida'}
    ];
    if (table === 'ew_obra_faturamentos') return [{ id: 'f1', categoria: 'fabricacao', data_faturamento: '2026-12-15', numero_documento: 'NF-101', valor_total: 4000, status: 'emitido' }];
    if (table === 'ew_obra_faturamentos_itens') return [{ faturamento_id: 'f1', esquadria_id: 'e1', quantidade: 4, valor_total: 4000, area_m2: 7.2 }];
    if (table === 'ew_obra_despesas') return [{ id: 'd1', categoria: 'aluminio', fornecedor: 'PerfilSul', numero_documento: '554', data_documento: '2026-12-10', valor: 1850, status: 'aprovada' }];
    if (table === 'romaneios') return [];
    if (table === 'ew_fornecedores') return [{ id: 'forn-1', nome: 'PerfilSul', ativo: true }];
    if (table === 'ew_locais_fisicos') return [{ nome: 'AFOGADOS', ativo: true }];
    if (table === 'ew_precificacao_revisoes') return [{ id: 'rev-1', versao: 1 }];
    if (table === 'ew_precificacao_revisoes_itens') return [{ esquadria_id: 'e1', fabricacao_centavos: 400000, instalacao_centavos: 250000 }];
    return [];
  }
  let eqs = [
    {tipo:'tipologia_produto',chave_ewgest:'@FISCAL1:P:ACC-01',ncm:'83024100',observacao:JSON.stringify({ativo:true,cfop:'1101'})},
    {tipo:'tipologia_produto',chave_ewgest:'@FISCAL1:P:FORA-OBRA',ncm:'76101000',observacao:JSON.stringify({ativo:true})}
  ];
  async function request(path, opts = {}) {
    if(path.endsWith('/ew_omie_consultar')) return {equivalencias:eqs};
    if(path.endsWith('/ew_omie_salvar_equivalencias')) {
      for(const eq of opts.body.p_equivalencias) eqs=[...eqs.filter(e=>e.chave_ewgest!==eq.chave_ewgest),eq];
      return {equivalencias:eqs};
    }
    if (String(path).startsWith('/functions/v1/')) {
      const r = await fetch(API_BASE + path, {
        method: opts.method || 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: opts.body ? JSON.stringify(opts.body) : undefined,
      });
      const data = await r.json();
      if (!r.ok) throw Error(data.error || 'Erro HTTP ' + r.status);
      return data;
    }
    throw Error('backend offline simulado');
  }
`;

const browser = await chromium.launch({ headless: true });
try {
  const context = await browser.newContext({ viewport: { width: 1366, height: 900 } });
  const page = await context.newPage();
  const pageErrors = [];
  let chamadasEdge = 0;
  let chamadasConsulta = 0;
  const estadoEdge = {
    conexao: { modo_operacao: 'homologacao', auth_tipo: 'supabase_secret', secret_ref: 'GVG_HOMOLOG', app_key_mascarada: 'SECRET:GVG_HOMOLOG', permitir_escrita_omie: true, ativo: true, ultimo_teste_ok: true, ultimo_teste_mensagem: 'Conectado ao OMIE (120 ms)' },
    vinculos: [],
    pedidos_compra: [],
    ordens_servico: [],
    historico: [],
  };
  page.on('pageerror', e => pageErrors.push(String(e)));

  await page.route('https://ewgest.local/**', async route => {
    const url = new URL(route.request().url());
    if (url.pathname === '/app.html') return route.fulfill({ status: 200, contentType: 'text/html; charset=utf-8', body: htmlSemScripts });
    if (url.pathname === '/assets/omie-integracao.css') return route.fulfill({ status: 200, contentType: 'text/css; charset=utf-8', body: omieCss });
    if (url.pathname === '/assets/omie-xlsx.mjs') return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: omieXlsxMjs });
    if (url.pathname === '/assets/omie-api-core.mjs') return route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: omieApiCoreMjs });
    if (url.pathname === '/functions/v1/ewgest-omie-consulta') {
      chamadasConsulta++;
      assert.deepEqual(route.request().postDataJSON(), {empresa_id:'emp-1'});
      return route.fulfill({status: 200, contentType: 'application/json', body: JSON.stringify({ok:true, consulta_real:true, modo:'somente_leitura', total_registros:9, registros_retornados:9, latencia_ms:100})});
    }
    if (url.pathname === '/functions/v1/ewgest-omie') {
      chamadasEdge++;
      const body = route.request().postDataJSON() || {};
      if (body.acao === 'status') {
        return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, ...estadoEdge }) });
      }
      if (body.acao === 'salvar_conexao') {
        estadoEdge.conexao.app_key_mascarada = body.app_key ? '1234****9999' : estadoEdge.conexao.app_key_mascarada;
        estadoEdge.conexao.ultimo_teste_ok = true;
        estadoEdge.conexao.ultimo_teste_mensagem = 'Conectado ao OMIE (95 ms)';
        return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, conectado: true, latencia_ms: 95, mensagem: 'Conectado ao OMIE (95 ms)' }) });
      }
      if (body.acao === 'testar_conexao') {
        estadoEdge.conexao.ultimo_teste_ok = true;
        estadoEdge.conexao.ultimo_teste_mensagem = 'Conectado ao OMIE (88 ms)';
        return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, latencia_ms: 88, mensagem: 'Conectado ao OMIE (88 ms)' }) });
      }
      if(body.acao==='cadastrar_produtos_obra'){
        assert.equal(body.itens[0].ncm,'76101000');
        assert.equal(body.incluir_fornecedores,true);
        return route.fulfill({json:{ok:true,resultados:body.itens.map((item,i)=>({codigo:item.codigo,omie_id:321+i})),vinculados:0}});
      }
      if (body.acao === 'cadastrar_cliente_obra') {
        estadoEdge.vinculos = [...estadoEdge.vinculos.filter(v => v.entidade !== 'cliente'), { entidade: 'cliente', ewgest_id: 'obra-1', omie_id: 9001 }];
        return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, omie_id: 9001, mensagem: 'Cliente sincronizado no OMIE (ID 9001).' }) });
      }
      if (body.acao === 'cadastrar_obra_projeto') {
        estadoEdge.vinculos = [...estadoEdge.vinculos.filter(v => v.entidade !== 'projeto'), { entidade: 'projeto', ewgest_id: 'obra-1', omie_id: 7001 }];
        return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, omie_id: 7001, mensagem: 'Projeto sincronizado no OMIE (ID 7001).' }) });
      }
      if (body.acao === 'importar_pedidos_compra') {
        const jaTem = estadoEdge.pedidos_compra.length > 0;
        if (!jaTem) estadoEdge.pedidos_compra.push({ obra_id: 'obra-1', numero_pedido: 'PC-2026-0041', omie_n_cod_ped: 5501, fornecedor_nome: 'Alumínio Sul', valor_total_centavos: 120000 });
        return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, mensagem: jaTem ? '0 pedido(s) importado(s), 1 duplicado(s) ignorado(s).' : '1 pedido(s) importado(s) do OMIE.' }) });
      }
      if (body.acao === 'enviar_ordem_servico') {
        estadoEdge.ordens_servico.push({ obra_id: 'obra-1', c_cod_int_os: 'EWGEST-OS-01', omie_n_cod_os: 8801, etapa: '10', valor_total_centavos: 500000, status: 'enviada', descricao_servico: 'Instalação' });
        return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, omie_n_cod_os: 8801, mensagem: 'Ordem de Serviço enviada ao OMIE (ID 8801), sem faturar nem emitir NFS-e.' }) });
      }
      return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, mensagem: 'Operação concluída no OMIE.' }) });
    }
    if (url.pathname.endsWith('.css')) return route.fulfill({ status: 200, contentType: 'text/css', body: '' });
    return route.fulfill({ status: 200, contentType: 'application/javascript', body: '' });
  });

  await page.goto('https://ewgest.local/app.html', { waitUntil: 'domcontentloaded' });
  await page.addScriptTag({ content: fixtureScript });
  await page.addScriptTag({ content: omieJs });

  await page.evaluate(() => {
    document.getElementById('startup').classList.add('hidden');
    document.getElementById('omiePage').classList.remove('hidden');
    window.ewOmieIntegracao.abrir();
  });
  await page.waitForSelector('#omieRevisarFiscal',{state:'visible'});
  assert.equal(await page.locator('#cadastros').isHidden(),true,'Cadastros deve continuar oculto durante a integração');
  const obraAntes = await page.inputValue('#omieObraSelect');
  await page.click('#omieRevisarFiscal');
  await page.waitForSelector('#omieFiscalListaObra',{state:'visible'});
  assert.ok(await page.locator('#fiscalOmie').isVisible());
  assert.ok(await page.locator('#fiscalOmie').evaluate(d=>d.matches(':modal')));
  assert.ok(await page.locator('#omieFiscalEditor').isHidden(),'Formulário não deve abrir antes da escolha do item');
  assert.equal(await page.locator('#omieFiscalGrupos .omieFiscalGrupo').count(),3,'Sugestões separadas em esquadrias, perfis e acessórios');
  assert.equal(await page.locator('#omieFiscalGrupos [data-fiscal-item]').count(),3);
  assert.match(await page.locator('[data-fiscal-filtro="sugeridos"]').innerText(),/\(3\)/);
  assert.match(await page.locator('[data-fiscal-filtro="cadastrados"]').innerText(),/\(1\)/);
  assert.ok(!(await page.locator('#omieFiscalGrupos').innerText()).includes('ACC-01'));
  await page.click('[data-fiscal-filtro="cadastrados"]');
  assert.equal(await page.locator('#omieFiscalGrupos [data-fiscal-item]').count(),1);
  assert.match(await page.locator('#omieFiscalGrupos').innerText(),/ACC-01/);
  assert.match(await page.locator('#omieFiscalGrupos').innerText(),/1101/);
  assert.ok(!(await page.locator('#omieFiscalGrupos').innerText()).includes('FORA-OBRA'),'Não exibir regras de itens de outras obras');
  await page.click('[data-fiscal-filtro="sugeridos"]');
  await page.fill('#omieFiscalBuscaObra','PERF-01');
  assert.equal(await page.locator('#omieFiscalGrupos [data-fiscal-item]').count(),1);
  await page.fill('#omieFiscalBuscaObra','');
  await page.locator('#omieFiscalGrupos .omieFiscalGrupo[data-grupo="Esquadrias"] [data-fiscal-editar]').click();
  await page.waitForSelector('#omieFiscalEditor input[name="ncm"]',{state:'visible'});
  assert.equal(await page.inputValue('#omieFiscalEditor input[name="codigo"]'),'OB-2026-EA2');
  assert.equal(await page.inputValue('#omieFiscalEditor input[name="ncm"]'),'76101000');
  await page.selectOption('#omieFiscalEditor select[name="op"]','1101');
  assert.equal(await page.inputValue('#omieFiscalEditor input[name="cfop"]'),'1101');
  await page.check('#omieFiscalEditor input[name="revisado"]');
  await page.click('#omieFiscalEditor button[type="submit"]');
  await page.waitForFunction(()=>document.querySelector('#omieFiscalListaAviso')?.textContent.includes('Regra salva'));
  assert.ok(await page.locator('#omieFiscalEditor').isHidden());
  assert.match(await page.locator('[data-fiscal-filtro="sugeridos"]').innerText(),/\(2\)/);
  await page.click('[data-fiscal-filtro="cadastrados"]');
  assert.equal(await page.locator('#omieFiscalGrupos [data-fiscal-item]').count(),2);
  assert.match(await page.locator('#omieFiscalGrupos').innerText(),/OB-2026-EA2/);
  // A parametrização geral continua acessível, sem misturar as regras com a lista da obra.
  await page.click('#omieFiscalRegrasGerais');
  await page.waitForSelector('#omieFiscalEditor select[name="grupo"]',{state:'visible'});
  await page.evaluate(()=>{
    const f=document.querySelector('#omieFiscalEditor form');
    f.elements.ncm.value='76109000';
    f.elements.codigo.value='NOVO-PRODUTO';
    f.elements.codigo.dispatchEvent(new Event('input'));
    if (f.elements.ncm.value!=='76109000') throw Error('Ajuste no código não deve apagar NCM digitado');
    f.elements.grupo.value='portas';
    f.elements.grupo.dispatchEvent(new Event('change'));
    if (f.elements.ncm.value!=='76101000' || f.elements.revisado.checked) throw Error('Sugestão fiscal inválida');
  });
  await page.click('#omieFiscalVoltar');
  await page.click('#fiscalOmie form[method="dialog"] button');
  await page.waitForSelector('#fiscalOmie',{state:'hidden'});
  assert.equal(await page.inputValue('#omieObraSelect'),obraAntes,'Fechar deve preservar a seleção da obra');
  assert.equal(await page.locator('#cadastros').isHidden(),true,'Atalho não deve navegar para Cadastros');

  // O mesmo modal deve abrir também pelo cadastro original, sem depender da aba OMIE.
  await page.evaluate(()=>{
    document.getElementById('omiePage').classList.add('hidden');
    document.getElementById('cadastros').classList.remove('hidden');
    document.getElementById('abrirFiscalOmie').classList.remove('hidden');
    window.ewOmieIntegracao.limpar();
  });
  await page.click('#abrirFiscalOmie');
  await page.waitForSelector('#fiscalOmie select[name="grupo"]',{state:'visible'});
  await page.click('#fiscalOmie form[method="dialog"] button');
  await page.waitForSelector('#fiscalOmie',{state:'hidden'});
  await page.evaluate(()=>{
    document.getElementById('cadastros').classList.add('hidden');
    document.getElementById('omiePage').classList.remove('hidden');
    window.ewOmieIntegracao.abrir();
  });
  await page.waitForSelector('#omieRevisarFiscal',{state:'visible'});
  await page.waitForSelector('#omieObraSelect');
  // Conferir que salvar nova regra com a tela OMIE aberta atualiza imediatamente os contadores na tela
  assert.ok((await page.innerText('#omieConferenciaObraCard')).includes('Revisados: 2'), 'Deve refletir NCM revisado no card de conferência');

  // 1. Validar exatamente 2 botões principais: Integrar com OMIE e Gerar planilha OMIE
  assert.equal(await page.locator('.omieMainTabs button').count(), 2);
  const botoesPrincipais = (await page.locator('.omieMainTabs button').allInnerTexts()).map(t => t.trim());
  assert.deepEqual(botoesPrincipais, ['Integrar com OMIE', 'Gerar planilha OMIE']);
  await page.click('#omieGeneralAdvanced > summary');
  await page.click('[data-omie-tab="cadastros"]');
  await page.fill('#omieObraDadosForm input[name="cliente_cnpj_cpf"]', '12.345.678/0001-99');
  await page.fill('#omieObraDadosForm input[name="cliente_razao_social"]', 'Construtora Alpha Ltda');
  await page.click('#omieObraDadosForm button[type="submit"]');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('somente na memória'));

  // 2. Abrir Integrar com OMIE e validar interface simplificada:
  // - App Key, App Secret, Salvar conexão e Testar conexão ficam ocultos em Configurações avançadas
  // - Retornos e histórico ficam na área secundária recolhida
  // - Resumo de produtos sem duplicar contagens visível
  await page.click('[data-omie-tab="api"]');
  assert.equal(await page.locator('#omieAppKeyInput').isVisible(), false, 'App Key deve ficar dentro de Configurações avançadas');
  assert.equal(await page.locator('#omieBtnConsultarRetorno').isVisible(), false, 'Consulta de retornos deve ficar em área secundária');
  assert.ok(await page.locator('#omieProdutosResumoCards').isVisible(), 'Resumo de produtos deve ficar visível');
  assert.ok((await page.innerText('#omieConexaoResumoTopo')).includes('Conectado ao OMIE'), 'Deve indicar status simples Conectado ao OMIE');

  // Abrir Configurações avançadas para validar conexão, testar e salvar novas credenciais
  await page.click('#omieConfigAvancadas > summary');
  assert.equal(await page.locator('#omieConexaoForm select[name="modo_operacao"]').count(), 0, 'Não deve exibir select de modo de operação');
  assert.equal(await page.locator('#omieConexaoForm select[name="auth_tipo"]').count(), 0, 'Não deve exibir select de método de autenticação');
  assert.equal(await page.locator('#omieConexaoForm input[name="secret_ref"]').count(), 0, 'Não deve exibir campo secret_ref');
  assert.equal(await page.locator('#omieAppKeyInput').isVisible(), true);
  assert.equal(await page.locator('#omieAppSecretInput').isVisible(), true);
  assert.equal(await page.locator('#omieBtnSalvarConexao').isVisible(), true);
  assert.equal(await page.locator('#omieBtnTestarConexao').isVisible(), true);
  assert.ok((await page.innerText('#omieStatusConexao')).includes('Conectado ao OMIE'), 'Deve indicar Conectado ao OMIE com credenciais já configuradas');

  // Testar conexão real e salvar novas credenciais
  await page.click('#omieBtnTestarConexao');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('Conectado ao OMIE'));

  await page.fill('#omieAppKeyInput', '1234567890123');
  await page.fill('#omieAppSecretInput', 'abcdef1234567890');
  page.once('dialog', dialog => dialog.accept());
  await page.click('#omieBtnSalvarConexao');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('Conectado ao OMIE (95 ms)'));
  assert.equal(await page.inputValue('#omieAppKeyInput'), '', 'Campo App Key deve ser limpo após envio ao backend');
  assert.equal(await page.inputValue('#omieAppSecretInput'), '', 'Campo App Secret deve ser limpo após envio ao backend');

  // Fluxo guiado: selecionar itens -> Conferir envio -> Confirmar e enviar para o OMIE
  await page.click('#omieBtnConferirEnvio');
  await page.waitForSelector('#omieIntegracaoConferenciaPanel');
  assert.ok((await page.innerText('#omieIntegracaoConferenciaPanel')).includes('Nenhuma nota fiscal será emitida'), 'Conferência deve orientar em linguagem simples');
  await page.click('#omieBtnConfirmarEnvio');
  await page.waitForFunction(()=>document.getElementById('omieFeedback')?.textContent.includes('Produtos confirmados pelo OMIE: 4'));

  // Operações individuais dentro de Configurações avançadas
  await page.click('#omieApiAdvanced > summary');
  await page.waitForSelector('#omieBtnCadCliente');
  await page.click('#omieBtnCadCliente');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('ID 9001'));
  await page.click('#omieBtnCadProjeto');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('ID 7001'));

  // Retornos e pedidos de compra na área secundária Retornos, faturamentos e histórico
  await page.click('#omieApiDetails > summary');
  await page.waitForSelector('#omieBtnImportarPC');
  await page.click('#omieBtnImportarPC');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('1 pedido(s) importado(s)'));
  await page.click('#omieBtnImportarPC');
  await page.waitForFunction(() => document.getElementById('omieFeedback')?.textContent?.includes('1 duplicado(s) ignorado(s)'));

  // Zero dados sensíveis em WebStorage/IndexedDB
  const storageCheck = await page.evaluate(async () => ({
    lsLen: localStorage.length,
    ssLen: sessionStorage.length,
    idbLen: typeof indexedDB.databases === 'function' ? (await indexedDB.databases()).length : 0,
  }));
  assert.equal(storageCheck.lsLen, 0, 'localStorage deve permanecer 100% vazio');
  assert.equal(storageCheck.ssLen, 0, 'sessionStorage deve permanecer 100% vazio');
  assert.equal(storageCheck.idbLen, 0, 'IndexedDB não deve armazenar dados OMIE');

  // 3. Verificar que aba de Planilhas permanece 100% íntegra
  await page.click('[data-omie-tab="geracao"]');
  await page.waitForSelector('#omieTemplateInput');
  assert.ok(await page.locator('#omieBtnGerarConferencia').isVisible());
  assert.equal(await page.locator('#omieBtnBaixarComplementar').isVisible(), false);
  await page.click('#omiePlanilhaComplementar > summary');
  assert.ok(await page.locator('#omieBtnBaixarComplementar').isVisible());

  // 4. Verificar mobile 375px na aba Integrar com OMIE
  await page.click('[data-omie-tab="api"]');
  await page.setViewportSize({ width: 375, height: 812 });
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
  assert.ok(overflow <= 2, `Sem estouro horizontal no celular (overflow=${overflow}px)`);

  // 5. Verificar usuário sem permissão de sincronização / credenciais
  await page.evaluate(() => {
    currentAccessLevel = 5;
    currentAccessFlags = { 'omie.consultar': true, 'omie.sincronizar': false, 'omie.configurar_credenciais': false };
    window.ewOmieIntegracao.abrir();
  });
  await page.waitForSelector('#omieObraSelect');
  await page.click('[data-omie-tab="api"]');
  await page.click('#omieConfigAvancadas > summary');
  await page.waitForFunction(() => document.getElementById('omieBtnTestarConexao')?.disabled === true);
  assert.equal(await page.locator('#omieBtnSalvarConexao').isDisabled(), true, 'Usuário sem omie.configurar_credenciais não pode salvar conexão');

  assert.equal(pageErrors.length, 0, 'Zero pageerrors esperados: ' + pageErrors.join('; '));
  console.log('OK: test-omie-api-browser validou interface simplificada OMIE (2 botões principais, seleção+conferência, resumo sem duplicar, Configurações avançadas, retornos/histórico secundários, permissões, planilhas e mobile 375px).');
} finally {
  await browser.close();
}
