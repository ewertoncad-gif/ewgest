# Preparação de conexão fiscal oficial (sem emissão)

Referências consultadas em 28/11/2026:
- Portal NF-e — relação de Web Services de homologação: https://hom.nfe.fazenda.gov.br/portal/WebServices.aspx?AspxAutoDetectCookieSupport=1
- NFS-e — Produção Restrita e produção: https://www.gov.br/nfse/pt-br/biblioteca/documentacao-tecnica/apis-prod-restrita-e-producao
- Recife — transição NFS-e nacional: https://recifeemdia.recife.pe.gov.br/nfsetransicao

O comando `node scripts/fiscal-status-homologacao.mjs` é uma consulta exclusiva ao serviço NF-e StatusServico 4.00 de PE, sem enviar nota. Requer ambiente HOMOLOGACAO, identificação GVG ou ARTEFAL, caminho de certificado A1 autorizado fora do repositório e senha fornecida de forma segura no ambiente de execução (EWGEST_FISCAL_AMBIENTE, EWGEST_FISCAL_EMISSOR, EWGEST_FISCAL_PFX e EWGEST_FISCAL_PFX_PASSWORD). Nunca colocar certificado, senha ou chave privada no Git, frontend, chat ou logs. O operador deve conferir vínculo do certificado ao emissor; o rótulo não prova CNPJ. Não executado contra SEFAZ por falta de credenciais autorizadas. cStat 107 confirma serviço operante; não comprova autorização de emissão, assinatura fiscal, série ou tributação.

Para NF-e e NFS-e, confirmar separadamente CNPJ, UF, IE/IM, município, credenciamento, regime, natureza e classificação tributária de cada linha (fabricação/instalação/outros). Não assumir a espécie do documento pelo nome do item. Para NFS-e nacional, usar apenas a SEFIN de Produção Restrita, conforme elegibilidade municipal e perfil do contribuinte. Validar layouts, IBS/CBS, rejeições e certificados antes de implementar autorização real. Depois de consultar status e validar identidade, desenvolver assinatura, idempotência de envio, consulta de recibo, autorização/rejeição e cancelamento exclusivamente em homologação; armazenar evidências sem segredos. Não emitir nota real nem liberar produção automaticamente.
