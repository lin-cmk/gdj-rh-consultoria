# Portal GDJ — contrato proposto de vagas (backend)

**Branch:** `codex/portal-parceiro-hml`
**Base verificada:** `4337cf4921c049ccc186de096979cb8a570edb51` (prova SQL descartável); migration base do portal em `0d6872eb8792623c0189f1914583b88c1ce9191c`.
**Migration desta proposta:** `20261128200914_gdj_portal_crm_vagas.sql`; rollback pareado em `docs/rollback/`.
**Status:** rotas backend e RPCs locais implementadas neste trabalho; tela não integrada. Contrato entregue no handoff privado, aguardando confirmação de leitura/alinhamento do Codex 2.

## Escopo, organização e papéis

Há dois contextos de organização: `consultoria` e `empresa_cliente`. Cada usuário tem membership interno ligado a `auth.uid()` e à organização; uma chamada precisa resolver exatamente uma membership ativa compatível com o contexto. A solicitação pode indicar o tipo de contexto ativo, mas nunca `consultoria_id`, `empresa_id`, `partner_id`, `requested_by` ou `auth_user_id`. A organização e o usuário são gravados pelo servidor a partir da sessão e membership ativa. Contexto sem vínculo, múltiplos vínculos ambíguos, vínculo revogado e ID de vaga sem autorização falham fechados.

Papéis documentados no negócio: Gisele (administradora/coordenadora de RH; entrevistas, redes sociais e processos internos) e Rogério (administrador; comercial, reuniões com empresas/parceiros, plataforma, integrações e sites). São regras de encaminhamento, não privilégios automaticamente inferidos. No código atual, o papel `gisele_approver` é allowlist de aprovação auditada pós-assinatura; o CRM anterior documenta Gisele como `equipe`. A migration de proposta dá leitura/criação somente por membership/contexto e mantém concessão das memberships como operação administrativa ainda não implementada. Ela não cria uma permissão universal de administrador para ler qualquer organização.

**Regra comercial confirmada:** submissão de ficha feita por Rogério ou Gisele, em sessão interna autorizada, registra evento separado de aprovação comercial (`gdj_portal_registrar_aprovacao_comercial`). O POST público existente da ficha usa service key e não tem identidade humana; por isso não pode registrar essa aprovação sozinho. É necessário que o backend autenticado interno chame o RPC após persistência bem-sucedida, ou um endpoint interno transacional equivalente. Assinatura válida, aprovação auditada de acesso pela Gisele, convite e ativação do membership continuam etapas independentes. O evento comercial não assina contrato nem ativa portal.

## Fonte dos campos do CRM Executivo

Atualização recebida do responsável GDJ (28/11/2026): deployment Apps Script `AKfycbzrY0…` é da planilha `gdj_site`, versão 41; `obterVagas` lê a tabela Supabase `vagas`; `criarVaga` conserva o ID recebido ou gera UUID; `atualizarVaga` faz PATCH com esse mesmo ID. A integração usa `vagas.id` como `crm_vacancy_id`. Este é rastreio fornecido pelo responsável; a leitura direta do editor/versão e o teste HML seguem pendentes. Não tratar `success: true` da API Apps Script como confirmação de persistência.

| Campo no portal | Evidência local encontrada | Regra no contrato |
|---|---|---|
| ID estável da vaga | A UI usa `v.id`, devolve `data.id`/`data.vaga.id` e passa esse ID a links e a `vaga_id`. Informação do responsável: `criarVaga` mantém o ID recebido ou cria UUID e `atualizarVaga` reutiliza esse ID no PATCH. | Chave de integração `vagas.id` → `crm_vacancy_id`. Retry/reprocessamento tem de reutilizar o mesmo ID; a prova HML de replay ainda falta. Não sincronizar baseado apenas no retorno Apps Script `success: true`. Não converter para `PUBLICACOES.id`. |
| Salário | A tela escreve `postagens.salario` associado a `postagens.vaga_id`; o responsável não confirmou essa fonte como salário comercial canônico em `vagas`. | `salary_value` e `salary_currency` permanecem `null`, somente leitura no portal, até campo/fonte comercial formalmente confirmados. |
| Porcentagem negociada | Não localizada nos campos informados do CRM nem na UI/postagem consultada. | `negotiated_percentage` ausente (`null`), sem inferência. |
| Prazo/condições | Fonte informada para prazo: `vagas.prazo_esperado_fechamento`; a UI envia o prazo ao `criarVaga`. Condições de pagamento não confirmadas. | Trigger mapeia `closing_deadline` na mesma transação da escrita CRM. `payment_conditions` fica `null`. |
| Garantia de reposição | Fonte informada: `vagas.garantia_meses`; default técnico do script informado como 3 meses. Estado/regra de reposição não confirmado. | Trigger mapeia `replacement_warranty_months`; vazio ou inválido usa o default técnico 3 e registra essa origem. Isso não confirma condição/estado contratual. `replacement_warranty_state` fica `null`. |
| Fechamento e aprovação | Fonte informada: `vagas.status`; a UI usa `aberta`, `triagem`, `entrevistas`, `proposta`, `fechada`, `cancelada`. `PUBLICACOES.status` representa a publicação. Campo/evento de aprovação CRM não confirmado. | Trigger mapeia `closure_status` na mesma transação da escrita CRM; permanece read-only. `commercial_approval_state` fica `null` até fonte própria confirmada. Parceiro/empresa não podem alterar esses campos por PATCH/PUT ou RPC. |

Preenchimento proposto no próprio CRM: manter `vagas.id` persistente e documentado; confirmar fonte comercial de salário/moeda; adicionar porcentagem/base de cálculo; condições de pagamento; regra e estado da garantia; e eventos de aprovação comercial separados de fechamento. Gravar ator/data/origem e expor campos CRM por leitura autenticada interna. O portal continua só leitura desses dados para consultoria/empresa.

`crm_vacancies` guarda os valores e as colunas `_source` para a procedência. Salário, moeda, porcentagem, condições, estado da reposição, aprovação e `confirmed_total` continuam anuláveis; ausência de fonte confirmada permanece `null`. A duração da garantia usa `vagas.garantia_meses`, com default técnico do script de 3 meses quando a origem está vazia ou não parseável; essa duração não confirma condição/estado contratual da reposição. A migration `20261128231002_gdj_portal_sync_crm_vagas.sql` implementa a projeção transacional no banco.

### Regra de sincronização CRM → portal

1. Um trigger `AFTER INSERT OR UPDATE` na tabela Supabase `public.vagas` projeta os dados na mesma transação da escrita CRM. A resposta externa `success: true`, sozinha, não satisfaz a condição; somente uma linha `vagas` efetivamente gravada pode disparar o trigger e resultar em commit da projeção.
2. Se a escrita CRM falhar ou o upsert da projeção violar uma restrição, a transação inteira é revertida e o portal não recebe estado parcial. A prova local simula a resposta defeituosa `success: true` após um erro SQL e confirma que fonte e projeção permanecem no snapshot anterior.
3. O trigger faz upsert por `crm_vacancy_id = vagas.id`, chave primária da projeção. Atualizar/reprocessar a mesma linha mantém uma vaga. Uma criação que gere UUID diferente é uma nova vaga; retries de uma mesma operação precisam reutilizar o ID original.
4. Parceiro e empresa mantêm acesso somente de leitura aos dados CRM. A migration não acrescenta endpoint de escrita comercial ao portal.

Essa sincronização está implementada na migration e no fixture PGlite. Ela não foi aplicada a HML GDJ. O código do trigger pode ser transferido ao papel não-login `gdj_portal_executor` pelo script de hardening, com `INSERT`/`UPDATE` limitados às colunas CRM mapeadas; privilégios da conta do cliente permanecem revogados.

## API/RPC para Codex 2

As rotas abaixo são a camada HTTP autenticada adicionada nesta revisão; não mudam rotas nem componentes existentes da tela. O cliente usa token Supabase Auth da própria sessão. O servidor valida o token com Auth e encaminha o mesmo Bearer token e a chave pública para as RPCs; não usa `service_role`. O `contextKind` seleciona um dos contextos do próprio usuário e o banco exige exatamente um vínculo ativo nesse contexto. A organização sempre vem do vínculo ativo; os parâmetros de escopo rejeitados abaixo nunca são aceitos.

### Lista e detalhe HTTP

`GET /api/portal/vagas?contextKind=consultoria` lista; `GET /api/portal/vagas?contextKind=consultoria&id=crm-vaga-fixture-024` detalha. Sucesso: `{ "ok": true, "data": [...] }`, em que cada objeto segue os campos da lista abaixo. O detalhe fora do escopo retorna a mesma resposta 200 com `data: []`.

O código chama `gdj_portal_listar_vagas` ou `gdj_portal_detalhar_vaga` em nome da sessão validada. Query aceita somente `contextKind` e `id`; `consultoria_id`, `empresa_id`, `partner_id`, `auth_user_id` e demais parâmetros causam `400 invalid_query` e nunca chegam ao banco.

### Lista

`POST /rest/v1/rpc/gdj_portal_listar_vagas`

```json
{"p_context_kind":"empresa_cliente"}
```

Exemplo de resposta fictícia; `null` significa que o CRM não fornece/confirmou o campo:

```json
[
  {
    "crm_vacancy_id":"crm-vaga-fixture-024",
    "title":"Analista exemplo",
    "source_system":"gdj_crm",
    "salary_value":null,
    "salary_currency":null,
    "negotiated_percentage":null,
    "closing_deadline":null,
    "payment_conditions":null,
    "replacement_warranty_state":null,
    "replacement_warranty_months":null,
    "closure_status":null,
    "commercial_approval_state":null,
    "confirmed_total":null
  }
]
```

### Detalhe

`POST /rest/v1/rpc/gdj_portal_detalhar_vaga`

```json
{"p_context_kind":"consultoria","p_crm_vacancy_id":"crm-vaga-fixture-024"}
```

Retorna uma linha idêntica ao esquema de lista; ID inexistente/fora do escopo retorna `[]` (equivalente a não revelar existência). Sem autorização/contexto, PostgREST retorna erro `42501`; token ausente/expirado não autoriza execução (`401` no gateway ou `42501` no banco, conforme gateway). Campo CRM ainda sem origem retorna `null`.

### Cadastro de solicitação

Não cria diretamente a vaga comercial: registra pedido para fluxo interno do CRM. `request_id` é UUID para consulta/recibo; `p_idempotency_key` é UUID gerado uma vez na tela e reutilizado no retry. Mesma chave e payload retorna mesmo recibo; mesma chave com payload diferente é `23505`. Campos aceitos: título, descrição, local, quantidade, regime e requisitos. Não aceita `consultoria_id`, `empresa_id`, `crm_vacancy_id`, salário, porcentagem, prazo comercial, condições, garantia, fechamento, estado/aprovação, candidato ou IDs/PII de candidato.

`POST /api/portal/vagas`

```json
{
  "contextKind":"consultoria",
  "idempotencyKey":"99999999-9999-4999-8999-999999999999",
  "title":"Pessoa analista (fixture)",
  "description":"Descrição fictícia para homologação",
  "location":"Cidade fixture",
  "quantity":1,
  "workArrangement":"híbrido",
  "requirements":"Requisitos fictícios"
}
```

Sucesso `201`: `{ "ok": true, "data": { "requestId": "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", "state": "aguardando_crm" } }`. Esse ID é estável para retry da solicitação; a vaga canônica só recebe `crm_vacancy_id` depois de criação pelo fluxo interno do CRM. Portanto não declare uma vaga como criada no CRM antes de esse fluxo confirmar.

### Envio autenticado da ficha por equipe

`POST /api/portal/submeter-ficha` recebe o mesmo corpo e passa pela mesma validação `normalizePartnerFicha` da API atual `POST /api/parcerias`, mas exige Bearer Auth e `submissionId` UUID estável. O RPC transacional grava a ficha via `gdj_registrar_ficha`, deixa o trigger de aplicação/fila executar e grava o evento comercial de Rogério/Gisele na mesma transação. Se falhar autorização, conflito ou persistência, o handler não devolve protocolo. Mesma chave e payload idêntico retorna o mesmo `submissionId`; conteúdo diferente para a chave existente retorna `409`.

Payload fictício resumido (a validação do formulário permanece integral; exemplo com os dois perfis):

```json
{
  "submissionId":"11111111-1111-4111-8111-111111111111",
  "proposalConsent":"on",
  "campo_1":"Empresa Fixture",
  "campo_3":"00000000000000",
  "campo_7":"contato@example.test",
  "campo_8":"+5500000000000",
  "campo_9":"Pessoa Fixture",
  "campo_10":"Diretora Fixture",
  "campo_11":"representante@example.test",
  "campo_31":"Rogério Fixture",
  "campo_32":"2026-11-28",
  "jobs":[
    {"campo_22":"Vaga Fixture A","campo_23":"1","campo_27":"Requisito fictício A"},
    {"campo_22":"Vaga Fixture B","campo_23":"2","campo_27":"Requisito fictício B"}
  ]
}
```

Sucesso `200`: `{ "ok": true, "submissionId":"11111111-1111-4111-8111-111111111111", "commercialApproval":"aprovada" }`. Não autorizado recebe `403 staff_submission_required`; sessão ausente/inválida `401`; campos inválidos ou ID ausente `400`; colisão de conteúdo `409`; indisponibilidade da Auth/DB `502/503`. O protocolo só é retornado após commit do RPC completo. O POST público `/api/parcerias` continua permitido para ingresso, mas não cria evento de aprovação nem vínculo de portal.

### Aprovação comercial para ficha previamente gravada

`POST /api/portal/aprovacao-comercial` é a ação restrita para registrar auditoria de uma submissão já gravada por outro fluxo:

```json
{"submissionId":"11111111-1111-4111-8111-111111111111"}
```

Usa a sessão Auth presente no Bearer token e chama a RPC auditada. Apenas o UID cadastrado no allowlist interno de Rogério/Gisele consegue registrar o evento. Sucesso `200`: `{ "ok": true, "data": { "submissionId":"…", "decision":"aprovada" } }`; parceiro/usuário não autorizado recebe `403 staff_approval_required`; ficha inexistente `404 submission_not_found`. Repetir a mesma submissão pelo mesmo ator é idempotente. O formulário público de ficha sem sessão não chama esta rota e não aprova/acessa o portal. O fluxo de contrato, convite, aceite e ativação continua separado.

O handler HTTP autentica e autoriza no servidor; as RPCs repetem a autorização no banco. `GET` e `POST` são os únicos métodos aceitos; `PATCH`/`PUT` retornam `405`. No banco não há `UPDATE` concedido ao papel autenticado.

### Respostas de borda

| Situação | Resposta esperada |
|---|---|
| Sem sessão/token válido | gateway `401` ou `42501` no banco; nenhuma linha retornada/criada. |
| Membership ausente, revogada ou contexto não vinculado | HTTP `403 access_denied` (RPC `42501`), nenhuma linha; uma sessão que já estava aberta é revalidada a cada RPC. |
| ID de vaga existe, mas está fora do escopo da sessão | `[]`, igual a ID não encontrado, para não revelar existência. |
| Campo CRM de fechamento sem fonte confirmada | `closure_status: null` (e origem nula); não converter em `aberta`, `fechada` ou zero. |
| PATCH/PUT | HTTP `405 method_not_allowed`. |
| Tentativa de UPDATE direto no banco | papel `authenticated` não tem privilégio de UPDATE; banco nega a operação. |
| Chave idempotente reaproveitada com conteúdo diferente | HTTP `409 idempotency_conflict` (RPC `23505`). |
| Campo extra ou tentativa de escolher escopo na criação | HTTP `400 invalid_payload`; não chama a RPC. |

### Atualização e consultas

Não há RPC `PATCH`/`PUT` no contrato; rotas REST de atualização não devem ser criadas. A migration revoga acesso direto às tabelas expostas e não dá `UPDATE`/`INSERT`/`DELETE` a `authenticated`, `anon` ou `public`. A projeção é escrita pelo trigger transacional, cujo dono em HML deve ser o executor `NOLOGIN`; o hardening concede apenas as colunas mapeadas. Atualização de salário, porcentagem, condições, garantia, fechamento e aprovação por consultoria/empresa falha no banco por ACL mesmo se uma rota de UI tentar enviá-la. O adaptador HTTP restringe método a GET/POST e rejeita campos extras; aprovação comercial só ocorre via evento separado permitido a sessão interna cadastrada; fechamento continua CRM-only.

## Testes e evidências

`npm run test:portal-vagas-api`: 12/12 passou com mocks de Auth/RPC: login obrigatório, Bearer encaminhado, allowlist de campos, ausência de PII, escopo/contexto adulterado, lista/detalhe/criação, idempotência delegada à RPC, PATCH/PUT, envio autenticado de dois perfis, sessão sem papel e protocolo estável. `npm run test:portal-hml`: 5/5 fixtures anteriores passou no commit-base `4337cf4`.

PGlite 0.5.13 descartável aplicou migrations reais de intake, portal, v2 e envio autenticado; aplicou também `docs/hml/portal-vagas-owner-hardening.sql`. A sessão fixture A listou só sua vaga; detalhar B voltou `[]`; contexto/IDs extras e update direto foram negados; repetição de criação retornou o mesmo request ID; após revogar A, a mesma sessão simulada recebeu `42501`. Gisele registrada criou 1 ficha, 1 aplicação, 2 etapas da fila e 1 evento de aprovação em transação; parceiro recebeu `42501`. Os rollbacks removeram a camada v2 e preservaram a ficha/base. Auth/GUC, roles, rede e PostgREST continuam simulados; não é HML GDJ nem JWT real.

Para aceitar esta proposta em HML, executar SQL e matriz com usuários Supabase Auth descartáveis: consultoria A/B, empresa A/B, equipe/Gisele, sem membership, sessão revogada. Tentar adulterar context kind, `consultoria_id`, `empresa_id` e vaga de outra organização em lista/detalhe/criação; confirmar erro/zero linha e nenhuma gravação. Confirmar leitura CRM somente, tentativa direta de update/patch recusada pelo banco, idempotência de create request, nulls comerciais preservados e agregados sem nomes/contatos/currículos/IDs de candidatos. Testar novo cadastro aparecer apenas após sync CRM autorizado. Esses casos ainda não foram executados com Auth real.

## Bloqueios e próximo passo

- O conector Supabase lista somente projetos da organização pessoal; não lista GDJ nem o ref `ieuazfywianwzdfgzgtu`. Este último é `main/Production` e não foi usado. `gdj_crm_hml` é PostgreSQL sem Supabase Auth, portanto não comprova o portal.
- Falta ao operador acesso administrativo ao dashboard/organização GDJ e autorização para criar/usar um projeto Supabase HML isolado com Auth. Depois, confirmar URL/ref e organização antes de rodar migration; provisionar usuários fictícios e grants de Gisele/equipe por canal administrativo.
- O responsável forneceu o rastreio do Apps Script v41: tabela `vagas`, chave `id`, campos `status`, `prazo_esperado_fechamento`, `garantia_meses`, criação com ID recebido/UUID e update PATCH no mesmo ID. O editor/Código.gs ainda não foi aberto por esta sessão; manter a procedência como informação fornecida e fazer captura direta quando acessível.
- O roteiro `docs/hml/portal-vagas-owner-hardening.sql` prepara owner `gdj_portal_executor NOLOGIN NOBYPASSRLS`, grants de leitura/inserção mínimos e policies internas; rollback está em `docs/rollback/portal-vagas-owner-hardening.sql`. Foi executado em PGlite, não HML. Antes de produção, revisar com o owner Supabase, conferir `current_user`, grants/default privileges e rollback.
- Codex 2 deve confirmar se os nomes e o request de solicitação servem à tela antes de consumir contrato. Nenhuma mudança de interface/rota foi feita.

### Complemento da revisão backend v2 (28/11/2026)

- `api/portal/vagas.js` implementa `GET` de lista/detalhe e `POST` de solicitação; valida Bearer por Auth, repassa o mesmo token às RPCs e não usa `service_role`. HTTP só aceita `GET`/`POST`; `PATCH`/`PUT` retornam `405`. Lista permite apenas os campos da projeção acima; nenhum nome, contato, currículo ou ID de candidato é exposto. Criação aceita somente `contextKind`, chave idempotente, título, descrição, local, quantidade, regime e requisitos; organização/autor são derivados por `auth.uid()` e membership ativo no banco.
- `POST /api/portal/submeter-ficha` usa a validação compartilhada da ficha existente e exige sessão interna + UUID `submissionId`. A gravação via `gdj_registrar_ficha` e o evento de aprovação comercial commitam juntos. O acesso só é concedido por contrato assinado, aprovação de acesso, convite aceito e membership ativo, cada etapa separada. A API pública `/api/parcerias` não cria aprovação nem vínculo.
- A allowlist usa `commercial_submission_approvers.auth_user_id`; nenhuma UID real foi carregada. Em HML, o administrador deve verificar as UIDs Auth de Rogério e Gisele e provisionar somente essas duas entradas antes de testar a rota. A role de encaminhamento comercial não é inferida de metadados do browser/JWT.
- Migração complementar: `20261128210253_gdj_portal_staff_ficha_submission.sql`; rollback em `docs/rollback/20261128210253_gdj_portal_staff_ficha_submission.sql`. A proposta de owner `gdj_portal_executor NOLOGIN` e rollback próprios estão em `docs/hml/portal-vagas-owner-hardening.sql` e `docs/rollback/portal-vagas-owner-hardening.sql`. Não aplicados em banco GDJ.
- Testes repetidos nesta revisão: `npm run test:portal-vagas-api` 12/12 e `npm run test:portal-hml` 5/5. PGlite 0.5.13 executou migrations + hardening e rollback: sessão A só leu vaga A; detalhe B retornou `[]`; replay de solicitação retornou o mesmo UUID; alteração direta da tabela CRM negada; parceiro não aprova e não envia ficha pela rota de equipe; Gisele-fixture gravou uma ficha, dois perfis conforme payload fixture, uma aplicação, duas etapas de entrega e um evento comercial; replay preservou `submissionId`; após revogação, a mesma sessão simulada recebeu `42501`. O rollback preservou `gdj_portal.applications`.
- Isto continua uma prova descartável local: não representa JWT/Auth real, PostgREST, rede nem projeto GDJ. Nenhuma aplicação remota foi feita. Falta acesso administrativo ao projeto/organização GDJ para confirmar um Supabase HML isolado com Auth e provisionar usuários de teste.
- O código do handler Apps Script do CRM não foi localizado diretamente nas fontes autorizadas consultadas; o responsável informa chave `vagas.id` e origem de status, prazo e meses de garantia. Salário comercial/moeda, porcentagem, condições, regra/estado de reposição, aprovação e total confirmado seguem `NULL` sem fonte confirmada.
- Próximo passo: Codex 2 confirmar leitura/alinhamento do contrato e integrar a tela; owner GDJ autorizar/identificar projeto Auth HML isolado, verificar UIDs e aplicar migration/owner script apenas nesse destino. Depois executar matriz com A/B, empresa_cliente, equipe/Gisele, usuário sem vínculo, token/sessão revogada e nova solicitação. Produção segue sem SQL, deploy ou convite.

### Complemento P03 — integração por `vagas.id` (28/11/2026)

- Fonte informada pelo responsável GDJ: o deployment `AKfycbzrY0…` ligado à `gdj_site` é versão 41; `obterVagas` lê `vagas`; `criarVaga` usa ID recebido ou cria UUID; `atualizarVaga` aplica PATCH com o mesmo ID. Ainda não é inspeção direta do editor. O endpoint publicado pode responder `success: true` apesar de falha na escrita; logo essa resposta, isoladamente, não autoriza sincronização.
- Mapeamento: `vagas.id` → chave `crm_vacancy_id`; `vagas.status` → `closure_status`; `vagas.prazo_esperado_fechamento` → `closing_deadline`; `vagas.garantia_meses` → `replacement_warranty_months`, com default técnico informado de 3. Salário comercial/moeda, porcentagem, condições de pagamento, regra/estado de reposição e aprovação continuam `null`. `PUBLICACOES.status` permanece status da postagem.
- Implementação local de sync: trigger `AFTER INSERT OR UPDATE` na tabela `public.vagas`, na mesma transação, fazendo upsert em `gdj_portal.crm_vacancies` por `vagas.id`. Em falha de origem ou da projeção, toda a transação falha; não há alteração parcial no portal. Retry precisa reusar o mesmo ID. O sync não cria contrato de escrita comercial para parceiro/empresa; PATCH/PUT seguem bloqueados no HTTP e no banco.
- Handoff à tela: nenhum endpoint, payload, parâmetro ou rota da tela muda nesta atualização. O consumo pode exibir `closure_status`, prazo e garantia como campos CRM somente leitura quando o worker os preencher após confirmação; campos sem fonte continuam `null`.
- Teste local PGlite confirmou: status/prazo/garantia mapeados; falha na projeção reverte a gravação CRM e não muda o portal, mesmo com resposta simulada `success: true`; replay/UPDATE pelo mesmo `vagas.id` deixa exatamente uma projeção; `authenticated` não consegue editar status ou campos comerciais. O teste não executa o Código.gs implantado.
- Prova HML com Auth real segue pendente: o conector mostra apenas a organização pessoal `aitwpouhwuxkzsshzfwp`, sem projeto GDJ/HML. `gdj_crm_hml` é PostgreSQL sem Supabase Auth. Os testes locais não provam JWT, RLS/PostgREST, execução do Apps Script no destino GDJ ou sessão real. Código.gs, deployment e produção permanecem intocados.

### Preparação de Auth real (28/11/2026)

- Roteiro executável com migrations, preflight de destino, usuários fictícios, vínculos organizacionais, matriz A/B/equipe/sem vínculo/revogação, bloqueio comercial, mudança CRM visível no portal, evidências e rollback: [`portal-auth-hml-runbook.md`](portal-auth-hml-runbook.md).
- Nesta sessão não há destino GDJ isolado confirmado. O conector não lista a organização GDJ; `ieuazfywianwzdfgzgtu` é Production e não pode ser usado; `gdj_crm_hml` não tem Supabase Auth. Falta fornecer ref/URL e acesso administrativo a um HML GDJ com Auth, ou autorizar a criação de `gdj-portal-hml` dentro da organização GDJ (org ID, região e credencial administrativa de provisionamento).
- Os resultados 3/3 sync PGlite, 12/12 API e 5/5 fixtures são provas locais. A próxima validação obrigatória é com sessões JWT Auth reais e escrita CRM no HML confirmado; nenhuma aplicação remota ou alteração de Código.gs foi feita.
