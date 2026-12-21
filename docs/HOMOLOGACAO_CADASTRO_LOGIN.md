# Homologação GVG — compatibilização do cadastro de login
Tarefa #189. Proposta não aplicada. Nenhuma alteração de Supabase, permissões, flags, credenciais ou PR #186.
## Diagnóstico
Catálogo de 28/11/2026: homologação possui 0 cadastros (não prova autenticação); 4 colunas ausentes: login_chave, excluido_por, criado_em, atualizado_em. Nome/login permitem nulo. Sete divergências de constraints: FK autoria, CHECK login, CHECK nome, CHECK perfil, UNIQUE login_chave, UNIQUE usuário/empresa e FK de usuário com ON DELETE RESTRICT. PK de usuário, FK de empresa e faixa de níveis já existem. Nenhum gatilho na tabela em ambos os ambientes.
## Proposta
Replica expressão gerada e constraints do catálogo de produção, sem modificar níveis ou privilégios. Unicidade global de login normalizado, inclusive registros excluídos, preserva regra vigente; não transforma login em unicidade por empresa. A PK de usuário continua vigente. Campos históricos são adicionados com default now() exclusivamente se tabela vazia: o guard recusa base preenchida e estrutura divergente. Não inventar datas, nomes, logins ou autoria nem apagar registros para passar no guard. atualizado_em com default não é atualização automática; rotinas de escrita precisam manter o campo. A faixa 01–08 e default 08 permanecem. Não resolve RLS/grants divergentes nem rotinas de gerenciamento de contas.
## Ensaio
PostgreSQL 17 descartável, com tabela auth.users mínima, duas empresas e UUIDs fictícios. Verifica guard de cadastro preenchido, normalização, duplicidade inclusive entre empresas, nomes e logins inválidos, perfil, identidade duplicada, autoria inexistente, exclusão física bloqueada, exclusão lógica preservada, login de excluído reservado, nível padrão e ACL/RLS sintéticas. CI pendente. Não testa Auth real nem alteração via RPC. Não executa o PR #186.
## Condições para homologação
1. Confirmar backup real e recuperação isolada; obter autorização para alteração estrutural.
2. Conferir catálogo e preflight novamente. Se houver registros, elaborar plano separado de preservação e comprovação de datas. Não ajustar dados automaticamente.
3. Validar dependências dos PRs #190–194, especialmente autorização, cadastro de usuários, RLS e grants por operação. O inventário por referência textual em funções públicas encontrou diferenças entre ambientes e não equivale a grafo de dependências completo.
4. Executar proposta somente em homologação autorizada, em transação; comparar catálogo antes/depois e preservar flags. Ainda não executada.
5. Provisionar duas empresas fictícias e oito níveis, validar login real e sessão única, operações permitidas/negadas e fluxo H01–H12. Exigir conciliação, recuperação, aceite e plano de retorno antes do piloto. Bloqueio #186 mantido.
Reversão antes de commit: rollback integral. Após commit, não remover colunas com dados novos; recuperação autorizada ou migração corretiva revisada. Não restaurar sobre produção.
