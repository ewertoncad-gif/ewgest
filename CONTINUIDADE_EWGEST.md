# CONTINUIDADE_EWGEST.md — Estado Compartilhado do Projeto EWGEST

> **Última atualização:** 24/12/2026
> **Complementa** (sem substituir) `AGENTS.md`, `docs/HISTORICO_DESENVOLVIMENTO.md` e `docs/CONTINUIDADE_DESENVOLVIMENTO.md`.

---

## 1. Diretriz oficial de ambiente e versão atual

- **Diretriz oficial (22/12/2026):** **não utilizar ambiente separado do EWGEST.** Todas as funcionalidades e melhorias são entregues diretamente na branch `main` e publicadas em **`https://ewgest.com.br/app`**, utilizando o banco Supabase oficialmente vinculado ao sistema.
- **Integração OMIE oficial simplificada:** interface direta com **App Key**, **App Secret**, **Salvar conexão**, **Testar conexão** e status claro (**Conectado ao OMIE** / **Desconectado**), sem modos ou opções técnicas expostas ao usuário; criptografia AES-256-GCM e comunicação tratadas internamente no backend (`ewgest-omie`), preservando bloqueios contra duplicidade, faturamento e emissão fiscal.
- **Branch `homologacao/omie-teste`:** desenvolvimento interrompido por diretriz do responsável (não excluir ambientes nem bancos antigos; apenas deixar de utilizá-los).
- **Versão publicada (`app.html` / `main`):** `v46.30.09` (commit `5ba6278`, PR #267 — publicação em `https://ewgest.com.br/app` confirmada via workflow `Verificar publicacao do EWGEST`, execução `51576100227`).
- **Base anterior na `main`:** `db46e02` (`v46.30.08`, PR #266).
- **Supabase oficial (`ewgest-producao` / `knsmefqcdvxacvdauezu`):** 8 tabelas `ew_omie_*` (com RLS e ACL mínima), 6 RPCs `ew_omie_*` (`SECURITY DEFINER`), 5 permissões `omie.*`, Edge Function `ewgest-omie` **ativa na versão 8** (`verify_jwt: true`, `import_map: true`, com `OMIE_CREDENTIAL_KEY` provisionado nos Secrets para criptografia AES-256-GCM de App Key/App Secret) e `ewgest-omie-consulta` ativa na versão 4. Conexão ativa preservada em `ew_omie_conexoes` via `supabase_secret` (`modo_operacao = 'homologacao'`, `secret_ref = 'GVG_HOMOLOG'`, `permitir_escrita_omie = true`, `ultimo_teste_ok = true`, 414 ms).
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

## 5. Testes executados, entregas (`v46.30.08` → `v46.30.09`) e pendências reais

- **Validado localmente e no GitHub Actions (PR #267 — 38/38 checks aprovados: Node 22 + Playwright/Chromium + PostgreSQL 17 + Cloudflare Pages):**
  - `scripts/test-assets-integridade.mjs`, `scripts/test-omie-xlsx.mjs`, `scripts/test-omie-modelos-reais.mjs`, `scripts/test-omie-produtos-grande.mjs`, `scripts/test-omie-tetos-ncm.mjs`, `scripts/test-omie-api-core.mjs`, `scripts/test-omie-edge-guards.mjs`, `scripts/test-omie-integracao-browser.mjs`, `scripts/test-omie-pacote-browser.mjs`, `scripts/test-omie-api-browser.mjs`, `scripts/test-omie-api-postgres.sql` e `scripts/test-regressoes.mjs`.
- **Entregas consolidadas na `v46.30.09` (PR #267, commit `5ba6278`, `ewgest-omie` v8):**
  - Cadastro fiscal NCM/CFOP (`abrirFiscalOmie`) atualiza imediatamente a análise e a tela OMIE aberta após salvar/desativar regra, preserva campos preenchidos ao ajustar código de produto novo, reflete a operação CFOP no seletor e mantém sugestões sem revisão explicitamente marcadas como `pendente de validação fiscal`.
  - Planilha oficial `Omie_Produtos_v1_9_9.xlsx` preservada integralmente (13 abas incluindo `Config` oculta, proteções, validações, `Omie_Produtos` e `Omie_Produtos_Fornecedor` com CFOP de entrada).
  - Envio direto de produtos pela API OMIE com reconciliação idempotente do vínculo `Produto × Fornecedor` (`IncluirProdutoFornecedor` / `AlterarProdutoFornecedor`), bloqueio de `ExcluirProdutoFornecedor`, validação defensiva da resposta e tratamento claro de timeouts/erros sem carregamento infinito.
  - Secret `OMIE_CREDENTIAL_KEY` provisionado no Supabase oficial (`knsmefqcdvxacvdauezu`, HTTP 201 em 24/12/2026) com preservação das credenciais `GVG_HOMOLOG`, habilitando o salvamento e troca cifrada (AES-256-GCM) de App Key + App Secret pelo formulário simplificado do EWGEST.
- **Pendência real restante:**
  1. **Validação operacional ao vivo no Aplicativo Teste OMIE em `https://ewgest.com.br/app`:** executar o envio de produtos fictícios com vínculo `Produto × Fornecedor` (CFOP de entrada) e repetição anti-duplicidade na obra `TESTE-TREINAMENTO`, conferindo no painel OMIE de teste (e, quando desejado, validar também a troca/teste de App Key + App Secret na tela de conexão). Não executável diretamente da VM remota devido à restrição de DNS/saída para `knsmefqcdvxacvdauezu.supabase.co` e `app.omie.com.br` e exigência de sessão autenticada do usuário.
- **Em desenvolvimento (branch `feature/omie-resultado-exportacao`, status: implementado — aguardando validação):** `v46.30.10` apresenta o resultado do envio de produtos por registro (enviados/atualizados, já existentes sem duplicar e retidos com código e motivo) via `montarResumoEnvioProdutos` (`assets/omie-api-core.mjs`) e permite **Reenviar somente retidos** após a correção fiscal, sem duplicar os já enviados (idempotência preservada no servidor). Parametrização NCM/CFOP editável pela contabilidade, uso idêntico na planilha e na API, transferência de produtos/esquadrias/perfis/acessórios e tetos orçamentários não faturáveis já existiam e foram apenas conferidos, sem recriação.
