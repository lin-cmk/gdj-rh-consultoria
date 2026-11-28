# Portal GDJ — contrato proposto de vagas (backend)

**Branch:** `codex/portal-parceiro-hml`
**Base verificada:** `4337cf4921c049ccc186de096979cb8a570edb51` (prova SQL descartável); migration base do portal em `0d6872eb8792623c0189f1914583b88c1ce9191c`.
**Migration desta proposta:** `20261128200914_gdj_portal_crm_vagas.sql`; rollback pareado em `docs/rollback/`.
**Status:** proposta backend para alinhamento com Codex 2, não contrato já integrado à UI. Não mudar rotas/tela até Codex 2 confirmar os nomes/campos.

## Escopo, organização e papéis

Há dois contextos de organização: `consultoria` e `empresa_cliente`. Cada usuário tem membership interno ligado a `auth.uid()` e à organização; uma chamada precisa resolver exatamente uma membership ativa compatível com o contexto. A solicitação pode indicar o tipo de contexto ativo, mas nunca `consultoria_id`, `empresa_id`, `partner_id`, `requested_by` ou `auth_user_id`. A organização e o usuário são gravados pelo servidor a partir da sessão e membership ativa. Contexto sem vínculo, múltiplos vínculos ambíguos, vínculo revogado e ID de vaga sem autorização falham fechados.

Papéis documentados no negócio: Gisele (administradora/coordenadora de RH; entrevistas, redes sociais e processos internos) e Rogério (administrador; comercial, reuniões com empresas/parceiros, plataforma, integrações e sites). São regras de encaminhamento, não privilégios automaticamente inferidos. No código atual, o papel `gisele_approver` é allowlist de aprovação auditada pós-assinatura; o CRM anterior documenta Gisele como `equipe`. A migration de proposta dá leitura/criação somente por membership/contexto e mantém concessão das memberships como operação administrativa ainda não implementada. Ela não cria uma permissão universal de administrador para ler qualquer organização.

**Regra comercial confirmada:** submissão de ficha feita por Rogério ou Gisele, em sessão interna autorizada, registra evento separado de aprovação comercial (`gdj_portal_registrar_aprovacao_comercial`). O POST público existente da ficha usa service key e não tem identidade humana; por isso não pode registrar essa aprovação sozinho. É necessário que o backend autenticado interno chame o RPC após persistência bem-sucedida, ou um endpoint interno transacional equivalente. Assinatura válida, aprovação auditada de acesso pela Gisele, convite e ativação do membership continuam etapas independentes. O evento comercial não assina contrato nem ativa portal.

## Fonte dos campos do CRM Executivo

| Campo no portal | Evidência local encontrada | Regra no contrato |
|---|---|---|
| ID estável da vaga | A tela do CRM usa `v.id`, devolve `data.id`/`data.vaga.id` na criação, e passa esse ID a links de candidatura e ao campo `vaga_id` de postagem. O Apps Script que persiste/devolve os registros não está neste checkout. | Usar o ID canônico retornado pela API do CRM, sem converter para `publicacao_id`. O tipo e garantias de estabilidade ainda precisam ser confirmados no Apps Script/backend. |
| Salário | Tela de postagem insere `postagens.salario` associada a `vaga_id`; não há migration/modelo local que prove ser o salário comercial canônico da vaga. | Origem CRM/Postagens com referência de fonte; `null` até confirmar relacionamento e moeda. Somente leitura no portal. |
| Porcentagem negociada | Não localizada no formulário/API/código versionado disponíveis. | Ausente (`null`), sem inferência. Criar campo comercial no cadastro/CRM com trilha de auditoria e vínculo por `vaga_id` estável. |
| Prazo/condições | `criar_vaga` envia `prazo_esperado_fechamento`; não envia condição de pagamento. | Prazo pode vir da API CRM quando retornado. Condições ficam ausentes até campo CRM persistido e fonte confirmada. |
| Garantia de reposição | O formulário envia `garantia_meses`, com default visual 3 quando vazio; não há prova do handler Apps Script nem de persistência. Regra/estado de reposição não aparece. | Preservar meses apenas se devolvidos pelo CRM e com fonte; não inferir 3 meses pelo default da tela. Estado/regras ausentes até campos CRM. |
| Fechamento e aprovação | `listar_vagas` devolve status consumido pela tela; valores incluem `aberta`, `triagem`, `entrevistas`, `proposta`, `fechada`, `cancelada`. Campo de aprovação comercial não localizado. A UI permite `atualizar_vaga` via POST, mas o handler não está no checkout. | Status CRM somente leitura; aprovação só via evento auditado e endpoint interno. Não aceitar PATCH/PUT ou RPC de parceiro/empresa para alterar esses valores. |

Preenchimento proposto no próprio CRM: consolidar a referência canônica da vaga e da empresa com IDs persistentes; persistir salário e moeda no cadastro comercial ou definir oficialmente `postagens.vaga_id → vagas.id` como fonte canônica; adicionar porcentagem negociada e base de cálculo; prazo e condições de pagamento; meses/regra/estado de garantia de reposição; e eventos de aprovação comercial separados de fechamento. Restringir edição aos papéis internos comerciais, gravar ator/data/origem e expor esses campos à API de leitura. O default visual `garantia_meses=3` não vira dado gravado sem confirmação da equipe.

`crm_vacancies` guarda valor e coluna `_source` para que o sync registre procedência. Todos os campos comerciais são anuláveis; ausência de fonte no CRM permanece `null`, sem valores padrão fabricados. `confirmed_total` também é nulo até ter origem agregada confirmada; não retornar zero como se fosse evidência.

## API/RPC para Codex 2

As RPCs abaixo são uma proposta nova, sem mudança nas rotas atuais da tela. O cliente usa token Supabase Auth da própria sessão; o token fornece identidade. O `p_context_kind` seleciona um dos contextos do próprio usuário e o banco exige exatamente um vínculo ativo nesse contexto. Os parâmetros de escopo rejeitados abaixo nunca são adicionados à assinatura.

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
    "closure_status":"aberta",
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

`POST /rest/v1/rpc/gdj_portal_criar_solicitacao_vaga`

```json
{
  "p_context_kind":"consultoria",
  "p_idempotency_key":"99999999-9999-4999-8999-999999999999",
  "p_title":"Pessoa analista (fixture)",
  "p_description":"Descrição fictícia para homologação",
  "p_location":"Cidade fixture",
  "p_quantity":1,
  "p_work_arrangement":"híbrido",
  "p_requirements":"Requisitos fictícios"
}
```

Response JSON: `"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"` (UUID da solicitação, não da vaga no CRM). Contexto sem membership, revogado ou ambíguo: `42501`. Chave repetida com conteúdo diferente: `23505`. Campos extras desconhecidos são rejeitados pelo PostgREST; não devem ser silenciosamente persistidos.

### Respostas de borda

| Situação | Resposta esperada |
|---|---|
| Sem sessão/token válido | gateway `401` ou `42501` no banco; nenhuma linha retornada/criada. |
| Membership ausente, revogada ou contexto não vinculado | `42501`, nenhuma linha; uma sessão que já estava aberta é revalidada a cada RPC. |
| ID de vaga existe, mas está fora do escopo da sessão | `[]`, igual a ID não encontrado, para não revelar existência. |
| Campo CRM de fechamento sem fonte confirmada | `closure_status: null` (e origem nula); não converter em `aberta`, `fechada` ou zero. |
| PATCH/PUT ou tentativa de UPDATE direto | rota adaptadora deve responder `405`; no banco o papel `authenticated` não tem privilégio de UPDATE e recebe negação. |

### Atualização e consultas

Não há RPC `PATCH`/`PUT` no contrato; rotas REST de atualização não devem ser criadas. A migration revoga acesso direto às tabelas expostas e não dá `UPDATE`/`INSERT`/`DELETE` a `authenticated`, `anon` ou `public`. O sync CRM fica num executor backend separado. Atualização de salário, porcentagem, condições, garantia, fechamento e aprovação por consultoria/empresa falha no banco por ACL mesmo se uma rota de UI tentar enviá-la. As RPCs de consulta/criação usam POST; a tabela não está aberta ao Data API para PATCH/PUT. O adaptador HTTP do portal ainda precisa devolver `405 Method Not Allowed` a PATCH/PUT e payloads desconhecidos; nenhum endpoint HTTP customizado de portal existe neste checkout para comprovar isso hoje. Aprovação comercial somente via evento separado permitido a sessão interna cadastrada; status de fechamento continua CRM-only.

## Testes e evidências

Base local anterior `npm run test:portal-hml`: 5/5 passou no HEAD `4337cf4`; fixtures simulam A/B, Gisele, sem membership, revogação na sessão aberta e criação. Prova `4337cf4` é PGlite local com `auth.uid()` e papéis simulados, sem JWT/Auth/PostgREST real.

Para aceitar esta proposta em HML, executar SQL e matriz com usuários Supabase Auth descartáveis: consultoria A/B, empresa A/B, equipe/Gisele, sem membership, sessão revogada. Tentar adulterar context kind, `consultoria_id`, `empresa_id` e vaga de outra organização em lista/detalhe/criação; confirmar erro/zero linha e nenhuma gravação. Confirmar leitura CRM somente, tentativa direta de update/patch recusada pelo banco, idempotência de create request, nulls comerciais preservados e agregados sem nomes/contatos/currículos/IDs de candidatos. Testar novo cadastro aparecer apenas após sync CRM autorizado. Esses casos ainda não foram executados com Auth real.

## Bloqueios e próximo passo

- O conector Supabase lista somente projetos da organização pessoal; não lista GDJ nem o ref `ieuazfywianwzdfgzgtu`. Este último é `main/Production` e não foi usado. `gdj_crm_hml` é PostgreSQL sem Supabase Auth, portanto não comprova o portal.
- Falta ao operador acesso administrativo ao dashboard/organização GDJ e autorização para criar/usar um projeto Supabase HML isolado com Auth. Depois, confirmar URL/ref e organização antes de rodar migration; provisionar usuários fictícios e grants de Gisele/equipe por canal administrativo.
- Falta o código/handler do Apps Script `listar_vagas`/`criar_vaga`/`atualizar_vaga` e mapeamento persistente; sem ele não é possível confirmar tipo/estabilidade do ID, valores CRM, estado de garantia ou aplicar o sync.
- A migration usa rotinas `SECURITY DEFINER` delimitadas, mas o owner efetivo no HML depende da forma de aplicação. Antes de produção, definir owner executor `NOLOGIN`, privilégio mínimo e grants exatos, testar ownership e rollback. Não conceder credencial de owner ao cliente.
- Codex 2 deve confirmar se os nomes e o request de solicitação servem à tela antes de consumir contrato. Nenhuma mudança de interface/rota foi feita.
