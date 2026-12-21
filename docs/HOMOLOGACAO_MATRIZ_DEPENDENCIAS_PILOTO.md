# Matriz de dependências — piloto GVG
Tarefa #189. 28/11/2026. Nenhuma aplicação de migração ou mudança de produção. Todos os PRs listados são rascunhos; testes unitários/fixtures não são aceite integrado.
## Revisões congeladas
| PR | revisão | CI | dependência/limite |
|---|---|---|---|
|186|96d46fd|31/31|BLOQUEADO; não executar nem contornar|
|190|08eaf7e|33/33|schema faturamento fracionado e cancelamento; revisar ACL/guardas|
|191|0f4da32|33/33|lastro de expedição/estorno; dependência do esquema compatível, não substitui numeração bloqueada|
|192|ee2ec35|33/33|financeiro, DRE, rateio; depende de 190 e evidência física/fiscal, guardas 191 a revisar|
|193|33f1eac|33/33|preflight custos/restore sintético, não comprova backup real|
|194|1d490d0|33/33|RLS e oito níveis; compatibilizar com 190/192/195; preservar flags|
|195|1aeba9c|33/33|cadastro e transições, identidade de homologação divergente|
|196|e634ad3|33/33|diário; depende 195|
|197|f8b5b21|33/33|sessão e diário; depende 195/196, sem Auth real|
|198|c5d4e66|33/33|restore sintético; depende 195/196|
9 PRs 190–198: 76 caminhos distintos, 0 sobreposição de nomes (listagem GitHub). Não prova compatibilidade semântica SQL nem autoriza merge.
## Catálogo real (somente leitura)
Escopo de 59 assinaturas públicas selecionadas na produção: compras 38 (35 iguais,2 divergentes,1 ausente), operação 7 (4 iguais,2 divergentes,1 ausente), DRE 6 ausentes, rateio 4 ausentes, rentabilidade 1 ausente, RH 1 ausente, ferramentas 2 ausentes. Total 39 iguais/4 divergentes/16 ausentes. Hash igual não prova igualdade de ACL, dependências ou dados. Ausências RH/ferramentas: ew_rh_consultar, ew_ferramentas_consultar, ew_ferramentas_ocorrencias_consultar. Compras: ew_compras_cotar_com_condicoes. Operacional: ew_cancelar_faturamento_financeiro. Não é inventário exaustivo de RPCs.
11 tabelas privadas ew_financeiro_interna presentes em produção, RLS ligado, ausentes homologação: funcionarios_industriais, movimentacoes_industriais, horas_industriais, folhas_industriais, ferramentas, ferramentas_custodia, ferramentas_devolucoes, ferramentas_entregas, ferramentas_estornos, ferramentas_ocorrencias, maleta_itens. Depende também de ew_locais_fisicos e helpers exigir_rh/exigir_ferramentas/ferramenta_estado. 12 flags RH/ferramentas x 8 níveis (96 combinações agregadas) em produção; 0 homologação. Nível 08 tem permissões RH em ao menos uma empresa; preservar decisão configurada, não presumir erro nem copiar agregado para empresas. Inventariar todas as operações mutadoras, constraints, triggers, ACL e chaves por empresa em ambiente autorizado antes de proposta. Não publicar dados pessoais.
## Roteiro integrado de aceite (não executado)
1. Compras: solicitação, 2 cotações com condições comerciais, pedido aprovado, recebimentos 6+4 barras a R$100, compromisso R$1000 sem dupla baixa.
2. Estoque: transferência de 4, retorno de 1, rastrear local físico/obra, preservar total do lote; impedir estorno com dependência.
3. Fabricação: liberação integral de duas esquadrias, consumo de 2 barras uma única vez, material reconhecido R$200 com evidência fiscal. Fábrica e obra segregadas.
4. RH: registrar 120 minutos sintéticos, folha sintética segregada por fábrica; conferir custo homem-hora e rateio sem contabilizar duas vezes. Não usar folha real. Ferramentas: entrega parcial de maleta com furadeira/bateria, devolução parcial, pendência individual, ocorrência e estorno; conferir vínculo RH, não debitar custo de ferramenta automaticamente.
5. Expedição: 2 esquadrias de 2m², romaneio e estorno com lastro; NÃO executar numeração/ensaio bloqueado #186. Este passo permanece BLOQUEADO até resolução autorizada.
6. Financeiro: contrato R$10 mil, fabricação R$4 mil, instalação R$2 mil, materiais/outros R$4 mil; faturar fabricação 4m² R$2000 e instalação 2m² R$500; saldo serviços R$3500; conciliar custo realizado, comprometido, rateio e DRE sem misturar caixa. Conferir estornos e limites.
7. Acesso: 8 níveis, duas empresas sintéticas, flags atuais preservadas, testes negativos de acesso, sessões substituídas, informação de folha protegida.
8. Backup: artefato real recente, execução bem-sucedida, escopo roles/schema/data/Auth/Storage, chave sob custódia sem exposição, destino novo isolado autorizado; comparar catálogos, saldos e histórico, medir RPO/RTO. Workflow configurado não comprova execução. #198 aprova apenas restore sintético. Ferramentas disponíveis não listam runs agendadas; consultar Actions/painel autorizado. Não restaurar sobre origem.
9. Homologação H01–H12, aceite por setor, revisão de dependências e contingência. Não liberar piloto com bloqueio #186, falta de base RH/ferramentas, vínculo administrativo sem cadastro, ausência de backup real ou testes integrados pendentes.
Reversão: descartar arquivos de leitura/roteiro. Nenhuma migração, execução bloqueada, alteração de flags, conta, dado real ou publicação.

## Ampliação de inventário industrial
Consulta adicional por nomes de funções de funcionários, horas, folhas, ferramentas, maletas e indústria: 26 assinaturas em produção e 0 na homologação; 26 assinaturas de produção ausentes (escopo parcialmente sobreposto à consulta anterior, não somar). Ausentes: ew_financeiro_interna.exigir_ferramentas, ew_financeiro_interna.exigir_rh, ew_financeiro_interna.ferramenta_estado, public.ew_ferramenta_cadastrar, public.ew_ferramenta_compor_maleta, public.ew_ferramenta_devolver, public.ew_ferramenta_entregar, public.ew_ferramenta_estornar, public.ew_ferramenta_ocorrencia, public.ew_ferramentas_consultar, public.ew_ferramentas_ocorrencias_consultar, public.ew_industrial_cadastrar, public.ew_industrial_cadastros_consultar, public.ew_industrial_conferencia_mes, public.ew_industrial_depreciar, public.ew_industrial_estornar_folha, public.ew_industrial_estornar_horas, public.ew_industrial_horas_consultar, public.ew_industrial_movimentar, public.ew_industrial_movimentos_consultar, public.ew_industrial_produtividade, public.ew_industrial_registrar_horas, public.ew_rateio_industrial_consultar, public.ew_rateio_industrial_criar, public.ew_rateio_industrial_estornar, public.ew_rateio_industrial_lote. Não executadas; inventário é somente leitura. Revisar dependências e política de acesso antes de compatibilizar.
