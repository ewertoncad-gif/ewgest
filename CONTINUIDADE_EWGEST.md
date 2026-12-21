# CONTINUIDADE_EWGEST.md — Estado Compartilhado do Projeto EWGEST

> **Última atualização:** 21/12/2026
> **Complementa** (sem substituir) `AGENTS.md`, `docs/HISTORICO_DESENVOLVIMENTO.md` e `docs/CONTINUIDADE_DESENVOLVIMENTO.md`.

---

## 1. Versão atual e identificação

- **Versão da interface (`app.html`):** `v46.30.01` (branch `gemini/omie-modelos-oficiais-e-lock-atomico` → `main`)
- **Base anterior na `main`:** `8955b5f` (`v46.30.00`, PR #249)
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

## 3. Funcionalidades implementadas nesta entrega (`v46.30.01`)

1. **5 Modelos Oficiais Originais do OMIE incorporados em `assets/omie-templates/` com auto-carga na interface (`assets/omie-xlsx.mjs`, `assets/omie-integracao.js`):**
   - `Omie_Clientes_Fornecedores_v1_5_19.xlsx` (`01_Omie_Clientes_Fornecedores`)
   - `Omie_Servicos_v1_1_0.xlsx` (`03_Omie_Servicos_Instalacao`)
   - `Omie_Pedido_Venda_v1_3_9.xlsx` (`04_Omie_Pedido_Venda_Fabricacao` — **injeção multi-seção**: cabeçalho na R7, cenário fiscal na R12 preservado, linhas `limite` R8/R13/R18 intactas, itens na R22+ com numeração `# Item`)
   - `Omie_Ordens_Servico_v1_3_2.xlsx` (`05_Omie_Ordens_Servico_Instalacao` — itens agrupados sob 1 único código de integração da obra)
   - `Omie_Pedido_Compra_v1_1_3.xlsx` (`06_Omie_Pedido_Compra_Aprovados` — **injeção multi-seção**: cabeçalho na R7, frete R12 e linhas `limite` R8/R13 intactas, itens na R17+, exportando **somente** pedidos efetivamente aprovados, nunca rascunhos nem necessidades de materiais)
   - Todos preservam 100% das abas ocultas (`Config`), proteções (`<sheetProtection>`), estilos e validações originais, com download individual e pacote completo em ZIP (`01` a `10` + `00_LEIA_ME_ORDEM_IMPORTACAO.txt`).
   - **Pendência explícita (sem inventar formato):** `Omie_Produtos_v1_9_9.xlsx` não pôde ser anexado por exceder o limite de tamanho da plataforma; segue sinalizado claramente na interface e no ZIP com opção de carga manual ou envio via API (`/geral/produtos/`).
2. **Correções de todos os bloqueios da revisão do ChatGPT no PR #249 (SQL + Edge Function + Rollbacks):**
   - `database/proposals/20261221_integracao_omie_api_bidirecional.sql`: expandidos os CHECKs de `ew_omie_vinculos` para incluir `'produto'`, `'pedido_venda'` e `'em_processamento'`; criada a RPC atômica `public.ew_omie_adquirir_lock_distribuido` (`INSERT ... ON CONFLICT DO UPDATE ... WHERE`) com exclusão mútua real no PostgreSQL.
   - `database/proposals/20261221_integracao_omie_equivalencias.sql`: removidos defaults fiscais presumidos (`ncm_esquadria_padrao` e `origem_mercadoria_padrao` agora iniciam vazios `''`); incluídos `'servicos'` e `'pedido_compra'` no log técnico de exportações.
   - `supabase/functions/ewgest-omie/index.ts`: `adquirirLockDistribuido` passa a invocar `admin.rpc('ew_omie_adquirir_lock_distribuido', ...)` com proteção em `enviar_pedido_venda` e `enviar_ordem_servico`, liberação em erro e preservação sem sobrescrita em reenvios.
   - Criados os rollbacks versionados `database/rollback/20261221_rollback_integracao_omie_equivalencias.sql` e `database/rollback/20261221_rollback_integracao_omie_api_bidirecional.sql`.

## 4. Decisões técnicas importantes e restrições de segurança

- **Zero persistência de dados sensíveis no navegador ou Supabase (planilhas):** CNPJ/CPF, conta corrente, e-mail, telefone, endereço ficam exclusivamente em memória volátil e são descartados automaticamente após exportação e ao encerrar a sessão.
- **Credenciais da API OMIE:** exclusivamente no backend (Supabase Secrets / AES-256-GCM em `ewgest-omie`), nunca no frontend, GitHub, logs ou mensagens de erro.
- **Bloqueios operacionais preservados:**
  - `OMIE_API_REAL_LIBERADA = false` na publicação de demonstração (envio real desabilitado até conclusão da homologação SQL + Aplicativo Teste).
  - Trava fiscal permanente contra `Faturar*`, `Excluir*`, `Lancar*`, `Cancelar*`, `IncluirContaReceber/Pagar`.
  - Trava `OMIE_LIBERAR_PRODUCAO` na Edge Function `ewgest-omie` bloqueando produção (`423 bloqueado_integridade`) até resolução do alerta de integridade (PR #240).
  - Nenhuma alteração em produção, permissões ou credenciais sem autorização explícita.

## 5. Migrações aplicadas e pendentes

- **Aplicadas em produção nesta etapa:** nenhuma.
- **Propostas versionadas prontas para aplicação em `ewgest-restauracao-teste` (NÃO aplicadas em produção):**
  - `database/proposals/20261221_integracao_omie_equivalencias.sql` (rollback: `database/rollback/20261221_rollback_integracao_omie_equivalencias.sql`).
  - `database/proposals/20261221_integracao_omie_api_bidirecional.sql` (rollback: `database/rollback/20261221_rollback_integracao_omie_api_bidirecional.sql`).
  - `database/proposals/20261221_integridade_faturamento_obras_arquivadas.sql` (PR #240; rollback: `database/rollback/20261221_rollback_integridade_faturamento_obras_arquivadas.sql`).

## 6. Testes executados e distinção Simulado/CI × OMIE Real

- **Validado localmente e no GitHub Actions (Node 22 + Playwright/Chromium + PostgreSQL 17):**
  - `scripts/test-omie-modelos-reais.mjs`: injeção, reabertura e conferência célula por célula nos **5 modelos oficiais reais** em `assets/omie-templates/` (incluindo layouts multi-seção PV/PC, proteção, aba `Config`, linhas `limite`), ZIP completo e paridade exata em centavos Excel ↔ API.
  - `scripts/test-omie-xlsx.mjs`, `scripts/test-omie-api-core.mjs`, `scripts/test-assets-integridade.mjs`, `scripts/test-regressoes.mjs`, `scripts/test-split-tipologias.mjs`.
  - `scripts/test-omie-api-postgres.sql` (PostgreSQL 17 real no CI): valida novos CHECKs (`produto`, `pedido_venda`, `em_processamento`), exclusão mútua atômica de `ew_omie_adquirir_lock_distribuido` e ausência de defaults fiscais presumidos.
- **Pendente de execução no ambiente real autorizado (ChatGPT / Supabase Homologação + Aplicativo Teste OMIE):**
  - Aplicar as 2 propostas SQL em `ewgest-restauracao-teste` (na ordem `equivalencias` → `api_bidirecional`).
  - Reimplantar `ewgest-omie` (v2) em `ewgest-restauracao-teste` para ativar o lock atômico via RPC.
  - Executar envio real de ponta a ponta contra o Aplicativo Teste do OMIE e consultar retorno.

## 7. Próximas prioridades

1. **Ação do ChatGPT no Supabase de homologação (`ewgest-restauracao-teste`):** aplicar as duas propostas SQL corrigidas + reimplantar `ewgest-omie` + executar teste real contra o Aplicativo Teste do OMIE.
2. **Modelo oficial `Omie_Produtos_v1_9_9.xlsx`:** quando disponibilizado em tamanho compatível (ou via upload manual na sessão), incorporar em `assets/omie-templates/` sem alterar o motor.
3. **Homologar e integrar o PR #240** antes de qualquer liberação de escrita em produção (`OMIE_LIBERAR_PRODUCAO`).

