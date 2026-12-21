# EWGEST — Histórico compartilhado de desenvolvimento

Este é o **ponto de entrada** que **ChatGPT, Gemini (Antigravity), Claude** e os desenvolvedores devem consultar antes de mexer no EWGEST. O registro oficial e atualizado fica no **histórico do próprio GitHub**, não em uma conversa isolada.

## Onde acompanhar as alterações de verdade

| Fonte | Link | Para que serve |
|---|---|---|
| Tarefas e decisões | [Issues](https://github.com/ewertoncad-gif/ewgest/issues) | Registrar pedidos, responsável, riscos, decisões e aceite |
| Alterações em andamento | [Pull Requests abertos](https://github.com/ewertoncad-gif/ewgest/pulls?q=is%3Apr+is%3Aopen) | Ver exatamente o que cada pessoa ou IA está modificando antes de integrar |
| Alterações integradas | [Pull Requests concluídos](https://github.com/ewertoncad-gif/ewgest/pulls?q=is%3Apr+is%3Amerged) | Histórico revisável das alterações integradas via PR |
| Todas as alterações da branch principal | [Commits da main](https://github.com/ewertoncad-gif/ewgest/commits/main/) | Inclui alterações diretas que não passaram por PR |
| Estado atual e continuidade ChatGPT/Gemini | [CONTINUIDADE_DESENVOLVIMENTO.md](CONTINUIDADE_DESENVOLVIMENTO.md) | Inventário de entregas, backlog priorizado, bloqueios preservados e testes locais/CI |
| Segurança, rotação e backups | [PROCEDIMENTO_ROTACAO_CREDENCIAIS_E_BACKUPS.md](PROCEDIMENTO_ROTACAO_CREDENCIAIS_E_BACKUPS.md) | Roteiro de rotação de credenciais, proteção de backups e visibilidade do repositório |
| Regras comuns | [AGENTS.md](../AGENTS.md) | Regras compartilhadas das IAs e dos desenvolvedores |
| Instruções do Claude | [CLAUDE.md](../CLAUDE.md) | O Claude deve seguir as mesmas regras |

**Importante:** esta página é um índice; ela **não se atualiza com resumos escritos automaticamente**. Os links acima abrem as fontes atualizadas do GitHub. Se alguém fizer alterações sem PR, elas aparecerão nos commits, mas poderão não ter o contexto de testes e decisões. Por isso o PR é o registro preferido.

## Rotina para desenvolvimento contínuo (ChatGPT, Gemini e equipe)

1. **Antes:** ler `AGENTS.md`, este índice e `docs/CONTINUIDADE_DESENVOLVIMENTO.md`; consultar commits recentes, PRs abertos e issues. Quem usa Claude também deve ler `CLAUDE.md`.
2. **Distribuir:** uma tarefa por issue, com responsável definido; avisar quando a mudança afeta módulos ou arquivos em uso por outra pessoa/agente (atenção especial a `app.html`).
3. **Desenvolver em branches isoladas:** atualizar a cópia local e trabalhar em branch própria sem interferir nas branches de outro agente:
   - **Gemini / Antigravity:** utilizar exclusivamente prefixo `gemini/<assunto>`.
   - **ChatGPT / equipe:** utilizar `feature/<assunto>`, `fix/<assunto>` ou branch dedicada acordada na issue.
   - A `main` é a referência oficial, nunca um espaço compartilhado de experimentação.
4. **Registrar:** abrir PR para `main`; o GitHub preenche o modelo em `.github/PULL_REQUEST_TEMPLATE.md`. Informar objetivo, arquivos/tabelas, riscos, testes, mudanças no Supabase e rollback.
5. **Revisar:** responsável pelo EWGEST revisa e autoriza a integração e eventual publicação, principalmente quando envolve dados reais ou banco de produção.
6. **Depois:** o próximo agente (ChatGPT, Gemini ou Claude) lê o PR, os commits atualizados e `docs/CONTINUIDADE_DESENVOLVIMENTO.md` antes de iniciar ou continuar sua tarefa.

## Padrão de resumo rápido para um colega

```text
EWGEST | Atualização de desenvolvimento
Pessoa / IA:
Issue:
Branch / PR / commit:
O que mudou:
Arquivos e tabelas afetados:
Testes feitos (ou não feitos):
Há alteração no banco? Foi aplicada onde?
Riscos para outros módulos:
Status: proposto / em desenvolvimento / aguardando revisão / integrado / publicado
```

## Proteção de dados, sincronização e limitações

- **Nunca enviar** tokens, senhas, secrets, chaves administrativas ou dados pessoais para issues, PRs ou arquivos.
- **Não aplicar SQL perigoso em produção** sem aprovação e validação adequadas. Migrar o banco não é o mesmo que alterar o código.
- Os três assistentes **não se comunicam automaticamente** entre plataformas; cada um precisa abrir GitHub, ler os registros novos e trabalhar com o estado real dos arquivos.
- A existência destes modelos **não obriga tecnicamente** ninguém a abrir PR e **não bloqueia** commits diretos na `main`. Proteção de branch, revisões obrigatórias, backups e deploy controlado exigem configuração separada.
- Se o ambiente de testes estiver indisponível, não usar produção como substituto e declarar os testes pendentes.
- Ao trabalhar no extenso `app.html`, evitar alterações paralelas nos mesmos trechos.

## Arquivos que configuram este processo

- `AGENTS.md` — regras compartilhadas.
- `CLAUDE.md` — orientações do Claude.
- `.github/ISSUE_TEMPLATE/tarefa.md` — formulário de abertura de tarefa.
- `.github/PULL_REQUEST_TEMPLATE.md` — formulário de registro/revisão de alteração.
- `docs/HISTORICO_DESENVOLVIMENTO.md` — este índice.

**Objetivo:** qualquer IA ou desenvolvedor consegue identificar quem alterou o quê, por quê, se foi testado, e o que pode afetar o trabalho dos outros, consultando os registros atuais do repositório.
