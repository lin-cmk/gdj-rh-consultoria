# Contrato F01–F04: ficha, perfis, fila de entrega e planilha

Branch local: `codex/ficha-parceria-f02-f03-hml`, baseada em `origin/codex/ficha-parceria-gdj` (`aa46983c638a92a3626a9c948d63ec9de00e09e9`). Este contrato é revisável; não representa execução HML.

## F01/F02 — cadastrar uma ficha nova com dois perfis

`POST /api/parcerias` valida a ficha, reutiliza o `submissionId` UUID v4 da tentativa ou gera um se ausente e chama `public.gdj_registrar_ficha(p_id,p_empresa,p_perfis,p_texto_email)`. A resposta `200 {"ok":true,"submissionId":"…"}` só é enviada depois de a RPC responder com o mesmo UUID persistido. Erro de transporte/DB ou recibo divergente retorna `502` sem protocolo; conflito do mesmo protocolo com conteúdo diferente retorna `409` sem protocolo. Repetir a mesma ficha e o mesmo `submissionId` é idempotente.

Cada posição de perfil recebe `position` e `profile_id` calculado deterministicamente como UUID derivado de `gdj-hml-profile:<submissionId>:<position>`; o mesmo protocolo e ordenação repetem os mesmos IDs. A API gera esses IDs no servidor e não aceita ID de perfil enviado pelo formulário. A coluna JSONB `gdj_intake.fichas.perfis` armazena os dois IDs junto aos campos existentes.

Fixture sintética local — não é protocolo emitido em HML nem autorização para ingestão remota:

```json
{
  "submissionId": "a1111111-1111-4111-8111-111111111111",
  "proposalConsent": "on",
  "campo_1": "Empresa Fixture",
  "campo_3": "00000000000191",
  "campo_7": "contato@example.test",
  "campo_8": "+5500000000000",
  "campo_9": "Representante Fixture",
  "campo_10": "Diretora Fixture",
  "campo_11": "representante@example.test",
  "campo_31": "Operador Fixture",
  "campo_32": "2026-11-28",
  "jobs": [
    {"campo_22":"Cargo Fixture A","campo_23":"2","campo_27":"Requisito Fixture A","modelo_trabalho":"Híbrido"},
    {"campo_22":"Cargo Fixture B","campo_23":"1","campo_27":"Requisito Fixture B","modelo_trabalho":"Remoto"}
  ]
}
```

O RPC recebe `p_id` igual ao protocolo, `p_perfis` com dois elementos e IDs determinísticos `fe36c250-7071-1d8f-2385-d6f3de498649` (posição 1) e `a975add0-2c88-5c63-1377-f6cedfeb8892` (posição 2). Retorno esperado da API: `{"ok":true,"submissionId":"a1111111-1111-4111-8111-111111111111"}`. Reenvio com mesmo conteúdo retorna o mesmo protocolo/IDs; conteúdo diferente com esse ID retorna 409.

### Execução nova descartável (PGlite local; não é HML)

O caminho exercitado foi `POST /api/parcerias` → RPC `gdj_registrar_ficha` → trigger de fila das duas migrations, com transporte PostgREST simulado contra o mesmo PGlite descartável. Payload completo:

```json
{
  "submissionId":"02e959d0-0b61-4e23-a3bc-9f77f111e381",
  "proposalConsent":"on",
  "campo_1":"Empresa Fixture F01",
  "campo_3":"00000000000191",
  "campo_7":"contato@example.test",
  "campo_8":"+5500000000000",
  "campo_9":"Representante Fixture",
  "campo_10":"Diretora Fixture",
  "campo_11":"representante@example.test",
  "campo_31":"Operador Fixture",
  "campo_32":"2026-11-29",
  "jobs":[
    {"campo_22":"Cargo Fixture A","campo_23":"2","campo_27":"Requisito Fixture A","modelo_trabalho":"Híbrido"},
    {"campo_22":"Cargo Fixture B","campo_23":"1","campo_27":"Requisito Fixture B","modelo_trabalho":"Remoto"}
  ]
}
```

O primeiro POST e o reenvio idêntico retornaram `{"ok":true,"submissionId":"02e959d0-0b61-4e23-a3bc-9f77f111e381"}`. Persistência conferida no fixture: 1 ficha, 2 perfis e 2 entregas. IDs estáveis: posição 1 `a393776c-d327-35ca-b641-5c7c3ac8b7ac`; posição 2 `aa30b3d9-6afe-1a83-5334-6ad43ac1cc43`. Estado inicial: `planilha=pendente`, `email=pendente`.

Como o banco descartável continha exclusivamente esse protocolo, a reserva isolada da planilha foi `gdj_reservar_entrega({"p_etapa":"planilha"})` e a do email `gdj_reservar_entrega({"p_etapa":"email"})`. **A RPC não aceita `p_protocolo`; em banco compartilhado ela reserva a próxima linha global da etapa. Não use nela para escopar uma ficha.** Em cada reserva, o worker deve comparar o `protocolo` devolvido antes de enviar. Resultado simulado: planilha falhou na tentativa 1 e concluiu no retry da tentativa 2; email teve confirmação perdida, foi marcado incerto e reconciliado como entregue sem reenvio. Estado final: 2 entregas concluídas; tentativas `planilha=2`, `email=1`; referências `sheets:fixture:row1` e `brevo:fixture-message-id`. Todos os valores e destinos são fictícios. Isso valida localmente o contrato e as migrations, não a API/RPC remota nem HML.

## F03 — reserva, conclusão, retry e resultado incerto

As RPCs da migration `20261126174500_processar_fichas_parceria.sql` são somente para um worker servidor usando `service_role`, nunca para browser. O teste HML precisa de banco/branch isolado contendo apenas o fixture da rodada ou uma RPC isolada com filtro explícito por protocolo. **Não chame `gdj_reservar_entrega(p_etapa)` num banco compartilhado**: ela seleciona a próxima linha elegível global da etapa, sem aceitar protocolo como filtro.

### Reserva

Request PostgREST: `POST /rest/v1/rpc/gdj_reservar_entrega` com `{"p_etapa":"planilha"}` ou `{"p_etapa":"email"}`. Resposta é `null` se não houver trabalho; caso contrário, objeto como:

```json
{
  "protocolo":"a1111111-1111-4111-8111-111111111111",
  "etapa":"planilha",
  "reserva":"b2222222-2222-4222-8222-222222222222",
  "prazo":"2026-11-28T19:05:00Z",
  "tentativa":1,
  "recebida_em":"2026-11-28T19:00:00Z",
  "empresa":{"campo_1":"Empresa Fixture"},
  "perfis":[{"position":1,"profile_id":"fe36c250-7071-1d8f-2385-d6f3de498649"},{"position":2,"profile_id":"a975add0-2c88-5c63-1377-f6cedfeb8892"}],
  "texto_email":"fixture sem dados reais"
}
```

Chave durável da fila: `(protocolo, etapa)` — uma ficha tem uma etapa `planilha` e uma `email`. `reserva` é token de lease/fencing, muda a cada tentativa e precisa ser enviado à confirmação. Lease expira em 5 min; há no máximo 5 reservas por etapa. Dados da reserva contêm dados cadastrais e só podem circular em nós servidor autorizados.

### Concluir ou registrar falha conhecida

Request `public.gdj_confirmar_entrega`:

```json
{
  "p_protocolo":"a1111111-1111-4111-8111-111111111111",
  "p_etapa":"planilha",
  "p_reserva":"b2222222-2222-4222-8222-222222222222",
  "p_resultado":"concluida",
  "p_referencia":"sheets:fixture:PARCERIAS:row-1"
}
```

`p_resultado` pode ser `concluida`, `falha` ou `incerta`; retorno `true` significa que a reserva ativa foi confirmada, `false` que lease/token/estado não casou. Referência limitada a 250 caracteres, sem ficha ou PII. Falha conhecida fica elegível após 5 min; retry reserva **a mesma etapa**, incrementa tentativa e cria novo `reserva`. Não reservar/enviar de novo uma etapa já `concluida`.

### Destino pode ter recebido, mas a confirmação se perdeu

Timeout não é prova de não entrega. Marcar `incerta` com a reserva vigente (ou deixar expirar; o RPC converte lease expirado em `incerta`) e não repetir envio automaticamente. Reconciliar o destino primeiro, depois chamar `public.gdj_reconciliar_entrega(p_protocolo,p_etapa,p_entregue,p_evidencia)`:

- `p_entregue=true`: grava `concluida`, referência verificável e timestamp; etapa não volta à fila.
- `p_entregue=false`: somente depois de confirmar ausência no destino; volta a `pendente` sem avanço da tentativa e pode reservar novamente.
- divergência, parcialidade ou múltiplas linhas: permanece em conciliação/manual; nunca usar `appendCells` para “tentar outra vez”.

Para Sheets, o worker procura o protocolo e os dois `profile_id` antes do retry. Para Brevo, guardar o `messageId` do sucesso. Usar o campo `headers.idempotencyKey` determinístico para a etapa `email` e o mesmo corpo em reenvios. A documentação do Brevo informa TTL de 30 minutos; depois disso uma chave repetida pode ser processada de novo, então resultado incerto exige consulta/reconciliação do log do provedor antes de novo envio. [Documentação oficial Brevo sobre idempotência de transactional email](https://developers.brevo.com/docs/heterogenous-versions-batch-emails).

## F03/F04 — mapeamento de PARCERIAS e PERFIS_PARCEIROS

Conferi somente a linha de cabeçalho da planilha `gdj_site` (`1GR7LdMShLxWYdO2yaORQCDOzXis_kRC9-3NF1Bms4qk`); não li linhas de parceiros:

| Aba | Chave | Mapeamento principal | Campos da equipe preservados |
|---|---|---|---|
| `PARCERIAS` | `ID do cadastro` = `submissionId` | Empresa, CNPJ, representante/signatário, contato, condições, responsável, data, aceite, recebido em | `Status da parceria`, `Data de envio da proposta`, `Link da proposta`, `Data da assinatura`, `Link do contrato assinado` |
| `PERFIS_PARCEIROS` | composto (`ID do cadastro`, `ID do perfil`) = (`submissionId`, `profile_id`) | Recebido em, cargo, quantidade, local, salário/benefícios, jornada, requisitos, etapas, responsável, desejáveis, modelo | não alterar campos fora do mapeamento de intake |

O destino HML equivalente não foi localizado. A regra revisável é procurar por chave antes de escrever: exatamente uma linha de parceiro e duas de perfil são atualizadas só nas colunas de intake; colunas de proposta/assinatura/status da equipe ficam byte a byte inalteradas. Ausência cria a linha; duplicata ou perfil faltante divergente não cria linhas paralelas e vira conciliação. `appendCells` atual sem chave é inadequado para retry.

## Verificações e bloqueio HML

Testes locais `node tests/ficha-intake-api.test.js`: 3/3 cenários passaram (protocolo só com recibo de gravação, IDs estáveis/replay de dois perfis, falha/recibo divergente e conflito de conteúdo). O teste integrado PGlite aplicou as duas migrations F01, com somente o protocolo `02e959d0-0b61-4e23-a3bc-9f77f111e381`: 1 ficha, 2 perfis, 2 entregas; replay preservou protocolo/IDs; email incerto reconciliado como concluído; planilha falhou e concluiu na tentativa 2. Não é HML remoto e não alterou as duas fichas antigas.

Bloqueio de HML confirmado: Vercel tem preview da branch `codex/gdj-hml-profile-reservation`, mas o projeto não tem custom environment HML; variáveis `GDJ_INTAKE_SUPABASE_URL/KEY` estão apenas em Production e `GDJ_HML_RESERVATION_TOKEN/SUPABASE_SECRET_KEY` não existem no Preview. Não li valores. O projeto Supabase `ieuazfywianwzdfgzgtu` não aparece no conector; a migration do draft #2 está restrita ao protocolo antigo `GDJ-HML-PERFIS-2026-001` e não liga IDs à ficha nova. Além disso, o workflow n8n `bVKdM8pQaCbq9wrA` está inativo, a saída de planilha desconectada e o nó Brevo aponta à caixa real. Não executei workflow, RPC remota, fila geral ou email.

Para aceitar F01–F04 em HML faltam: projeto Supabase HML GDJ autorizado, endpoint/segredos de Preview correspondentes, tabela/rota de reserva restrita ao novo `submissionId`, cópia HML da planilha e caixa interna de teste, e workflow HML que chame as três RPCs e consulte/reconcilie cada destino. Depois, emitir um novo protocolo remoto; não reutilizar este fixture local nem os dois protocolos de teste anteriores.

## Variante PostgreSQL `gdj_crm_hml` — F01/F02

As migrations Supabase originais acima continuam voltadas ao Supabase e não são executáveis sem ajuste no PostgreSQL puro: pressupõem os papéis `anon`, `authenticated` e `service_role`, e a reserva de uma etapa é global. Para o destino HML W01/W02 foi preparada a migration separada `20261128193000_gdj_crm_hml_fichas_parceria.sql`, sem alterar as migrations originais. Ela exige `current_database() = 'gdj_crm_hml'`, `current_user = 'gdj_w02_app'`, role sem `SUPERUSER`/`CREATEDB`/`CREATEROLE`/`BYPASSRLS` e versão W02 `w02-san01-contract-v1`; aborta se `gdj_intake` já existir. Cria apenas esse schema novo, as quatro RPCs e a fila F01. Revoga `PUBLIC` no schema, tabelas e funções e concede `EXECUTE` nas RPCs somente a `gdj_w02_app`, que é credencial de servidor. Não toca em objetos `gdj_w02_*`.

A reserva HML tem assinatura `gdj_reservar_entrega(p_protocolo uuid,p_etapa text)` e sempre filtra `(p_protocolo,p_etapa)`; não existe overload global sem protocolo nesta variante. Payload JSON de saída preserva `protocolo`, `etapa`, `reserva`, `prazo`, `tentativa` e conteúdo da ficha. Conclusão continua exigindo token `reserva`; falha fica elegível após 5 minutos; resultado `incerta` requer `gdj_reconciliar_entrega`. O rollback versionado está em `docs/rollback/20261128193000_gdj_crm_hml_fichas_parceria.sql` e valida o mesmo banco/usuário/versão, removendo só `gdj_intake` e as RPCs F01.

`createPartnerHandler` extraiu a validação atual da ficha e exige que o adapter retorne o mesmo UUID gravado antes de responder `200`. O endpoint padrão continua usando a RPC HTTP Supabase; o runner `tests/hml/ficha-api-hml.mjs` reutiliza a mesma validação e chama as RPCs do PostgreSQL com a credencial local HML, sem expor segredo. `npm run hml:ficha-intake` exige `--apply`, confirma identidade e versão W02 antes de aplicar a migration, envia uma ficha fictícia por esse handler, verifica replay/IDs/estados, reserva somente seu `submissionId`, testa falha e retry, resultado incerto e reconciliação, e compara os objetos `gdj_w02_*` antes/depois. O retry HML aguarda o backoff real de cinco minutos. A suíte de API agora tem 4/4 cenários, incluindo configuração Supabase ausente sem devolver protocolo.

### Bloqueio da execução remota nesta sessão


Prova local separada da HML: PGlite em memória executou o SQL das funções (retirando somente o bloco de preflight para permitir o banco de teste, depois de verificar que a guarda alvo está no arquivo). Com fixture `02e959d0-0b61-4e23-a3bc-9f77f111e381`, o handler retornou após a RPC; replay manteve o ID; contagem 1 ficha/2 perfis/2 entregas; perfil 1 `a393776c-d327-35ca-b641-5c7c3ac8b7ac`, perfil 2 `aa30b3d9-6afe-1a83-5334-6ad43ac1cc43`; estados iniciais pendentes; planilha falha e retry tent. 2; email incerto reconciliado e não reservado de novo; rollback removeu `gdj_intake` e preservou a versão W02 fixture. Isso é somente validação lógica local e **não** confirma execução do bloco de preflight ou aplicação no PostgreSQL HML.
