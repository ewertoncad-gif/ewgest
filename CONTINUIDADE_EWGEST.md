# CONTINUIDADE_EWGEST.md — Estado Compartilhado do Projeto EWGEST

> **Última atualização:** 21/12/2026
> **Complementa** (sem substituir) `AGENTS.md`, `docs/HISTORICO_DESENVOLVIMENTO.md` e `docs/CONTINUIDADE_DESENVOLVIMENTO.md`.

---

## 1. Versão atual e identificação

- **Versão da interface (`app.html`):** `v46.29.96`
- **Branch de trabalho atual:** `gemini/omie-fluxo-planilhas-api` (criada a partir de `origin/main` em `50928fc`)
- **Último commit relevante na `main`:** `50928fc` (`OMIE: solicitar dados apenas após escolher a operação (#244)`)
- **PRs abertos paralelos (NÃO interferir sem alinhamento):**
  - **PR #240** (`gemini/fix-integridade-obra-reimportada` → `main`): proteção e auditoria de faturamentos em obras arquivadas e reimportadas (aguardando revisão/homologação).
  - **PR #186** (`DRAFT` — bloqueio de segurança preservado) e trilha de homologação GVG (**PRs #190–#220**).

## 2. Arquitetura do sistema

- **Frontend:** HTML/CSS/JS modular estático (`index.html`, `app.html`, `assets/*.js`, `assets/*.mjs`, `assets/*.css`), publicado via **Cloudflare Pages**, sem build framework obrigatório.
- **Backend / Banco de Dados:** **Supabase** (PostgreSQL + Auth + RLS + RPCs `SECURITY DEFINER` + Edge Functions em `supabase/functions/`).
- **Testes automatizados:** Node.js 22 + Playwright/Chromium (`scripts/test-*.mjs`) e PostgreSQL 17 descartável via GitHub Actions (`.github/workflows/*.yml`).
- **Divisão de responsabilidades EWGEST × OMIE:**
  - **EWGEST:** obras, esquadrias, tipologias, importação CEM, perfis/acessórios, necessidade de materiais, compras/recebimentos, estoque físico, transferências entre galpões, liberação/produção, expedição/romaneios, instalação, indicadores gerenciais, relatórios e custos operacionais.
  - **OMIE:** financeiro transacional oficial, documentos fiscais (NF-e/NFS-e), pagamentos e recebimentos financeiros.

## 3. Funcionalidades implementadas nesta entrega (Integração EWGEST × OMIE)

1. **Fluxo guiado em 5 etapas claras** (`assets/omie-integracao.js` + `assets/omie-integracao.css`):
   - Stepper visual (`1. Obra e método` → `2. Conferência` → `3. Validação` → `4. Planilha Excel / Envio API` → `5. Confirmação`).
   - Botão revisado para **"Conferir e seguir para próxima etapa"**, validando dados em memória e avançando suavemente para a geração/envio.
2. **Proteção contra travamentos ("bolinha girando infinita") e duplicidades:**
   - Helper `comTimeout` aplicado na carga da obra (15s por consulta / 20s global), na consulta real de demonstração (25s) e na geração de planilhas (20s).
   - Barra de progresso `#omieProcessBar` exibindo exatamente qual etapa está em processamento, erro acionável e botão **"Tentar novamente"** (`#omieBtnRetry`).
   - Trava anti-duplicidade (`state.exportBusy` / `state.syncBusy`) e caixa de confirmação efetiva `#omieConfirmBox` (nunca declara concluído sem confirmação real).
3. **Formatação padronizada brasileira (`assets/omie-xlsx.mjs` + `assets/omie-integracao.js`):**
   - `formatarCpfCnpj`, `formatarCep`, `formatarTelefoneBR`, `formatarMoedaBR` e `parseMoedaBR` aplicados na UI e normalizados tecnicamente para a API/XLSX do OMIE.
4. **Planilhas oficiais Excel ampliadas (sem inventar formatos):**
   - `carregarDadosObra()` agora carrega `ew_cem_obras_materiais`, `ew_perfis`, `ew_acessorios` e `ew_materiais_variacoes` (isolados por `empresa_id` e `obra_id`).
   - `montarLinhasOmie('produtos')` e `montarMateriaisNecessariosObra()` incluem **esquadrias + perfis de alumínio + acessórios** com códigos, descrições, quantidades necessárias, unidades, valores unitários/totais e NCM sugerido.
   - `gerarPlanilhaConferenciaOmie()` inclui a aba **`Materiais_Necessarios`**.
   - Painel de **arquivos separados exigidos pelo OMIE** (`resumirPacotePlanilhasOmie`) listando os 7 modelos oficiais (incluindo `Omie_Ordens_Servico_v1_3_2.xlsx` com `B6` e coluna `BF`).
5. **Correção do erro na integração automática via API OMIE:**
   - **Causa raiz identificada:** quando o Aplicativo Teste do OMIE ainda possui 0 clientes cadastrados, `ListarClientes` retorna HTTP 500 com `faultcode: "SOAP-ENV:Client-5113"` (`"Não existem registros para a página"`), o que antes gerava erro `502` tanto em `supabase/functions/ewgest-omie-consulta/consulta.mjs` quanto em `supabase/functions/ewgest-omie/index.ts`.
   - **Correções:**
     - `ewgest-omie-consulta/consulta.mjs` e `ewgest-omie/index.ts` agora tratam `Client-5113` ("Não existem registros") em consultas de listagem como retorno válido com `0 registros`.
     - `consultarDemoReal()` exibe a mensagem sanitizada retornada pela Edge Function (sem expor segredos) e oferece **Tentar novamente**.
     - `assets/omie-api-core.mjs`: adicionado endpoint `/geral/produtos/` (`buildPayloadProdutoOmie`) e `executarFluxoComRecuperacao()` para retomada segura de operações parcialmente concluídas sem duplicidade.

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

- `node scripts/test-assets-integridade.mjs` — **PASSOU** (`v46.29.96`, 38 assets validados, 121 arquivos livres de segredos).
- `node scripts/test-omie-consulta.mjs` — **PASSOU** (inclui tratamento de `SOAP-ENV:Client-5113` em aplicativo OMIE vazio retornando `200 OK` com `0` registros).
- `node scripts/test-omie-xlsx.mjs` — **PASSOU** (formatadores BR, exportação de esquadrias + perfis de alumínio + acessórios + materiais necessários, aba `Materiais_Necessarios`, resumo dos 7 arquivos oficiais separados).
- `node scripts/test-omie-api-core.mjs` — **PASSOU** (inclui `buildPayloadProdutoOmie`, bloqueio de `ExcluirProduto`, tradução de erros e `executarFluxoComRecuperacao` com checkpoint sem duplicidade).
- `node scripts/test-omie-integracao-browser.mjs` — **PASSOU** (Chromium: stepper 5 etapas, botão renomeado, formatação BR, confirmação efetiva, descarte automático pós-exportação e no encerramento de sessão, zero persistência em storage/Supabase, isolamento por empresa e mobile 375px).
- `node scripts/test-omie-api-browser.mjs` — **PASSOU** (Chromium: fluxo de API simulado e modo demonstração).
- `node scripts/test-diretoria-espelhos-browser.mjs` — **PASSOU** (Chromium: regressão painel da diretoria e espelhos).
- `node scripts/test-regressoes.mjs` — **PASSOU** (regressão geral do `app.html`).
- **GitHub Actions:** validado automaticamente no PR desta branch (inclui `omie-postgres`, `omie-xlsx-browser`, integridade e prévia Cloudflare Pages).

## 7. Problemas conhecidos e próximas prioridades

1. **Publicação em homologação das Edge Functions atualizadas:** após aprovação do PR, reimplantar `ewgest-omie-consulta` (para ativar a correção de `Client-5113` em aplicativo vazio) e, quando autorizado para homologação completa, implantar `ewgest-omie` com `OMIE_CREDENTIAL_KEY` e credenciais de Aplicativo Teste nos Supabase Secrets.
2. **Alinhar e homologar o PR #240** (integridade de faturamentos em obras arquivadas e reimportadas) antes de liberar qualquer sincronização real em produção (`OMIE_LIBERAR_PRODUCAO`).
3. **Homologação real dos nomes de campos de Projetos e Pedidos de Compra** com Aplicativo Teste OMIE.
