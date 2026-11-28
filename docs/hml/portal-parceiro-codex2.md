# Contrato de consulta do Portal do Parceiro — fixtures para Codex 2

Branch local: `codex/portal-parceiro-hml`, base `aa46983c638a92a3626a9c948d63ec9de00e09e9` (`codex/ficha-parceria-gdj`).

## Estado e porta de validação

O PR #1 fornece a ficha e o `submissionId` UUID; as migrations P01 `20261126162000_fichas_parceria.sql` e `20261126174500_processar_fichas_parceria.sql` persistem a entrada e a fila de entrega. O PR #2 reserva perfis fictícios e não cria membership. Não foi localizado código ou migration anterior de vínculo do parceiro.

A migration local `20261128124951_portal_partner_access_hml.sql` usa `submissionId` como chave imutável da ficha. Ela ainda não foi aplicada. O banco `gdj_crm_hml` é PostgreSQL 15.19 puro, sem Supabase Auth; o conector atual não lista o projeto GDJ `ieuazfywianwzdfgzgtu` nem um branch descartável. **Não rode o teste de Auth/RLS nessa instância nem em outro projeto.** Antes do teste integrado, Rogério precisa fornecer um projeto/branch Supabase HML isolado, com Auth habilitado, e confirmar que é destino GDJ descartável.

## Caminho administrativo da Gisele

A documentação/migration de segurança do CRM (`gdj-crm/supabase/migrations/20261127090000_fecha_acesso_anonimo.sql`) identifica `giseledjsilva@gmail.com` como login Auth interno e o adiciona a `public.gdj_equipe` com papel `equipe`. Ela registra que `gisele@gdjvertex.com.br` é a caixa de recebimento, não o login, e que não há superadministrador definido. Isso confirma o caminho documentado, mas não comprova o estado atual do banco GDJVProject.

Para habilitar aprovação no portal, um administrador/owner do projeto Supabase HML deve:

1. Entrar no projeto HML correto e confirmar que a conta Auth da Gisele existe e tem e-mail confirmado; não criar outra conta nem usar a caixa de recebimento como identidade.
2. Ler o `auth.users.id` da conta confirmada na sessão administrativa e associar esse UUID à role `gisele_approver` em `gdj_portal.approvers` somente no HML.
3. Confirmar a associação por uma sessão Auth da própria Gisele e provar que conta sem essa role recebe `42501`.

Não há caminho atual documentado para a própria Gisele conceder essa role. O grant não pode vir do browser nem de `user_metadata`. Como a conexão Supabase não mostra o projeto GDJ nem o HML, nenhum UID foi lido ou role configurada nesta rodada.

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
| resposta do portal | apenas vagas autorizadas e totais confirmados agregados |

Os testes `npm run test:portal-hml` são simulação local em memória e não substituem as provas acima em Supabase Auth/RLS. Depois de identificar a branch Supabase HML, conferir `current_database()`, `auth.users`, schema `auth`, políticas RLS e grants antes de aplicar migration. Não aplicar em produção.
