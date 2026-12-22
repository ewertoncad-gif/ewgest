# CONTINUIDADE_EWGEST.md — Estado Compartilhado do Projeto EWGEST

> **Última atualização:** 22/12/2026
> **Complementa** (sem substituir) `AGENTS.md`, `docs/HISTORICO_DESENVOLVIMENTO.md` e `docs/CONTINUIDADE_DESENVOLVIMENTO.md`.

---

## 1. Diretriz oficial de ambiente e versão atual

- **Diretriz oficial (22/12/2026):** **não utilizar ambiente separado do EWGEST.** Todas as funcionalidades e melhorias são entregues diretamente na branch `main` e publicadas em **`https://ewgest.com.br/app`**, utilizando o banco Supabase oficialmente vinculado ao sistema.
- **Integração OMIE oficial simplificada:** interface direta com **App Key**, **App Secret**, **Salvar conexão**, **Testar conexão** e status claro (**Conectado ao OMIE** / **Desconectado**), sem modos ou opções técnicas expostas ao usuário; criptografia AES-256-GCM e comunicação tratadas internamente no backend (`ewgest-omie`), preservando bloqueios contra duplicidade, faturamento e emissão fiscal.
- **Branch `homologacao/omie-teste`:** desenvolvimento interrompido por diretriz do responsável (não excluir ambientes nem bancos antigos; apenas deixar de utilizá-los).
- **Versão da interface (`app.html`):** `v46.30.07` (branch `gemini/omie-conexao-simples-real` → `main`).
- **Base anterior na `main`:** `af7f806` (`v46.30.06`, PR #264).
- **PRs paralelos preservados:** PR #186 (`DRAFT` — bloqueio de segurança), PR #240 (`gemini/fix-integridade-obra-reimportada`), trilha GVG (PRs #190–#220).

## 2. Arquitetura do sistema

- **Frontend:** HTML/CSS/JS modular estático (`index.html`, `app.html`, `assets/*.js`, `assets/*.mjs`, `assets/*.css`, `assets/omie-templates/*.xlsx`), publicado via **Cloudflare Pages** em `https://ewgest.com.br/app`.
- **Backend / Banco de Dados:** **Supabase** (PostgreSQL + Auth + RLS + RPCs `SECURITY DEFINER` + Edge Functions em `supabase/functions/`).
- **Testes automatizados:** Node.js 22 + Playwright/Chromium (`scripts/test-*.mjs`) e PostgreSQL 17 descartável via GitHub Actions (`.github/workflows/*.yml`).
- **Divisão de responsabilidades EWGEST × OMIE:**
  - **EWGEST:** obras, esquadrias, tipologias, importação CEM, perfis/acessórios, vidros/insumos, necessidade de materiais, compras/recebimentos, estoque físico, transferências entre galpões, liberação/produção, expedição/romaneios, instalação, indicadores gerenciais, relatórios e tetos orçamentários operacionais.
  - **OMIE:** financeiro transacional oficial, documentos fiscais (NF-e/NFS-e), pagamentos e recebimentos financeiros.

## 3. Evolução consolidada (`v46.30.03` → `v46.30.04`)

1. **Aplicativo Teste do OMIE liberado diretamente em `https://ewgest.com.br/app` (`assets/omie-integracao.js`):**
   - `OMIE_HOMOLOGACAO_LIBERADA = true` e `OMIE_PRODUCAO_LIBERADA = false`.
   - ADM (nível 1 com permissão `omie.configurar_credenciais`) pode configurar e ativar o modo `homologacao` (**Aplicativo Teste do OMIE**) diretamente no site oficial.
   - Opção `producao` permanece estritamente **`disabled`** na interface e rejeitada no `submit` (além da trava de servidor `OMIE_LIBERAR_PRODUCAO` e exigência de `secret_ref` segregado `HOMOLOG`/`TESTE`/`HML`/`SANDBOX` em `supabase/functions/ewgest-omie/guards.mjs`).
2. **Preenchimento complementar de NCM + NCMs fictícios condicionados ao Aplicativo Teste (`assets/omie-integracao.js`):**
   - Campos opcionais em memória da sessão (`ncm_esquadrias_sessao`, `ncm_perfis_sessao`, `ncm_acessorios_sessao`) disponíveis em `https://ewgest.com.br/app`.
   - Botão auxiliar de NCMs fictícios (`76101000` Esquadrias / `76042100` Perfis / `83024100` Acessórios — marcados como pendentes de validação fiscal para produção) exibido **exclusivamente** quando o destino for o Aplicativo Teste do OMIE (`modo_operacao === 'homologacao'` ou obra `TESTE-TREINAMENTO`).
3. **Carregamento rápido e sem travamentos (`carregarObraSelecionada`):**
   - Execução paralela de `carregarConfigTecnica`, `carregarModelosEmbutidos`, `carregarStatusApi` (com `comTimeout` de 10s + fallback seguro em modo simulado) e `carregarDadosObra` (esquadrias, perfis, acessórios, vidros/insumos e orçamento), garantindo eliminação de carregamentos infinitos e disponibilidade do botão *"Tentar novamente"*.
4. **Recursos preservados da `v46.30.03`:**
   - 5 modelos oficiais OMIE embutidos + passthrough ZIP para `Omie_Produtos_v1_9_9.xlsx`.
   - Tetos orçamentários por categoria (perfis, acessórios, vidros, outros insumos) estritamente separados de receitas faturáveis na tela (abas API e Planilhas) e nas abas `Tetos_Orcamentarios_Obra` e `Vidros_e_Outros_Insumos` da planilha complementar `10_EWGEST_Necessidades_Materiais_e_Compras.xlsx`.
   - Documentação oficial em `docs/OMIE_NCM_E_TETOS_ORCAMENTARIOS.md`.

## 4. Restrições de segurança preservadas

- Zero alterações no banco de produção sem autorização explícita.
- Zero emissão de documentos fiscais (NF-e / NFS-e).
- Envio ao OMIE de produção bloqueado no frontend (`OMIE_PRODUCAO_LIBERADA = false`) e no servidor (`OMIE_LIBERAR_PRODUCAO`).
- Zero persistência de dados sensíveis ou NCM de sessão no Supabase, `localStorage`, `sessionStorage` ou `IndexedDB`.
- Permissões por nível de acesso, isolamento por empresa, PR #186 e PR #240 preservados integralmente.

## 5. Testes executados e pendências reais

- **Validado localmente e no GitHub Actions (Node 22 + Playwright/Chromium + PostgreSQL 17):**
  - `scripts/test-assets-integridade.mjs`, `scripts/test-omie-xlsx.mjs`, `scripts/test-omie-modelos-reais.mjs`, `scripts/test-omie-produtos-grande.mjs`, `scripts/test-omie-tetos-ncm.mjs`, `scripts/test-omie-api-core.mjs`, `scripts/test-omie-edge-guards.mjs`, `scripts/test-omie-integracao-browser.mjs`, `scripts/test-omie-pacote-browser.mjs`, `scripts/test-omie-api-browser.mjs`, `scripts/test-omie-api-postgres.sql` e `scripts/test-regressoes.mjs`.
- **Pendências operacionais para envio real ao Aplicativo Teste do OMIE a partir de `ewgest.com.br/app`:**
  1. Confirmar que as tabelas OMIE (`20261221_integracao_omie_equivalencias.sql` e `20261221_integracao_omie_api_bidirecional.sql`), a Edge Function `ewgest-omie` e os Secrets do **Aplicativo Teste do OMIE** (`OMIE_APP_KEY_HOMOLOG_*` / `OMIE_APP_SECRET_HOMOLOG_*`) estejam implantados no Supabase vinculado a `ewgest.com.br/app`.
  2. Testar diretamente em `https://ewgest.com.br/app` com a obra `TESTE-TREINAMENTO` (exportação por planilhas + envio real ao Aplicativo Teste OMIE + conferência dos registros no painel OMIE + repetição anti-duplicidade).
