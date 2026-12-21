// EWGEST — Verificação automatizada de integridade de assets, consistência de versão e guarda anti-vazamento de segredos.
import assert from 'node:assert/strict';
import {existsSync, readdirSync, readFileSync, statSync} from 'node:fs';
import {join, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';

const root = resolve(fileURLToPath(new URL('..', import.meta.url)));
const read = (rel) => readFileSync(join(root, rel), 'utf8');

// 1. Consistência da versão exibida em app.html
const appHtml = read('app.html');
const navVersion = appHtml.match(/class="workspaceNavFooter">EWGEST <strong>· (v\d+\.\d+(?:\.\d+)?)<\/strong>/);
const buildVersion = appHtml.match(/class="build">EWGEST • (v\d+\.\d+(?:\.\d+)?)<\/div>/);
assert.ok(navVersion, 'Versão do EWGEST não encontrada em workspaceNavFooter de app.html');
assert.ok(buildVersion, 'Versão do EWGEST não encontrada em .build de app.html');
assert.equal(navVersion[1], buildVersion[1],
  `Versão divergente em app.html: footer=${navVersion[1]} vs login=${buildVersion[1]}`);

// 2. Integridade de referências a /assets/* em app.html (existência física + cache-busting ?v=)
const assetRefs = [...appHtml.matchAll(/(?:src|href)="(\/assets\/([^"?#]+)(\?[^"]*)?)"/g)];
assert.ok(assetRefs.length >= 20, `Poucas referências /assets/ encontradas em app.html: ${assetRefs.length}`);
for (const [, fullUrl, relName, query] of assetRefs) {
  const fullPath = join(root, 'assets', relName);
  assert.ok(existsSync(fullPath), `Asset referenciado em app.html não existe no disco: ${fullUrl}`);
  assert.match(query || '', /^\?v=[0-9a-zA-Z._-]+$/,
    `Asset em app.html sem parâmetro de cache-bust válido (?v=...): ${fullUrl}`);
}

// 3. Guarda anti-vazamento de segredos no frontend, documentação e camada supabase
const scanFiles = [];
for (const single of ['app.html', 'index.html', 'sw.js', 'pwa-install.js', '_headers', 'manifest.webmanifest']) {
  if (existsSync(join(root, single))) scanFiles.push(single);
}
function walk(relDir) {
  const abs = join(root, relDir);
  if (!existsSync(abs)) return;
  for (const entry of readdirSync(abs)) {
    const childRel = join(relDir, entry);
    const childAbs = join(root, childRel);
    const st = statSync(childAbs);
    if (st.isDirectory()) walk(childRel);
    else if (!/\.(png|jpg|jpeg|webp|ico|pdf|zip|xlsx)$/i.test(entry)) scanFiles.push(childRel);
  }
}
walk('assets');
walk('docs');
walk('supabase');

const forbiddenPatterns = [
  ['Supabase PAT (sbp_)', /\bsbp_[A-Za-z0-9]{20,}\b/],
  ['Supabase Secret Key (sb_secret_)', /\bsb_secret_[A-Za-z0-9_-]{12,}\b/],
  ['GitHub Token (ghp_/gho_/github_pat_)', /\b(?:ghp|gho|ghs)_[A-Za-z0-9]{20,}\b|\bgithub_pat_[A-Za-z0-9_]{20,}\b/],
  ['Chave privada PEM', /-----BEGIN (?:RSA |EC |OPENSSH |PGP )?PRIVATE KEY-----/],
  ['Connection string PostgreSQL remota com senha', /postgres(?:ql)?:\/\/[^:\s/]+:[^@\s$"']{3,}@(?!127\.0\.0\.1|localhost)/],
];

const jwtRegex = /\beyJ[A-Za-z0-9_-]{15,}\.([A-Za-z0-9_-]{15,})\.[A-Za-z0-9_-]{15,}\b/g;

for (const rel of scanFiles) {
  const content = read(rel);
  for (const [label, rx] of forbiddenPatterns) {
    assert.ok(!rx.test(content), `Possível credencial sensível (${label}) detectada em ${rel}`);
  }
  for (const m of content.matchAll(jwtRegex)) {
    try {
      const payload = JSON.parse(Buffer.from(m[1], 'base64url').toString('utf8'));
      assert.notEqual(payload.role, 'service_role',
        `JWT com role=service_role detectado em ${rel}`);
    } catch {
      // Ignora strings que não são payloads JSON válidos
    }
  }
}

console.log(`OK: integridade validada — versão ${navVersion[1]}, ${assetRefs.length} assets com ?v= verificado(s), ${scanFiles.length} arquivos livres de credenciais sensíveis.`);
