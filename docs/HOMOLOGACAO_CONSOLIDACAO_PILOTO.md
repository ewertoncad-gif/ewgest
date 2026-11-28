# Consolidação piloto — etapa 01

Fontes fixadas por SHA no SQL. A ordem preserva a base, as relações e os triggers originais. Os grants dos novos endpoints ficam adiados; o preflight revoga explicitamente a execução das funções novas e verifica RLS. O arquivo `scripts/preflight-piloto-base-industrial.sql` roda com rollback obrigatório. Não é migration automática, não usar em produção. Exige faturamento vazio; histórico não vazio bloqueia execução. Nenhuma alteração de flags existentes, nem PR 186.

Ensaio no projeto hospedado `ewgest-restauracao-teste`: primeiro bloco estrutural executou, 21 tabelas criadas dentro da transação e RH/ferramentas presentes; consulta posterior confirmou rollback completo. Ainda faltam os blocos de conciliação, documentos, cadastro, revisão de ACL e autorização real para promover a estrutura.

## Etapa 02 e interface
Ensaio transacional hospedado: 30 tabelas privadas, 2 níveis de reserva, 0 endpoints novos expostos, funções fiscal/RH/patrimônio presentes; rollback confirmado por nova consulta. A base restaurada tem 0 contas EWGEST ativas e ainda não possui flags RH/ferramentas. Não promover a restauração sem backup completo e identidades autorizadas. 

Compilação estática candidata: `EWGEST_PILOT_PROJECT_REF=evvoqgkldmpesmyyivzt EWGEST_PILOT_PUBLIC_KEY=<chave pública do projeto isolado> node scripts/build-piloto-isolado.mjs`. Somente chave publicável/anon; para JWT o script confere ref. Para sb_publishable a vinculação é confirmada pelo serviço no login (não pode ser deduzida localmente). Gerar diretório novo, não publicar no domínio principal; servir sob origem de homologação exclusiva, acesso restrito, HTTPS. A aplicação original permanece apontada para produção, sem alterações. A compilação aponta para restauração, CSP bloqueia conexões externas e usa namespace de sessão distinto. O piloto de instalação permanece desativado até consolidar seus endpoints. Nenhum deploy realizado. O teste usa chave sintética e não chama o banco.

## Ativação fechada candidata
O arquivo 03 contém um guard prévio e o bloco final; o executor deve inserir 01/02 entre os marcadores. Somente restauração sem obras, contas EWGEST e objetos Storage, com uma conta Auth pré-existente preservada. Adiciona flags RH/ferramentas sem conceder direitos ao cadastro original, preserva todas as flags anteriores, endurece validação de sessão com auth.sessions e mantém todos os novos endpoints fechados. Não equivale a piloto autenticado nem altera produção.

## Base fechada aplicada em 28/11
Migração `piloto_restauracao_base_fechada_219` aplicada somente em ewgest-restauracao-teste. Consulta posterior: 30 tabelas privadas, 0 sem RLS, 59 flags, 144 permissões ativas originais, 10 níveis, 0 logins EWGEST, 1 conta Auth, 0 obras/faturas/objetos. RPCs novas verificadas sem grants a anon/authenticated. O SQL 04 prepara duas empresas sintéticas com dez níveis próprios e locais/emissores fictícios, sem alterar flags da empresa original. A matriz dos novos setores é apenas de ensaio, não proposta de alteração de acessos da GVG: RH em 1/2/8 e ferramentas em 1/2/4, reservas fechadas. Não cria contas Auth nem autoriza o piloto na internet.
