# GDJ CRM Executivo — rastreamento de vaga e bloqueio de leitura do Apps Script

Data da inspeção: 28/11/2026. Somente leitura. Nenhuma chamada foi feita ao deployment e nenhum script, planilha ou deployment foi alterado.

## Fonte e deployment usados pela tela

- O checkout `/home/rogerio/gdj-revisao/gdj-crm/index.html` configura `CONFIG.API_URL` em `gdj-crm/index.html:1355` para o deployment `AKfycbzrY0RfVC1hoAb972c742tjVx80SxbhVPWbHFvr8deWw2UCnLxG7CdLzokrLC-oP872` (`script.google.com/macros/s/.../exec`).
- Esse endpoint é chamado por `carregarVagas()` com `GET ?action=listar_vagas` (linha 2045), por `salvarVaga()` com `POST action=criar_vaga` (linhas 2125–2139) e por `salvarStatusVaga()` com `POST action=atualizar_vaga` enviando `{id,status}` (linhas 2167–2175). Após criar, a tela espera `data.id` ou `data.vaga.id` e, se ambos faltarem, tenta recuperar a vaga pelo título (linhas 2141–2151); isso não prova que o backend garante chave estável.
- `gdj-crm/candidatar/index.html:349` usa o mesmo deployment como fallback `criar_candidato`; a leitura de vaga pública usa outro deployment (`AKfycbzh0R…`, linha 346). O fallback registra explicitamente que não recebeu o arquivo de currículo.
- O repo GitHub `lin-cmk/gdj-crm` no ref `main` tem somente `.gitignore`, `apresentacao/index.html`, `candidatar/index.html` e `index.html`; não tem fonte Apps Script.

O endpoint do HTML identifica um deployment, mas não revela a versão do projeto. Não foi possível comparar o deployment com uma versão de `Código.gs`: o conector atual não oferece Apps Script API/editor; busca Drive por MIME `application/vnd.google-apps.script`, `gdj_site Code.gs` e pelo deployment ID não encontrou projeto; não há `Code.gs`, `appsscript.json` ou `.clasp.json` no checkout/diretórios GDJ pesquisados. A conta Google conectada é `rlu.gerio@gmail.com` e lê a planilha, mas acesso de organização GDJ não expôs os arquivos do projeto Apps Script nesta sessão.

Nova tentativa de abertura pelo caminho visual em 28/11: esta sessão não tem runtime de desktop/browser controlável habilitado e não há janela Chrome autenticada ativa. O binário Chrome local não fornece a sessão autenticada da planilha. Não abri o editor nem consultei `Gerenciar implantações`.

**Permissão/caminho necessário para concluir:** disponibilizar o URL do editor do script vinculado (contendo o `scriptId`) à conta `rlu.gerio@gmail.com`, com leitura do conteúdo e da lista de deployments; ou habilitar nesta execução uma sessão/conector autenticado com as operações Apps Script `projects.getContent` e `projects.deployments.list`. A referência do deployment é conhecida, mas o `scriptId`, versão implantada e `Código.gs` efetivo permanecem não confirmados.

## `gdj_site`: abas e colunas lidas

Planilha `gdj_site`, ID `1GR7LdMShLxWYdO2yaORQCDOzXis_kRC9-3NF1Bms4qk`. Foram consultados metadados e cabeçalhos. A primeira leitura de células solicitou `A1:Z2` e também retornou uma linha de `VAGAS`; seus valores não foram usados no mapa nem reproduzidos neste registro. As conclusões abaixo usam os cabeçalhos e a UI local, sem depender do conteúdo dessa linha.

| Elemento | Evidência de cabeçalho/código | Conclusão segura |
|---|---|---|
| `vaga_id` | `VAGAS` tem coluna `id`; a UI consome `v.id`, usa o ID em links e em `atualizar_vaga.id`. `PUBLICACOES` tem colunas próprias `id` e `vaga_id`. A postagem Supabase também grava `postagens.vaga_id` (HTML linha 3308). | `VAGAS.id` é a chave que a interface trata como ID da vaga e `PUBLICACOES.vaga_id`/`postagens.vaga_id` são referências. Sem o writer, não se confirma tipo, PK/constraint nem imutabilidade no backend. Não substituir por `PUBLICACOES.id`.
| Salário | A UI grava `salario` em `postagens` junto com `vaga_id` (linhas 3307–3318). Nem o cabeçalho de `VAGAS` nem o de `PUBLICACOES` tem coluna `salario`. | A origem observada é o registro de postagem no Supabase, não a linha da vaga nem PUBLICACOES. Não foi provado que representa salário comercial canônico da vaga. Manter `salary_value` e `salary_currency` nulos até decisão/mapeamento formal.
| Porcentagem negociada | Não consta dos campos de criação de vaga/postagem da UI nem dos cabeçalhos consultados. | Sem fonte confirmada; manter nulo.
| Garantia | O POST de criação inclui `garantia_meses`; a UI usa `3` como fallback e também repõe `3` ao limpar o formulário (linhas 2131, 2148). Nenhuma coluna de garantia aparece em VAGAS/PUBLICACOES. | Só a solicitação da UI está provada. Não se sabe se o handler persiste ou em qual coluna/aba; valor/regra/estado de reposição ficam nulos. O default visual não é valor persistido confirmado.
| Fechamento/status da vaga | O cabeçalho `VAGAS` inclui `status`; a UI manda `status: 'aberta'` na criação e POST `atualizar_vaga` com `id` e novo `status` (2139, 2175). O seletor visual (`STATUS_VAGA`, linhas 1427–1431) oferece `aberta`, `triagem`, `entrevistas`, `proposta`, `fechada`, `cancelada`. `PUBLICACOES.status` é status da publicação. | A tela distingue status da vaga e status da publicação. Não se provou a coluna escrita pelo handler nem transição/data de fechamento. Não usar `PUBLICACOES.status` como fechamento da vaga; `closure_status` e aprovação CRM ficam nulos até confirmação do writer.

Cabeçalhos exatos observados:

- `VAGAS`: `id`, `titulo`, `empresa`, `status`, `data_abertura`, `responsavel`, `qtd_vagas`, `descricao`.
- `PUBLICACOES`: `id`, `vaga_id`, `canal_tipo`, `canal_nome`, `canal_id_externo`, `url_post`, `status`, `mensagem_erro`, `candidatos_recebidos`, `data_publicacao`.

`PUBLICACOES` não replica o cabeçalho de `VAGAS`: é uma linha por publicação/canal com `vaga_id` como referência e campos próprios de postagem/resultado. `canal_tipo`, `canal_nome`, `canal_id_externo`, `url_post`, `mensagem_erro`, `candidatos_recebidos` e `data_publicacao` existem como metadados de publicação; `PUBLICACOES.status` é o estado da publicação, não fechamento da vaga. A aba não contém salário, percentual, garantia ou fechamento da vaga. O portal deve sincronizar após uma leitura autorizada da fonte canônica `VAGAS`/API de CRM, usando `VAGAS.id` somente depois de validar com o Apps Script que o ID retornado é estável. A projeção permanece somente leitura para parceiros e empresas; apenas um worker interno sincroniza campos CRM, com provenance/source e nulls preservados.

## Sequência proposta de integração em Supabase Auth HML

O Supabase connector desta sessão lista apenas a organização pessoal `aitwpouhwuxkzsshzfwp`; não mostra organização/projeto GDJ. Não usar `ieuazfywianwzdfgzgtu` (produção) nem `gdj_crm_hml` (PostgreSQL sem Supabase Auth). A sequência abaixo é preparada, não executada:

1. Owner GDJ fornece project ref/URL e confirma organização GDJ, isolamento (sem produção), status ativo, Auth e acesso administrativo efetivo. Validar `current_user` e owner antes de qualquer migration.
2. Criar contas fictícias diretamente no Auth HML, sem convites externos: consultoria A, consultoria B, empresa_cliente A/B, sem vínculo e equipe. Registrar os UIDs que o Auth gerar em um manifesto local de HML; provisionar Gisele/Rogério por UID verificada fora de `user_metadata`, sem inventar ou reutilizar IDs de produção.
3. Aplicar migrations v2 e de submissão somente nesse destino; revisar executor `gdj_portal_executor NOLOGIN`, grants e rollback. Sem sync do CRM até comparar Código.gs/deployment e validar `VAGAS.id` e colunas.
4. Semear vagas fictícias A/B autorizadas em organizações distintas. Com sessões independentes, testar lista/detalhe/criação por consultoria e empresa_cliente, negar vaga/organização trocada e usuário sem membership; equipe/Gisele usa apenas RPC administrativa prevista.
5. Tentar alterar salário, percentual, garantia, fechamento e aprovação via payload HTTP, PATCH/PUT e SQL da role autenticada; todas devem falhar sem mudança no snapshot. Confirmar PII/candidatos ausentes e totais somente agregados.
6. Revogar membership A mantendo a sessão aberta e repetir list/detail/create: deve negar; revogar também o token Auth e validar retorno de sessão inválida. Repetir em A/B e por organização.
7. Guardar evidências e `current_user`; validar rollback em HML descartável preservando dados preexistentes. Não convidar parceiros reais, não fazer deploy nem executar SQL de produção.

Valores comerciais sem fonte, URL/script de versão e HML Auth permanecem bloqueios concretos.
