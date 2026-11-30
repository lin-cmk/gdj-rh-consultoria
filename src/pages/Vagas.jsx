import { useEffect, useMemo, useState } from 'react'
import { FaBriefcase, FaSearch, FaWhatsapp } from 'react-icons/fa'
import Header from '../components/layout/Header.jsx'
import Footer from '../components/layout/Footer.jsx'
import WhatsAppFloat from '../components/ui/WhatsAppFloat.jsx'

import { VAGAS_URL, normalizarVagas } from '../lib/vagas.js'

function dataBR(iso) {
  const d = new Date(iso.length === 10 ? iso + 'T12:00:00' : iso)
  return Number.isNaN(d.getTime()) ? '' : d.toLocaleDateString('pt-BR')
}

function CartaoVaga({ vaga }) {
  const [aberta, setAberta] = useState(false)
  const longa = vaga.descricao.length > 280
  const texto = !longa || aberta ? vaga.descricao : vaga.descricao.slice(0, 280).trimEnd() + '…'
  return (
    <article className="rounded-2xl border border-[#E6DFCE] bg-white p-6 shadow-sm">
      <div className="flex items-start gap-3">
        <FaBriefcase className="mt-1 shrink-0 text-xl text-[#C9A24B]" aria-hidden="true" />
        <div className="min-w-0 flex-1">
          <h2 className="text-xl font-bold text-[#1A2E1A]">{vaga.titulo}</h2>
          <p className="text-sm text-[#5B6B57]">
            {[vaga.empresa, vaga.qtd ? `${vaga.qtd} vaga${vaga.qtd > 1 ? 's' : ''}` : '', vaga.abertura ? `aberta em ${dataBR(vaga.abertura)}` : '']
              .filter(Boolean)
              .join(' · ')}
          </p>
        </div>
      </div>
      {vaga.descricao && (
        <p className="mt-4 whitespace-pre-line text-sm leading-relaxed text-[#33402F]">
          {texto}
          {longa && (
            <button type="button" onClick={() => setAberta((a) => !a)} className="ml-1 font-semibold text-[#8A6D2B] underline">
              {aberta ? 'ver menos' : 'ver mais'}
            </button>
          )}
        </p>
      )}
      <a
        href={vaga.link}
        target="_blank"
        rel="noopener noreferrer"
        className="mt-5 inline-block rounded-lg bg-[#C9A24B] px-5 py-2.5 text-sm font-bold text-[#1A2E1A] hover:brightness-105"
      >
        Quero me candidatar
      </a>
    </article>
  )
}

export default function Vagas() {
  const [estado, setEstado] = useState('carregando')
  const [vagas, setVagas] = useState([])
  const [busca, setBusca] = useState('')

  useEffect(() => {
    const ctrl = new AbortController()
    fetch(VAGAS_URL, { signal: ctrl.signal, headers: { Accept: 'application/json' } })
      .then((r) => (r.ok ? r.json() : Promise.reject(new Error('HTTP ' + r.status))))
      .then((j) => { setVagas(normalizarVagas(j)); setEstado('ok') })
      .catch((e) => { if (e.name !== 'AbortError') setEstado('erro') })
    return () => ctrl.abort()
  }, [])

  const filtradas = useMemo(() => {
    const q = busca.trim().toLowerCase()
    if (!q) return vagas
    return vagas.filter((v) => [v.titulo, v.empresa, v.descricao].some((c) => c.toLowerCase().includes(q)))
  }, [vagas, busca])

  return (
    <div className="min-h-screen bg-off-white">
      <Header />
      <main className="mx-auto max-w-4xl px-4 pb-20 pt-40 sm:px-6">
        <h1 className="text-3xl font-black text-verde-profundo sm:text-4xl">Vagas abertas</h1>
        <p className="mt-2 text-[#5B6B57]">Oportunidades selecionadas pela GDJ Vertex. A candidatura é feita pelo formulário de cada vaga.</p>

        {estado === 'ok' && vagas.length > 0 && (
          <label className="mt-8 flex items-center gap-2 rounded-lg border border-[#E6DFCE] bg-white px-3 py-2">
            <FaSearch className="text-[#8A7A52]" aria-hidden="true" />
            <span className="sr-only">Buscar vagas</span>
            <input
              className="w-full bg-transparent text-sm text-[#1A2E1A] outline-none"
              placeholder="Buscar por cargo, empresa ou palavra-chave"
              value={busca}
              onChange={(e) => setBusca(e.target.value)}
            />
          </label>
        )}

        <section className="mt-8 space-y-5" aria-live="polite">
          {estado === 'carregando' && <p className="text-sm text-[#5B6B57]">Carregando vagas…</p>}
          {estado === 'erro' && (
            <p className="rounded-lg bg-white p-4 text-sm text-[#33402F]">
              Não conseguimos carregar as vagas agora. Tente de novo em alguns minutos ou fale com a gente pelo WhatsApp.
            </p>
          )}
          {estado === 'ok' && vagas.length === 0 && (
            <div className="rounded-2xl bg-white p-6 text-sm text-[#33402F]">
              Nenhuma vaga aberta no momento. Novas oportunidades aparecem aqui assim que forem publicadas.
              <a href="https://wa.me/5511966810215?text=Olá!%20Quero%20deixar%20meu%20currículo%20na%20GDJ%20Vertex." target="_blank" rel="noopener noreferrer"
                className="mt-3 flex items-center gap-2 font-semibold text-[#1A2E1A] underline">
                <FaWhatsapp /> Deixar contato pelo WhatsApp
              </a>
            </div>
          )}
          {estado === 'ok' && vagas.length > 0 && filtradas.length === 0 && (
            <p className="text-sm text-[#5B6B57]">Nenhuma vaga encontrada para “{busca}”.</p>
          )}
          {filtradas.map((v) => <CartaoVaga key={v.id} vaga={v} />)}
        </section>
      </main>
      <Footer />
      <WhatsAppFloat />
    </div>
  )
}
