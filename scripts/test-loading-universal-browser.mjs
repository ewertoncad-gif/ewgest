// EWGEST — Validação direcionada do padrão universal de carregamento e processamento (desktop, tablet e celular).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';

const root = resolve(fileURLToPath(new URL('..', import.meta.url)));
const read = (rel) => readFileSync(resolve(root, rel), 'utf8');

const appHtml = read('app.html');
const loadingCss = read('assets/ewgest-loading.css');
const loadingJs = read('assets/ewgest-loading.js');
const omieJs = read('assets/omie-integracao.js');

// 1. Verificações estáticas e de contrato
assert.doesNotThrow(() => new Function(loadingJs), 'assets/ewgest-loading.js deve ser sintaticamente válido');
assert.ok(appHtml.includes('/assets/ewgest-loading.css?v='), 'app.html deve carregar ewgest-loading.css com ?v=');
assert.ok(appHtml.includes('/assets/ewgest-loading.js?v='), 'app.html deve carregar ewgest-loading.js com ?v=');
assert.ok(appHtml.includes('window.ewLoading.trackNetwork'), 'app.html deve integrar request/userApi ao ewLoading.trackNetwork');
assert.ok(appHtml.includes('window.ewLoading?.clearAll()'), 'setView deve limpar indicadores ao trocar de tela');
assert.ok(omieJs.includes('window.ewLoading.trackNetwork'), 'omie-integracao.js deve integrar chamadas de rede ao ewLoading');
assert.ok(loadingCss.includes('#123358') && loadingCss.includes('#1d75d4') && loadingCss.includes('#128e85'),
  'CSS deve usar exatamente as 3 cores institucionais do EWGEST');
assert.ok(loadingCss.includes('@media print'), 'CSS deve ocultar indicadores na impressão');
assert.ok(loadingCss.includes('prefers-reduced-motion'), 'CSS deve respeitar prefers-reduced-motion');

// 2. Validação real no Chromium (desktop, tablet e celular 375px)
const browser = await chromium.launch({ headless: true });
try {
  const page = await browser.newPage({ viewport: { width: 1280, height: 800 } });
  const errors = [];
  page.on('pageerror', (err) => errors.push(err.message));

  const fixtureHtml = `<!doctype html>
  <html lang="pt-BR">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
      * { box-sizing: border-box; }
      body { margin: 0; font-family: system-ui, sans-serif; background: #f5f7fb; }
      .hidden { display: none !important; }
      #workspaceNav { position: fixed; left: 0; top: 0; width: 200px; height: 100vh; background: #fff; padding: 12px; }
      main { margin-left: 220px; padding: 20px; }
      .panel { background: #fff; border: 1px solid #e3eaf3; border-radius: 14px; padding: 16px; margin-bottom: 16px; }
      .finTableWrap { overflow-x: auto; border: 1px solid #d7e3eb; border-radius: 10px; }
      table { width: 100%; border-collapse: collapse; }
      td, th { padding: 8px; border-bottom: 1px solid #eee; }
      .modaloverlay { position: fixed; inset: 0; background: rgba(0,0,0,.35); display: flex; align-items: center; justify-content: center; }
      .modalbox { background: #fff; padding: 20px; border-radius: 14px; width: 400px; max-width: 92vw; }
      dialog { width: min(100%, 360px); border: 0; border-radius: 12px; padding: 16px; }
      @media (max-width: 640px) { #workspaceNav { position: static; width: 100%; height: auto; } main { margin-left: 0; } }
    </style>
    <style>${loadingCss}</style>
  </head>
  <body>
    <aside id="workspaceNav">
      <button id="navHome" type="button">Tela inicial</button>
      <button id="navCompras" type="button">Compras</button>
    </aside>
    <main>
      <section id="startup" class="startup" role="status" aria-live="polite" aria-label="Carregando EWGEST">
        <span class="startupSpinner ew-dots ew-dots-lg" aria-hidden="true"><span></span><span></span><span></span></span>
      </section>
      <section id="dashboard" class="hidden">
        <div id="gerencialPanel" class="panel">
          <button id="btnGerencial" type="button">Atualizar</button>
          <div id="gerencialConteudo"></div>
        </div>
        <div id="outroPainel" class="panel">
          <button id="btnLivre" type="button">Ação livre</button>
          <span id="livreContador">0</span>
        </div>
        <div class="panel">
          <div class="finTableWrap" id="tabelaWrap">
            <table id="tabelaDados"><thead><tr><th>Item</th></tr></thead><tbody><tr><td>Linha 1</td></tr></tbody></table>
          </div>
        </div>
        <form id="formSalvar" class="panel">
          <button id="btnSalvar" type="submit">Salvar</button>
          <span id="msgSalvar"></span>
        </form>
      </section>
      <section id="omiePage" class="hidden">
        <div id="omieContent" class="panel">
          <div id="omieProcessBar" class="omieProcessBar busy" role="status">
            <span class="omieSpinner">${'<span class="ew-dots ew-dots-sm" aria-hidden="true"><span></span><span></span><span></span></span>'}</span>
            <strong>Enviando lote 1 de 3…</strong>
          </div>
        </div>
      </section>
    </main>
    <div id="modalTeste" class="modaloverlay hidden">
      <div class="modalbox" id="modalTesteBox">
        <h2>Janela de teste</h2>
        <button id="btnModalSalvar" type="button">Confirmar</button>
      </div>
    </div>
    <dialog id="ewDiretoria">
      <article>
        <div id="dirResumo">Resumo</div>
        <div id="dirGalpoes"></div>
      </article>
    </dialog>
    <script>${loadingJs}</script>
  </body>
  </html>`;

  await page.setContent(fixtureHtml);

  // A. Startup com 3 pontos nas cores do EWGEST, sem texto visível
  const startupInfo = await page.evaluate(() => {
    const sec = document.getElementById('startup');
    const dots = [...sec.querySelectorAll('.ew-dots > span')];
    const colors = dots.map((d) => getComputedStyle(d).backgroundColor);
    return {
      count: dots.length,
      colors,
      visibleText: sec.innerText.trim(),
      ariaLabel: sec.getAttribute('aria-label'),
    };
  });
  assert.equal(startupInfo.count, 3, 'Startup deve exibir exatamente 3 pontos animados');
  assert.deepEqual(startupInfo.colors, ['rgb(18, 51, 88)', 'rgb(29, 117, 212)', 'rgb(18, 142, 133)'],
    'Os 3 pontos devem usar as cores oficiais do EWGEST (#123358, #1d75d4, #128e85)');
  assert.equal(startupInfo.visibleText, '', 'Indicador não deve exibir textos desnecessários');
  assert.equal(startupInfo.ariaLabel, 'Carregando EWGEST');

  // Ativa dashboard
  await page.evaluate(() => {
    document.getElementById('startup').classList.add('hidden');
    document.getElementById('dashboard').classList.remove('hidden');
    document.getElementById('btnLivre').addEventListener('click', () => {
      const el = document.getElementById('livreContador');
      el.textContent = String(Number(el.textContent) + 1);
    });
  });

  // B. Área isolada (painel) não bloqueia outras áreas nem a barra lateral; sobrevive a replaceChildren()
  const scopedResult = await page.evaluate(async () => {
    const target = document.getElementById('gerencialConteudo');
    let resolveReq;
    const p = window.ewLoading.wrap(target, async () => {
      target.replaceChildren(); // simula limpeza de conteúdo durante carga
      await new Promise((r) => { resolveReq = r; });
      target.textContent = 'Pronto';
    });
    await new Promise((r) => setTimeout(r, 30));
    const overlay = target.querySelector('[data-ew-loading-overlay="1"]');
    const dotsCount = overlay ? overlay.querySelectorAll('.ew-dots > span').length : 0;
    const overlayText = overlay ? overlay.innerText.trim() : 'MISSING';
    const navOverlay = document.getElementById('workspaceNav').querySelector('[data-ew-loading-overlay="1"]');
    // Clicar em outra área livre deve funcionar normalmente
    document.getElementById('btnLivre').click();
    const livreCount = document.getElementById('livreContador').textContent;
    resolveReq();
    await p;
    const overlayAfter = target.querySelector('[data-ew-loading-overlay="1"]');
    return {
      hasOverlay: Boolean(overlay),
      dotsCount,
      overlayText,
      navBlocked: Boolean(navOverlay),
      livreCount,
      removedAfter: !overlayAfter,
      finalText: target.textContent,
    };
  });
  assert.equal(scopedResult.hasOverlay, true, 'Deve exibir overlay centralizado na área em processamento');
  assert.equal(scopedResult.dotsCount, 3, 'Overlay deve conter exatamente 3 pontos');
  assert.equal(scopedResult.overlayText, '', 'Overlay não deve conter texto nem porcentagem fictícia');
  assert.equal(scopedResult.navBlocked, false, 'Menu lateral não deve ser bloqueado');
  assert.equal(scopedResult.livreCount, '1', 'Outras áreas livres devem continuar utilizáveis');
  assert.equal(scopedResult.removedAfter, true, 'Indicador deve desaparecer automaticamente ao concluir');
  assert.equal(scopedResult.finalText, 'Pronto', 'Conteúdo final deve ser preservado');

  // C. Tabela: anexa ao wrapper da tabela, nunca diretamente dentro de <table>
  const tableCheck = await page.evaluate(() => {
    const tok = window.ewLoading.show('#tabelaDados');
    const inTable = document.getElementById('tabelaDados').querySelector('[data-ew-loading-overlay="1"]');
    const inWrap = document.getElementById('tabelaWrap').querySelector('[data-ew-loading-overlay="1"]');
    tok.hide();
    return { inTable: Boolean(inTable), inWrap: Boolean(inWrap), removed: !document.getElementById('tabelaWrap').querySelector('[data-ew-loading-overlay="1"]') };
  });
  assert.equal(tableCheck.inTable, false, 'Nunca inserir div overlay diretamente dentro de <table>');
  assert.equal(tableCheck.inWrap, true, 'Deve centralizar no wrapper da tabela');
  assert.equal(tableCheck.removed, true, 'Overlay da tabela deve ser removido ao finalizar');

  // D. Prevenção de cliques repetidos / registros duplicados + liberação em erro
  const dupAndErr = await page.evaluate(async () => {
    let calls = 0;
    let release;
    const form = document.getElementById('formSalvar');
    const btn = document.getElementById('btnSalvar');
    const msg = document.getElementById('msgSalvar');
    form.addEventListener('submit', async (ev) => {
      ev.preventDefault();
      calls += 1;
      try {
        await window.ewLoading.trackNetwork({ url: '/rest/v1/rpc/ew_teste_salvar', timeoutMs: 5000 }, async () => {
          await new Promise((res, rej) => { release = { res, rej }; });
        });
        msg.textContent = 'Salvo com sucesso';
      } catch (e) {
        msg.textContent = 'Erro: ' + e.message;
      }
    });

    btn.click();
    btn.click();
    btn.click();
    await new Promise((r) => setTimeout(r, 20));
    const duringBusy = window.ewLoading.isBusy(btn);
    release.rej(new Error('Falha simulada'));
    await new Promise((r) => setTimeout(r, 20));
    const afterErrBusy = window.ewLoading.isBusy(btn);
    const errMsg = msg.textContent;

    // Após o erro, novo clique deve funcionar normalmente
    btn.click();
    await new Promise((r) => setTimeout(r, 20));
    release.res();
    await new Promise((r) => setTimeout(r, 20));

    return { calls, duringBusy, afterErrBusy, errMsg, finalMsg: msg.textContent };
  });
  assert.equal(dupAndErr.calls, 2, 'Cliques repetidos durante processamento devem ser bloqueados (1 na falha + 1 após liberar)');
  assert.equal(dupAndErr.duringBusy, true, 'Botão deve ficar travado enquanto em processamento');
  assert.equal(dupAndErr.afterErrBusy, false, 'Falha deve liberar botão e remover indicador');
  assert.equal(dupAndErr.errMsg, 'Erro: Falha simulada', 'Mensagem de erro deve ser preservada');
  assert.equal(dupAndErr.finalMsg, 'Salvo com sucesso', 'Mensagem de sucesso deve ser preservada');

  // E. Failsafe de timeout visual + troca de tela NÃO liberam proteção contra operações duplicadas ainda em andamento
  const failsafeAndNav = await page.evaluate(async () => {
    let callsTimeout = 0;
    let releaseTimeoutOp;
    const btn = document.getElementById('btnSalvar');
    const panel = document.getElementById('gerencialPanel');

    // E1: Timeout visual remove overlay após 1500ms, mas trava anti-duplicidade continua ativa até operação concluir
    const opPromise = window.ewLoading.wrap(panel, async () => {
      callsTimeout += 1;
      await new Promise((r) => { releaseTimeoutOp = r; });
    }, { trigger: btn, timeoutMs: 1500 });

    const overlayBefore = Boolean(panel.querySelector('[data-ew-loading-overlay="1"]'));
    await new Promise((r) => setTimeout(r, 1650));
    const overlayAfterTimeout = Boolean(panel.querySelector('[data-ew-loading-overlay="1"]'));
    const lockedAfterTimeout = window.ewLoading.isBusy(btn);
    // Tentativa duplicada após timeout visual deve ser bloqueada
    const dupBlockedAfterTimeout = (await window.ewLoading.wrap(panel, async () => { callsTimeout += 1; }, { trigger: btn })) === undefined;
    releaseTimeoutOp();
    await opPromise;
    const unlockedAfterFinish = !window.ewLoading.isBusy(btn);

    // E2: Troca de tela (clearAll sem releaseLocks) remove overlay, mas mantém trava mesmo se botão for re-renderizado no DOM
    let callsNav = 0;
    let releaseNavOp;
    const opNav = window.ewLoading.wrap(panel, async () => {
      callsNav += 1;
      await new Promise((r) => { releaseNavOp = r; });
    }, { trigger: btn, timeoutMs: 10000 });

    window.ewLoading.clearAll(); // simula setView() trocando de tela
    const overlayAfterNav = Boolean(panel.querySelector('[data-ew-loading-overlay="1"]'));
    const lockedAfterNav = window.ewLoading.isBusy(btn);

    // Simula re-render do botão com o mesmo ID ao voltar para a tela
    const clonedBtn = btn.cloneNode(true);
    btn.replaceWith(clonedBtn);
    const lockedAfterRerender = window.ewLoading.isBusy(clonedBtn);
    const dupBlockedAfterNav = (await window.ewLoading.wrap(panel, async () => { callsNav += 1; }, { trigger: clonedBtn })) === undefined;

    releaseNavOp();
    await opNav;
    const unlockedAfterNavFinish = !window.ewLoading.isBusy(clonedBtn);

    return {
      overlayBefore,
      overlayAfterTimeout,
      lockedAfterTimeout,
      dupBlockedAfterTimeout,
      callsTimeout,
      unlockedAfterFinish,
      overlayAfterNav,
      lockedAfterNav,
      lockedAfterRerender,
      dupBlockedAfterNav,
      callsNav,
      unlockedAfterNavFinish,
    };
  });
  assert.equal(failsafeAndNav.overlayBefore, true);
  assert.equal(failsafeAndNav.overlayAfterTimeout, false, 'Failsafe de timeout deve remover apenas o overlay visual');
  assert.equal(failsafeAndNav.lockedAfterTimeout, true, 'Timeout visual não pode liberar trava de operação ainda em andamento');
  assert.equal(failsafeAndNav.dupBlockedAfterTimeout, true, 'Clique duplicado após timeout visual deve continuar bloqueado');
  assert.equal(failsafeAndNav.callsTimeout, 1, 'Operação protegida deve executar apenas uma vez');
  assert.equal(failsafeAndNav.unlockedAfterFinish, true, 'Trava deve ser liberada quando a operação realmente concluir');
  assert.equal(failsafeAndNav.overlayAfterNav, false, 'Troca de tela (clearAll) deve remover overlay visual');
  assert.equal(failsafeAndNav.lockedAfterNav, true, 'Troca de tela não pode liberar trava de operação ainda em andamento');
  assert.equal(failsafeAndNav.lockedAfterRerender, true, 'Trava deve persistir mesmo após re-render do botão com mesmo id');
  assert.equal(failsafeAndNav.dupBlockedAfterNav, true, 'Operação duplicada após retornar à tela deve ser bloqueada');
  assert.equal(failsafeAndNav.callsNav, 1, 'Operação em andamento durante troca de tela não pode duplicar');
  assert.equal(failsafeAndNav.unlockedAfterNavFinish, true, 'Trava deve ser liberada após conclusão real da operação');

  // F. Chamadas silenciosas em segundo plano não exibem indicador
  const silentCheck = await page.evaluate(async () => {
    let sawOverlay = false;
    await window.ewLoading.trackNetwork({ url: '/rest/v1/rpc/ew_controlar_sessao_unica' }, async () => {
      sawOverlay = Boolean(document.querySelector('[data-ew-loading-overlay="1"]'));
    });
    return sawOverlay;
  });
  assert.equal(silentCheck, false, 'Heartbeat / sessão única não deve exibir indicador');

  // G. OMIE com barra de progresso detalhada ativa preserva a barra sem cobri-la
  const omieCheck = await page.evaluate(async () => {
    document.getElementById('dashboard').classList.add('hidden');
    document.getElementById('omiePage').classList.remove('hidden');
    let overlayDuringBar = false;
    await window.ewLoading.trackNetwork({ url: '/functions/v1/ewgest-omie' }, async () => {
      overlayDuringBar = Boolean(document.querySelector('#omieContent [data-ew-loading-overlay="1"]'));
    });
    return {
      overlayDuringBar,
      barDots: document.querySelectorAll('#omieProcessBar .ew-dots > span').length,
      barText: document.querySelector('#omieProcessBar strong').textContent,
    };
  });
  assert.equal(omieCheck.overlayDuringBar, false, 'Não deve cobrir #omieProcessBar detalhada com overlay opaco');
  assert.equal(omieCheck.barDots, 3, 'Barra OMIE deve exibir os 3 pontos EWGEST');
  assert.equal(omieCheck.barText, 'Enviando lote 1 de 3…', 'Progresso detalhado OMIE deve ser preservado');

  // H. Modal + Dialog Diretoria + Responsividade em tablet (768px) e celular (375px) sem overflow horizontal
  for (const vp of [{ width: 768, height: 1024 }, { width: 375, height: 667 }]) {
    await page.setViewportSize(vp);
    const respCheck = await page.evaluate(async () => {
      const dlg = document.getElementById('ewDiretoria');
      if (!dlg.open) dlg.showModal();
      const tok = window.ewLoading.show(null, { urlHint: '/rest/v1/rpc/ew_resultados_gerenciais' });
      const inGalpoes = Boolean(document.querySelector('#dirGalpoes [data-ew-loading-overlay="1"]'));
      const noOverflow = dlg.scrollWidth <= dlg.clientWidth && document.documentElement.scrollWidth <= window.innerWidth;
      dlg.close(); // evento nativo 'close' do <dialog> é despachado assincronamente
      await new Promise((r) => setTimeout(r, 20));
      const cleanedOnClose = !document.querySelector('#dirGalpoes [data-ew-loading-overlay="1"]');
      tok.hide();
      return { inGalpoes, noOverflow, cleanedOnClose };
    });
    assert.equal(respCheck.inGalpoes, true, `Diretoria em ${vp.width}px deve centralizar no painel de galpões`);
    assert.equal(respCheck.noOverflow, true, `Sem overflow horizontal em ${vp.width}px`);
    assert.equal(respCheck.cleanedOnClose, true, `Fechar dialog em ${vp.width}px deve remover indicador`);
  }

  assert.deepEqual(errors, [], 'Nenhum erro de JavaScript durante toda a validação');
  console.log('OK: padrão universal de carregamento validado (3 cores EWGEST, desktop/tablet/celular, isolamento de áreas, anti-duplicidade, erro/timeout, silenciosos e OMIE detalhado).');
} finally {
  await browser.close();
}
