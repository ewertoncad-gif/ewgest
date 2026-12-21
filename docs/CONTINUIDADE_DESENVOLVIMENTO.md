# EWGEST — Mapa Compartilhado de Continuidade (ChatGPT + Gemini)

> **Data da atualização:** 20/12/2026 · **Versão da interface (`main`):** `v46.29.96`.
> Referência operacional compartilhada para que **ChatGPT**, **Gemini (Antigravity)** e o proprietário retomem qualquer tarefa com estado real, sem retrabalho e sem conflitos.

---

## 1. Regras de trabalho paralelo entre agentes

1. **Branches isoladas:**
   - **Gemini (Antigravity):** sempre usar prefixo `gemini/<tema>`.
   - **ChatGPT:** usar `feature/<tema>`, `fix/<tema>` ou branch acordada na issue.
   - Nunca fazer push ou alterar a branch de outro agente sem solicitação explícita.
2. **Proteção de produção e segurança:**
   - Nunca alterar banco de produção (`ewgest-producao`), credenciais, visibilidade do repositório, logs de backup ou publicar versões sem autorização explícita.
   - Preservar integralmente logins operacionais, históricos, auditoria, permissões por flags e o **bloqueio de segurança do PR #186**.
   - Toda nova mudança SQL deve ser versionada em `database/proposals/` ou `supabase/migrations/` com rollback e testada em PostgreSQL descartável no CI antes de qualquer aplicação.
3. **Execução de testes:**
   - **Locais (Node 22 + Playwright/Chromium):** `node scripts/test-regressoes.mjs`, `node scripts/test-assets-integridade.mjs`, `node scripts/test-diretoria-espelhos-browser.mjs` e demais `scripts/test-*.mjs`.
   - **PostgreSQL 17 / concorrência / PostgREST:** executados automaticamente via GitHub Actions nos PRs (com `paths:`, `concurrency` e `workflow_dispatch:` configurados no PR `#233`).

---

## 2. Entregas consolidadas em 20/12/2026

| PR | Branch | Resumo do que foi entregue | Estado |
|---|---|---|---|
| **#232** | `gemini/seguranca-docs-workflows` | Remoção do workflow legado `ativar-saidas-producao.yml`, sanitização de `docs/NIVEIS_ACESSO_V4620.md`, correção definitiva de `verificar-publicacao.yml` (issue `#59`) e criação de `docs/PROCEDIMENTO_ROTACAO_CREDENCIAIS_E_BACKUPS.md`. | **Integrado e publicado** (`cb95fa1`) |
| **#233** | `gemini/otimizacao-ci-workflows` | Otimização de 32 workflows de CI com `paths:`/`paths-ignore:`, `concurrency: cancel-in-progress: true`, `workflow_dispatch:` e `permissions: contents: read` (economia de ~80% de minutos de CI, viabilizando repositório privado). | **Integrado** (`9f9dded`) |
| **#234** | `gemini/desbloquear-testes-assets-seguranca` | Correção dos asserts rígidos de `?v=` em `test-relatorios-v4616.mjs` e `test-relatorios-romaneios-v4617.mjs`, criação de `scripts/test-assets-integridade.mjs` e workflow `verificar-integridade-assets-seguranca.yml`. | **Integrado** (`d9a6215`) |
| **#235** | `gemini/diretoria-espelhos` | Conclusão do escopo do PR `#224` (Issue `#223`): painel da diretoria no celular (375px), filtros por obra e galpões, espelhos Excel (`assets/espelho.mjs`) com correção para BRL negativo/nulo/resumo vazio e nova suíte Chromium integrada ao CI (`scripts/test-diretoria-espelhos-browser.mjs`). | **Integrado e publicado** (`9803bc1`) |
| **#236** | `gemini/cem-pendencias-tipologias-modulacoes` | Equivalência de código+descrição, identificação automática de modulação única em famílias múltiplas (`SPLITNATV02`, `EA2`/`EA5` da `ESSENCE`), vínculo direto em 1 clique, bloqueio anti-duplicidade e proposta SQL versionada (`20261220_tipologia_cem_equivalencia_modulacoes.sql` — não aplicada em produção) + testes SQL no CI. | **Em validação / integração controlada** |

---

### 2.1. Entrega OMIE — 21/12/2026

- PR #241 consolidado sobre `main`: reúne #238 (planilha oficial, dados sensíveis exclusivamente em memória), #239 (API simulada), correções do modelo original v1.3.2 e trava de demonstração `OMIE_API_REAL_LIBERADA = false`. Validação integral de CI pendente para publicação autorizada pelo proprietário.
- Edge Function não publicada, SQL apenas proposto, produção real OMIE bloqueada. Importação no OMIE ainda exige credenciais de teste e homologação. PR #240 permanece separado para auditoria do faturamento de obras reimportadas.
- Não duplicar implementação em outra branch; usar #241 como candidato consolidado.

## 3. Inventário de Issues e PRs antigos (nenhuma funcionalidade pendente descartada)

### 3.1. Issues antigas já efetivamente entregues na `main` (candidatas a fechamento pelo proprietário)
- **#22** (`NUMBARRAS/BARRA` CEM como necessidade da obra) — entregue em `supabase/migrations/20261121004257_cem_barras_planejadas_por_obra_20261121.sql` e `app.html`.
- **#31** (Menu, Recebimento, Estoque, Financeiro, Cadastros — v45.1) — entregue e publicada no PR `#32`.
- **#34** (Estoque físico de vidros e outros insumos — v45.2) — entregue e publicada no PR `#36`.
- **#38** (Recebimento GN096, estorno e entrega à produção — v45.3) — entregue e publicada no PR `#39`.
- **#53, #55, #57, #83** (Composição de expedição marco/folhas, M² proporcional e faturamento parcial) — entregues em `assets/composicao-expedicao-core.mjs`, `app.html` e validadas por `test-composicao-expedicao.mjs` e `test-composicao-browser.mjs`.
- **#59** (`verificar-publicacao.yml` com versões antigas) — resolvida no PR `#232` (smoke verde na `main`).
- **#61** (Data do faturamento automática com `todayLocal()` e `.finPrice` em BRL com `inputmode="decimal"`) — entregue em `app.html` (`finBillingDate`, `finPrecoFormatar`, `finPrecoValor`).
- **#63** (Categorias, precificação por m² e histórico imutável) — entregue em `assets/precificacao-importacao.js` e `assets/precificacao-core.js` (homologação staging completa segue vinculada à trilha de staging Supabase).
- **#77, #88, #90** (Compras v46.21–46.29: solicitação, cotação Excel, pedidos, grupos de compra e locais independentes) — entregues em `assets/compras-estoque.js`, `assets/compras-cotacao-xlsx.mjs` e validadas nos testes Chromium e concorrência PostgreSQL.
- **#223** (Consulta da diretoria e espelhos de conferência) — concluída e fechada pelo PR `#235`.

### 3.2. PRs antigos superados (candidatos a encerramento pelo proprietário sem perda de código)
- **#139** (`ferramentas-ocorrencias-v46-29-56`, `CONFLICTING`): superado pelo módulo já integrado e evoluído na `main` em `assets/rh-ferramentas.js` (ocorrências, indicadores de manutenção e etiquetas QR).
- **#224** (`feature/diretoria-espelhos`, `DRAFT`): concluído com correções e testes de CI via PR `#235` (integrado na `main`).

### 3.3. Issues e PRs com pendências reais (PRESERVAR — NÃO descartar)
- **PR #186** (`homologacao-numeracao-romaneios-integrada`, `DRAFT`) — **BLOQUEIO DE SEGURANÇA PRESERVADO:** script de numeração/expedição com ensaio pendente em ambiente PostgreSQL/homologação isolado; não mesclar nem aplicar sem validação completa.
- **Issue #189** e trilha de homologação GVG (**PRs #190–#220**, consolidados no candidato **#219** e prévia isolada **#220 — NÃO MESCLAR**): abrangem endpoints documentais, manutenção paginada, cadastro fiscal multiemissor, painel de conciliação e piloto isolado. Dependem de um projeto Supabase de homologação schema-only (sem dados reais de produção) com paridade confirmada via `scripts/comparar-catalogos-homologacao.mjs`.
- **Issue #82** (Homologação de desempenho e integridade para 10 obras grandes e 5 usuários simultâneos): pendente de execução de carga em ambiente de homologação sincronizado.

---

## 4. Pendências de infraestrutura e governança (ação exclusiva do proprietário)
1. Executar em janela controlada o roteiro de `docs/PROCEDIMENTO_ROTACAO_CREDENCIAIS_E_BACKUPS.md` (rotação de `SUPABASE_DB_PASSWORD`, chaves administrativas do Supabase, `BACKUP_PASSPHRASE`, conferência manual de webhooks/tokens/roles, transição do repositório para privado e migração de backups para bucket privado).
2. Ativar *Branch Protection* na `main` e criar *GitHub Environment* `producao` com aprovador obrigatório.
3. Decidir a janela de aplicação da proposta SQL versionada `database/proposals/20261220_tipologia_cem_equivalencia_modulacoes.sql` após ensaio em ambiente de homologação (o frontend do PR `#236` já opera de forma retrocompatível sem depender dela).
4. Reconciliar o ambiente Supabase de homologação (schema-only + seed sintético, sem dados reais de produção) para destravar a Issue `#189`, o PR `#186` e a Issue `#82`.
