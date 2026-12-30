// EWGEST — Teste Playwright/Chromium direcionado à Issue #280:
// consulta de composição da esquadria, aviso não bloqueante de estoque zerado na liberação
// (com proteção contra respostas fora de ordem), recuperação de obra legada e mobile 375px.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';

const root = resolve(fileURLToPath(new URL('..', import.meta.url)));
const read = (rel) => readFileSync(resolve(root, rel), 'utf8');

const loadingCss = read('assets/ewgest-loading.css');
const loadingJs = read('assets/ewgest-loading.js');
const compCss = read('assets/composicao-esquadria-cem.css');
const compJs = read('assets/composicao-esquadria-cem.js');
const compCore = read('assets/composicao-esquadria-cem-core.mjs');

const browser = await chromium.launch({ headless: true });
try {
  const page = await browser.newPage({ viewport: { width: 1280, height: 800 } });
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));

  await page.route('**/assets/composicao-esquadria-cem-core.mjs*', (route) =>
    route.fulfill({ status: 200, contentType: 'application/javascript; charset=utf-8', body: compCore })
  );

  const html = `<!doctype html>
  <html lang="pt-BR">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
      * { box-sizing: border-box; }
      body { margin: 0; font-family: system-ui, sans-serif; background: #f5f7fb; color: #172b46; }
      .hidden { display: none !important; }
      .panel { background: #fff; border: 1px solid #e3eaf3; border-radius: 14px; padding: 16px; }
      .modaloverlay { position: fixed; inset: 0; background: rgba(17,35,61,.45); display: flex; align-items: center; justify-content: center; z-index: 40; }
      .modalbox { max-width: 96vw; }
      .btn { padding: 8px 12px; border-radius: 8px; border: 1px solid #cdd8e5; cursor: pointer; }
    </style>
    <style>${loadingCss}</style>
    <style>${compCss}</style>
  </head>
  <body>
    <main>
      <section id="detail">
        <button id="detailRecoverComp" type="button" class="btn">Recuperar composição (ZIP)</button>
        <div id="items">
          <div class="item">
            <button type="button" id="btnAbrirComp1" data-esq-comp="esq-1" class="btn esqCompBtn">Composição de materiais</button>
            <button type="button" id="btnAbrirCompLegado" data-esq-comp="esq-legado" class="btn esqCompBtn">Composição de materiais</button>
          </div>
        </div>
      </section>
    </main>
    <div id="releaseModal" class="modaloverlay hidden">
      <div class="panel modalbox">
        <form id="releaseForm">
          <select id="releaseFactory">
            <option value="">Selecione a fábrica</option>
            <option value="AFOGADOS">AFOGADOS</option>
            <option value="IMBIRIBEIRA">IMBIRIBEIRA</option>
          </select>
          <div id="releaseStockWarning" class="releaseStockWarning hidden" role="status"></div>
          <div id="releaseError"></div>
          <button type="submit" id="releaseSave" class="btn">Confirmar liberação técnica</button>
        </form>
      </div>
    </div>
    <script>${loadingJs}</script>
    <script>
      window.session = { access_token: 'tok-test' };
      window.currentCompany = { id: 'emp-1', nome: 'Empresa Teste' };
      window.membership = { papel: 'administrador', acesso_restrito: false };
      window.selectedItem = null;
      window.elements = [
        { id: 'esq-1', empresa_id: 'emp-1', obra_id: 'obra-1', codigo: 'EA01', largura_mm: 1200, altura_mm: 1000, quantidade: 2, localizacao: 'SALA' },
        { id: 'esq-legado', empresa_id: 'emp-1', obra_id: 'obra-1', codigo: 'EA99', largura_mm: 900, altura_mm: 900, quantidade: 1, localizacao: '' },
      ];
      window.ensureSession = async () => true;
      window.isFullAdminUser = () => true;
      window.temPermissao = () => true;
      window.cemNome = (v) => String(v || '').trim().toLocaleUpperCase('pt-BR');
      window.cemVarPerfil = (v) => {
        const raw = window.cemNome(v.CODTRATEXT || v.CODTRAT) || 'NÃO INFORMADO';
        if (raw === 'NATURAL') return { acabamento: 'NATURAL', cor: 'NATURAL', codigo_cor: '' };
        if (raw.startsWith('PINT')) return { acabamento: 'PINTURA', cor: raw, codigo_cor: raw };
        return { acabamento: raw, cor: raw, codigo_cor: '' };
      };
      window.cemVarAcessorio = (v) => {
        const raw = window.cemNome(v.PRENATA);
        return { acabamento: 'NÃO INFORMADO', cor: raw && raw !== '-' ? raw : 'NÃO INFORMADA', codigo_cor: '' };
      };
      window.__rpcCalls = [];
      window.__pendingStockResolvers = [];
      window.request = async (path, opts) => {
        window.__rpcCalls.push({ path, body: opts?.body });
        if (path.endsWith('ew_consultar_composicao_esquadria')) {
          if (opts.body.p_esquadria_id === 'esq-legado') {
            return {
              esquadria: { id: 'esq-legado', obra_id: 'obra-1', codigo: 'EA99', largura_mm: 900, altura_mm: 900, quantidade: 1, composicao_status: 'NAO_IMPORTADA' },
              itens: [],
            };
          }
          return {
            esquadria: {
              id: 'esq-1', obra_id: 'obra-1', codigo: 'EA01', largura_mm: 1200, altura_mm: 1000, quantidade: 2,
              cem_itemobra: '1', composicao_status: 'COMPLETA', variante_interna_id: 'var-int-1',
              variante_versao: 1, variante_assinatura_curta: 'abcdef123456',
            },
            itens: [
              {
                ordem: 1, tipo: 'perfil', codigo_cem: 'CG1016', codigo_catalogo: 'CG1016', fabricante: 'HYDRO',
                descricao: 'MARCO SUPERIOR', acabamento: 'PINTURA', cor: 'PINTURA RAL 9005', unidade: 'CORTE',
                comprimento_corte_mm: 1200, quantidade_calculo_total: 4, quantidade_calculo_unitaria: 2,
                status_vinculo: 'VINCULADO',
              },
              {
                ordem: 2, tipo: 'acessorio', codigo_cem: 'AC001', codigo_catalogo: 'AC001', fabricante: 'FERMAX',
                descricao: 'FECHO CONCHA', acabamento: 'NÃO INFORMADO', cor: 'PRETO', unidade: 'PC',
                comprimento_corte_mm: null, quantidade_calculo_total: 4, quantidade_calculo_unitaria: 2,
                status_vinculo: 'VINCULADO',
              },
            ],
          };
        }
        if (path.endsWith('ew_consultar_estoque_composicao_esquadria')) {
          return new Promise((resolve) => {
            window.__pendingStockResolvers.push({ local: opts.body.p_local_estoque, resolve });
          });
        }
        if (path.endsWith('ew_recuperar_composicao_obra_cem')) {
          return {
            ok: true, obra_id: 'obra-1', esquadrias_atualizadas: opts.body.p_vinculos.length,
            composicoes_completas: opts.body.p_vinculos.length, composicoes_parciais: 0,
            estoque_fisico_alterado: false, financeiro_alterado: false, liberacoes_alteradas: false,
          };
        }
        return {};
      };
    </script>
    <script>${compJs}</script>
  </body>
  </html>`;

  await page.setContent(html, { url: 'http://localhost/app' });

  // A. Consulta de composição individual (completa vs legada sem composição)
  await page.evaluate(() => window.ewComposicaoEsquadria.abrirConsulta('esq-1'));
  await page.waitForSelector('#esqCompOverlay:not(.hidden) .esqCompTable');
  const compText = await page.innerText('#esqCompBody');
  assert.ok(compText.includes('Composição completa'), 'Deve indicar composição completa');
  assert.ok(compText.includes('CG1016') && compText.includes('1.200 mm') && compText.includes('AC001'), 'Deve listar perfil com corte e acessório');
  assert.ok(compText.includes('abcdef123456'), 'Deve mostrar assinatura interna curta sem alterar código EA01');
  assert.ok(compText.includes('não equivalem a barras comerciais'), 'Deve esclarecer que cortes não equivalem a barras');
  await page.click('#esqCompClose');

  await page.evaluate(() => window.ewComposicaoEsquadria.abrirConsulta('esq-legado'));
  await page.waitForFunction(() => document.getElementById('esqCompBody').textContent.includes('Composição não importada'));
  await page.click('#esqCompClose');

  // B. Aviso de estoque zerado na liberação + proteção contra respostas fora de ordem + botão de confirmar sempre habilitado
  await page.evaluate(() => {
    window.selectedItem = window.elements[0];
    document.getElementById('releaseModal').classList.remove('hidden');
    document.getElementById('releaseFactory').value = '';
    void window.ewComposicaoEsquadria.consultarAvisoLiberacao(window.selectedItem, '');
  });
  await page.waitForFunction(() => window.__pendingStockResolvers.length === 1);
  // Resposta no escopo geral (antes de selecionar galpão)
  await page.evaluate(() => {
    window.__pendingStockResolvers.shift().resolve({
      composicao_status: 'COMPLETA',
      escopo_galpao: null,
      escopo_tipo: 'GERAL_OBRA',
      itens: [
        { codigo: 'CG1016', descricao: 'MARCO', cor: 'PINTURA RAL 9005', acabamento: 'PINTURA', status_estoque: 'ZERADO', outros_galpoes_com_saldo: [] },
      ],
    });
  });
  await page.waitForFunction(() => document.getElementById('releaseStockWarning').textContent.includes('saldo físico geral da obra'));
  assert.equal(await page.isDisabled('#releaseSave'), false, 'Aviso não pode bloquear confirmação da liberação');

  // Troca rápida: AFOGADOS já em trânsito (lento) -> usuário troca para IMBIRIBEIRA (rápido) -> resposta lenta de AFOGADOS chega depois e DEVE ser ignorada!
  await page.evaluate(() => {
    document.getElementById('releaseFactory').value = 'AFOGADOS';
    void window.ewComposicaoEsquadria.consultarAvisoLiberacao(window.selectedItem, 'AFOGADOS');
  });
  await page.waitForFunction(() => window.__pendingStockResolvers.length === 1);
  await page.evaluate(() => {
    document.getElementById('releaseFactory').value = 'IMBIRIBEIRA';
    void window.ewComposicaoEsquadria.consultarAvisoLiberacao(window.selectedItem, 'IMBIRIBEIRA');
  });
  await page.waitForFunction(() => window.__pendingStockResolvers.length === 2);
  await page.evaluate(() => {
    const reqAfogados = window.__pendingStockResolvers.shift();
    const reqImbiribeira = window.__pendingStockResolvers.shift();
    // Resolve IMBIRIBEIRA primeiro
    reqImbiribeira.resolve({
      composicao_status: 'PARCIAL',
      escopo_galpao: 'IMBIRIBEIRA',
      escopo_tipo: 'GALPAO_OBRA',
      itens: [
        { codigo: 'CG1016', descricao: 'MARCO', cor: 'PINTURA RAL 9005', acabamento: 'PINTURA', status_estoque: 'SOMENTE_OUTRO_GALPAO', outros_galpoes_com_saldo: [{ local_estoque: 'AFOGADOS', unidade: 'BARRA', saldo: 4 }] },
        { codigo: 'AC001', descricao: 'FECHO', cor: 'PRETO', acabamento: 'NÃO INFORMADO', status_estoque: 'SALDO_POSITIVO', suficiencia_confirmada: false, outros_galpoes_com_saldo: [] },
        { codigo: 'AC000', descricao: 'CALCO OPCIONAL', cor: 'PRETO', acabamento: 'NÃO INFORMADO', status_estoque: 'SEM_NECESSIDADE_CONFIRMADA', outros_galpoes_com_saldo: [] },
      ],
    });
    // Depois chega a resposta atrasada de AFOGADOS (obsoleta!)
    setTimeout(() => {
      reqAfogados.resolve({
        composicao_status: 'COMPLETA',
        escopo_galpao: 'AFOGADOS',
        escopo_tipo: 'GALPAO_OBRA',
        itens: [
          { codigo: 'CG1016', descricao: 'MARCO', cor: 'PINTURA RAL 9005', acabamento: 'PINTURA', status_estoque: 'ZERADO', outros_galpoes_com_saldo: [] },
        ],
      });
    }, 30);
  });
  await page.waitForTimeout(80);
  const warnText = await page.innerText('#releaseStockWarning');
  assert.ok(warnText.includes('Galpão selecionado: IMBIRIBEIRA'), 'Deve manter resposta mais recente (IMBIRIBEIRA) e ignorar resposta atrasada de AFOGADOS');
  assert.ok(warnText.includes('disponível apenas em outro galpão da obra (AFOGADOS: 4 BARRA)'), 'Deve indicar saldo apenas em outro galpão da mesma obra');
  assert.ok(warnText.includes('não apontado como falta'), 'Item com quantidade necessária zero/desconhecida não pode ser apontado como falta confirmada');
  assert.ok(warnText.includes('vidros ou outros componentes'), 'Composição parcial deve informar ausência de vidros ou outros componentes');
  assert.ok(!warnText.includes('Sem estoque físico'), 'Não deve marcar Sem estoque físico quando não há item ZERADO');
  assert.ok(warnText.includes('não confirma suficiência'), 'Saldo positivo não deve afirmar suficiência');
  assert.equal(await page.isDisabled('#releaseSave'), false, 'Botão Confirmar liberação técnica deve continuar habilitado');

  // C. Responsividade mobile 375px sem overflow horizontal
  await page.setViewportSize({ width: 375, height: 667 });
  await page.evaluate(() => {
    document.getElementById('releaseModal').classList.add('hidden');
    window.ewComposicaoEsquadria.abrirConsulta('esq-1');
  });
  await page.waitForSelector('#esqCompOverlay:not(.hidden) .esqCompTable');
  const noOverflow = await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);
  assert.equal(noOverflow, true, 'Modal de composição não deve causar overflow horizontal em 375px');

  assert.deepEqual(errors, [], 'Nenhum erro de JavaScript durante o fluxo');
  console.log('OK: test-composicao-esquadria-cem-browser validou consulta individual, obra legada, aviso de estoque por galpão sem bloqueio, proteção contra respostas fora de ordem e mobile 375px.');
} finally {
  await browser.close();
}
