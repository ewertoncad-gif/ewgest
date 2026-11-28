# Consolidação piloto — etapa 01

Fontes fixadas por SHA no SQL. A ordem preserva a base, as relações e os triggers originais. Os grants dos novos endpoints ficam adiados; o preflight revoga explicitamente a execução das funções novas e verifica RLS. O arquivo `scripts/preflight-piloto-base-industrial.sql` roda com rollback obrigatório. Não é migration automática, não usar em produção. Exige faturamento vazio; histórico não vazio bloqueia execução. Nenhuma alteração de flags existentes, nem PR 186.

Ensaio no projeto hospedado `ewgest-restauracao-teste`: primeiro bloco estrutural executou, 21 tabelas criadas dentro da transação e RH/ferramentas presentes; consulta posterior confirmou rollback completo. Ainda faltam os blocos de conciliação, documentos, cadastro, revisão de ACL e autorização real para promover a estrutura.
