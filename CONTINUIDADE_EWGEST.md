# CONTINUIDADE_EWGEST.md — Estado Compartilhado do Projeto EWGEST

> **Última atualização:** 30/12/2026
> **Complementa** (sem substituir) `AGENTS.md`, `docs/HISTORICO_DESENVOLVIMENTO.md` e `docs/CONTINUIDADE_DESENVOLVIMENTO.md`.

---

## 1. Diretriz oficial de ambiente e versão atual

- **Diretriz oficial (22/12/2026):** **não utilizar ambiente separado do EWGEST.** Todas as funcionalidades e melhorias são entregues diretamente na branch `main` e publicadas em **`https://ewgest.com.br/app`**, utilizando o banco Supabase oficialmente vinculado ao sistema.
- **Integração OMIE oficial simplificada:** interface direta com **App Key**, **App Secret**, **Salvar conexão**, **Testar conexão** e status claro (**Conectado ao OMIE** / **Desconectado**), sem modos ou opções técnicas expostas ao usuário; criptografia AES-256-GCM e comunicação tratadas internamente no backend (`ewgest-omie`), preservando bloqueios contra duplicidade, faturamento e emissão fiscal.
- **Branch `homologacao/omie-teste`:** desenvolvimento interrompido por diretriz do responsável (não excluir ambientes nem bancos antigos; apenas deixar de utilizá-los).
- **Base atual na `main` (publicada em `https://ewgest.com.br/app`):** `v46.30.17` (commit `d34f1c4`, PR #281, Issue #280 — composição individual das esquadrias via CEM, diferenciação parcial × completa, variante interna integral, consulta individual, aviso não bloqueante de estoque físico zerado por obra/galpão e recuperação segura de obras legadas pelo ZIP original; deploy Cloudflare Pages `f2928372-3ef6-4d58-a2f3-519ef9f623a7` concluído com sucesso), sucedendo `v46.30.16` (`44fcc6c`, PR #279), `v46.30.14` (`b82ee3e`, PR #276), `v46.30.13` (`3d371d3`, PR #275), `v46.30.12` (`0129455`, PR #274) e `v46.30.11` (`4f51d1d`, PR #272).
- **Supabase oficial (`ewgest-producao` / `knsmefqcdvxacvdauezu`, PostgreSQL 17.11):**
  - **Composição CEM (`v46.30.17`, Issue #280):** migração `database/proposals/20261230_composicao_esquadria_cem_v463017.sql` **aplicada em produção com autorização explícita em 30/12/2026** (2 tabelas novas com RLS ativo: `ew_esquadrias_variantes` e `ew_esquadrias_composicao_itens`; 4 colunas aditivas em `esquadrias` + índice único parcial `idx_esquadrias_empresa_obra_itemobra`; 5 RPCs ativas: `ew_gravar_composicao_esquadrias_cem`, `ew_importar_obra_cem`, `ew_recuperar_composicao_obra_cem`, `ew_consultar_composicao_esquadria`, `ew_consultar_estoque_composicao_esquadria`; schema cache PostgREST recarregado; 100% dos registros preservados: 13 obras, 124 esquadrias, 109 perfis, 163 acessórios, 272 variações, 664 movimentos de estoque). Rollback versionado e validado em PostgreSQL 17 disponível em `database/proposals/20261230_composicao_esquadria_cem_v463017_rollback.sql`. Observação de infraestrutura: API de backups do projeto reportou `pitr_enabled: false` e `backups_count: 0` no plano atual.
  - **Integração OMIE (intocada nesta entrega):** 8 tabelas `ew_omie_*` (com RLS e ACL mínima), 6 RPCs `ew_omie_*` (`SECURITY DEFINER`), 5 permissões `omie.*`, Edge Function `ewgest-omie` **ativa na versão 9** (`verify_jwt: true`, `import_map: true`, com `OMIE_CREDENTIAL_KEY` provisionado nos Secrets para criptografia AES-256-GCM de App Key/App Secret) e `ewgest-omie-consulta` ativa na versão 4. Conexão ativa preservada em `ew_omie_conexoes` via `supabase_secret` (`modo_operacao = 'homologacao'`, `secret_ref = 'GVG_HOMOLOG'`, `permitir_escrita_omie = true`, `ultimo_teste_ok = true`). Persistência de pendências/ignorados de produtos operando em modo compatível sobre `ew_omie_sync_historico` (migração opcional `database/proposals/20261228_omie_produtos_pendencias.sql` mantida apenas como proposta).
- **PRs paralelos / preservados:** PR #281 integrado na `main` (`v46.30.17`); PR #279 consolidou PR #277 e PR #278 (`v46.30.16`); preservados PR #186 (`DRAFT` — bloqueio de segurança), PR #240 (`gemini/fix-integridade-obra-reimportada`), trilha GVG (PRs #190–#220).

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

## 5. Testes executados, entregas (`v46.30.09` → `v46.30.17`) e pendências reais

- **Entrega publicada na `main` `v46.30.17` (PR #281, commit `d34f1c4`, Issue #280 — status: `publicado — aguardando validação operacional ao vivo em https://ewgest.com.br/app`):**
  - **Importação automática da composição individual por esquadria (`ITEMOBRA`):** extração no ZIP CEM (`assets/composicao-esquadria-cem-core.mjs`, `assets/composicao-esquadria-cem.js`, `app.html`) preservando `cem_itemobra` único por `(empresa_id, obra_id)` sem misturar esquadrias com mesmo código/dimensões; separação rigorosa entre cortes de perfil (`OBCALCP` / `CORTE` / `comprimento_corte_mm`) e barras comerciais (`OBAPROV`), diferenciando composição **`PARCIAL`** (fluxo CEM atual sem confirmação de vidros ou outros componentes) de **`COMPLETA`** (somente com cobertura integral confirmada do produto) e **`NAO_IMPORTADA`**.
  - **Vinculação sem duplicidades e variantes internas versionadas:** vinculação direta aos catálogos existentes (`ew_perfis`, `ew_acessorios`, `ew_materiais_alias`, `ew_materiais_variacoes`); geração determinística de variante interna (`ew_esquadrias_variantes`, `versao_algoritmo = 1`, `escopo_composicao = 'INTEGRAL'`, segregada por `empresa_id`) somente quando a composição integral está confirmada e todos os componentes vinculados, sem alterar códigos visíveis das esquadrias, tipologias genéricas, financeiro ou integração OMIE.
  - **Consulta individual e aviso de estoque zerado na liberação:** botão discreto **Composição de materiais** por esquadria na tela da obra (`#detail`) e aviso automático não bloqueante no modal de liberação (`#releaseModal`) consultando exclusivamente saldo físico real (`ew_estoque_obras_movimentos`) por obra, variação e galpão (`ZERADO`, `SOMENTE_OUTRO_GALPAO`, `SALDO_POSITIVO`, `SEM_VINCULO`, `SEM_NECESSIDADE_CONFIRMADA` para quantidade necessária zero ou desconhecida sem apontar falta confirmada, `NAO_IMPORTADA`/`PARCIAL`), permitindo prosseguir sem baixar, reservar ou transferir estoque, com indicador universal de 3 pontos (`window.ewLoading`) e proteção contra respostas fora de ordem.
  - **Recuperação de obras legadas pelo ZIP original e travas de servidor:** botão administrativo (`#detailRecoverComp`, `obras.importar`) e RPC `ew_recuperar_composicao_obra_cem` com vinculação estritamente 1-para-1 sem ambiguidade, preservando todo o histórico da obra; travas no servidor (`UNIQUE INDEX` parcial em `cem_itemobra`, `pg_advisory_xact_lock`, `FOR UPDATE`, proibição de sobrescrever composições históricas `COMPLETA` e bloqueio de `ITEMOBRA` duplicado/reatribuído).
  - **Implantação concluída em 30/12/2026 com autorização explícita:** 39/39 checks aprovados no PR #281 (incluindo `composicao-postgres` em PostgreSQL 17 descartável validando migração e rollback); migração `database/proposals/20261230_composicao_esquadria_cem_v463017.sql` aplicada em `ewgest-producao` sem perda de registros (rollback versionado em `database/proposals/20261230_composicao_esquadria_cem_v463017_rollback.sql`); PR #281 integrado à `main` (`d34f1c4`) com deploy Cloudflare Pages `f2928372-3ef6-4d58-a2f3-519ef9f623a7` concluído com sucesso. **Integração OMIE intocada.**
- **Entrega consolidada na `main` `v46.30.16` (PR #279, commit `44fcc6c`, consolidando PR #277 + PR #278):**
  - **Simplificação da interface da Integração OMIE (PR #277):** fluxo direto com dois botões principais, seleção e conferência unificadas, resumo sem duplicação, *Configurações avançadas* e retornos/histórico secundários, preservando planilhas oficiais, revisão fiscal, permissões e travas de segurança.
  - **Padrão universal de indicação de carregamento e processamento (PR #278 + reforço de segurança):** componente centralizado e reutilizável (`assets/ewgest-loading.css`, `assets/ewgest-loading.js`, `window.ewLoading`) com 3 pontos animados nas cores institucionais do EWGEST (`#123358`, `#1d75d4`, `#128e85`), abrangendo todos os módulos via camada central e operações locais pesadas, com desacoplamento visual × trava anti-duplicidade.
- **Validado localmente e no GitHub Actions (PR #272 — 38/38 checks aprovados; PR #277, PR #278, PR #279 e PR #281 — 39/39 checks aprovados):**
  - `scripts/test-composicao-esquadria-cem.mjs`, `scripts/test-composicao-esquadria-cem-browser.mjs`, `scripts/test-composicao-esquadria-cem-postgres.sql`, `scripts/test-omie-lote-pendencias.mjs`, `scripts/test-omie-lotes-futuros-138.mjs`, `scripts/test-omie-api-core.mjs`, `scripts/test-omie-edge-guards.mjs`, `scripts/test-omie-api-browser.mjs`, `scripts/test-assets-integridade.mjs` e suíte completa de regressões no GitHub Actions.
- **Entregas consolidadas na `v46.30.11`–`v46.30.14` (PRs #272, #274, #275, #276):**
  - **Otimização da API de produtos OMIE e revisão fiscal (`v46.30.11`–`v46.30.14`):** listagem paginada oficial (`ListarProdutosResumido`), pendências persistentes, ignorados, retomada sem duplicidade, vínculo Produto × Fornecedor independente e revisão fiscal da obra agrupada por situação e material.
  - **Compatibilidade sem alteração de banco:** operando sobre a estrutura existente (`ew_omie_sync_historico`) com leitura/migração automática preparada caso a tabela dedicada opcional (`database/proposals/20261228_omie_produtos_pendencias.sql`) seja autorizada no futuro.
- **Entregas anteriores preservadas:** `v46.30.10` (PR #271, commit `a08b913` — resumo por registro e **Reenviar somente retidos**), `v46.30.09` (PR #267, commit `5ba6278` — NCM/CFOP com atualização ao vivo, `Omie_Produtos_v1_9_9.xlsx` preservada, `OMIE_CREDENTIAL_KEY` provisionado).
- **Pendências reais restantes:**
  1. **Validação operacional ao vivo da `v46.30.17` em `https://ewgest.com.br/app` (Issue #280):** confirmar visualmente no navegador a versão `v46.30.17`, o botão **Composição de materiais** em obra legada e nova, o aviso de estoque físico na liberação por galpão e a recuperação via ZIP original (verificação HTTP direta de `ewgest.com.br` indisponível a partir da VM remota por restrição de DNS).
  2. **Backups gerenciados no Supabase (`ewgest-producao`):** a API de backups retornou `pitr_enabled: false` e `backups_count: 0` no plano atual; avaliar ativação de backup automático/PITR antes de futuras migrações estruturais.
  3. **Validação operacional ao vivo na obra `TESTE-TREINAMENTO` em `https://ewgest.com.br/app`:** executar a retomada de transmissão de produtos no Aplicativo Teste OMIE (`GVG_HOMOLOG`), validando a preservação dos 10 produtos já sincronizados, a exibição de pendências/ignorados e a retomada sem duplicidades (não executável diretamente da VM remota por restrição de DNS/saída para `app.omie.com.br` e ausência de envio real autorizado nesta etapa).
  4. **Migração SQL opcional OMIE (`database/proposals/20261228_omie_produtos_pendencias.sql`):** mantida apenas como proposta versionada (não aplicada em produção por diretriz explícita); o sistema opera integralmente com fallback compatível em `ew_omie_sync_historico`.

