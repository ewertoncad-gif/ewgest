# Implantação das Edge Functions OMIE e Homologação SQL (EWGEST)

> **Objetivo:** pacote técnico completo para que outro agente (ex.: ChatGPT) ou o responsável autorizado implante as Edge Functions `ewgest-omie-consulta` e `ewgest-omie` e homologue a proposta SQL do PR #240 **exclusivamente em ambiente de homologação**, sem expor credenciais e mantendo bloqueada qualquer operação real de escrita no OMIE de produção.

---

## 1. Arquivos completos das Edge Functions (no repositório)

### A. `ewgest-omie-consulta` (consulta somente leitura ao Aplicativo Teste OMIE)
- `supabase/functions/ewgest-omie-consulta/index.ts` — entrypoint `Deno.serve` usando apenas `SUPABASE_URL` e `SUPABASE_ANON_KEY` (não usa `service_role`).
- `supabase/functions/ewgest-omie-consulta/consulta.mjs` — handler com validação de origem CORS, autorização via `ew_meu_nivel` (nível 01 + flag `omie.configurar_credenciais`), timeout de 20s e tratamento do retorno oficial `SOAP-ENV:Client-5113` (*"Não existem registros para a página"*) como `200 OK` com `total_registros: 0`.
- `supabase/functions/ewgest-omie-consulta/deno.json` — dependência pinada `npm:@supabase/supabase-js@2.119.0`.

### B. `ewgest-omie` (integração bidirecional via API OMIE — modo simulado/homologação)
- `supabase/functions/ewgest-omie/index.ts` — entrypoint completo com:
  - Autenticação JWT + sessão única (`ew_sessoes_unicas`) + verificação de permissões no servidor (`ew_meu_nivel`).
  - Criptografia `AES-256-GCM` de credenciais no backend (`OMIE_CREDENTIAL_KEY`) ou referência pura a *Supabase Secrets* (`secret_ref`).
  - Bloqueio permanente de métodos fiscais/destrutivos (`FaturarOS`, `FaturarOSLote`, `FaturarPedidoVenda`, `FaturarRemessa`, `IncluirContaReceber`, `AlterarContaReceber`, `LancarRecebimento`, `IncluirContaPagar`, `AlterarContaPagar`, `LancarPagamento`, `ExcluirCliente`, `ExcluirProjeto`, `ExcluirProduto`, `ExcluirOS`, `ExcluirPedCompra`).
  - Forçamento de `cab.cEtapa = '10'` (etapa inicial sem emissão de NFS-e) em toda OS.
  - Trava `OMIE_LIBERAR_PRODUCAO` retornando `423 bloqueado_integridade` para qualquer tentativa em modo `producao` até homologação do PR #240.
  - **Prevenção de duplicidades no servidor (inclusive em envios simultâneos e pós-timeout no navegador):**
    - Lock lógico em voo (`inFlightLocks` / `comLockIdempotente`) bloqueando envios simultâneos da mesma chave de integração.
    - `cadastrar_cliente_obra`: usa `UpsertClienteCpfCnpj` com `codigo_cliente_integracao` determinístico.
    - `cadastrar_obra_projeto`: exige `codInt`, consulta antes `ew_omie_vinculos` e `ConsultarProjeto({ codInt })` no OMIE; se o projeto já existir, promove automaticamente para `AlterarProjeto` (`reconciliado_idempotente: true`).
    - `cadastrar_produtos_obra`: exige NCM fiscal confirmado (8 dígitos) por item, consulta `ew_omie_vinculos` e `ConsultarProduto({ codigo_produto_integracao })` antes de `IncluirProduto`, promovendo automaticamente para `AlterarProduto` sem duplicar.
    - `enviar_pedido_venda`: exige `codigo_pedido_integracao`, força `cabecalho.etapa = '10'` (sem emitir NF-e), consulta `ew_omie_vinculos` e `ConsultarPedido({ codigo_pedido_integracao })` antes de `IncluirPedido`, promovendo automaticamente para `AlterarPedido` (`reconciliado_idempotente: true`).
    - `enviar_ordem_servico`: exige `cCodIntOS`, força `cab.cEtapa = '10'` (sem emitir NFS-e), consulta `ew_omie_ordens_servico_envios` e `ConsultarOS({ cCodIntOS })` antes de `IncluirOS`, promovendo automaticamente para `AlterarOS` (`reconciliado_idempotente: true`).
    - `importar_pedidos_compra`: deduplicação por `(empresa_id, omie_n_cod_ped)` em `ew_omie_pedidos_compra_espelho`.
    - `consultar_situacao_faturamentos` (OMIE → EWGEST): consulta `ConsultarOS` e `ConsultarPedido` para os vínculos da obra e reporta etapas, status e divergências.
- `supabase/functions/ewgest-omie/deno.json` — dependência pinada `npm:@supabase/supabase-js@2.119.0`.

---

## 2. Requisitos dos Supabase Secrets (NUNCA expor valores)

| Secret | Edge Function | Obrigatório | Finalidade e restrição |
|---|---|---|---|
| `SUPABASE_URL` | Ambas | Sim (automático no Supabase) | URL do projeto Supabase de destino. |
| `SUPABASE_ANON_KEY` | Ambas | Sim (automático no Supabase) | Chave anônima usada para validar o JWT do usuário. |
| `SUPABASE_SERVICE_ROLE_KEY` | `ewgest-omie` | Sim (automático no Supabase) | Acesso servidor para tabelas `ew_omie_*` após validação de sessão e permissões. Não usada por `ewgest-omie-consulta`. |
| `OMIE_DEMO_EMPRESA_ID` | `ewgest-omie-consulta` | Sim | UUID da empresa autorizada a executar a consulta somente leitura de demonstração. |
| `OMIE_APP_KEY_GVG_HOMOLOG` | `ewgest-omie-consulta` (e opcionalmente `ewgest-omie` via `secret_ref`) | Sim (homologação) | App Key exclusiva do **Aplicativo Teste** do OMIE. Nunca usar credencial de produção em homologação. |
| `OMIE_APP_SECRET_GVG_HOMOLOG` | `ewgest-omie-consulta` (e opcionalmente `ewgest-omie` via `secret_ref`) | Sim (homologação) | App Secret exclusiva do **Aplicativo Teste** do OMIE. |
| `OMIE_CREDENTIAL_KEY` | `ewgest-omie` | Sim (se salvar credenciais cifradas) | Chave mestra aleatória com `>= 24` caracteres para criptografia `AES-256-GCM` no backend. |
| `OMIE_ALLOW_PREVIEW_ORIGINS` | Ambas | Não (padrão `false`) | Se `true`, libera origens `https://*.ewgest.pages.dev` para testes em prévias do Cloudflare Pages. Manter `false` em produção. |
| `OMIE_LIBERAR_PRODUCAO` | `ewgest-omie` | **MANTER AUSENTE / `false`** | Trava de segurança: enquanto ausente ou diferente de `'true'`, qualquer tentativa em `modo_operacao = 'producao'` retorna `423 bloqueado_integridade`. |

---

## 3. Comandos de implantação em homologação (para o agente autorizado)

> Executar apontando **exclusivamente** para o projeto de homologação (`<REF_HOMOLOGACAO>`), nunca para `ewgest-producao`.

```bash
# 1. Conferir secrets cadastrados (lista apenas os nomes, nunca imprime valores)
supabase secrets list --project-ref <REF_HOMOLOGACAO>

# 2. Implantar ewgest-omie-consulta (ativa correção Client-5113)
supabase functions deploy ewgest-omie-consulta --project-ref <REF_HOMOLOGACAO>

# 3. Implantar ewgest-omie (ativa idempotência no servidor + trava de produção)
supabase functions deploy ewgest-omie --project-ref <REF_HOMOLOGACAO>
```

### Validação pós-deploy (somente leitura)
1. Testar `POST /functions/v1/ewgest-omie-consulta` com JWT de usuário nível 01 da empresa `OMIE_DEMO_EMPRESA_ID`:
   - Aplicativo Teste vazio deve retornar `HTTP 200` com `{ ok: true, consulta_real: true, modo: "somente_leitura", total_registros: 0, registros_retornados: 0, latencia_ms: <n> }`.
2. Testar origem não autorizada → deve retornar `HTTP 403`.
3. Testar usuário sem permissão (nível 08) → deve retornar `HTTP 403`.

---

## 4. Roteiro de homologação da proposta SQL do PR #240 (SEM aplicar em produção)

- **PR:** `#240` (`gemini/fix-integridade-obra-reimportada`, commit `90ade80`, **35/35 checks aprovados** incluindo `integridade-obra-reimportada-postgres`).
- **Proposta SQL:** `database/proposals/20261221_integridade_faturamento_obras_arquivadas.sql`
- **Rollback versionado e testado:** `database/rollback/20261221_rollback_integridade_faturamento_obras_arquivadas.sql`
- **Teste automatizado PostgreSQL:** `scripts/test-integridade-obra-reimportada-postgres.sql`

### Passos de homologação (apenas em `ewgest-restauracao-teste` / homologação)
1. Executar em modo **somente leitura** as 3 consultas `SELECT` documentadas na Seção 3 de `docs/INTEGRIDADE_OBRA_REIMPORTADA_FATURAMENTO.md` para registrar a contagem inicial de obras arquivadas/reimportadas e eventuais faturamentos residuais.
2. Aplicar `database/proposals/20261221_integridade_faturamento_obras_arquivadas.sql` em **homologação** (nunca em produção sem autorização explícita e backup confirmado).
3. Executar `SELECT public.ew_auditoria_faturamento_obras_arquivadas('<EMPRESA_ID>');` e confirmar:
   - Obras ativas reimportadas zeradas aparecem com `0` faturamentos;
   - Obras arquivadas preservam histórico legítimo com rótulo `[Arquivada]` sem vazar para a obra nova;
   - Inserção de novo faturamento em obra arquivada é bloqueada pelo trigger `ew_faturamento_bloquear_obra_arquivada`.
4. Validar o rollback em homologação com `database/rollback/20261221_rollback_integridade_faturamento_obras_arquivadas.sql` (confirma remoção limpa sem perda de dados históricos) e reaplicar a proposta na base de homologação.
5. Somente após homologação aprovada e autorização humana explícita, planejar janela controlada para produção.
