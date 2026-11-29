# Ajustes da revisão visual GVG — 28/11/2026

## Implementado nesta etapa
- Sequência visual contínua 01–08, mantendo RH logo após Financeiro. IDs persistidos 01,02,03,04,05,08,06,07 permanecem intactos; seletores enviam os IDs originais.
- Seções expansíveis RH/Ferramentas com indicação explícita Abrir/Recolher, foco de teclado e área clicável.
- Atalho Cadastros > Máquinas e ferramentas para o cadastro existente, sem duplicar entidades e respeitando permissões.

## Pendências solicitadas
- Níveis 09 e 10 reais, inicialmente sem flags; revisar todos os limites, funções RPC, provisionamento, administração de usuários, RLS e testes antes de disponibilizar. Não simular níveis por HTML. Nomes editáveis e persistidos por empresa, com auditoria, mantendo nível 01 protegido.
- Cadastro de funções RH por empresa, lista de seleção, atalho e validação server-side, sem alterar textos históricos nem depender de texto digitado. Definir tratamento de funções antigas e inativas.
- Cadastro de máquinas, ferramentas, maletas e componentes: reaproveitar ativos individuais já existentes, acrescentar aquisição, valor, manutenção/depreciação gerencial, sem gerar duplicidade financeira; conferir conteúdo efetivamente entregue/devolvido e assinaturas. Separar tela de cadastro da operação após validar navegação.
- Cadastro fiscal por emissor (GVG/Artefal), destinatário e obra, classificação por operação; fabricação, instalação e insumos podem ter emissoras diferentes. Não assumir obra = destinatário fiscal; validar com contador NF-e/NFS-e, regimes, certificado, CFOP/NCM/serviço, impostos, autorização/rejeição/cancelamento. Testar exclusivamente ambiente oficial de homologação após obter credenciais adequadas; não emitir nota real nem armazenar certificado/senhas no Git.
- Consolidar propostas PR 219, testar em ambiente piloto, resolver PR 186 sem aplicar sua migração prematuramente. Nenhuma alteração de produção por esta revisão.

## Dez níveis — candidato
A proposta altera as três constraints reais, adiciona 09/10 sem flags, permite nomes auditados por empresa e preserva IDs internos. Interface compatível com oito níveis; só habilita nomes/novos níveis após retorno do backend. Edge Function verifica nível provisionado. Ainda é necessário validar provisionamento de novas empresas e revisão de todas as rotinas, antes da publicação. Não aplicada em produção.

## Funções RH — candidato
Catálogo por empresa, ID estável, nomes únicos sem distinção de caixa, inativação sem excluir, auditoria, seleção obrigatória no cadastro do funcionário e atalho no RH/Cadastros. O texto histórico original permanece. Novas inserções por clientes antigos devem corresponder à função ativa. RPCs candidatas sem grants de produção; a fixture testa catálogo, idempotência após inativação, rejeição de duplicidade, isolamento e histórico. Na interface sem backend habilitado, o cadastro de funcionários fica explicitamente indisponível; não publicar isoladamente antes de integrar a migração.

## Preparação fiscal multiemissor — candidato
O catálogo fiscal reutiliza ew_empresas_faturamento_catalogo e a FK por linha de ew_obra_orcamento_niveis. Dados de emissor e destinatário/entrega são separados, com auditoria e flags atuais; prévia agrupa exclusivamente linhas faturáveis por ID da emissora. A fixture simula fabricação e instalação pela GVG e outros insumos pela Artefal; o orçamento original não é alterado. Campos são rascunhos estruturais, não dados validados pelo Fisco. Nenhum certificado, senha, XML fiscal ou chamada externa é permitido. Emissão real e oficial de homologação seguem bloqueadas até classificação e credenciais autorizadas, revisão contábil e integração específica NF-e/NFS-e.

## Máquinas e ferramentas — candidato
O atalho de Cadastros abre o modo de cadastro, separado da operação de entrega/devolução, reutilizando as mesmas entidades e maletas. O patrimônio é uma associação única entre ferramenta e ativo industrial existente, com data de aquisição e valores/depreciação no ledger financeiro já existente. Pode associar ativo existente ou criar um único ativo, sem repetir depreciação ou lançar despesa por custódia. A edição patrimonial exige permissões atuais de ferramentas e custos/financeiro. A fixture testa repetição, bloqueio de duplicidade, depreciação e isolamento. Sem grants de produção; correções cadastrais do vínculo e homologação humana ainda são necessárias antes de liberar.
