# Recuperação integrada de Auth — protótipo isolado
Tarefa #189. Branch independente da main, não modifica o PR #195 nem aciona nova rodada nele. Não aplicar em Supabase.
## Evidência
O script scripts/test-homologacao-recuperacao-auth-protocolo.mjs contém as mesmas funções puras executadas nesta revisão: 70 verificações aprovadas em memória, sem rede, sem credenciais e sem Supabase. Executar futuramente com node scripts/test-homologacao-recuperacao-auth-protocolo.mjs.
## Protocolo
- Desativação/exclusão: reservar -> confirmar negação local (cadastro/vínculo/sessão em uma transação) -> registrar início de Auth -> confirmar Auth -> concluir.
- Criação/reativação: reservar -> registrar início de Auth -> confirmar identidade e estado Auth -> confirmar transação local -> concluir. Não conceder acesso local enquanto a etapa Auth estiver incerta.
- Resposta incerta: não repetir chamada automaticamente, verificar evidência e encaminhar para reconciliação manual quando necessário. A confirmação exige evidência confiável; uma ação de operador não basta. Repetição de operação concluída não gera novo efeito.
- Revisão esperada e escopo de empresa/usuário/operação são verificados no modelo; operações pendentes bloqueiam outro pedido para o mesmo usuário. A função pura de consulta não implementa exclusão mútua real.
## Integração obrigatória ainda pendente
Persistência privada com chave de operação, ator, alvo, ação, versão e eventos append-only, sem credenciais. Compare-and-swap atômico, restrição única para operação pendente por usuário e verificação de sessão/flag/autorização em cada etapa; não confiar em booleano ou evento fornecido pelo navegador. O registro de início deve ser confirmado antes de chamada externa. Tratar queda antes e depois da confirmação, resultados externos ambíguos e prova da identidade criada pelo próprio fluxo, sem adoção de identidade existente nem armazenamento de senha. Criação precisa de reserva por login normalizado antes de existir UUID Auth, ausente do protótipo. Confirmar resultados observados no Auth e no banco, impedir reaplicação de operação antiga. A transição local deve confirmar efeito e diário na mesma transação; sem isso, o modelo não resolve falhas de persistência.
Concorrência de sessão: alinhar trava por usuário com ew_controlar_sessao_unica, revalidar vínculo, perfil/nível, estado de exclusão e sessão Auth depois de obter a trava. Testar desativação concorrente com assumir sessão e retirada de flag. Nenhuma alteração na função vigente neste trabalho.
## Reconciliação
Vínculo administrativo sem cadastro na homologação permanece preservado; não restaurar identidade, gerar cadastro ou revogar sessão automaticamente. Confirmar origem documental e autorização responsável; depois revisar em ambiente isolado.
## Critérios para piloto
CI do PR #195 aprovado (incluindo concorrência/idempotência), integração de recuperação e controle de sessão testados, backup real comprovado e restauração isolada, validação de oito níveis e duas empresas, H01–H12, revisão e aceite. PR #186 continua bloqueado. Não integrar na main nem publicar. Reversão: descartar proposta isolada/revert de arquivos; nenhum banco alterado.
