# Contrato de consulta do Portal do Parceiro — fixtures para Codex 2

Branch local: `codex/portal-parceiro-hml`, base `aa46983c638a92a3626a9c948d63ec9de00e09e9` (`codex/ficha-parceria-gdj`).

Commit de base: `1d911283f4a90392a114e31170cbad639d84dcae`. A revisão local posterior acrescenta duas RPCs exclusivas da equipe: `gdj_portal_vagas_equipe_autorizadas()` e `gdj_portal_aprovacoes_pendentes()`. Consulte o HEAD da branch para contrato/migration/rollback atual.

## Estado e porta de validação

O PR #1 fornece a ficha e o `submissionId` UUID; as migrations P01 `20261126162000_fichas_parceria.sql` e `20261126174500_processar_fichas_parceria.sql` persistem a entrada e a fila de entrega. O PR #2 reserva perfis fictícios e não cria membership. Não foi localizado código ou migration anterior de vínculo do parceiro.

A migration local `20261128124951_portal_partner_access_hml.sql` usa `submissionId` como chave imutável da ficha. Ela ainda não foi aplicada. O banco `gdj_crm_hml` é PostgreSQL 15.19 puro, sem Supabase Auth; o conector atual não lista o projeto GDJ `ieuazfywianwzdfgzgtu` nem um branch descartável. **Não rode o teste de Auth/RLS nessa instância nem em outro projeto.** Antes do teste integrado, Rogério precisa fornecer um projeto/branch Supabase HML isolado, com Auth habilitado, e confirmar que é destino GDJ descartável.

## Caminho administrativo da Gisele

A documentação/migration de segurança do CRM (`gdj-crm/supabase/migrations/20261127090000_fecha_acesso_anonimo.sql`) identifica `giseledjsilva@gmail.com` como login Auth interno e o adiciona a `public.gdj_equipe` com papel `equipe`. Ela registra que `gisele@gdjvertex.com.br` é a caixa de recebimento, não o login, e que não há superadministrador definido. Isso confirma o caminho documentado, mas não comprova o estado atual do banco GDJVProject.

O caminho administrativo documentado é a conta Auth `giseledjsilva@gmail.com`, vinculada à equipe `equipe`; `gisele@gdjvertex.com.br` é caixa de recebimento, não login. A fonte é a migration de segurança em rascunho `gdj-crm/supabase/migrations/20261127090000_fecha_acesso_anonimo.sql`, portanto identifica o login proposto, mas **não comprova provisionamento atual**. No portal, a aprovação exige grant separado `gisele_approver` em `gdj_portal.approvers`; o papel de equipe do CRM não é promovido automaticamente.

As RPCs administrativas não aceitam user ID, papel ou partner ID. `gdj_portal_vagas_equipe_autorizadas()` deriva `auth.uid()`, exige o cadastro interno de aprovador habilitado e lista vagas autorizadas de todos os parceiros ativos com totais confirmados agregados. `gdj_portal_aprovacoes_pendentes()` deriva a mesma sessão e retorna somente `submission_id`, `contract_id` e `signed_at` de fichas com assinatura validada ainda sem decisão. Gisele chama `gdj_portal_aprovar_inscricao(submission_id, decision, note)` na própria sessão; wrapper público delega para a rotina interna que volta a conferir `auth.uid()` e a tabela de aprovadores. A chamada de parceiro continua sendo `gdj_portal_vagas_autorizadas()` sem parâmetros; no fixture local Gisele vê zero nela e vê A/B pela RPC administrativa explícita.

Para habilitar aprovação no portal, um administrador/owner do projeto Supabase HML deve:

1. Entrar no projeto HML correto e confirmar que a conta Auth da Gisele existe e tem e-mail confirmado; não criar outra conta nem usar a caixa de recebimento como identidade.
2. Ler o `auth.users.id` da conta confirmada na sessão administrativa e associar esse UUID à role `gisele_approver` em `gdj_portal.approvers` somente no HML.
3. Associar o `auth.users.id` confirmado à role `gisele_approver` em `gdj_portal.approvers` via caminho operacional privado do projeto (migration/SQL de administração em HML, nunca pelo browser ou `user_metadata`). Confirmar com sessão Auth da Gisele que a fila de assinatura pendente lista o fixture e que ela consegue aprová-lo.
4. Confirmar que parceiro A, usuário sem role e Gisele sem grant leem zero pela RPC de parceiro; parceiro A/B e usuário sem vínculo recebem `42501` ao chamar RPCs da equipe. Alterar JWT/user metadata ou enviar `role`, `partner_id` e `auth_user_id` como parâmetros não deve alterar autorização.

Não há caminho atual documentado para a própria Gisele conceder essa role. O grant não pode vir do browser nem de `user_metadata`. A sessão Google Drive lista atualmente projetos pessoais não GDJ; o projeto GDJ `ieuazfywianwzdfgzgtu` não está acessível no conector. `gdj_crm_hml` continua sendo PostgreSQL 15.19 sem schema `auth` comprovado. Assim, nenhum UID foi lido ou role configurada nesta rodada.

## Transições

`ficha_submetida → contrato_assinado → aprovada | rejeitada → convite pendente → convite enviado | incerto | falha → ativa → revogada`.

- A ficha cria o registro de aplicação com `submission_id = submissionId`.
- Backend valida a assinatura do callback do provedor e só então chama `gdj_portal.record_verified_signature`. A chave de evento `(provider, provider_event_id)` e o envelope são idempotentes; repetição divergente falha.
- Só `auth.uid()` presente na tabela de aprovadores com papel `gisele_approver` pode registrar decisão. O evento guarda autor, data, decisão e observação; não há UPDATE/DELETE concedido para essa trilha.
- O convite obtém o e-mail da ficha: `signerEmail` quando `differentSigner = "on"`, senão `campo_7`. A chave única por ficha/e-mail normalizado/geração faz chamadas repetidas retornarem o mesmo `invitation_id`.
- Marque entrega `incerto` quando o provedor deu timeout. Não reenvie até reconciliar a tentativa. A criação lógica idempotente não prova entrega única de e-mail pelo provedor.
- Aceite exige sessão Auth com e-mail confirmado igual ao destinatário. `accept_invitation(invitation_id)` deriva `auth.uid()` e `partner_id` do ledger; o cliente não manda identidade nem `partner_id` para autorizar.
- A consulta `public.gdj_portal_vagas_autorizadas()` não recebe parâmetros. Ela deriva membership ativa por `auth.uid()` em cada requisição e retorna somente vagas autorizadas e contagem confirmada; não há grant de leitura das linhas de encaminhamento ao cliente.
- Revogação muda membership para `revogado`; a próxima consulta RLS da sessão já aberta deve retornar zero. A aplicação também deve invalidar as sessões Auth do usuário via Admin API. Não trate apagar usuário nem manter JWT antigo como revogação.

## Fixtures fictícias e payloads

IDs determinísticos abaixo são exclusivos de teste; nenhuma pessoa, endereço ou empresa real:

```json
{
  "submissionId": "11111111-1111-4111-8111-111111111111",
  "providerFixture": {
    "provider": "provider-fixture",
    "envelopeId": "env-fixture-001",
    "eventId": "evt-fixture-signed-001",
    "signatureValid": true,
    "documentObjectKey": "portal-hml/contracts/fixture-001.pdf",
    "documentSha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    "signedAt": "2026-11-28T12:00:00Z"
  },
  "inviteFixture": {
    "recipient": "parceiro-a@example.test",
    "deliveryEventId": "delivery-fixture-001"
  }
}
```

O callback de assinatura repetido usa os mesmos provider/envelope/event/object key/hash e retorna o mesmo `contract_id`. O convite lógico executado duas vezes retorna o mesmo `invitation_id`. Não chame provedor de assinatura ou serviço de e-mail.

### Contrato de consulta do portal

Parceiro autenticado chama somente `public.gdj_portal_vagas_autorizadas()` sem argumento; a função deriva a sessão e membership ativo. Gisele autenticada chama `public.gdj_portal_vagas_equipe_autorizadas()` e `public.gdj_portal_aprovacoes_pendentes()` para o caminho explícito da equipe. Exemplo totalmente fictício:

```json
{
  "partnerRequest": {"rpc":"gdj_portal_vagas_autorizadas","args":{}},
  "partnerResponse": [{"vacancy_id":"22222222-2222-4222-8222-222222222222","title":"Cargo HML A","state":"aberta","confirmed_total":2}],
  "teamRequest": {"rpc":"gdj_portal_vagas_equipe_autorizadas","args":{}},
  "teamResponse": [
    {"partner_id":"33333333-3333-4333-8333-333333333333","vacancy_id":"22222222-2222-4222-8222-222222222222","title":"Cargo HML A","state":"aberta","confirmed_total":2},
    {"partner_id":"55555555-5555-4555-8555-555555555555","vacancy_id":"44444444-4444-4444-8444-444444444444","title":"Cargo HML B","state":"aberta","confirmed_total":1}
  ],
  "approvalQueueRequest": {"rpc":"gdj_portal_aprovacoes_pendentes","args":{}},
  "approvalQueueResponse": [{"submission_id":"11111111-1111-4111-8111-111111111111","contract_id":"66666666-6666-4666-8666-666666666666","signed_at":"2026-11-28T12:00:00Z"}]
}
```

Consulta do portal depois do login fictício do Parceiro A:

```json
{
  "rpc": "gdj_portal_vagas_autorizadas",
  "args": {},
  "expected": [
    {"vacancy_id":"22222222-2222-4222-8222-222222222222","title":"Cargo HML A","state":"aberta","confirmed_total":2}
  ]
}
```

Parceiro B recebe apenas sua vaga fictícia e total; usuário sem membership, Gisele e sessão revogada recebem `[]`. Envie tentativas extras com `partner_id` ou `auth_user_id` no JSON do cliente e confirme que RPC não os aceita como argumentos. Confira a resposta serializada: nenhum nome, e-mail, telefone, currículo ou ID de candidato.

### Contrato de criação de vaga (P01–P03)

A tela chama a RPC autenticada `public.gdj_portal_criar_vaga` com apenas o título. O JWT da sessão é a única fonte de identidade; o backend exige um único membership ativo para `auth.uid()` ligado a um parceiro ativo. `partner_id`, `auth_user_id`, `role`, estado e ID da vaga não são parâmetros aceitos. A função gera `vacancy_id` no servidor e grava estado inicial `aberta`; usuário sem vínculo, membership revogado, parceiro não ativo, usuário com múltiplos vínculos ativos e Gisele sem vínculo de parceiro recebem erro de autorização. A lista administrativa permanece na RPC explícita `gdj_portal_vagas_equipe_autorizadas()`.

Request PostgREST (payload fictício):

```json
{
  "rpc": "gdj_portal_criar_vaga",
  "args": { "p_title": "Vaga de teste do Parceiro A" }
}
```

Response JSON do PostgREST: UUID criado, por exemplo `"77777777-7777-4777-8777-777777777777"`. A tela pode então recarregar `gdj_portal_vagas_autorizadas()`; para A a nova vaga aparece no escopo A com `confirmed_total: 0`, e não aparece para B. Payload com `partner_id` não corresponde à assinatura RPC e deve falhar como argumento desconhecido. Não exponha RPC interna `gdj_portal.private_create_vacancy` na API pública.

Fixture de escopo: `user-A`/`partner-A` e `user-B`/`partner-B` têm memberships ativos fictícios; `gisele-fixture` está na tabela server-side `approvers`, mas sem membership de parceiro; `unlinked-fixture` não tem membership. Com a mesma sessão já aberta de A, alterar o membership para `revogado` faz leitura retornar `[]` e nova criação falhar. Essa é a verificação local do estado corrente; somente Auth/RLS em Supabase HML comprova o comportamento com JWT e `auth.sessions` reais.

## Matriz de teste e evidência necessária

| Caso | Esperado |
|---|---|
| assinatura válida + callback repetido | 1 contrato, mesmo recibo |
| assinatura não validada / evento com mesmo ID e hash divergente | rejeitado; sem novo contrato |
| convite antes da assinatura/aprovação | bloqueado |
| aprovação por Parceiro A ou usuário sem papel | negada, sem evento de aprovação |
| aprovação Gisele repetida com mesmos dados | mesmo recibo; uma linha auditada |
| convite repetido / entrega incerta | mesmo convite; incerto não é reenviado sem conciliação |
| aceite por e-mail diferente ou não confirmado | negado; nenhum membership |
| aceite válido repetido | mesmo vínculo; um membership |
| A lê B, B lê A, usuário sem vínculo e Gisele | zero linhas cruzadas/sem membership |
| sessão já aberta consulta após revogação | zero linhas; Auth Admin revoga refresh/sessões |
| parceiro cria vaga | RPC recebe só título, derive escopo do JWT, retorno é UUID e vaga fica invisível a B |
| usuário sem vínculo / Gisele tenta criar vaga / membership revogado | RPC de criação negada |
| resposta do portal | apenas vagas autorizadas e totais confirmados agregados |

Os testes `npm run test:portal-hml` são simulação local em memória e não substituem as provas acima em Supabase Auth/RLS. Depois de identificar a branch Supabase HML, conferir `current_database()`, `auth.users`, schema `auth`, políticas RLS e grants antes de aplicar migration. Não aplicar em produção.

## VAG01/VAG02: formulário atual e contrato proposto de candidatura

Localização revisada: `/home/rogerio/gdj-revisao/gdj-crm/candidatar/index.html`; o checkout `gdj-crm-sandra-inbound/candidatar/index.html` contém cópia idêntica (`cmp` sem diferenças). O front lê `vaga` e `pub` da query string, chama `action=vaga_publica&vagaId=<vaga>`; no POST usa `vaga_id` e `publicacao_id`. O `vaga_id` deve preservar o ID atual da linha da vaga como chave canônica e imutável (tipo/formato do PK não está comprovado no checkout; não convertê-lo em ID da publicação). `publicacao_id` é o registro de postagem e não substitui a vaga. VAG01 e VAG02 devem apontar ambos ao mesmo catálogo canônico. O código atual transporta `canal`, `tipo`, `utm_source`, aceita PDF até 5 MB no browser e manda FormData com nome, telefone, e-mail, data_nascimento, cidade, bairro, estado, cargo_pretendido, escolaridade, experiência, vínculo de vaga/postagem e arquivo `curriculo`.

O envio principal vai ao webhook n8n (que também salva o currículo). Se falha ou dá timeout, o atual plano B chama `action=criar_candidato` direto no CRM sem o arquivo, anotando “currículo NÃO recebido”. Como não há chave de idempotência de candidatura no contrato atual, retry automático após timeout pode duplicar candidatura ou deixar o currículo separado do cadastro. Contrato proposto para CRM (não implementado/validado):

```json
{
  "application_id":"77777777-7777-4777-8777-777777777777",
  "vacancy_id":"22222222-2222-4222-8222-222222222222",
  "publication_id":"88888888-8888-4888-8888-888888888888",
  "origin":"recoloca",
  "source_vacancy_ref":"recoloca-fixture-vaga-01",
  "candidate":{"name":"Pessoa Fixture","email":"pessoa@example.test","phone":"+5500000000000"},
  "profile":{"city":"Cidade Fixture","state":"SP","desired_role":"Cargo Fixture"},
  "resume":{"upload_token":"upload-fixture-001","content_type":"application/pdf","size_bytes":123456,"sha256":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}
}
```

`application_id` é UUID gerado uma vez na abertura/envio inicial; um retry explícito reutiliza o mesmo ID e corpo, com resposta CRM idempotente. Timeout sem recibo fica `resultado_desconhecido`; o cliente consulta status pelo `application_id` ou repete a mesma chave. Não criar outra candidatura até resolver. `origin` é enum fechado `gdj|recoloca`; para GDJ usa `source_vacancy_ref` nulo, para Recoloca preserva referência externa e mapeia ao ID canônico GDJ da vaga; nunca confiar em ID de vaga não publicado/fechado.

Banco de Talentos é fluxo separado, sem `vacancy_id`/`publication_id`, com consentimento específico, `talent_registration_id` idempotente, escopo de busca distinto e upload PDF no mesmo mecanismo privado. A UI deve identificar “Banco de Talentos — sem candidatura a vaga aberta”. Não inserir registro de Talentos por fallback da candidatura e não inferir consentimento de candidatura.

### S03/S04: bloqueios de acesso anônimo e currículo

O diagnóstico local arquivado em `PARECER_FICHA_PORTAL_GDJ_2611.md` registrou que chave pública, sem login, leu contagens e dados de `leads`/`candidatos`, incluindo contato, nascimento e URL de currículo. Também documentou dois caminhos Apps Script (CRM e vaga pública). O PR #4/rollback foi testado em banco descartável, mas a contenção geral ainda depende de inventário completo de tabela/policies/grants/RPC/Storage e aprovação/janela; não declarar corrigido em produção.

S04: o HTML do formulário mantém upload de PDF legítimo para o webhook; o fallback não envia PDF e grava metadados de candidatura diretamente. Antes de fechar acesso, preservar apenas o POST autenticado/validado do upload: allowlist PDF real pelo conteúdo/MIME, limite servidor, chave aleatória não previsível, bucket privado, leitura via URL assinada curta emitida após autorização da equipe, sem URL pública persistida. Auditar ações Apps Script que listam/baixam candidatos ou currículos (`listar_candidatos`, `dados_crm`, `vaga_publica`, criação/saída); bloquear leitura anônima e download sem identidade/role. Testes pendentes: anônimo não lê perfil/PDF; equipe autorizada consegue upload e download; parceiro não lê PDFs nem dados pessoais; upload continua aceito; URLs expiram e não são reutilizáveis. Isso requer HML com Auth e Storage isolados e revisão do backend; nenhum PDF/candidato real foi consultado.

Resultado desta revisão local: `node tests/portal-partner-hml.test.js` passou 4/4; migration aplicada em PGlite descartável com `auth.uid()`/roles simulados: Gisele viu 1 aprovação pendente e 2 vagas da equipe; pelo RPC de parceiro viu 0; após aprovação, A viu só Cargo A/2 confirmados e B só Cargo B/1, sem vínculo 0; chamada de equipe como A negada; membership de A revogada fez a sessão aberta retornar 0. Isso verifica SQL e caminho explícito em PostgreSQL WASM local; não comprova Supabase Auth, sessão JWT real ou projeto HML GDJ.

Adição local P01–P03 nesta revisão: `gdj_portal_criar_vaga({p_title})` e `gdj_portal.private_create_vacancy(text)` foram incluídas na migration/rollback. `npm run test:portal-hml` agora reporta 5/5 cenários, incluindo criação por A com visibilidade só para A, visão equipe da Gisele, negação para usuário sem vínculo e Gisele na RPC de criação, rejeição de escopo enviado pelo cliente e falha de criação/leitura após revogar o membership na sessão aberta. Este teste novo é fixture em memória + asserções estáticas do SQL; não aplica migration nem substitui execução PostgreSQL/Supabase. Um Supabase HML GDJ isolado com Auth, grant administrativo à Gisele e JWTs A/B continua pendente.

### Prova descartável da migration e rollback — 2026-11-28

A migration e o rollback foram executados em uma instância PGlite 0.5.13 nova, em memória WASM, sem rede e sem persistência. O harness criou schemas/tabelas `auth` e `gdj_intake` mínimos e roles `anon`, `authenticated`, `service_role`; `auth.uid()` foi simulado a partir de um GUC local. Resultado: A criou uma vaga e recebeu UUID `5ef75731-93d8-4e6b-9065-1bf5c7c3bcba`; A viu 2 vagas (incluída a nova), B viu 1 própria; Gisele pela RPC de equipe viu 3; usuário sem vínculo viu 0 e não criou; A não leu a tabela diretamente nem passou escopo no payload; revogar membership e reutilizar a mesma sessão de teste resultou em 0 vagas e criação negada. O rollback removeu `gdj_portal` e preservou `gdj_intake`.

Limite da prova: PGlite validou sintaxe/aplicação da migration e execução SQL/RLS com roles simuladas, mas não executou Supabase Auth real, JWT assinado, PostgREST, `auth.sessions`, revogação de tokens ou configuração de projeto GDJ. A listagem atual do conector Supabase não apresenta um projeto GDJ HML isolado; falta o projeto/ref confirmado e acesso administrativo a esse destino para provisionar usuários de teste, grant da Gisele e validar sessões reais. Não foi aplicada migration em projeto conectado.
