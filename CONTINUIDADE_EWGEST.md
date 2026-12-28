# CONTINUIDADE_EWGEST.md — Estado Compartilhado do Projeto EWGEST

> **Última atualização:** 28/12/2026
> **Complementa** (sem substituir) `AGENTS.md`, `docs/HISTORICO_DESENVOLVIMENTO.md` e `docs/CONTINUIDADE_DESENVOLVIMENTO.md`.

---

## 1. Diretriz oficial de ambiente e versão atual

- **Diretriz oficial (22/12/2026):** **não utilizar ambiente separado do EWGEST.** Todas as funcionalidades e melhorias são entregues diretamente na branch `main` e publicadas em **`https://ewgest.com.br/app`**, utilizando o banco Supabase oficialmente vinculado ao sistema.
- **Integração OMIE oficial simplificada:** interface direta com **App Key**, **App Secret**, **Salvar conexão**, **Testar conexão** e status claro (**Conectado ao OMIE** / **Desconectado**), sem modos ou opções técnicas expostas ao usuário; criptografia AES-256-GCM e comunicação tratadas internamente no backend (`ewgest-omie`), preservando bloqueios contra duplicidade, faturamento e emissão fiscal.
- **Branch `homologacao/omie-teste`:** desenvolvimento interrompido por diretriz do responsável (não excluir ambientes nem bancos antigos; apenas deixar de utilizá-los).
- **Versão publicada (`app.html` / `main`):** `v46.30.11` (commit `4f51d1d`, PR #272 — publicação em `https://ewgest.com.br/app` confirmada via Cloudflare Pages e workflow `Verificar publicacao do EWGEST`, execução `52287484073`).
- **Base anterior na `main`:** `a08b913` (`v46.30.10`, PR #271) e `5ba6278` (`v46.30.09`, PR #267).
- **Supabase oficial (`ewgest-producao` / `knsmefqcdvxacvdauezu`):** 8 tabelas `ew_omie_*` (com RLS e ACL mínima), 6 RPCs `ew_omie_*` (`SECURITY DEFINER`), 5 permissões `omie.*`, Edge Function `ewgest-omie` **ativa na versão 9** (`verify_jwt: true`, `import_map: true`, com `OMIE_CREDENTIAL_KEY` provisionado nos Secrets para criptografia AES-256-GCM de App Key/App Secret) e `ewgest-omie-consulta` ativa na versão 4. Conexão ativa preservada em `ew_omie_conexoes` via `supabase_secret` (`modo_operacao = 'homologacao'`, `secret_ref = 'GVG_HOMOLOG'`, `permitir_escrita_omie = true`, `ultimo_teste_ok = true`). Persistência de pendências/ignorados de produtos operando em modo compatível sobre a estrutura existente (`ew_omie_sync_historico`, sem aplicação da migração SQL opcional `database/proposals/20261228_omie_produtos_pendencias.sql`).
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

## 5. Testes executados, entregas (`v46.30.09` → `v46.30.11`) e pendências reais

- **Validado localmente e no GitHub Actions (PR #272 — 38/38 checks aprovados: Node 22 + Playwright/Chromium + PostgreSQL 17 + Cloudflare Pages):**
  - `scripts/test-omie-lote-pendencias.mjs`, `scripts/test-omie-lotes-futuros-138.mjs`, `scripts/test-omie-api-core.mjs`, `scripts/test-omie-edge-guards.mjs`, `scripts/test-omie-api-browser.mjs`, `scripts/test-assets-integridade.mjs` e suíte completa de regressões no GitHub Actions.
- **Entregas consolidadas na `v46.30.11` (PR #272, commit `4f51d1d`, `ewgest-omie` v9):**
  - **Otimização da API de produtos OMIE:** substituição das consultas individuais prévias (`ConsultarProduto`) por listagem paginada oficial (`ListarProdutosResumido` a `100` registros/página, limite de 20 páginas com verificação estrita de completude), aproveitamento dos vínculos já existentes no Supabase (`ew_omie_vinculos`), conciliação antecipada de toda a obra no servidor com marca própria (`catalogo_produtos_conciliacao`) sem depender de flag do navegador e distinção clara entre bloqueio temporário (425/406), limite de consumo (429/Client-8020), indisponibilidade/timeout (503/AbortError) e erro cadastral (500).
  - **Resultado na mesma tela, pendências e itens ignorados:** painel com total previsto, enviados, existentes, rejeitados e restantes, motivo simples da interrupção, grupos expansíveis por categoria (Esquadrias, Perfis, Acessórios, Vidros e Outros insumos), pesquisa e decisão em lote/grupo/item (**Criar pendência** padrão vs **Ignorar**), persistência imediata no servidor (inclusive dos lotes futuros contra fechamento abrupto do navegador) e recuperação posterior em **Ver ignorados**.
  - **Retomada sem duplicidade e vínculo Produto × Fornecedor independente:** botões **Enviar pendências**, **Consultar pendências** e **Ver ignorados**; reconciliação prévia de itens com confirmação incerta; preservação independente de `vinculo_fornecedor_pendente` (inclusive para produtos conciliados antecipadamente no catálogo), permitindo concluir somente `IncluirProdutoFornecedor` sem recadastrar o produto.
  - **Compatibilidade sem alteração de banco:** operando sobre a estrutura existente (`ew_omie_sync_historico`) com leitura/migração automática preparada caso a tabela dedicada opcional (`database/proposals/20261228_omie_produtos_pendencias.sql`) seja autorizada no futuro.
- **Entregas anteriores preservadas:** `v46.30.10` (PR #271, commit `a08b913` — resumo por registro e **Reenviar somente retidos**), `v46.30.09` (PR #267, commit `5ba6278` — NCM/CFOP com atualização ao vivo, `Omie_Produtos_v1_9_9.xlsx` preservada, `OMIE_CREDENTIAL_KEY` provisionado).
- **Pendências reais restantes:**
  1. **Validação operacional ao vivo na obra `TESTE-TREINAMENTO` em `https://ewgest.com.br/app`:** executar a retomada de transmissão de produtos no Aplicativo Teste OMIE (`GVG_HOMOLOG`), validando a preservação dos 10 produtos já sincronizados, a exibição de pendências/ignorados e a retomada sem duplicidades (não executável diretamente da VM remota por restrição de DNS/saída para `app.omie.com.br` e ausência de envio real autorizado nesta etapa).
  2. **Migração SQL opcional (`database/proposals/20261228_omie_produtos_pendencias.sql`):** mantida apenas como proposta versionada (não aplicada em produção por diretriz explícita); o sistema opera integralmente com fallback compatível em `ew_omie_sync_historico`.

