# CONTINUIDADE_EWGEST.md — Estado Compartilhado do Projeto EWGEST

> **Última atualização:** 30/12/2026
> **Complementa** (sem substituir) `AGENTS.md`, `docs/HISTORICO_DESENVOLVIMENTO.md` e `docs/CONTINUIDADE_DESENVOLVIMENTO.md`.

---

## 1. Diretriz oficial de ambiente e versão atual

- **Diretriz oficial (22/12/2026):** **não utilizar ambiente separado do EWGEST.** Todas as funcionalidades e melhorias são entregues diretamente na branch `main` e publicadas em **`https://ewgest.com.br/app`**, utilizando o banco Supabase oficialmente vinculado ao sistema.
- **Integração OMIE oficial simplificada:** interface direta com **App Key**, **App Secret**, **Salvar conexão**, **Testar conexão** e status claro (**Conectado ao OMIE** / **Desconectado**), sem modos ou opções técnicas expostas ao usuário; criptografia AES-256-GCM e comunicação tratadas internamente no backend (`ewgest-omie`), preservando bloqueios contra duplicidade, faturamento e emissão fiscal.
- **Branch `homologacao/omie-teste`:** desenvolvimento interrompido por diretriz do responsável (não excluir ambientes nem bancos antigos; apenas deixar de utilizá-los).
- **Base atual na `main`:** `v46.30.14` (commit `b82ee3e`, PR #276 — revisão fiscal da obra agrupada por situação e material), sucedendo `v46.30.13` (`3d371d3`, PR #275), `v46.30.12` (`0129455`, PR #274) e `v46.30.11` (`4f51d1d`, PR #272).
- **Entrega em revisão (`v46.30.15`, branch `gemini/indicador-carregamento-universal`):** padrão universal de indicação de carregamento e processamento em todo o EWGEST — **status: `implementado — aguardando revisão e autorização para publicação`**.
- **Supabase oficial (`ewgest-producao` / `knsmefqcdvxacvdauezu`):** 8 tabelas `ew_omie_*` (com RLS e ACL mínima), 6 RPCs `ew_omie_*` (`SECURITY DEFINER`), 5 permissões `omie.*`, Edge Function `ewgest-omie` **ativa na versão 9** (`verify_jwt: true`, `import_map: true`, com `OMIE_CREDENTIAL_KEY` provisionado nos Secrets para criptografia AES-256-GCM de App Key/App Secret) e `ewgest-omie-consulta` ativa na versão 4. Conexão ativa preservada em `ew_omie_conexoes` via `supabase_secret` (`modo_operacao = 'homologacao'`, `secret_ref = 'GVG_HOMOLOG'`, `permitir_escrita_omie = true`, `ultimo_teste_ok = true`). Persistência de pendências/ignorados de produtos operando em modo compatível sobre a estrutura existente (`ew_omie_sync_historico`, sem aplicação da migração SQL opcional `database/proposals/20261228_omie_produtos_pendencias.sql`).
- **PRs paralelos preservados:** PR #186 (`DRAFT` — bloqueio de segurança), PR #240 (`gemini/fix-integridade-obra-reimportada`), PR #277 (`gemini/omie-ui-simplificada`), trilha GVG (PRs #190–#220).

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

## 5. Testes executados, entregas (`v46.30.09` → `v46.30.15`) e pendências reais

- **Entrega `v46.30.15` (branch `gemini/indicador-carregamento-universal`, base `main` `b82ee3e` — status: `implementado — aguardando revisão e autorização para publicação`):**
  - **Componente centralizado e reutilizável (`assets/ewgest-loading.css`, `assets/ewgest-loading.js`, API `window.ewLoading`):** três pontos animados pulando alternadamente nas cores institucionais do EWGEST (`#123358`, `#1d75d4`, `#128e85`), centralizados na área efetivamente em processamento (página, janela/modal, tabela ou painel), sem textos, porcentagens fictícias ou caixas extras, responsivo para computador, tablet e celular (com suporte a `prefers-reduced-motion` e ocultação automática em impressão `@media print`).
  - **Abrangência universal:** integrado à camada central de comunicação (`request`, `apiGet`, `userApi` em `app.html` e chamadas `ewgest-omie` / `ewgest-omie-consulta` em `assets/omie-integracao.js`), à tela de inicialização (`#startup`), à limpeza em troca de tela (`setView`) e aos fluxos locais pesados (análise de ZIP CEM em `app.html` e `assets/cem-catalogo.js`, Excel do Painel da Diretoria em `assets/painel-gerencial.js`, Excel de Relatórios em `assets/relatorios-obras.js` e exportação/importação XLSX de cotações em `assets/compras-estoque.js`).
  - **Comportamento seguro:** exibe somente durante processamento real (ignorando heartbeats silenciosos de sessão única e atividade), bloqueia cliques repetidos e submissões duplicadas no controle acionado e na área em carga, preserva navegação lateral e áreas independentes utilizáveis, libera automaticamente em erro/conclusão/fechamento de modal ou timeout de segurança (evitando carregamentos infinitos) e mantém intactas todas as mensagens necessárias e indicadores detalhados de progresso (importações CEM e barra `#omieProcessBar` do OMIE).
  - **Zero alteração em banco de dados, Supabase, APIs, regras de negócio, cálculos, permissões ou transmissões OMIE.**
  - **Testes direcionados executados localmente (todos aprovados):** `scripts/test-loading-universal-browser.mjs` (novo teste Playwright/Chromium cobrindo visual, cores, desktop/tablet/celular 375px, isolamento de áreas, tabelas, anti-duplicidade, erro/timeout, endpoints silenciosos e preservação da barra OMIE), `scripts/test-assets-integridade.mjs`, `scripts/test-regressoes.mjs`, `scripts/test-diretoria-espelhos-browser.mjs` e `scripts/test-omie-api-browser.mjs`.
- **Validado localmente e no GitHub Actions (PR #272 — 38/38 checks aprovados: Node 22 + Playwright/Chromium + PostgreSQL 17 + Cloudflare Pages):**
  - `scripts/test-omie-lote-pendencias.mjs`, `scripts/test-omie-lotes-futuros-138.mjs`, `scripts/test-omie-api-core.mjs`, `scripts/test-omie-edge-guards.mjs`, `scripts/test-omie-api-browser.mjs`, `scripts/test-assets-integridade.mjs` e suíte completa de regressões no GitHub Actions.
- **Entregas consolidadas na `v46.30.11`–`v46.30.14` (PRs #272, #274, #275, #276):**
  - **Otimização da API de produtos OMIE e revisão fiscal (`v46.30.11`–`v46.30.14`):** listagem paginada oficial (`ListarProdutosResumido`), pendências persistentes, ignorados, retomada sem duplicidade, vínculo Produto × Fornecedor independente e revisão fiscal da obra agrupada por situação e material.
  - **Compatibilidade sem alteração de banco:** operando sobre a estrutura existente (`ew_omie_sync_historico`) com leitura/migração automática preparada caso a tabela dedicada opcional (`database/proposals/20261228_omie_produtos_pendencias.sql`) seja autorizada no futuro.
- **Entregas anteriores preservadas:** `v46.30.10` (PR #271, commit `a08b913` — resumo por registro e **Reenviar somente retidos**), `v46.30.09` (PR #267, commit `5ba6278` — NCM/CFOP com atualização ao vivo, `Omie_Produtos_v1_9_9.xlsx` preservada, `OMIE_CREDENTIAL_KEY` provisionado).
- **Pendências reais restantes:**
  1. **Revisão, aprovação dos checks automáticos do GitHub e autorização humana para merge/publicação da `v46.30.15` (`gemini/indicador-carregamento-universal`).**
  2. **Validação operacional ao vivo na obra `TESTE-TREINAMENTO` em `https://ewgest.com.br/app`:** executar a retomada de transmissão de produtos no Aplicativo Teste OMIE (`GVG_HOMOLOG`), validando a preservação dos 10 produtos já sincronizados, a exibição de pendências/ignorados e a retomada sem duplicidades (não executável diretamente da VM remota por restrição de DNS/saída para `app.omie.com.br` e ausência de envio real autorizado nesta etapa).
  3. **Migração SQL opcional (`database/proposals/20261228_omie_produtos_pendencias.sql`):** mantida apenas como proposta versionada (não aplicada em produção por diretriz explícita); o sistema opera integralmente com fallback compatível em `ew_omie_sync_historico`.

