# Consolidação de propostas e critérios do piloto GVG
Tarefa #189. Revisões de referência 28/11/2026. Não é pacote de migrações. Não aplicar as propostas sequencialmente por número de PR.
| Grupo | PRs | Dependência / limite |
|---|---|---|
| Romaneios e numeração | 186 | BLOQUEADO operacionalmente; não incluir nem executar por outros caminhos |
| Faturamento e estornos | 190–191 | Estrutura fracionada e guardas, sem prova na base real |
| Financeiro, custos e backup | 192–193 | Base privada, rateio, DRE; restore sintético não é backup real |
| Sessão, RLS e Auth | 194–198 | Propostas privadas, sessão real e integração Auth pendentes |
| Dependências dos setores | 199 | Matriz, não migração |
| RH e patrimônio | 200–203 | Fixtures, integração com #192; depreciação sem automatismo contábil |
| Origens e guardas | 204–206 | Manutenção de #204 substituída pela autoridade vigente #208; não aplicar isoladamente |
| Interface conciliação | 207 | Base de #214/#216 e deste PR; não integrar arquivos sobrepostos independentemente |
| Manutenção | 208–209 | Autoridade existente, diagnóstico e concorrência |
| Documento | 210, 212, 215 | Identidade opcional, chave NF-e, adapter dedicado sem grant; #215 CI corrigido ainda em conferência |
| Carga e paginação | 211, 213 | Fixtures, não mede rede; offset não é snapshot |
| Interface documental e paginação | 214, 216 | Capacidades explícitas, adapter sem grant; SQL combinado não testado |
| Navegador | este PR | Recortes de funções reais no DOM Chrome, respostas sintéticas; não testa app completo/servidor real |
## Ordem de aceite
A primeira etapa é uma revisão de dependências e catálogos em leitura, com as diferenças reais da homologação, revisão humana e plano de rollback. A segunda é validar, em fixture, o contrato completo com papéis de banco e sessão/empresa, incluindo adapter documental e paginado; nenhum grant em Supabase. A terceira é homologação operacional autorizada com H01–H12, rastreando material da compra ao faturamento, estornos e custos, oito níveis e usuários reais de teste. A quarta é recuperar backup real em destino isolado com Auth e Storage, conferir hashes e obter aceite GVG. Só então considerar publicação; #186 continua gate independente. Não usar PR aprovado como evidência de implantação.
## Navegador
Executar o ensaio local sem credenciais, Chrome headless 1280x900 e 390x844. Testa funções reais recortadas, DOM e eventos, 8 níveis simulados, navegação, totais globais, respostas antigas após troca de competência/empresa, capacidade ausente, fornecedor escapado e revogação de flag. Não testa CSS completo do app nem integração REST/DB, nem ações de gravação; nenhum endpoint é chamado de verdade. CI pendente. 
Reversão: descartar branch. Nenhuma alteração no Supabase, dados, históricos, permissões ou produção.