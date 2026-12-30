import React, { useEffect, useState } from 'react';
import { X } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { invalidateCache } from '@/lib/pageCache';

interface Props {
  lead: any;
  onClose: () => void;
  onConvertido: (leadId: string, clientId: string) => void;
}

const normalizar = (fone?: string) => {
  const d = (fone || '').replace(/\D/g, '');
  return d.startsWith('55') && d.length > 11 ? d.slice(2) : d;
};

export function ConverterClienteModal({ lead, onClose, onConvertido }: Props) {
  const [form, setForm] = useState({ name: lead.visitor_name || '', cpf_cnpj: '', email: lead.visitor_email || '', phone: lead.visitor_phone || '' });
  const [existentes, setExistentes] = useState<any[]>([]);
  const [buscando, setBuscando] = useState(true);
  const [salvando, setSalvando] = useState(false);
  const [erro, setErro] = useState('');
  const [criadoId, setCriadoId] = useState<string | null>(null);

  // Procura cliente já cadastrado com o mesmo telefone
  useEffect(() => {
    let ativo = true;
    (async () => {
      const fone = normalizar(lead.visitor_phone);
      if (fone.length >= 10) {
        const { data, error } = await supabase.from('clients').select('id, name, phone').ilike('phone', `%${fone.slice(-4)}%`);
        if (!ativo) return;
        if (error) setErro('Não foi possível verificar se este cliente já existe. Confira em Clientes antes de criar.');
        else setExistentes((data || []).filter((c: any) => normalizar(c.phone) === fone));
      }
      if (ativo) setBuscando(false);
    })();
    return () => { ativo = false; };
  }, [lead.visitor_phone]);

  const vincular = async (clientId: string) => {
    const { error } = await supabase.from('appointments').update({ client_id: clientId }).eq('id', lead.id);
    if (error) throw error;
    onConvertido(lead.id, clientId);
  };

  const executar = async (acao: () => Promise<void>, mensagem: string) => {
    setSalvando(true);
    setErro('');
    try { await acao(); } catch (err: any) { setErro(`${mensagem} ${err?.message || ''}`.trim()); } finally { setSalvando(false); }
  };

  const criar = (e: React.FormEvent) => {
    e.preventDefault();
    executar(async () => {
      let id = criadoId; // evita duplicar se o cadastro deu certo e só o vínculo falhou
      if (!id) {
        const { data: { user } } = await supabase.auth.getUser();
        if (!user) throw new Error('Sessão inválida. Faça login novamente.');
        const { data, error } = await supabase.from('clients')
          .insert([{ user_id: user.id, ...form, status: 'Ativo', process_count: 0 }]).select().single();
        if (error) throw error;
        id = data.id as string;
        setCriadoId(id);
        invalidateCache();
      }
      await vincular(id);
    }, 'Não foi possível concluir.');
  };

  const campos = [
    { id: 'name', rotulo: 'Nome completo', tipo: 'text', obrigatorio: true },
    { id: 'cpf_cnpj', rotulo: 'CPF ou CNPJ', tipo: 'text', obrigatorio: true },
    { id: 'phone', rotulo: 'Telefone', tipo: 'tel', obrigatorio: true },
    { id: 'email', rotulo: 'E-mail', tipo: 'email', obrigatorio: false },
  ] as const;

  return (
    <div className="fixed inset-0 bg-surface/80 backdrop-blur-sm z-[100] flex items-center justify-center p-4">
      <div role="dialog" aria-modal="true" aria-labelledby="conv-titulo" className="w-full max-w-lg max-h-[90vh] overflow-y-auto bg-surface-container-low rounded-2xl border border-outline-variant/30 p-6 shadow-2xl">
        <div className="flex justify-between items-start gap-4 mb-5">
          <div>
            <h2 id="conv-titulo" className="font-headline font-bold text-xl text-on-surface">Transformar em cliente</h2>
            <p className="text-sm text-on-surface-variant mt-1">Confira os dados antes de salvar.</p>
          </div>
          <button onClick={onClose} aria-label="Fechar" className="p-2 rounded-lg hover:bg-surface-container-high"><X className="w-5 h-5" /></button>
        </div>

        {existentes.length > 0 && (
          <div className="mb-5 p-4 rounded-xl border border-amber-500/40 bg-amber-500/10">
            <p className="text-sm text-on-surface font-semibold mb-2">Já existe cadastro com este telefone</p>
            {existentes.map(c => (
              <div key={c.id} className="flex items-center justify-between gap-3 py-1">
                <span className="text-sm text-on-surface">{c.name}</span>
                <button disabled={salvando} onClick={() => executar(() => vincular(c.id), 'Não foi possível vincular.')} className="px-3 py-2 rounded-lg bg-secondary text-surface text-sm font-bold disabled:opacity-60">Vincular a este</button>
              </div>
            ))}
          </div>
        )}

        <form onSubmit={criar} className="space-y-4">
          {campos.map(c => (
            <div key={c.id}>
              <label htmlFor={`conv-${c.id}`} className="block text-sm text-on-surface-variant mb-1">{c.rotulo}{!c.obrigatorio && ' (opcional)'}</label>
              <input
                id={`conv-${c.id}`} type={c.tipo} required={c.obrigatorio} disabled={!!criadoId} value={form[c.id]}
                onChange={e => setForm(f => ({ ...f, [c.id]: e.target.value }))}
                className="w-full bg-surface-container-highest rounded-xl px-4 py-3 text-on-surface outline-none focus:ring-2 focus:ring-secondary"
              />
            </div>
          ))}
          {erro && <p role="alert" className="text-sm text-error">{erro}</p>}
          <button type="submit" disabled={salvando || buscando} className="w-full bg-secondary text-surface py-3 rounded-xl font-headline font-bold text-sm disabled:opacity-60">
            {buscando ? 'Verificando cadastros...' : salvando ? 'Salvando...' : criadoId ? 'Tentar vincular de novo' : existentes.length ? 'Criar novo mesmo assim' : 'Criar cliente'}
          </button>
        </form>
      </div>
    </div>
  );
}
