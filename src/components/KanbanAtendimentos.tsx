import React, { useState } from 'react';
import { UserCheck } from 'lucide-react';
import { cn } from '@/lib/utils';

export const COLUNAS = [
  { id: 'novo', nome: 'Novo', cor: 'bg-blue-400' },
  { id: 'em_atendimento', nome: 'Em atendimento', cor: 'bg-amber-400' },
  { id: 'aguardando_documentos', nome: 'Aguardando documentos', cor: 'bg-orange-400' },
  { id: 'agendado', nome: 'Agendado', cor: 'bg-emerald-400' },
  { id: 'concluido', nome: 'Concluído', cor: 'bg-purple-400' },
  { id: 'cancelado', nome: 'Cancelado / Spam', cor: 'bg-error' },
] as const;
export type ColunaId = typeof COLUNAS[number]['id'];

const MAX_ENCERRADOS = 20;
// Pessoa presa vem sempre primeiro; depois urgência alta, média e as demais
const prioridade = (l: any) =>
  l.urgencia === 'alta' ? (/presa/i.test(l.urgencia_motivo || '') ? 0 : 1) : l.urgencia === 'media' ? 2 : 3;

const colunaDe = (status?: string): ColunaId | null => {
  if (!status || status === 'pendente') return 'novo';
  if (status === 'confirmado') return 'agendado';
  if (status === 'recusado') return 'cancelado';
  return COLUNAS.find(c => c.id === status)?.id ?? null; // compromissos internos ficam só na lista
};

const tempo = (data: string) => {
  const min = Math.max(0, Math.floor((Date.now() - new Date(data).getTime()) / 60000));
  if (min < 60) return `há ${min} min`;
  if (min < 1440) return `há ${Math.floor(min / 60)} h`;
  const dias = Math.floor(min / 1440);
  return `há ${dias} ${dias === 1 ? 'dia' : 'dias'}`;
};

interface Props {
  leads: any[];
  onMover: (lead: any, coluna: ColunaId) => void;
  onAbrir: (id: string) => void;
}

export function KanbanAtendimentos({ leads, onMover, onAbrir }: Props) {
  const [arrastando, setArrastando] = useState<string | null>(null);
  const [alvo, setAlvo] = useState<ColunaId | null>(null);
  const [verCancelados, setVerCancelados] = useState(false);

  const cancelados = leads.filter(l => colunaDe(l.status) === 'cancelado').length;
  const colunas = COLUNAS.filter(c => c.id !== 'cancelado' || verCancelados);

  const soltar = (e: React.DragEvent, coluna: ColunaId) => {
    e.preventDefault();
    const lead = leads.find(l => l.id === arrastando);
    setArrastando(null);
    setAlvo(null);
    if (lead && colunaDe(lead.status) !== coluna) onMover(lead, coluna);
  };

  return (
    <div className="space-y-3">
      <div className="flex justify-end">
        <button type="button" aria-pressed={verCancelados} onClick={() => setVerCancelados(v => !v)} className="px-3 py-2 rounded-xl text-sm text-on-surface-variant hover:bg-surface-container-high transition-colors">
          {verCancelados ? 'Ocultar' : 'Mostrar'} cancelados ({cancelados})
        </button>
      </div>
      <div className="overflow-x-auto custom-scrollbar pb-3">
        <div className="grid grid-flow-col auto-cols-[minmax(230px,1fr)] gap-3 items-start">
          {colunas.map(coluna => {
            const fechada = coluna.id === 'concluido' || coluna.id === 'cancelado';
            const itens = leads
              .filter(l => colunaDe(l.status) === coluna.id)
              .sort((a, b) => fechada
                ? String(b.created_at).localeCompare(String(a.created_at))
                : prioridade(a) - prioridade(b) || String(a.created_at).localeCompare(String(b.created_at)));
            const visiveis = fechada ? itens.slice(0, MAX_ENCERRADOS) : itens;
            return (
              <section
                key={coluna.id}
                aria-label={`${coluna.nome}: ${itens.length}`}
                onDragOver={e => { if (arrastando) { e.preventDefault(); setAlvo(coluna.id); } }}
                onDragLeave={e => { if (!e.currentTarget.contains(e.relatedTarget as Node)) setAlvo(null); }}
                onDrop={e => soltar(e, coluna.id)}
                className={cn('rounded-2xl border p-3 min-h-64 bg-surface-container-low transition-colors', alvo === coluna.id ? 'border-secondary bg-surface-container' : 'border-outline-variant/20')}
              >
                <h2 className="flex items-center gap-2 px-1 pb-3 text-sm font-headline font-bold text-on-surface">
                  <span className={cn('w-2.5 h-2.5 rounded-full shrink-0', coluna.cor)} />
                  <span className="flex-1">{coluna.nome}</span>
                  <span className="text-on-surface-variant">{itens.length}</span>
                </h2>
                <div className="space-y-2">
                  {visiveis.map(lead => (
                    <article
                      key={lead.id}
                      draggable
                      onDragStart={e => { e.dataTransfer.effectAllowed = 'move'; e.dataTransfer.setData('text/plain', lead.id); setArrastando(lead.id); }}
                      onDragEnd={() => { setArrastando(null); setAlvo(null); }}
                      className={cn('rounded-xl border border-outline-variant/20 bg-surface-container-high p-3 cursor-grab active:cursor-grabbing', arrastando === lead.id && 'opacity-40')}
                    >
                      <button type="button" onClick={() => onAbrir(lead.id)} className="block w-full text-left rounded-md hover:text-secondary transition-colors">
                        <span className="block font-semibold text-sm break-words">{lead.visitor_name || 'Visitante sem nome'}</span>
                        <span className="block text-xs text-on-surface-variant mt-0.5">
                          {(lead.area_interesse || 'Área não informada').replace('Direito ', '')} · {tempo(lead.created_at)}
                        </span>
                      </button>
                      {!fechada && (lead.urgencia === 'alta' || lead.urgencia === 'media') && (
                        <p className={cn('mt-2 px-2 py-1 rounded-lg text-xs font-semibold', lead.urgencia === 'alta' ? 'bg-error text-surface' : 'bg-amber-500/15 text-amber-300')}>
                          {lead.urgencia_motivo || (lead.urgencia === 'alta' ? 'Urgência alta' : 'Urgência média')}
                        </p>
                      )}
                      {lead.client_id && <p className="mt-2 flex items-center gap-1 text-xs text-emerald-300"><UserCheck className="w-3.5 h-3.5" /> Cliente</p>}
                      <select
                        aria-label={`Mover ${lead.visitor_name || 'atendimento'} para`}
                        value={coluna.id}
                        onChange={e => onMover(lead, e.target.value as ColunaId)}
                        className="mt-2 w-full bg-surface-container rounded-lg px-2 py-1.5 text-xs text-on-surface-variant border border-outline-variant/30 outline-none focus:ring-2 focus:ring-secondary"
                      >
                        {COLUNAS.map(c => <option key={c.id} value={c.id}>{c.nome}</option>)}
                      </select>
                    </article>
                  ))}
                  {itens.length === 0 && <p className="px-1 py-6 text-center text-xs text-outline">Nenhum atendimento</p>}
                  {itens.length > visiveis.length && <p className="px-1 pt-1 text-xs text-outline">Mais {itens.length - visiveis.length} na visão em lista</p>}
                </div>
              </section>
            );
          })}
        </div>
      </div>
    </div>
  );
}
