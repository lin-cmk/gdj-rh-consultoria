# Prova descartável — contrato de vagas

Executada em 28/11/2026 com PGlite 0.5.13 em memória e sem rede. Aplicadas a migration base `20261128124951_portal_partner_access_hml.sql`, a proposta `20261128200914_gdj_portal_crm_vagas.sql` e o rollback pareado. Fixtures: consultoria A e B, empresa sem membership do usuário A, duas vagas fictícias e campos comerciais/total sem fonte marcados como `NULL`.

Resultados observados:

- Sessão simulada A listou somente `crm-vaga-A`; salário, porcentagem, prazo, condição, garantia, aprovação e total permaneceram `NULL`; estado CRM `aberta` foi retornado como dado read-only.
- Detalhe de `crm-vaga-B` por A retornou `[]`.
- Criação de solicitação no contexto próprio retornou UUID; replay da mesma chave/payload retornou o mesmo UUID.
- A tentativa de criação de A mudando contexto para `empresa_cliente` falhou com `42501`, pois não existe vínculo ativo de A nesse contexto.
- Tentativas de acrescentar `consultoria_id`/`empresa_id` à assinatura de criação e `crm_vacancy_id` à RPC de lista falharam: essas assinaturas não existem. Detalhe de vaga B segue `[]` para A.
- Leitura direta de `gdj_portal.crm_vacancies` e `UPDATE closure_status` na sessão `authenticated` falharam por falta de privilégio.
- A conta-fixture da Gisele, cadastrada como aprovadora comercial, registrou o evento de envio; o parceiro A foi negado. Depois de revogar a membership de A pelo papel administrativo, a mesma conexão/sessão simulada recebeu `42501` na consulta seguinte.
- Rollback removeu as tabelas novas e preservou `gdj_portal.applications` do portal base.

Essa execução simulou `auth.uid()` com GUC local e `SET ROLE`; não utilizou Supabase Auth, JWT, PostgREST ou sessão real. Não comprova isolamento HML GDJ.

## Revisão v2 complementar — 28/11/2026

Executado com PGlite 0.5.13 em banco em memória, aplicando as migrations de intake existentes, portal base, `20261128200914_gdj_portal_crm_vagas.sql`, `20261128210253_gdj_portal_staff_ficha_submission.sql` e o script `docs/hml/portal-vagas-owner-hardening.sql`.

- Lista da sessão A: somente a vaga A; campos comerciais/total sem fonte retornaram `NULL`. Detalhe B por A: `[]`.
- Criação com a mesma chave: ambas as chamadas retornaram o mesmo UUID de solicitação. Contexto adulterado, IDs de organização no payload, ID de vaga em argumento não declarado, leitura direta de tabela e `UPDATE` comercial direto foram negados.
- Parceiro não conseguiu gravar aprovação nem enviar ficha pela RPC interna (`42501`). A fixture Gisele conseguiu. A rota transacional gravou 1 ficha, 1 aplicação, 1 evento comercial e 2 etapas de entrega. Retry com mesmo payload/`submissionId` retornou o mesmo protocolo; consulta após tentativa não autorizada confirmou zero ficha criada.
- Após revogar membership de A, a próxima chamada na mesma sessão simulada retornou `42501`.
- Rollback de owner/hardening, migration de envio interno e migration v2 terminou preservando `gdj_portal.applications` e removendo objetos da proposta v2.

Correção de fixture para aderir à origem não confirmada: na reexecução de 28/11, `closure_status` também foi semeado como `NULL` (as outras métricas comerciais já eram nulas). A saída não infere status a partir do valor padrão visual do CRM.

São resultados de SQL/mocks locais, não de Supabase Auth real ou HML GDJ. Não enviar convite real, não sincronizar dados CRM e não interpretar esses resultados como liberação do portal.

## Sincronização transacional CRM → portal — 28/11/2026

Executado `npm run test:portal-crm-sync` em PGlite descartável 0.3.16, aplicando `20261128231002_gdj_portal_sync_crm_vagas.sql` sobre fixtures de `public.vagas` e `gdj_portal.crm_vacancies`. Resultado: 3/3 casos passaram.

- Inserção fixture por `vagas.id` projetou `closure_status`, `closing_deadline` e `replacement_warranty_months`; campo de garantia vazio usou o default técnico 3 e gravou procedência `script-default:3`. Salário, porcentagem, condições e estado da reposição permaneceram `NULL`.
- O harness tentou atualização CRM com garantia negativa, fazendo o `CHECK` da projeção falhar no trigger. Simulou em seguida o defeito observado no Apps Script e devolveu `{ "success": true }`. Fonte e projeção permaneceram no snapshot anterior, sem mudança parcial.
- Reprocessar/atualizar a mesma linha pelo mesmo `vagas.id` atualizou status, prazo e garantia e manteve exatamente uma linha projetada.
- Sob a role `authenticated`, UPDATE direto de status CRM foi negado; os campos comerciais permaneceram sem alteração. A API também passou 12/12, incluindo PATCH/PUT=405; fixtures de fluxo passaram 5/5.
- O teste usa esquema e dados fictícios em banco descartável. O retorno `success:true` é simulado pelo harness, não veio do Código.gs; nenhuma execução Apps Script ou HML GDJ ocorreu.

Pendência: instalar e validar a migration apenas em Supabase HML isolado da GDJ, com Auth real e acesso administrativo confirmado. Repetir A/B, usuário sem vínculo, Gisele, sessão aberta revogada, gravação real via API/Apps Script HML, readback e replay do mesmo `vagas.id`; production e deployment permanecem intocados.
