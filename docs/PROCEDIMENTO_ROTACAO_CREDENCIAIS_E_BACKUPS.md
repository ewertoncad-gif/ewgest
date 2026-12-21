# EWGEST — Procedimento Seguro de Rotação de Credenciais, Proteção de Backups e Transição para Repositório Privado

> Documento operacional de segurança para o proprietário do EWGEST.
> **Nunca registrar neste documento (ou em commits, issues, PRs e chats) senhas, tokens, connection strings com senha, chaves `service_role` ou dados fiscais reais.**

---

## 1. Princípio de preservação dos logins operacionais

As ações descritas neste procedimento atuam **exclusivamente sobre credenciais de infraestrutura e desenvolvimento** (GitHub, PostgreSQL/Supabase administrativo, Cloudflare e passphrase de backup).

- **NÃO alterar nem excluir** contas em *Supabase → Authentication → Users*, `public.usuarios_login` ou `public.usuarios_empresas`.
- Os logins operacionais dos usuários internos do EWGEST (incluindo gerência, almoxarifado, técnico, financeiro e consulta) **permanecem intactos e em operação contínua**.
- **Atenção ao JWT Secret do Supabase:** não rotacionar o *JWT Secret* sem janela planejada; rotacioná-lo não exclui contas, mas invalida sessões ativas exigindo novo login dos usuários.

---

## 2. Pré-requisitos e ordem segura de execução

Execute as etapas nesta sequência para evitar perda de acesso, interrupção de backup ou quebra de publicação:

1. Conferência manual de acessos residuais nos painéis (GitHub, Supabase, Cloudflare).
2. Rotação da senha do banco PostgreSQL (`SUPABASE_DB_PASSWORD`) — produção e staging.
3. Rotação das chaves administrativas de API do Supabase (`service_role` / Secret API Keys).
4. Rotação da frase de criptografia de backups (`BACKUP_PASSPHRASE`), validação de novo backup e planejamento de migração para storage privado.
5. Transição do repositório `ewertoncad-gif/ewgest` para **privado** + verificação das integrações (GitHub Actions, Cloudflare Pages, ChatGPT, Antigravity).
6. Endurecimento de governança do GitHub (*Branch Protection*, *Environments*, limpeza gradual de branches obsoletas).

---

## 3. Passo a passo — Conferência de acessos residuais

### 3.1. GitHub (`ewertoncad-gif/ewgest` e conta proprietária)
1. Em **Repository → Settings → Collaborators**: confirmar que somente o proprietário possui acesso e que não há convites pendentes.
2. Em **Repository → Settings → Deploy keys** e **Webhooks**: confirmar que não existem chaves ou webhooks desconhecidos.
3. Em **Account Settings → Applications → Authorized GitHub Apps / OAuth Apps**: confirmar que apenas integrações autorizadas pelo proprietário permanecem ativas (Cloudflare Workers & Pages, Antigravity for GitHub, conector do ChatGPT).
4. Em **Account Settings → Developer settings → Personal access tokens** e **SSH and GPG keys**: revogar qualquer token ou chave antiga que possa ter sido usada em máquinas de terceiros.

### 3.2. Supabase (`ewgest-producao` e `ewgest-restauracao-teste`)
1. Em **Organization → Team**: confirmar que apenas o proprietário permanece como membro.
2. Em **Database → Roles**: confirmar que não existem roles SQL adicionais criadas para desenvolvimento com privilégios elevados.
3. Em **Account → Access Tokens (PAT)**: revogar tokens pessoais antigos que não estejam sob controle exclusivo do proprietário.

### 3.3. Cloudflare
1. Em **Manage Account → Members**: confirmar que apenas o proprietário possui acesso.
2. Em **My Profile → API Tokens** e **Account API Tokens**: revogar qualquer token antigo ou sem uso comprovado.
3. Em **Workers & Pages → `ewgest` → Settings → Environment Variables**: confirmar ausência de credenciais residuais.

---

## 4. Passo a passo — Rotação segura de credenciais

### 4.1. Senha do banco PostgreSQL (`SUPABASE_DB_PASSWORD`)
1. Gerar uma nova senha forte (mínimo 24 caracteres aleatórios) em gerenciador de senhas do proprietário.
2. No **Supabase Dashboard (`ewgest-producao`) → Project Settings → Database → Database Password**, aplicar a nova senha.
3. Atualizar imediatamente o secret **`SUPABASE_DB_PASSWORD`** em **GitHub → Repository → Settings → Secrets and variables → Actions**.
4. Repetir o passo 2 para o projeto **`ewgest-restauracao-teste`** usando uma senha **diferente** da de produção (nunca reutilizar senha entre produção e staging).
5. Validar executando manualmente o workflow **EWGEST - Backup criptografado** (`backup.yml` via `workflow_dispatch`) e confirmando conclusão `success`.

> **Impacto operacional:** zero. O frontend e os logins operacionais usam Supabase Auth + PostgREST e não dependem da senha direta do PostgreSQL.

### 4.2. Chaves administrativas do Supabase (`service_role` / Secret API Keys)
1. No **Supabase Dashboard (`ewgest-producao`) → Project Settings → API Keys**:
   - Criar uma nova *Secret API Key* (ou rotacionar a chave administrativa conforme o modelo ativo no projeto).
   - Em **Edge Functions → `ewgest-acesso` → Secrets**, verificar se `SUPABASE_SERVICE_ROLE_KEY` é provida automaticamente pela plataforma Supabase (padrão) ou definida como secret customizado. Se for customizada, atualizar o valor antes de revogar a chave antiga.
2. Testar o login operacional em `https://ewgest.com.br/app` com uma conta de teste/administrador para comprovar que `ewgest-acesso` autentica e lista usuários normalmente.
3. Somente após o teste bem-sucedido, revogar/desativar a chave administrativa anterior.
4. Repetir a rotação no projeto **`ewgest-restauracao-teste`**.

### 4.3. Frase de criptografia dos backups (`BACKUP_PASSPHRASE`) e proteção dos artefatos
1. **Preservar a frase antiga em cofre offline** (separada do GitHub) apenas enquanto houver necessidade de ler eventuais backups antigos já baixados.
2. Gerar uma nova passphrase forte (mínimo 32 caracteres aleatórios) e salvá-la no cofre do proprietário.
3. Atualizar o secret **`BACKUP_PASSPHRASE`** em **GitHub → Settings → Secrets and variables → Actions**.
4. Executar `backup.yml` via `workflow_dispatch` e confirmar conclusão `success` (o próprio workflow já valida a descriptografia e integridade do `.tar.gz.gpg`).
5. **Somente após confirmar o novo backup válido (e após tornar o repositório privado):** remover os artefatos antigos de `ewgest-backup-*` cifrados com a frase anterior.
6. **Evolução recomendada para backups:** migrar o destino de armazenamento de artefatos do GitHub Actions para um bucket privado dedicado (ex.: Cloudflare R2 ou S3 privado com versionamento e política de retenção de 30 dias), mantendo o backup fora da superfície de CI/GitHub.
7. **Ensaio periódico de restauração:** validar o arquivo `.tar.gz.gpg` restaurando-o exclusivamente em instância PostgreSQL descartável e isolada (nunca em produção nem em staging compartilhado), destruindo a instância ao final.

---

## 5. Impactos de tornar o repositório `ewertoncad-gif/ewgest` PRIVADO

| Integração | O que muda ao tornar privado | Ação recomendada / cuidado |
|---|---|---|
| **GitHub Actions** | Deixa de ter minutos ilimitados. No plano **GitHub Free**, a cota passa a **2.000 min/mês** e **500 MB** de armazenamento de artefatos (no **GitHub Pro**: 3.000 min/mês e 1 GB). Com ~30 workflows disparando em cada `push` e `pull_request` (~1.000 runs medidos nos últimos 2 dias intensos ≈ ~1.060 min wall-clock), o desenvolvimento paralelo (ChatGPT + Gemini) pode atingir o limite Free rapidamente. | 1) Adicionar filtros `paths:` ou consolidar workflows PostgreSQL para reduzir containers repetidos por push.<br>2) Acompanhar o uso em *Billing → Actions* (ou avaliar GitHub Pro / limite de orçamento).<br>3) `Secret Scanning` gratuito completo de repos públicos deixa de incluir alertas avançados em repos privados pessoais; manter revisão rigorosa e zero segredos no git. |
| **Cloudflare Pages** | **Continua funcionando** com repositórios privados desde que o GitHub App **Cloudflare Workers & Pages** mantenha permissão sobre `ewertoncad-gif/ewgest`. | Após alterar a visibilidade, conferir em *GitHub → Settings → Installations → Cloudflare Workers & Pages* se o repositório continua autorizado e validar 1 deploy de preview em branch de teste. Adicionalmente, considerar proteger `*.ewgest.pages.dev` com **Cloudflare Access** (sem restringir `ewgest.com.br`). |
| **ChatGPT (Codex / conector GitHub)** | **Continua funcionando** com repositórios privados para a conta do proprietário, bloqueando automaticamente ex-colaboradores removidos. | Confirmar nas configurações do conector GitHub do ChatGPT que `ewertoncad-gif/ewgest` permanece na lista de repositórios autorizados. |
| **Antigravity** | **Continua funcionando** com repositórios privados enquanto o app **Antigravity for GitHub** tiver permissão sobre `ewertoncad-gif/ewgest` e o repositório permanecer anexado ao projeto. | Caso um comando `gh`/`git` retorne `404` após a troca, confirmar a autorização do repositório em `github.com/apps/antigravity-for-github/installations/new`. |

---

## 6. Governança recomendada após a rotação

1. **Branch Protection / Ruleset na `main`:** exigir Pull Request, revisão do proprietário e checks obrigatórios (`Verificar regras do EWGEST`) antes de mesclar.
2. **GitHub Environments:** criar environment `producao` com aprovação manual obrigatória para qualquer workflow futuro de migração em produção (manter o `backup.yml` agendado sem bloqueio manual para não interromper o cron diário).
3. **Higiene futura de branches:** após revisar com os desenvolvedores/agentes, arquivar ou excluir branches antigas já mescladas (~200+ branches remotas inativas), preservando integralmente as branches em uso (`feature/diretoria-espelhos`, `gemini/*` e o que permanecer ativo da trilha de homologação).
