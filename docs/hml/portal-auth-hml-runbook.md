# Roteiro de homologação do Painel GDJ com Supabase Auth real

**Base de código:** `a7feefb8f4f8005caa312effbe041a42e4e041fd` (`codex/portal-parceiro-hml`).
**Estado:** roteiro preparado; nenhuma migration foi aplicada em projeto GDJ remoto.
**Escopo:** somente projeto Supabase GDJ isolado, com Auth habilitado; nunca `ieuazfywianwzdfgzgtu` (main/Production) nem o PostgreSQL `gdj_crm_hml` sem Auth.

## Bloqueio de destino confirmado nesta revisão

O conector Supabase disponível nesta sessão não lista a organização/projeto GDJ. O projeto conhecido `ieuazfywianwzdfgzgtu` é produção e não deve ser usado. `gdj_crm_hml` comprova PostgreSQL/W01-W02, mas não é um projeto Supabase com Auth. Não há ref, URL ou sessão administrativa de um HML GDJ isolado que permita confirmar Auth, acesso ao SQL Editor, usuários de teste e leitura administrativa.

Para desbloquear, o administrador GDJ precisa fornecer uma destas opções:

1. ref e URL de um projeto Supabase já isolado da GDJ, acesso de administrador à organização/projeto e confirmação de que Auth está ativo; ou
2. autorização explícita para criar `gdj-portal-hml` dentro da organização Supabase GDJ, com organização ID, região e credencial definida pelo administrador para a criação; após a criação, compartilhar o project ref/URL com o executor.

O executor deve então confirmar o nome do projeto, organização GDJ, ref, URL, ambiente HML, Auth habilitado e papel administrativo no Dashboard. Se qualquer item apontar para produção ou não puder ser verificado, parar antes de link, migration, seed ou chamada de API. Não registrar chaves/segredos neste documento, planilha ou commit.

## Código e artefatos da prova

- Migration CRM→portal: `supabase/migrations/20261128231002_gdj_portal_sync_crm_vagas.sql`.
- Rollback pareado: `docs/rollback/20261128231002_gdj_portal_sync_crm_vagas.sql`.
- Migration base CRM/vagas: `supabase/migrations/20261128200914_gdj_portal_crm_vagas.sql`.
- Migration de evento de ficha/equipe: `supabase/migrations/20261128210253_gdj_portal_staff_ficha_submission.sql`.
- Migration de estados/assinatura/convite/vínculo: `supabase/migrations/20261128124951_portal_partner_access_hml.sql`.
- Ingresso e fila P01: `supabase/migrations/20261126162000_fichas_parceria.sql` e `supabase/migrations/20261126174500_processar_fichas_parceria.sql`.
- Contrato integral v2: `docs/hml/portal-vagas-contract-v2-proposal.md`.
- Hardening de owner: `docs/hml/portal-vagas-owner-hardening.sql`; rollback: `docs/rollback/portal-vagas-owner-hardening.sql`.
- Prova descartável previamente registrada: `npm run test:portal-crm-sync` (3/3), `npm run test:portal-vagas-api` (12/12), `npm run test:portal-hml` (5/5). Esses resultados não representam Auth real, PostgREST ou HML GDJ.

As duas migrations P01 não têm rollback versionado. Não executar a pilha completa até que rollbacks revisados dessas duas migrations sejam adicionados ou que o plano de descarte do projeto descartável esteja aprovado e documentado. Abaixo, a prova de Auth pode começar com o HML vazio e aplicar só o subconjunto de portal necessário, mas o teste de criação de ficha/equipe exige incluir P01 e seu rollback.

## Preparação do projeto descartável

1. No Dashboard, registrar em evidência não secreta: organização GDJ, nome/ref do projeto, URL, rótulo HML, status do projeto e confirmação de Auth. Confirmar que não é `ieuazfywianwzdfgzgtu`.
2. Habilitar provedor e-mail/senha para contas de teste sem entrega de convite; criar usuários fictícios pelo painel de Auth (ou API administrativa do projeto isolado). Não enviar e-mail real. Guardar os UIDs retornados apenas no manifesto local ignorado pelo Git.
3. No clone local, conferir branch e migrations antes de apontar CLI:

   ```sh
   git status --short --branch
   git rev-parse HEAD
   supabase migration list --remote --project-ref "$GDJ_HML_PROJECT_REF"
   ```

   O valor de `GDJ_HML_PROJECT_REF` deve vir do projeto confirmado acima. Se o comando exibir histórico existente inesperado, migration divergente ou projeto de produção, parar. Não usar `--include-all`, reparo de histórico ou `db reset`.

4. Fazer revisão do conjunto da migration list. Em um HML novo e descartável, simular o que será aplicado:

   ```sh
   supabase link --project-ref "$GDJ_HML_PROJECT_REF"
   supabase db push --dry-run --remote --skip-vault
   ```

   Revisar a saída para confirmar exclusivamente o projeto HML e os arquivos listados acima. `--dry-run` não é prova de aplicação. Aplicar migrations somente depois de confirmação explícita do administrador do HML:

   ```sh
   supabase db push --remote --skip-vault
   ```

   Não fornecer `service_role` ao navegador ou API pública. Depois da aplicação, comparar migration list e inspecionar grants, RLS, owner e funções no Dashboard/SQL Editor. O proprietário das RPCs e o executor `gdj_portal_executor NOLOGIN` devem permanecer separados; verificar que o executor não tem login/BYPASSRLS e que somente as colunas de projeção CRM foram concedidas.

5. Se as migrations P01 ainda forem necessárias, o projeto deve ser recém-criado e descartável; revisar migration list primeiro e aplicar P01 antes das migrations de portal. Não há ainda rollback P01 versionado. Até isso ser corrigido, não incluir P01 em HML com dados que precisem ser preservados.

## Contas e fixtures (somente fictícias)

Criar quatro usuários Auth sem envio de convite real:

| Login de teste | Uso | Membership esperada |
|---|---|---|
| `partner-a@example.test` | consultoria A | `organization_memberships.role='consultoria'`, estado `ativo` |
| `partner-b@example.test` | consultoria B | `organization_memberships.role='consultoria'`, estado `ativo` |
| `gisele-team@example.test` | leitura de equipe | membership da organização interna, `role='equipe'`, estado `ativo` |
| `unlinked@example.test` | sem vínculo | nenhuma membership ativa |

Criar organizações isoladas: consultoria A, consultoria B e equipe GDJ. Capturar os UIDs gerados pelo Auth no manifesto local. Inserir memberships ligadas exclusivamente a esses UIDs e organizações. Não aceitar IDs de organização fornecidos pelo cliente como fonte de autorização.

Criar duas vagas fictícias no HML, por `public.vagas`, com IDs fixos de fixture (p.ex. `hml-vaga-a-0001` e `hml-vaga-b-0001`), títulos fictícios, `status`, prazo e `garantia_meses=3`. A alteração em `public.vagas` deve acionar o trigger da migration e atualizar `gdj_portal.crm_vacancies` transacionalmente. Ligar vaga A apenas à organização A e vaga B apenas à organização B por `organization_vacancies`. A equipe só enxerga vagas ligadas explicitamente à organização interna de equipe; inserir as duas associações na organização de equipe apenas para esse teste.

Não inserir nome, contato, currículo, candidate ID ou PII em `crm_vacancies`/resposta do portal. Campos sem origem comercial confirmada permanecem `NULL`: salário/moeda, porcentagem, condições, estado da reposição, aprovação comercial e total confirmado. `replacement_warranty_months=3` é somente duração técnica padrão do script.

## Execução da matriz com sessões Auth reais

Executar a aplicação/API local apontada para o HML confirmado, sem mudar o endpoint/deployment Apps Script publicado. Use variáveis locais fora do Git: `GDJ_PORTAL_SUPABASE_URL`, chave pública/anon do projeto HML e tokens de sessão obtidos pelo login de cada usuário de teste. Nunca usar service role no cliente.

1. **Parceiro A:** obter JWT via Auth; `GET /api/portal/vagas?contextKind=consultoria` deve retornar vaga A e não B. Detalhar ID de B deve retornar `data: []`. Tentar anexar `organization_id`, `consultoria_id`, `partner_id` ou `auth_user_id` na query deve resultar `400` sem chamada RPC. Tentar criar solicitação com qualquer um desses campos deve resultar `400 invalid_payload`; solicitação aceita é derivada da membership ativa de A.
2. **Parceiro B:** repetir com sessão B; deve ver B e não A, e detalhe de A retorna `[]`.
3. **Equipe/Gisele fixture:** com sessão Auth da equipe, usar o mesmo GET autenticado e o contexto permitido da organização interna. Deve ver somente as duas vagas explicitamente autorizadas na organização equipe. Isso comprova o caminho de equipe do contrato v2; não usar a RPC legada `gdj_portal_vagas_equipe_autorizadas()` como prova da projeção `crm_vacancies`.
4. **Usuário sem vínculo:** login válido, porém sem membership. Lista, detalhe e cadastro devem negar com `403 access_denied`/erro `42501`; nenhuma linha é criada.
5. **Revogação de sessão aberta:** manter JWT de A ainda não expirado; alterar a membership de A no HML para `state='revogado', revoked_at=now()`. Repetir GET e POST com exatamente o mesmo token. A requisição seguinte deve negar (`403`/`42501`), provando que a autorização reconsulta vínculo no banco a cada RPC.
6. **Bloqueio comercial:** via API, `PATCH` e `PUT` devem ser `405 method_not_allowed`; tentativa SQL de `UPDATE gdj_portal.crm_vacancies` com role `authenticated` deve falhar por privilégio/RLS. Confirmar salário, percentual, prazo comercial, condições, garantia e status continuam não editáveis pelo parceiro/empresa.
7. **Mudança CRM válida e leitura no portal:** como operador HML, atualizar somente a linha fixture A em `public.vagas` (mesmo `id`) alterando um campo autorizado, como `status` ou `prazo_esperado_fechamento`. Confirmar novo valor na projeção `crm_vacancies` com a mesma chave. Fazer nova chamada HTTP com JWT de A; a lista/detalhe deve refletir o valor novo. B não deve vê-lo. Repetir a mesma atualização/entrega com `vagas.id` idêntico; deve permanecer uma linha no portal.
8. **Gravação falha com resposta enganosa do Apps Script:** provocar apenas em HML uma falha de constraint/trigger na gravação CRM e verificar que a transação reverte e a projeção mantém o snapshot anterior. A resposta `success:true` do handler não é confirmação. A migration não altera nem invoca o Código.gs implantado, então o cenário real de transporte Apps Script exige uma cópia/runner de teste apontando exclusivamente ao HML; não alterar deployment v41.
9. **Agregados e privacidade:** confirmar que respostas contêm apenas os campos do contrato v2 e totais agregados confirmados; não retornar nomes, contatos, currículos nem IDs de candidatos. Campos sem fonte confirmada continuam `null`.

## Critérios de aprovação e evidências

Marcar a matriz como aprovada somente com evidência ligada ao ref HML (não segredo): migration list antes/depois, consulta de Auth com os quatro UIDs fictícios, prova dos vínculos, status HTTP e respostas redigidas por sessão, query de projeção antes/depois e contagem de linhas por ID de fixture, tentativa de escrita comercial negada e request de A com a mesma sessão após revogação. Capturar no relatório somente IDs fictícios e contagens.

Resultado local atual: falha de projeção desfaz a escrita CRM e não altera o portal (3/3 sync); replay do mesmo `vagas.id` não duplica; escrita comercial externa negada; API 12/12; fixtures 5/5. Não houve teste com Auth/PostgREST real, projeto GDJ HML, sessão JWT real nem alteração válida no CRM HML. A próxima prova pendente é exatamente a matriz acima mais a confirmação de que alteração de `public.vagas` aparece na consulta portal autenticada.

## Rollback / descarte

1. Guardar a evidência de HML e bloquear novos logins de teste.
2. Em projeto descartável, usar os rollbacks pareados na ordem inversa da aplicação (sync, staff submission, CRM/vagas, portal base). Confirmar que a reversão não remove dados de W01/W02; este runbook não autoriza usar `gdj_crm_hml` para portal Auth.
3. Se P01 foi aplicado, não há rollback versionado no commit-base. Não improvisar `DROP` em HML: descartar o projeto inteiro, ou produzir/revisar os dois rollbacks P01 antes da execução.
4. Revogar/deletar os usuários fictícios no projeto isolado e destruir o HML somente se o administrador tiver confirmado que é descartável e autorizado seu descarte.

Nenhuma etapa deste documento autoriza SQL em produção, alteração do Código.gs/deployment, convite real, merge ou deploy.
