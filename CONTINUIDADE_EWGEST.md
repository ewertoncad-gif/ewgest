# CONTINUIDADE_EWGEST.md — Estado Compartilhado do Projeto EWGEST

> **Última atualização:** 21/12/2026
> **Complementa** (sem substituir) `AGENTS.md`, `docs/HISTORICO_DESENVOLVIMENTO.md` e `docs/CONTINUIDADE_DESENVOLVIMENTO.md`.

---

## 1. Versão atual e identificação

- **Versão da interface (`app.html`):** `v46.30.02` (branch `gemini/omie-pre-homologacao-fixes` → `main`)
- **Base anterior na `main`:** `8bfeefa` (`v46.30.01`, PR #250)
- **Estado consolidado dos PRs paralelos:**
  - **PR #240** (`gemini/fix-integridade-obra-reimportada`, commit `90ade80`): revisão técnica concluída, 35/35 checks aprovados, aguardando homologação SQL controlada em base de teste (sem aplicar em produção).
  - **PR #186** (`DRAFT` — bloqueio de segurança preservado) e trilha de homologação GVG (**PRs #190–#220**).

## 2. Arquitetura do sistema

- **Frontend:** HTML/CSS/JS modular estático (`index.html`, `app.html`, `assets/*.js`, `assets/*.mjs`, `assets/*.css`, `assets/omie-templates/*.xlsx`), publicado via **Cloudflare Pages**, sem build framework obrigatório.
- **Backend / Banco de Dados:** **Supabase** (PostgreSQL + Auth + RLS + RPCs `SECURITY DEFINER` + Edge Functions em `supabase/functions/`).
- **Testes automatizados:** Node.js 22 + Playwright/Chromium (`scripts/test-*.mjs`) e PostgreSQL 17 descartável via GitHub Actions (`.github/workflows/*.yml`).
- **Divisão de responsabilidades EWGEST × OMIE:**
  - **EWGEST:** obras, esquadrias, tipologias, importação CEM, perfis/acessórios, necessidade de materiais, compras/recebimentos, estoque físico, transferências entre galpões, liberação/produção, expedição/romaneios, instalação, indicadores gerenciais, relatórios e custos operacionais.
  - **OMIE:** financeiro transacional oficial, documentos fiscais (NF-e/NFS-e), pagamentos e recebimentos financeiros.

## 3. Funcionalidades e correções de pré-homologação (`v46.30.01` → `v46.30.02`)

1. **Bloqueios de pré-homologação do ChatGPT no PR #250 resolvidos (`v46.30.02`):**
   - **Privilégio mínimo explícito para `service_role` (`database/proposals/20261221_integracao_omie_api_bidirecional.sql`):** concedidos `GRANT USAGE ON SCHEMA public` e `GRANT SELECT, INSERT, UPDATE` (sem `DELETE`/`TRUNCATE`) nas 5 tabelas OMIE usadas pela Edge Function, mantendo `REVOKE ALL` de `PUBLIC`, `anon` e `authenticated`. Validado em PostgreSQL 17 real executando como `SET LOCAL ROLE service_role`.
   - **Rollback SQL corrigido (`database/rollback/20261221_rollback_integracao_omie_api_bidirecional.sql`):** assinatura de `ew_omie_adquirir_lock_distribuido` corrigida para 7 parâmetros (último `boolean`); testado ciclo completo de rollback + preservação de dados preexistentes + reaplicação limpa no PostgreSQL 17.
   - **Dependências ausentes removidas (`supabase/functions/ewgest-omie/index.ts`):** removidas consultas às tabelas inexistentes `ew_omie_fornecedores_dados` e `ew_omie_obras_dados`; `sincronizar_clientes_fornecedores` usa exclusivamente `ew_fornecedores`, `obras` e dados voláteis opcionais da sessão no `body`, preservando a política de zero persistência de dados pessoais.
   - **Isolamento, credenciais, OS integral e anti-duplicidade (`supabase/functions/ewgest-omie/index.ts` + `guards.mjs`):**
     - Propriedade de `obra_id` validada na `empresa_id` antes de qualquer chamada externa ao OMIE (`403` em acesso cruzado).
     - Respeita `connRow.ativo === false` (`403`).
     - `validarSecretRefPorModo` exige `secret_ref` segregado de homologação/teste (`HOMOLOG`/`TESTE`/`HML`/`SANDBOX`) em modo `homologacao` (proibindo fallback global ou referência `PROD`), mantendo intacta a trava `OMIE_LIBERAR_PRODUCAO`.
     - `calcularTotalCentavosOs` soma integralmente **todos** os itens de `ServicosPrestados` da OS.
     - `ehAusenciaConfirmadaOmie` distingue ausência confirmada no OMIE de timeout/rede/HTTP 5xx/429/auth (abortando inclusão em falha transitória para evitar duplicidade).
     - Reconciliação de OS, Projeto, Produto e Pedido de Venda preserva registros já existentes sem `Alterar*` implícito quando `permitir_atualizacao !== true`.
     - `assertDbOk` verifica explicitamente erros de banco em todas as operações de leitura/escrita.
2. **5 Modelos Oficiais Originais do OMIE preservados em `assets/omie-templates/` (`v46.30.01`):**
   - `Omie_Clientes_Fornecedores_v1_5_19.xlsx`, `Omie_Servicos_v1_1_0.xlsx`, `Omie_Pedido_Venda_v1_3_9.xlsx` (multi-seção), `Omie_Ordens_Servico_v1_3_2.xlsx`, `Omie_Pedido_Compra_v1_1_3.xlsx` (multi-seção, somente pedidos aprovados).
   - `Omie_Produtos_v1_9_9.xlsx` permanece pendente de carga manual (ou via API `/geral/produtos/`), sem inventar estrutura.

## 4. Restrições de segurança preservadas

- Zero alterações em produção, zero emissão de documentos fiscais, `OMIE_API_REAL_LIBERADA = false`, `OMIE_LIBERAR_PRODUCAO` bloqueado, PR #186 e PR #240 intactos.

## 5. Migrações aplicadas e pendentes

- **Aplicadas em produção:** nenhuma.
- **Prontas para aplicação exclusiva em `ewgest-restauracao-teste` (após autorização):**
  - `database/proposals/20261221_integracao_omie_equivalencias.sql` (rollback: `database/rollback/20261221_rollback_integracao_omie_equivalencias.sql`).
  - `database/proposals/20261221_integracao_omie_api_bidirecional.sql` (rollback: `database/rollback/20261221_rollback_integracao_omie_api_bidirecional.sql`).
  - `database/proposals/20261221_integridade_faturamento_obras_arquivadas.sql` (PR #240).

## 6. Testes executados e distinção Simulado/CI × OMIE Real

- **Validado localmente e no GitHub Actions (Node 22 + Playwright/Chromium + PostgreSQL 17):**
  - `scripts/test-omie-edge-guards.mjs` (segregação `secret_ref`, soma integral de OS, ausência vs timeout/5xx, `assertDbOk` e auditoria estática de `ewgest-omie/index.ts`).
  - `scripts/test-omie-api-postgres.sql` (PostgreSQL 17 real: execução como `service_role` com `SELECT/INSERT/UPDATE/EXECUTE` aprovados e `DELETE` negado; rollback completo 7 params sem apagar dados preexistentes + reaplicação limpa).
  - `scripts/test-omie-modelos-reais.mjs`, `scripts/test-omie-xlsx.mjs`, `scripts/test-omie-api-core.mjs`, `scripts/test-omie-pacote-browser.mjs`, `scripts/test-assets-integridade.mjs`, `scripts/test-regressoes.mjs`.
- **Pendente no ambiente real autorizado (ChatGPT / `ewgest-restauracao-teste` + Aplicativo Teste OMIE):**
  1. Aplicar `20261221_integracao_omie_equivalencias.sql` e `20261221_integracao_omie_api_bidirecional.sql` em `ewgest-restauracao-teste`.
  2. Reimplantar `ewgest-omie` (incluindo `guards.mjs`) em `ewgest-restauracao-teste`.
  3. Executar homologação real ponta a ponta contra o Aplicativo Teste do OMIE.

