# Gate de recuperação — PR 219 (somente homologação)

A aprovação do CI não autoriza implantação. O ensaio usa PostgreSQL local descartável, sem dados da GVG, e restaura o dump lógico em outro banco do mesmo serviço. Compara contagens e fingerprints de oito tabelas financeiras, históricos, invariantes e ACL de funções. Não testa Auth, Storage, segredos, disponibilidade regional, restauração em outro servidor ou PITR.

## Gates antes da implantação
- CI verde no SHA final; revisar logs de concorrência, SQLSTATE 40P01 e tempos.
- Revisão de proprietário sem login, grants, RLS, flags reais dos oito níveis, isolamento de empresas e revogação de sessão em ambiente de homologação real.
- Backup completo autorizado, incluindo banco, Auth e Storage; restauração isolada, verificação de anexos, chaves e integridade, RPO/RTO medidos e aceitos.
- Homologação humana pelos setores RH, almoxarifado, compras, técnico, fabricação, expedição e financeiro, com obra de teste do início ao fim.
- Plano de reversão aprovado, janela e responsável identificados. PR 186 continua bloqueado. Não executar migrações de produção nem mesclar por aprovação automática.

## Recuperação integral — roteiro para ambiente isolado
1. Inventariar versões, extensões, esquemas, políticas, funções, roles, configurações Auth, buckets e objetos Storage sem copiar segredos para Git ou CI.
2. Exportar banco e metadados Auth por mecanismo autorizado do Supabase; preservar correspondência de UUID de usuários, identidades e empresas. Validar procedimento de redefinição/revogação de sessões e configuração de provedores no destino.
3. Copiar objetos Storage separadamente via interface autorizada, com manifesto de caminho, bucket, tamanho e SHA-256; reconciliar metadados com bytes, incluindo anexos e políticas de acesso.
4. Restaurar em projeto separado sem integrações externas ativas; validar login sintético, acesso por empresa, arquivos públicos/privados, downloads e bloqueio de acesso cruzado. Medir RPO/RTO e registrar evidência sem dados pessoais.
5. Não promover ambiente restaurado nem alterar produção automaticamente. O ensaio local não comprova Auth/Storage reais.

## Verificador offline de exportações
O script `scripts/test-homologacao-instalacao-recuperacao-arquivos.mjs` aceita dois diretórios de exportações autorizadas e compara UUIDs de usuários, identidades (somente id, user_id, provider), vínculos por empresa e nível, buckets e seus indicadores públicos, metadados de objetos, tamanhos e SHA-256 dos bytes. Cada diretório contém metadata.json (version=1, users, identities, memberships, buckets, objects) e objects/<bucket>/<path>. Não incluir e-mails, credenciais, hashes de senha, tokens, segredos ou dados pessoais em Git/CI. O ensaio automático usa apenas arquivos sintéticos; a exportação/importação real, políticas de buckets, login e revogação de sessão ainda exigem ambiente isolado autorizado. Não interpretar o verificador offline como backup integral de Auth.

A auditoria de restauração também compara o conteúdo de todas as tabelas comuns dos esquemas operacionais presentes na fixture, definições de funções e constraints. Mede tamanho e tempos do backup sintético, e realiza teste negativo de concessão indevida de SELECT no banco restaurado, seguido de revogação e nova comparação. Não são medições de RPO/RTO de produção.

## Ensaio adicional com serviços reais locais
O workflow homologacao-supabase-recovery.yml cria uma stack Supabase local descartável, sem projeto vinculado, testa duas contas sintéticas, revogação de refresh, dump de auth.users/auth.identities, exclusão e recuperação das contas, login preservando UUID, download/upload de um objeto privado por API, verificação SHA-256 e acesso cruzado bloqueado. O teste restaura dentro da mesma stack e não transporta sessões; JWTs já emitidos podem continuar válidos até expirar. Não substitui restauração independente de projeto hospedado, recuperação de todos os esquemas/objetos nem as políticas reais da GVG. Nenhum segredo, dump ou arquivo é publicado como artefato. A stack é descartada ao final.

A consulta de catálogo do projeto restaurado (somente leitura) mostrou que ew_sessao_eh_atual verificava a sessão única local sem consultar auth.sessions. O ensaio Supabase incorpora as quatro funções efetivas desse catálogo e uma proposta de endurecimento para exigir a sessão Auth ativa, com dados sintéticos e JWTs reais. Testa substituição de dispositivo, revogação de flag, RLS entre empresas e tentativa de reutilizar token antigo após recuperar contas. Não é migração e não altera o projeto hospedado. As flags da GVG permanecem intocadas.
