# Coordenação de sessões — proposta isolada
Tarefa #189. Não alterar o PR #196 durante CI. Branch própria baseada em main, dependência fixa do PR #195 (1aeba9c04fc9e1a106c1dc83096a6ea36dba98a2).
## Diagnóstico
A definição real de ew_controlar_sessao_unica foi consultada somente leitura. Ela verifica cadastro ativo antes de adquirir a trava por usuário (hashtextextended, seed 776661). Transições do PR #195 não usam essa trava. Uma concorrência entre desativação e abertura de sessão precisa de verificação após aquisição da trava.
## Proposta
Cópia privada da função (não substitui RPC pública), com validação de perfil/nível coerentes, exclusão lógica, existência e prazo da sessão Auth, identidade não excluída/não banida, após trava por usuário. Wrapper privado de transições registradas adquire as travas de ator e alvo em ordem determinística, antes dos locks de linha. Não concede execução a papéis API nem altera flags. Depende das rotinas privadas do #195. Não chama nem modifica Auth.
## Ensaios
Fixture PostgreSQL descartável, duas conexões, duas ordens: desativação primeiro (nova sessão recusada); sessão primeiro (desativação remove registro). A preparação não comprova execução, sobreposição efetiva ou segurança do ambiente real. Antes de liberar, exigir confirmação de espera em lock, testes de sessão expirada, banimento, divergência de vínculo, dois dispositivos, revogação de flag e verificação de tokens em cada RPC crítica. Integrar o wrapper ao diário #196 com ordem de locks revisada; a proposta atual é separada. Validar impacto de alteração administrativa concorrente, login legado e fluxos Auth. Nenhuma API nova, migração aplicada ou alteração de cadastro real.
## Gate
PR #196 corrigido em CI; não reiniciar a fila por esta branch. Vínculo administrativo sem cadastro permanece preservado até origem comprovada. Backup real, restauração isolada e H01–H12 pendentes. #186 bloqueado. Rollback: descartar os arquivos de proposta, sem efeito em banco real.
