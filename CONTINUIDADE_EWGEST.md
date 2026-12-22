# CONTINUIDADE_EWGEST.md — Estado Compartilhado do Projeto EWGEST

> **Última atualização:** 22/12/2026
> **Complementa** (sem substituir) `AGENTS.md`, `docs/HISTORICO_DESENVOLVIMENTO.md` e `docs/CONTINUIDADE_DESENVOLVIMENTO.md`.

---

## 1. Versão atual e identificação

- **Versão da interface (`app.html`):** `v46.30.03` (branch `gemini/omie-tetos-vidros-ncm-sessao` → `main`)
- **Base anterior na `main`:** `f12db44` (`v46.30.02`, PRs #251–#260)
- **Homologação isolada (NÃO mesclar à `main`):** branch `homologacao/omie-teste` (`48b95c8`), publicada em `https://homologacao-omie-teste.ewgest.pages.dev/app.html` apontando exclusivamente para `ewgest-restauracao-teste` (`evvoqgkldmpesmyyivzt`).
- **Estado consolidado dos PRs paralelos:**
  - **PR #240** (`gemini/fix-integridade-obra-reimportada`, commit `90ade80`): revisão técnica concluída, 35/35 checks aprovados, aguardando homologação SQL controlada em base de teste (sem aplicar em produção).
  - **PR #186** (`DRAFT` — bloqueio de segurança preservado) e trilha de homologação GVG (**PRs #190–#220**).

## 2. Arquitetura do sistema

- **Frontend:** HTML/CSS/JS modular estático (`index.html`, `app.html`, `assets/*.js`, `assets/*.mjs`, `assets/*.css`, `assets/omie-templates/*.xlsx`), publicado via **Cloudflare Pages**, sem build framework obrigatório.
- **Backend / Banco de Dados:** **Supabase** (PostgreSQL + Auth + RLS + RPCs `SECURITY DEFINER` + Edge Functions em `supabase/functions/`).
- **Testes automatizados:** Node.js 22 + Playwright/Chromium (`scripts/test-*.mjs`) e PostgreSQL 17 descartável via GitHub Actions (`.github/workflows/*.yml`).
- **Divisão de responsabilidades EWGEST × OMIE:**
  - **EWGEST:** obras, esquadrias, tipologias, importação CEM, perfis/acessórios, vidros/insumos, necessidade de materiais, compras/recebimentos, estoque físico, transferências entre galpões, liberação/produção, expedição/romaneios, instalação, indicadores gerenciais, relatórios e tetos orçamentários operacionais.
  - **OMIE:** financeiro transacional oficial, documentos fiscais (NF-e/NFS-e), pagamentos e recebimentos financeiros.

## 3. Evolução consolidada (`v46.30.02` → `v46.30.03`)

1. **Integração de PRs #253–#260 na `main` (ChatGPT / colaborador):**
   - Passthrough ZIP otimizado para carregamento manual de `Omie_Produtos_v1_9_9.xlsx` sem estourar memória (`test-omie-produtos-grande.mjs`).
   - Proposta ACL de homologação (`database/proposals/20261221_omie_acl_homologacao.sql`), validação RLS da obra, preservação de rascunho de formulário na re-renderização, resumo `ew_obra_orcamento_niveis` na aba API e sincronização parcial por etapas com pendências detalhadas.
2. **Tetos Orçamentários por Categoria, Vidros/Outros Insumos e NCM Opcional de Sessão (`v46.30.03`):**
   - **Separação estrita Faturável × Tetos Orçamentários de Gastos (`assets/omie-xlsx.mjs` + `assets/omie-integracao.js`):**
     - `montarTetosOrcamentariosObra(ctx)` consolida `ew_obra_orcamento_niveis` (com fallback automático para `ew_obra_orcamento`: `aluminio`, `acessorios`, `vidros`, `outros`, `fabricacao`, `instalacao`), calculando previsto, realizado e saldo disponível sem jamais misturar tetos de gastos com receitas faturáveis ou gerar Contas a Pagar.
     - Resumo financeiro (`Faturável` vs `Tetos de gastos`) visível tanto na aba **Enviar diretamente ao OMIE** quanto na aba **Gerar planilha OMIE** (respeitando permissão `financeiro.consultar`).
     - Planilha de apoio `10_EWGEST_Necessidades_Materiais_e_Compras.xlsx` preserva integralmente as abas `sheet1`..`sheet7` e adiciona `sheet8` (`Tetos_Orcamentarios_Obra`) e `sheet9` (`Vidros_e_Outros_Insumos`), além de documentar no `Resumo_Obra_Projeto` e no `00_LEIA_ME_ORDEM_IMPORTACAO.txt` a limitação oficial do OMIE (ausência de planilha/endpoint para tetos orçamentários por categoria).
   - **NCM opcional em memória da sessão (`assets/omie-xlsx.mjs`, `assets/omie-integracao.js`, `docs/OMIE_NCM_E_TETOS_ORCAMENTARIOS.md`):**
     - Sem transformar o EWGEST em sistema fiscal e sem inventar NCM genérico: adicionados os campos opcionais voláteis `ncm_esquadrias_sessao`, `ncm_perfis_sessao` e `ncm_acessorios_sessao` (8 dígitos validados pelo contador) na seção recolhível do formulário de conferência e na Planilha Complementar Simplificada.
     - Prioridade mantida: NCM cadastrado no item/equivalência → NCM informado na sessão (`Confirmado na sessão`) → bloqueado (`Sem NCM confirmado`).
   - **Documentação técnica oficial:** criado `docs/OMIE_NCM_E_TETOS_ORCAMENTARIOS.md` detalhando obrigatoriedade fiscal no OMIE, fluxo de NCM, prevenção de duplicidades e alternativa compatível para tetos orçamentários.

## 4. Restrições de segurança preservadas

- Zero alterações em produção, zero emissão de documentos fiscais, `OMIE_API_REAL_LIBERADA = false` na `main`, `OMIE_LIBERAR_PRODUCAO` bloqueado, zero persistência de dados sensíveis/NCM de sessão em banco ou WebStorage, PR #186 e PR #240 intactos.
- CNPJ cadastral de teste da GVG (`48.284.233/0001-90`) utilizado exclusivamente em fixtures sintéticos de validação cadastral, sem emissão fiscal.

## 5. Migrações aplicadas e pendentes

- **Aplicadas em produção:** nenhuma.
- **Aplicadas em `ewgest-restauracao-teste` (homologação):**
  - `20261221_integracao_omie_equivalencias.sql` e `20261221_integracao_omie_api_bidirecional.sql` + Edge Functions `ewgest-omie` e `ewgest-omie-consulta` + 3 Secrets OMIE de homologação.
- **Pendentes de aplicação controlada em homologação (quando autorizado):**
  - `database/proposals/20261221_omie_acl_homologacao.sql` (conforme roteiro de homologação) e `database/proposals/20261221_integridade_faturamento_obras_arquivadas.sql` (PR #240).

## 6. Testes executados e distinção Simulado/CI × OMIE Real

- **Validado localmente e no GitHub Actions (Node 22 + Playwright/Chromium + PostgreSQL 17):**
  - `scripts/test-omie-tetos-ncm.mjs` (novo: tetos orçamentários via níveis e fallback `ew_obra_orcamento`, abas `Tetos_Orcamentarios_Obra` e `Vidros_e_Outros_Insumos`, NCM opcional de sessão vs cadastrado, CNPJ cadastral de teste `48.284.233/0001-90`).
  - `scripts/test-omie-produtos-grande.mjs`, `scripts/test-omie-edge-guards.mjs`, `scripts/test-omie-modelos-reais.mjs`, `scripts/test-omie-xlsx.mjs`, `scripts/test-omie-api-core.mjs`, `scripts/test-omie-integracao-browser.mjs`, `scripts/test-omie-pacote-browser.mjs`, `scripts/test-omie-api-browser.mjs`, `scripts/test-omie-api-postgres.sql`, `scripts/test-assets-integridade.mjs`, `scripts/test-regressoes.mjs`.
- **Pendente de validação real no Aplicativo Teste do OMIE (ambiente de homologação isolado):**
  1. Atualizar a branch isolada `homologacao/omie-teste` (sem mesclar à `main`) caso deseje testar `v46.30.03` na prévia isolada `https://homologacao-omie-teste.ewgest.pages.dev/app.html`.
  2. Executar teste real ponta a ponta com credenciais do Aplicativo Teste OMIE (cliente, projeto, produtos com NCM validado, pedido de venda e OS sem emissão fiscal) e conferir os registros no painel do OMIE.
  3. Homologar a carga manual do arquivo oficial `Omie_Produtos_v1_9_9.xlsx` com NCMs validados pela contabilidade.
