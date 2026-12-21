# CONTINUIDADE_EWGEST.md — Estado Compartilhado do Projeto EWGEST

> **Última atualização:** 21/12/2026
> **Complementa** (sem substituir) `AGENTS.md`, `docs/HISTORICO_DESENVOLVIMENTO.md` e `docs/CONTINUIDADE_DESENVOLVIMENTO.md`.

---

## 1. Versão atual e identificação

- **Versão da interface (`app.html`):** `v46.30.00` (branch `gemini/omie-v463000-split01-excel-api` → `main`)
- **Base anterior na `main`:** `25f962a` (`v46.29.99`, PR #248)
- **Estado consolidado dos PRs paralelos:**
  - **PR #240** (`gemini/fix-integridade-obra-reimportada`, commit `90ade80`): revisão técnica concluída, 35/35 checks aprovados, aguardando homologação SQL controlada em base de teste (sem aplicar em produção).
  - **PR #246** e **PR #239**: superados pela trilha integrada na `main` (`v46.29.99` / `v46.30.00`).
  - **PR #186** (`DRAFT` — bloqueio de segurança preservado) e trilha de homologação GVG (**PRs #190–#220**).

## 2. Arquitetura do sistema

- **Frontend:** HTML/CSS/JS modular estático (`index.html`, `app.html`, `assets/*.js`, `assets/*.mjs`, `assets/*.css`), publicado via **Cloudflare Pages**, sem build framework obrigatório.
- **Backend / Banco de Dados:** **Supabase** (PostgreSQL + Auth + RLS + RPCs `SECURITY DEFINER` + Edge Functions em `supabase/functions/`).
- **Testes automatizados:** Node.js 22 + Playwright/Chromium (`scripts/test-*.mjs`) e PostgreSQL 17 descartável via GitHub Actions (`.github/workflows/*.yml`).
- **Divisão de responsabilidades EWGEST × OMIE:**
  - **EWGEST:** obras, esquadrias, tipologias, importação CEM, perfis/acessórios, necessidade de materiais, compras/recebimentos, estoque físico, transferências entre galpões, liberação/produção, expedição/romaneios, instalação, indicadores gerenciais, relatórios e custos operacionais.
  - **OMIE:** financeiro transacional oficial, documentos fiscais (NF-e/NFS-e), pagamentos e recebimentos financeiros.

## 3. Funcionalidades implementadas nesta entrega (`v46.30.00`)

1. **Correção definitiva das tipologias moduláveis — `SPLIT01` (`SPLITNATV02` na obra `ESSENCE`) e todas as famílias moduláveis (`app.html`):**
   - `normalizarDescricaoEquivalente`, `modulacaoMesmaDescricao`, `quantidadeModulosExpressa` e `descricaoComparacaoComModulosN` agora normalizam pontuação, acentuação, espaços e a posição da quantidade de módulos (`MODULOS 4` ↔ `4 MÓDULOS`), vinculando automaticamente correspondências inequívocas e reutilizando a modulação existente sem propor criação de nova variação.
   - Ambiguidades reais ou modulações inexistentes (ex.: `6 MÓDULOS` quando só existe `4 MÓDULOS`) continuam exigindo confirmação manual.
2. **Integração por Planilhas Excel + Pacote ZIP corrigidos a partir do teste manual `TESTE-TREINAMENTO` (`assets/omie-xlsx.mjs`, `assets/omie-integracao.js`):**
   - **Perda do CPF no ZIP corrigida:** `sincronizarFormularioEmMemoria()` captura os dados preenchidos na tela (CPF/CNPJ, conta corrente, categorias, etc.) antes de qualquer download individual, conferência ou ZIP, sem apagar a memória antes do ZIP.
   - **Barras planejadas CEM vs. Cortes de perfis:** `carregarDadosObra` agora carrega `barras_planejadas`, `comprimento_total_m`, `unidade_embalagem` e `ew_estoque_obras_movimentos`. Perfis separam explicitamente `Cortes Previstos (CEM)`, `Metros Previstos`, `Barras Planejadas CEM`, `Recebido (Estoque)` e `Saldo Pendente Compra` — **nunca** inferindo barras a partir de cortes quando não há plano de barras do CEM.
   - **Arredondamento exato em centavos + Agrupamento de OS/Pedido de Venda:** todas as esquadrias de instalação da obra compartilham 1 único `codigo_integracao` de OS (`EWOS-...`) com `codigo_integracao_item` individual (`EWIT-...`), sem divergência de centavos entre Excel, API e EWGEST.
   - **Identificadores únicos por obra e zero classificação fiscal presumida:** códigos de esquadria sem equivalência confirmada são escopados por obra (`<COD_OBRA>-<COD_ESQ>`), preservando o código visível original; removida a presunção automática de origem `'0 - Nacional'` e mantido bloqueio contra NCM genérico.
   - **Modelos oficiais OMIE:** o repositório ainda não contém os binários `.xlsx` proprietários do OMIE (nenhum formato é inventado); sem upload do modelo oficial, o ZIP gera arquivos de conferência claramente sinalizados como `_Conferencia.xlsx` e, quando o usuário carrega o modelo oficial na sessão, injeta preservando 100% da estrutura protegida do OMIE.
3. **Integração Direta via API OMIE com Lock Distribuído no Postgres (`supabase/functions/ewgest-omie/index.ts`, `assets/omie-api-core.mjs`):**
   - `adquirirLockDistribuido` usa `ew_omie_vinculos` no Postgres (`status = 'em_processamento'`, TTL 45s) para bloquear concorrência **entre diferentes instâncias** da Edge Function.
   - Reenvios idempotentes preservam registros já sincronizados sem sobrescrevê-los indevidamente (`preservado_sem_sobrescrita: true`, só executando `Alterar*` quando `permitir_atualizacao === true`).
   - Fluxo completo de 6 etapas (Cliente, Projeto, Produtos com NCM confirmado, Pedido de Venda etapa 10, OS etapa 10, Retorno OMIE → EWGEST) com conferência unificada e retomada sem duplicidade.
5. **Correção do erro na integração automática via API OMIE:**
   - **Causa raiz identificada:** quando o Aplicativo Teste do OMIE ainda possui 0 clientes cadastrados, `ListarClientes` retorna HTTP 500 com `faultcode: "SOAP-ENV:Client-5113"` (`"Não existem registros para a página"`), o que antes gerava erro `502` tanto em `supabase/functions/ewgest-omie-consulta/consulta.mjs` quanto em `supabase/functions/ewgest-omie/index.ts`.
   - **Correções:**
     - `ewgest-omie-consulta/consulta.mjs` e `ewgest-omie/index.ts` agora tratam `Client-5113` ("Não existem registros") em consultas de listagem como retorno válido com `0 registros`.
     - `consultarDemoReal()` exibe a mensagem sanitizada retornada pela Edge Function (sem expor segredos) e oferece **Tentar novamente** com cancelamento real via `AbortController`.
     - `assets/omie-api-core.mjs`: adicionado endpoint `/geral/produtos/` (`buildPayloadProdutoOmie` exigindo NCM confirmado) e `executarFluxoComRecuperacao()` para retomada segura de operações parcialmente concluídas sem duplicidade.

## 4. Decisões técnicas importantes e restrições de segurança

- **Zero persistência de dados sensíveis no navegador ou Supabase (planilhas):** CNPJ/CPF, conta corrente, e-mail, telefone, endereço e modelos `.xlsx` ficam exclusivamente em memória volátil e são descartados automaticamente após exportação e ao encerrar a sessão (`logout`, `limpar`, `pagehide`, `beforeunload`).
- **Credenciais da API OMIE:** exclusivamente no backend (Supabase Secrets / AES-256-GCM em `ewgest-omie`), nunca no frontend, GitHub, logs ou mensagens de erro.
- **Bloqueios operacionais preservados:**
  - `OMIE_API_REAL_LIBERADA = false` na publicação de demonstração (envio real desabilitado até homologação).
  - Trava fiscal permanente contra `Faturar*`, `Excluir*`, `Lancar*`, `Cancelar*`, `IncluirContaReceber/Pagar`.
  - Trava `OMIE_LIBERAR_PRODUCAO` na Edge Function `ewgest-omie` bloqueando produção (`423 bloqueado_integridade`) até resolução do alerta de integridade (PR #240).
  - Nenhuma alteração em produção, permissões ou credenciais sem autorização explícita.

## 5. Migrações aplicadas e pendentes

- **Aplicadas em produção nesta etapa:** nenhuma.
- **Propostas versionadas pendentes de homologação (NÃO aplicadas em produção):**
  - `database/proposals/20261221_integracao_omie_equivalencias.sql` (permissões, parâmetros técnicos, equivalências e log técnico sem valor financeiro).
  - `database/proposals/20261221_integracao_omie_api_bidirecional.sql` (conexão segura por empresa, vínculos, espelho de pedidos de compra, OS e histórico).
  - `database/proposals/20261221_integridade_faturamento_obras_arquivadas.sql` (no PR #240, com rollback em `database/rollback/20261221_rollback_integridade_faturamento_obras_arquivadas.sql`).

## 6. Testes executados e resultados

Executados localmente na branch `gemini/omie-fluxo-planilhas-api` (Node 22 + Playwright/Chromium):

- `node scripts/test-assets-integridade.mjs` — **PASSOU** (`v46.29.97`, 38 assets validados, 121 arquivos livres de segredos).
- `node scripts/test-omie-consulta.mjs` — **PASSOU** (inclui tratamento de `SOAP-ENV:Client-5113` em aplicativo OMIE vazio retornando `200 OK` com `0` registros).
- `node scripts/test-omie-xlsx.mjs` — **PASSOU** (formatadores BR, ausência de NCM genérico automático, priorização de NCM cadastrado, sinalização de pendência fiscal, separação catálogo vs. quantidades da obra, aba `Materiais_Necessarios`, resumo dos 7 arquivos oficiais separados).
- `node scripts/test-omie-api-core.mjs` — **PASSOU** (inclui `buildPayloadProdutoOmie` exigindo NCM confirmado, bloqueio de `ExcluirProduto`, tradução de erros e `executarFluxoComRecuperacao` em ciclo completo sem duplicidade).
- `node scripts/test-omie-integracao-browser.mjs` — **PASSOU** (Chromium: stepper 5 etapas, botão renomeado, formatação BR, confirmação efetiva, descarte automático pós-exportação e no encerramento de sessão, zero persistência em storage/Supabase, isolamento por empresa e mobile 375px).
- `node scripts/test-omie-api-browser.mjs` — **PASSOU** (Chromium: fluxo de API simulado, modo demonstração e mobile 375px).
- `node scripts/test-diretoria-espelhos-browser.mjs` — **PASSOU** (Chromium: regressão painel da diretoria e espelhos, desktop 1366px e mobile 375px).
- `node scripts/test-regressoes.mjs` — **PASSOU** (regressão geral completa do `app.html` em `v46.29.97`).
- **GitHub Actions:** 38/38 checks aprovados no PR #245 (inclui `omie-postgres`, `omie-xlsx-browser`, `integridade-seguranca`, `rls`, `permissoes` e prévia `Cloudflare Pages`).

## 7. Problemas conhecidos e próximas prioridades

1. **Reimplantação das Edge Functions no Supabase de homologação (ação manual no ambiente autorizado, pois o VM remoto não possui `supabase` CLI/credenciais):**
   - `supabase functions deploy ewgest-omie-consulta --project-ref <REF_HOMOLOGACAO>` (ativa a correção do erro `Client-5113` em aplicativo OMIE vazio).
   - `supabase functions deploy ewgest-omie --project-ref <REF_HOMOLOGACAO>` com `OMIE_CREDENTIAL_KEY` e credenciais do Aplicativo Teste nos Supabase Secrets (sem `OMIE_LIBERAR_PRODUCAO`).
2. **Homologar e integrar o PR #240** (integridade de faturamentos em obras arquivadas e reimportadas) antes de liberar qualquer sincronização real em produção (`OMIE_LIBERAR_PRODUCAO`).
3. **Validação manual em homologação com Aplicativo Teste OMIE real** (conferir nomes de campos de Projetos e Pedidos de Compra com credenciais de teste no backend).

