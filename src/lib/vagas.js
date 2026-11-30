/*
 * VAG01 · Portal público de vagas.
 * Lê só a API pública do n8n (GDJ-03, GET /webhook/vagas-abertas), que devolve
 * vagas com status "aberta". O site nunca fala com o Supabase para isso e não
 * exibe dados internos nem o nome do cliente (os campos "empresa" e
 * "responsavel" da API são ignorados).
 */
export const VAGAS_URL =
  (import.meta.env && import.meta.env.VITE_VAGAS_URL) || 'https://n8noficial.salesguardian.com.br/webhook/vagas-abertas'

/*
 * O formulário público fica em /candidatar/. A API do GDJ-03 hoje devolve
 * link_candidatura na raiz (https://vagas.gdjvertex.com.br/?vaga=), que abre o
 * login do CRM; por isso o link é montado aqui e o da API é ignorado.
 */
const CANDIDATURA_BASE = 'https://vagas.gdjvertex.com.br/candidatar/'

/* Mantém só os campos públicos e monta o link de candidatura. */
export function normalizarVagas(resposta) {
  const lista = Array.isArray(resposta?.vagas) ? resposta.vagas : []
  return lista
    .filter((v) => v && v.id && v.titulo)
    .map((v) => {
      const link = `${CANDIDATURA_BASE}?vaga=${encodeURIComponent(v.id)}`
      return {
        id: String(v.id),
        titulo: String(v.titulo),
        descricao: v.descricao ? String(v.descricao) : '',
        qtd: Number.isFinite(Number(v.qtd_vagas)) && Number(v.qtd_vagas) > 0 ? Number(v.qtd_vagas) : null,
        abertura: v.data_abertura ? String(v.data_abertura) : '',
        link,
      }
    })
}
