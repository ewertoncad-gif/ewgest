# Diagnóstico Técnico — Alerta Crítico de Integridade (Obra Excluída e Reimportada com Registros de Faturamento)

> **Status:** diagnóstico concluído no código e propostas SQL versionadas; **nenhuma alteração aplicada em produção**.
> **Escopo:** distinto da issue #189 (que trata da paridade de homologação de romaneios e faturamento fracionado).

## 1. Mecanismo da ocorrência

1. **Exclusão lógica de obra (`ew_arquivar_obra_reconciliada`):**
   - Ao excluir uma obra, `public.obras` recebe `arquivada_em = now()`. O UUID antigo (`obras.id`) e os registros históricos em `ew_obra_faturamentos`, `ew_obra_faturamentos_itens` e `ew_financeiro_interna.titulos` **permanecem no banco**.
2. **Reimportação da mesma obra via CEM (`ew_cem_importar_obra`):**
   - Cria uma **nova linha** em `public.obras` com um **novo UUID** (`obras.id`), porém preservando o **mesmo `codigo` e o mesmo `nome`** da obra arquivada.

## 2. Causas técnicas identificadas no código/SQL

### A. Indicadores da Central de Auditoria (`20261128_auditoria_custos_v462992.sql` / `20261128_auditoria_valores_v462990.sql`)
- **`faturamento_esquadria`:** conta **todos** os registros em `public.ew_obra_faturamentos_itens` da empresa (`WHERE x.empresa_id = p_empresa_id`) **sem distinguir obras arquivadas (`o.arquivada_em IS NOT NULL`) nem faturamentos cancelados (`f.status = 'cancelado'`)**. Assim, mesmo quando a obra ativa reimportada está zerada, a Central de Auditoria continua contabilizando os registros antigos da obra arquivada.
- **`faturamento_valor`:** consulta `ew_obra_faturamentos` com `status = 'emitido' AND cancelado_em IS NULL` **sem verificar se a obra está ativa (`o.arquivada_em IS NULL`)**.
- **Lacuna:** não existe indicador dedicado na Central de Auditoria alertando **faturamento ativo em obra arquivada** nem **título financeiro (`FATURAMENTO_OBRA`) ativo para obra arquivada / faturamento cancelado**.

### B. Relatórios gerenciais e origens financeiras (`20261128_resultados_gerenciais_v462940.sql`, `20261128_peso_historico_v462950.sql`, `20261128_financeiro_empresarial_v462939.sql`)
- `ew_resultados_gerenciais_consultar` e `ew_financeiro_origens_pendentes` fazem `JOIN public.obras o ON o.empresa_id = ... AND o.id = f.obra_id` **sem filtrar `o.arquivada_em IS NULL`**, exibindo `o.nome · o.codigo` (idênticos aos da obra reimportada zerada). Se houver qualquer faturamento emitido ligado ao UUID antigo, ele aparece visualmente com o mesmo nome/código da obra nova.

### C. Guarda de arquivamento (`ew_inspecionar_reversao_obra` em `20261128_permissoes_rpcs_v462979.sql`)
- Verifica `ew_obra_faturamentos` por `status <> 'cancelado'`, mas:
  - não verifica `cancelado_em IS NULL` como condição adicional;
  - não bloqueia o arquivamento se houver títulos financeiros ativos (`ew_financeiro_interna.titulos` com `origem_tipo = 'FATURAMENTO_OBRA'`), `apropriacoes_obra` ou `reconhecimento_material` não estornados;
  - obras arquivadas **antes** da introdução dessa guarda (v46.29.79) podem ter mantido registros `emitido` no UUID antigo.

### D. Integridade referencial composta `(empresa_id, obra_id)`
- Enquanto tabelas mais recentes (`ew_obra_orcamento_niveis`, `ew_compras_solicitacoes`, `ew_compras_pedidos`, `apropriacoes_obra`) possuem `FOREIGN KEY (empresa_id, obra_id) REFERENCES public.obras(empresa_id, id)`, `ew_obra_faturamentos` não possui FK composta `(empresa_id, obra_id)` nem trigger bloqueando inserção em obra com `arquivada_em IS NOT NULL`.

## 3. Consultas SQL somente leitura para conferência no banco real

> Executar somente leitura (SELECT) com usuário autorizado antes de qualquer correção de dados:

```sql
-- 1. Comparar obras ativas x arquivadas com o mesmo código/nome na empresa
SELECT empresa_id, id AS obra_id, codigo, nome, arquivada_em, criado_em
FROM public.obras
WHERE upper(btrim(codigo)) IN (
  SELECT upper(btrim(codigo)) FROM public.obras GROUP BY empresa_id, upper(btrim(codigo)) HAVING count(*) > 1
)
ORDER BY empresa_id, upper(btrim(codigo)), criado_em;

-- 2. Faturamentos ligados a obras arquivadas ou com divergência de empresa_id
SELECT f.empresa_id, f.obra_id, o.codigo, o.nome, o.arquivada_em,
       f.id AS faturamento_id, f.status, f.cancelado_em, f.valor_total, f.data_faturamento
FROM public.ew_obra_faturamentos f
LEFT JOIN public.obras o ON o.id = f.obra_id
WHERE o.id IS NULL
   OR o.empresa_id <> f.empresa_id
   OR o.arquivada_em IS NOT NULL
ORDER BY f.criado_em DESC;

-- 3. Itens faturados órfãos ou de obras arquivadas (causa de contagem na Central de Auditoria)
SELECT fi.empresa_id, f.obra_id, o.codigo, o.arquivada_em, f.status, count(*) AS qtd_itens, sum(fi.valor_total) AS soma_valor
FROM public.ew_obra_faturamentos_itens fi
LEFT JOIN public.ew_obra_faturamentos f ON f.id = fi.faturamento_id AND f.empresa_id = fi.empresa_id
LEFT JOIN public.obras o ON o.id = f.obra_id AND o.empresa_id = f.empresa_id
WHERE o.id IS NULL OR o.arquivada_em IS NOT NULL OR f.status <> 'emitido' OR f.cancelado_em IS NOT NULL
GROUP BY 1,2,3,4,5;
```

## 4. Próximas ações recomendadas (após conferência dos SELECTs acima)

1. Abrir PR dedicado de correção de integridade (separado da integração OMIE) para:
   - Adicionar FK composta `(empresa_id, obra_id)` e trigger impedindo novo faturamento em obra arquivada;
   - Reforçar `ew_inspecionar_reversao_obra` cobrindo `cancelado_em IS NULL`, `titulos`, `apropriacoes_obra` e `reconhecimento_material`;
   - Atualizar a Central de Auditoria para separar histórico de obras arquivadas e adicionar alerta explícito de **faturamento ativo em obra arquivada**;
   - Filtrar `o.arquivada_em IS NULL` (ou sinalizar explicitamente `[Arquivada]`) em `ew_resultados_gerenciais_consultar` e `ew_financeiro_origens_pendentes`.
2. Manter `OMIE_LIBERAR_PRODUCAO` desativado até a confirmação de integridade dos dados.
