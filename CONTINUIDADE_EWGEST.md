# CONTINUIDADE_EWGEST.md — Estado Compartilhado do Projeto EWGEST

> **Última atualização:** 21/12/2026
> **Complementa** (sem substituir) `AGENTS.md`, `docs/HISTORICO_DESENVOLVIMENTO.md` e `docs/CONTINUIDADE_DESENVOLVIMENTO.md`.

---

## 1. Versão atual e identificação

- **Versão da interface (`app.html`):** `v46.29.99` (branch `gemini/omie-api-completa-v462999` → `main`)
- **Base anterior na `main`:** `34a4f95` (`v46.29.98`, PR #247, pacote completo de planilhas + ZIP)
- **Estado consolidado dos PRs paralelos:**
  - **PR #246** (`gemini/omie-idempotencia-homologacao`): consolidado integralmente nesta entrega (`v46.29.99`), somado a Produtos (`/geral/produtos/`), Pedido de Venda (`/produtos/pedido/`), Retorno OMIE → EWGEST (`consultar_situacao_faturamentos`) e lock de concorrência (`inFlightLocks`).
  - **PR #240** (`gemini/fix-integridade-obra-reimportada`, commit `90ade80`): revisão técnica concluída, 35/35 checks aprovados, aguardando homologação SQL controlada em base de teste (sem aplicar em produção).
  - **PR #239**: superado pela trilha integrada na `main` (#241–#247 + `v46.29.99`).
  - **PR #186** (`DRAFT` — bloqueio de segurança preservado) e trilha de homologação GVG (**PRs #190–#220**).

## 2. Arquitetura do sistema

- **Frontend:** HTML/CSS/JS modular estático (`index.html`, `app.html`, `assets/*.js`, `assets/*.mjs`, `assets/*.css`), publicado via **Cloudflare Pages**, sem build framework obrigatório.
- **Backend / Banco de Dados:** **Supabase** (PostgreSQL + Auth + RLS + RPCs `SECURITY DEFINER` + Edge Functions em `supabase/functions/`).
- **Testes automatizados:** Node.js 22 + Playwright/Chromium (`scripts/test-*.mjs`) e PostgreSQL 17 descartável via GitHub Actions (`.github/workflows/*.yml`).
- **Divisão de responsabilidades EWGEST × OMIE:**
  - **EWGEST:** obras, esquadrias, tipologias, importação CEM, perfis/acessórios, necessidade de materiais, compras/recebimentos, estoque físico, transferências entre galpões, liberação/produção, expedição/romaneios, instalação, indicadores gerenciais, relatórios e custos operacionais.
  - **OMIE:** financeiro transacional oficial, documentos fiscais (NF-e/NFS-e), pagamentos e recebimentos financeiros.

## 3. Funcionalidades implementadas nesta entrega (Integração EWGEST × OMIE — v46.29.98)

1. **Pacote completo da obra na ordem oficial de importação no OMIE + Download ZIP (`assets/omie-xlsx.mjs`, `assets/omie-integracao.js`):**
   - Ao selecionar a obra e abrir a aba Planilhas, a tela apresenta diretamente a tabela **`Pacote completo da obra — ordem oficial de importação no OMIE`** (`01` a `08`) com finalidade, natureza comercial/fiscal, contagem de linhas, download individual `.xlsx` e botão **"Baixar pacote completo da obra (.zip)"** (incluindo `00_LEIA_ME_ORDEM_IMPORTACAO.txt`):
     - `01_Omie_Clientes_Fornecedores`: cliente da obra e fornecedores vinculados.
     - `02_Omie_Produtos_Catalogo`: catálogo de esquadrias, perfis de alumínio e acessórios (sem misturar quantidades da obra e sem NCM genérico automático).
     - `03_Omie_Pedido_Venda_Fabricacao`: fabricação de esquadrias (**NF-e / ICMS**) com códigos, descrições, quantidades e valores unitários contratados por esquadria.
     - `04_Omie_Ordens_Servico_Instalacao`: instalação de esquadrias (**NFS-e / ISS**, modelo `v1.3.2`) detalhada por esquadria/categoria precificada no EWGEST (sem colapsar em 1 linha genérica nem exigir redigitação).
     - `05_Omie_Remessa_Produto`: romaneios ativos da obra (quando existirem).
     - `06_Omie_Contas_Receber`: somente faturamentos já emitidos.
     - `07_Omie_Contas_Pagar`: somente notas/despesas já aprovadas (**necessidades de compras nunca são convertidas em Contas a Pagar**).
     - `08_EWGEST_Necessidades_Materiais_e_Compras`: planilha técnico-operacional com 7 abas (`Resumo_Obra_Projeto`, `Esquadrias_Contratadas`, `Perfis_Aluminio`, `Acessorios`, `Necessidades_Compras`, `Compras_EWGEST`, `Pendencias_e_NCM`), explicitando a limitação oficial do OMIE (Projetos e Necessidades de Compras não possuem planilha oficial de importação) e o fluxo alternativo recomendado.
2. **Fluxo guiado em 5 etapas claras e proteção contra travamentos (`assets/omie-integracao.js`):**
   - Stepper visual (`1. Obra e método` → `2. Conferência` → `3. Validação` → `4. Planilha Excel / Envio API` → `5. Confirmação`).
   - Botão **"Conferir e seguir para próxima etapa"**, barra `#omieProcessBar` com etapa ativa + **"Tentar novamente"**, `AbortController` real + `opSeq` nos timeouts, trava anti-duplicidade (`state.exportBusy`/`state.syncBusy`) e caixa `#omieConfirmBox`.
3. **Formatação brasileira e rigor fiscal nos NCMs (`assets/omie-xlsx.mjs`, `assets/omie-api-core.mjs`):**
   - `formatarCpfCnpj`, `formatarCep`, `formatarTelefoneBR`, `formatarMoedaBR` e `parseMoedaBR`.
   - Zero NCM genérico automático: itens sem NCM cadastrado saem vazios e sinalizados como `"Sem NCM confirmado"`.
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

