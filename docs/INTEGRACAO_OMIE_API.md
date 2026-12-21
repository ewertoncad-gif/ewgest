# Integração Direta e Bidirecional EWGEST ↔ OMIE (API Oficial)

**Status:** `implementado — aguardando validação` (proposta SQL em `database/proposals/` — **não aplicada em produção**; Edge Function em `supabase/functions/ewgest-omie/` — **não publicada em produção**)  
**Branch:** `gemini/integracao-omie-api` (preserva integralmente a integração por planilhas do PR `#238`)  
**Referência oficial:** [Lista de APIs OMIE](https://developer.omie.com.br/service-list/)

---

## 1. Arquitetura e separação de responsabilidades

- **EWGEST** permanece autoridade para controle técnico, estoque físico, fabricação, expedição/romaneios e acompanhamento gerencial.
- **OMIE** permanece autoridade para operações financeiras e fiscais oficiais.
- **Planilhas oficiais `.xlsx`** (PR `#238`) continuam 100% funcionais na mesma tela **Integração OMIE**, compartilhando os mesmos dados fiscais por obra/fornecedor e equivalências da empresa.
- **API Direta e Bidirecional** opera exclusivamente pelo backend via `supabase/functions/ewgest-omie/index.ts`, com proteção de credenciais e travas de segurança contra operações financeiras/fiscais automáticas.

---

## 2. Endpoints oficiais da API OMIE implementados

| Fluxo | Direção | Endpoint oficial (`https://app.omie.com.br/api/v1`) | Método (`call`) | Controle de duplicidade |
|---|---|---|---|---|
| Testar conexão (somente leitura) | Diagnóstico | `/geral/empresas/` | `ListarEmpresas` | Somente leitura |
| Sincronizar clientes e fornecedores | Bidirecional | `/geral/clientes/` | `ListarClientes` | Concilia por `cnpj_cpf`, `codigo_cliente_integracao` e razão social em `ew_omie_vinculos` |
| Cadastrar cliente da obra | EWGEST → OMIE | `/geral/clientes/` | `UpsertClienteCpfCnpj` | `codigo_cliente_integracao = EWGEST-CLI-<obra_id>` |
| Cadastrar obra como Projeto | EWGEST → OMIE | `/geral/projetos/` | `IncluirProjeto` / `AlterarProjeto` | `codInt = EWGEST-OBRA-<obra_id>` |
| Consultar e importar Pedidos de Compra por obra | OMIE → EWGEST | `/produtos/pedidocompra/` | `PesquisarPedCompra` | `UNIQUE(empresa_id, omie_n_cod_ped)` em espelho isolado `ew_omie_pedidos_compra_importados` |
| Enviar Ordem de Serviço (rascunho) | EWGEST → OMIE | `/servicos/os/` | `IncluirOS` / `AlterarOS` | `cCodIntOS = EWGEST-OS-<obra>-<ref>` com `cEtapa = "10"` |

---

## 3. Segurança, credenciais e bloqueios fiscais

1. **Credenciais exclusivamente no backend:**
   - **Modo recomendado (`supabase_secret`):** nenhuma credencial é gravada no banco. A conexão guarda apenas a referência (`secret_ref`) e a Edge Function lê diretamente dos **Supabase Secrets** (`OMIE_APP_KEY_<REF>` + `OMIE_APP_SECRET_<REF>` ou `OMIE_BEARER_TOKEN_<REF>`).
   - **Modo alternativo cifrado (`app_key_secret` / `bearer_token`):** a Edge Function cifra os segredos com **AES-256-GCM** usando a chave mestra `OMIE_CREDENTIAL_KEY` (nos Supabase Secrets) antes de gravar em `ew_omie_conexoes.credenciais_cifradas`.
   - A RPC de leitura `ew_omie_api_status_consultar` **exclui explicitamente** `credenciais_cifradas` e devolve somente `app_key_mascarada` (ex.: `1234••••89`).
   - O frontend **jamais** grava credenciais em `localStorage` e limpa imediatamente os campos de senha após o envio.
2. **Trava permanente contra lançamento financeiro e emissão fiscal:**
   - Tanto `assets/omie-api-core.mjs` quanto `supabase/functions/ewgest-omie/index.ts` bloqueiam explicitamente `FaturarOS`, `FaturarPedidoVenda`, `IncluirContaReceber`, `IncluirContaPagar`, `LancarPagamento`, `LancarRecebimento` e qualquer `Excluir*`.
   - `ew_omie_conexoes` e `ew_omie_ordens_servico_envios` possuem `CHECK` no PostgreSQL garantindo `bloquear_faturamento_fiscal = true` e `faturamento_bloqueado = true`.
   - Pedidos de compra importados ficam isolados em `ew_omie_pedidos_compra_importados` (**sem criar saldo físico de estoque e sem gerar despesa financeira**).
3. **Permissões (`AGENTS.md` §6.1):**
   - `omie.sincronizar`: níveis `01` e `02` por padrão (`08` desmarcado).
   - `omie.configurar_credenciais`: restrita ao nível `01` (ADM) por padrão.

---

## 4. Roteiro de demonstração para a diretoria da GVG (Modo Simulado Seguro)

**Publicação de demonstração:** `OMIE_API_REAL_LIBERADA = false` no frontend. Mesmo se uma Edge Function existir, a interface não a consulta nem envia solicitações e impede configuração de credenciais. Ativar comunicação real exige nova revisão após homologação.

Funciona imediatamente na prévia do PR sem risco a dados reais e sem precisar publicar a Edge Function em produção:

1. Abrir **Finanças e Relatórios → `Integração OMIE`**.
2. Selecionar uma obra (ex.: `Residencial Essence`).
3. Conferir na aba **2. Cliente da obra e fornecedores** o CNPJ/CPF do cliente (reaproveitado automaticamente tanto nas planilhas quanto na API).
4. Abrir a aba **`API Direta OMIE`** (exibirá **Modo Simulado — Demo Diretoria**):
   - Clicar em **Testar conexão OMIE** → exibe status validado, empresa OMIE e latência.
   - Clicar em **Cadastrar / atualizar cliente no OMIE** → gera vínculo `EWGEST-CLI-...` e ID OMIE.
   - Clicar em **Cadastrar / atualizar projeto no OMIE** → vincula a obra como Projeto no OMIE (`EWGEST-OBRA-...`).
   - Clicar em **Sincronizar clientes e fornecedores** → concilia cadastros bidirecionalmente sem duplicar.
   - Clicar em **Consultar e importar pedidos de compra** → traz pedidos vinculados à obra no espelho seguro; clicar novamente demonstra o bloqueio de duplicidade (`duplicados ignorados`).
   - Enviar uma **Ordem de Serviço** → registra em etapa inicial `10` com bloqueio explícito de faturamento/NFS-e; reenviar a mesma referência demonstra `AlterarOS` sem duplicar.
   - Conferir o **Histórico de sincronizações** e a aba **1. Geração de planilha** (mostrando que as planilhas oficiais continuam intactas).

---

## 5. Checklist para ativação real em ambiente autorizado (Homologação → Produção)

1. Criar um **Aplicativo Teste** no portal do OMIE (ambiente isolado de homologação).
2. Aplicar em **homologação** (nunca direto em produção sem autorização):
   - `database/proposals/20261221_integracao_omie_equivalencias.sql`
   - `database/proposals/20261221_integracao_omie_api_bidirecional.sql`
3. Configurar os segredos no projeto Supabase de homologação via CLI (nunca no repositório):
   - `supabase secrets set OMIE_CREDENTIAL_KEY="<chave-aleatoria-32+-chars>"`
   - (Opcional recomendado) `supabase secrets set OMIE_APP_KEY_GVG_HOMOLOG="..." OMIE_APP_SECRET_GVG_HOMOLOG="..."`
4. Publicar a Edge Function em homologação: `supabase functions deploy ewgest-omie`.
5. No EWGEST (Nível `01`), configurar `Modo = Homologação`, deixar `Permitir envio` desmarcado inicialmente, clicar em **Testar conexão OMIE** e validar **Sincronizar clientes e fornecedores** e **Consultar pedidos de compra** (somente leitura) antes de liberar a escrita em homologação.
6. **Trava de integridade antes de qualquer sincronização real em produção:** a Edge Function responde `423 bloqueado_integridade` para toda ação em `modo_operacao = producao` enquanto o segredo `OMIE_LIBERAR_PRODUCAO` não for definido como `true` pelo proprietário. Pré-requisitos para definir esse segredo:
   - Resolver o **alerta crítico de integridade — obra excluída e importada novamente apresentando registros de faturamento mesmo estando zerada** (ver diagnóstico técnico e consultas somente leitura em `docs/INTEGRIDADE_OBRA_REIMPORTADA_FATURAMENTO.md`; distinto da issue #189, que trata de paridade de homologação de romaneios/faturamento fracionado).
   - Concluir a validação em homologação (passo 5) com Aplicativo Teste OMIE e registrar evidências no PR.


## Consulta real de demonstração — sem migração

A função separada `ewgest-omie-consulta` permite somente o método fixo `ListarClientes` no aplicativo OMIE de demonstração. Retorna contagem e latência, sem retornar os cadastros, sem gravar dados e sem executar sincronização. A função completa `ewgest-omie` e a flag `OMIE_API_REAL_LIBERADA = false` permanecem bloqueadas.

O servidor autentica o JWT via Auth, consulta exclusivamente `ew_meu_nivel` no contexto do usuário (sessão única e vínculo ativo), exige nível 01 com `omie.configurar_credenciais` ou, na ausência dessa flag, `niveis.gerenciar`. Restringe a empresa ao identificador configurado em `OMIE_DEMO_EMPRESA_ID`. Não usa service_role.

Configurar em Edge Function Secrets somente as credenciais **do aplicativo de demonstração**:

- `OMIE_DEMO_EMPRESA_ID`: UUID da empresa autorizada do EWGEST.
- `OMIE_APP_KEY_GVG_HOMOLOG`: APP_KEY do aplicativo trial.
- `OMIE_APP_SECRET_GVG_HOMOLOG`: APP_SECRET do aplicativo trial.

Não registrar valores em código, logs ou PR. Publicar a função separada apenas após revisão, com verificação JWT ativa. No EWGEST, aba API Direta OMIE, clicar em “Consultar OMIE real (demonstração)”. O resultado real depende de configuração e da disponibilidade do OMIE; não se confunde com os demais botões simulados. Não aplicar SQL neste escopo. Teste unitário: `node scripts/test-omie-consulta.mjs`; teste browser: `node scripts/test-omie-api-browser.mjs`. Rollback: reverter o PR e remover os três secrets exclusivos (a ausência de configuração bloqueia a consulta); desativar a função se necessário.

