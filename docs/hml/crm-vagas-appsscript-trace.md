# GDJ CRM Executivo — rastreamento de vaga e bloqueio de leitura do Apps Script

Data da inspeção: 28/11/2026. Somente leitura. Nenhuma chamada foi feita ao deployment e nenhum script, planilha ou deployment foi alterado.

## Fonte e deployment usados pela tela

**Informação nova fornecida pelo responsável do projeto nesta solicitação, ainda não confirmada diretamente no editor:** o deployment `AKfycbzrY0…` pertence ao projeto Apps Script vinculado à `gdj_site` e aponta para a versão 41; `obterVagas` lê a tabela Supabase `vagas`; `criarVaga` usa o ID recebido ou gera UUID; `atualizarVaga` usa o mesmo ID no PATCH. O responsável também informa que `vagas.status`, `vagas.prazo_esperado_fechamento` e `vagas.garantia_meses` são as colunas de origem, com default técnico de 3 meses para garantia. Trato esses dados como evidência fornecida, não como leitura independente do `Código.gs`/deployment, porque o editor segue inacessível nesta sessão.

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
| `vaga_id` | `VAGAS` tem coluna `id`; a UI consome `v.id`, usa o ID em links e em `atualizar_vaga.id`. `PUBLICACOES` tem `id` e `vaga_id`; `postagens.vaga_id` aponta para a vaga. No rastreio fornecido, `criarVaga` mantém o ID recebido ou cria UUID e `atualizarVaga` reusa esse ID em PATCH. | Chave de integração: `vagas.id` → `crm_vacancy_id`. Para retry/reprocessamento, persistir e reutilizar o mesmo ID; não gerar outro UUID para a mesma operação. O teste HML de replay ainda falta. `success: true` do Apps Script não vale como confirmação de gravação.
| Salário | A UI grava `salario` em `postagens` junto com `vaga_id` (linhas 3307–3318). Nenhuma coluna `salario` nos cabeçalhos de VAGAS/PUBLICACOES. | Salário comercial canônico não confirmado. Manter `salary_value` e `salary_currency` nulos.
| Porcentagem negociada | Não consta da UI/cabeçalhos consultados nem do rastreio informado pelo responsável. | Sem fonte confirmada; manter nulo.
| Prazo/condições | O responsável informa origem `vagas.prazo_esperado_fechamento`; a UI envia esse campo ao criar. Condições de pagamento não foram localizadas. | O trigger transacional mapeia `closing_deadline` após INSERT/UPDATE confirmado da linha. `payment_conditions` permanece nulo.
| Garantia | O responsável informa coluna `vagas.garantia_meses` e default técnico do script de 3 meses. A interface também exibe fallback 3. Não há coluna no espelho da aba VAGAS/PUBLICACOES. | O trigger mapeia `replacement_warranty_months`; vazio ou valor não parseável usa default técnico 3 e registra a procedência. Isso não confirma condição ou estado de reposição. `replacement_warranty_state` permanece nulo.
| Fechamento/status da vaga | O responsável informa `vagas.status`; UI oferece `aberta`, `triagem`, `entrevistas`, `proposta`, `fechada`, `cancelada`. `PUBLICACOES.status` é status de publicação. | O trigger mapeia `closure_status` após INSERT/UPDATE confirmado da linha. Não usar `PUBLICACOES.status` como fechamento. Estado/aprovação comercial continuam separados; aprovação CRM permanece nula sem campo/evento confirmado.

Cabeçalhos exatos observados:

- `VAGAS`: `id`, `titulo`, `empresa`, `status`, `data_abertura`, `responsavel`, `qtd_vagas`, `descricao`.
- `PUBLICACOES`: `id`, `vaga_id`, `canal_tipo`, `canal_nome`, `canal_id_externo`, `url_post`, `status`, `mensagem_erro`, `candidatos_recebidos`, `data_publicacao`.

`PUBLICACOES` não replica o cabeçalho de `VAGAS`: é uma linha por publicação/canal com `vaga_id` como referência e campos próprios de postagem/resultado. `canal_tipo`, `canal_nome`, `canal_id_externo`, `url_post`, `mensagem_erro`, `candidatos_recebidos` e `data_publicacao` existem como metadados de publicação; `PUBLICACOES.status` é o estado da publicação, não fechamento da vaga. A aba não contém salário, percentual, garantia ou fechamento da vaga.

Ponto de sincronização implementado localmente na migration `20261128231002_gdj_portal_sync_crm_vagas.sql`: trigger `AFTER INSERT OR UPDATE` em `public.vagas` executa o upsert em `gdj_portal.crm_vacancies` na mesma transação. `success: true` do Apps Script, isoladamente, não comprova persistência; se a gravação ou a projeção falhar, a transação reverte e o portal não muda. O upsert usa `crm_vacancy_id = vagas.id`, chave primária da projeção; replay/update com o mesmo ID deixa uma linha. Campos mapeados: `vagas.status` → `closure_status`, `vagas.prazo_esperado_fechamento` → `closing_deadline`, `vagas.garantia_meses` → `replacement_warranty_months`. Se a duração vier vazia ou não parseável, usa default técnico de 3; o estado da reposição permanece nulo. A função lê título de `titulo` ou `title`; se um ID novo não tiver título, deixa a projeção sem linha, sem bloquear a gravação CRM. HML deve confirmar o nome real desse campo. Consultorias e empresas seguem sem escrita nos campos comerciais. A integração ainda não foi instalada em HML GDJ.

Prova local PGlite descartável: um UPDATE inválido na projeção fez falhar a escrita CRM; o harness simulou o defeito Apps Script retornando `success: true`, e a leitura confirmou que fonte e portal preservaram o estado anterior. Depois, reprocessar o mesmo `vagas.id` atualizou status/prazo/garantia e manteve uma linha. SQL direto como `authenticated` não conseguiu alterar status; salário e porcentagem seguiram nulos.

Prova HML/Auth GDJ permanece pendente: a listagem Supabase desta sessão mostra somente a organização pessoal `aitwpouhwuxkzsshzfwp`; `gdj_crm_hml` é PostgreSQL sem Auth. O fixture local não executa o Código.gs nem comprova JWT/RLS remoto. A próxima execução deve aplicar a migration somente em HML isolado e repetir o teste através do caminho real Apps Script/Supabase.

## Sequência proposta de integração em Supabase Auth HML

O Supabase connector desta sessão lista apenas a organização pessoal `aitwpouhwuxkzsshzfwp`; não mostra organização/projeto GDJ. Não usar `ieuazfywianwzdfgzgtu` (produção) nem `gdj_crm_hml` (PostgreSQL sem Supabase Auth). A sequência abaixo é preparada, não executada:

1. Owner GDJ fornece project ref/URL e confirma organização GDJ, isolamento (sem produção), status ativo, Auth e acesso administrativo efetivo. Validar `current_user` e owner antes de qualquer migration.
2. Criar contas fictícias diretamente no Auth HML, sem convites externos: consultoria A, consultoria B, empresa_cliente A/B, sem vínculo e equipe. Registrar os UIDs que o Auth gerar em um manifesto local de HML; provisionar Gisele/Rogério por UID verificada fora de `user_metadata`, sem inventar ou reutilizar IDs de produção.
3. Aplicar migrations v2, ficha e `20261128231002_gdj_portal_sync_crm_vagas.sql` somente nesse destino; confirmar as colunas reais da tabela `public.vagas`, revisar executor `gdj_portal_executor NOLOGIN`, grants e rollback antes de instalar o trigger.
4. Semear vagas fictícias A/B autorizadas em organizações distintas. Com sessões independentes, testar lista/detalhe/criação por consultoria e empresa_cliente, negar vaga/organização trocada e usuário sem membership; equipe/Gisele usa apenas RPC administrativa prevista.
5. Tentar alterar salário, percentual, garantia, fechamento e aprovação via payload HTTP, PATCH/PUT e SQL da role autenticada; todas devem falhar sem mudança no snapshot. Confirmar PII/candidatos ausentes e totais somente agregados.
6. Revogar membership A mantendo a sessão aberta e repetir list/detail/create: deve negar; revogar também o token Auth e validar retorno de sessão inválida. Repetir em A/B e por organização.
7. Guardar evidências e `current_user`; validar rollback em HML descartável preservando dados preexistentes. Não convidar parceiros reais, não fazer deploy nem executar SQL de produção.

Valores comerciais sem fonte, URL/script de versão e HML Auth permanecem bloqueios concretos.
