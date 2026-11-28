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
