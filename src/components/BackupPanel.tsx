import React, { useEffect, useState } from 'react';
import { AlertCircle, CheckCircle, Download, Loader2 } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { criarZip } from '@/lib/zip';

interface Status { ultimo_automatico: string | null; copias: number; clientes: number | null; processos: number | null; ultimo_download: string | null }
type Linha = Record<string, any>;

const DIA = 86_400_000;
const dataHora = (d: string | null) => d ? new Date(d).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' }) : 'nunca';
const texto = (s: string) => new TextEncoder().encode(s);

// Separador ; e BOM para abrir direto no Excel em português; apóstrofo impede que um texto vire fórmula
const csv = (colunas: [string, (l: Linha) => unknown][], linhas: Linha[]) => {
  const celula = (v: unknown) => {
    let t = String(v ?? '');
    if (/^[=+\-@\t\r]/.test(t)) t = `'${t}`;
    return `"${t.replace(/"/g, '""')}"`;
  };
  return texto('\uFEFF' + [colunas.map(c => celula(c[0])), ...linhas.map(l => colunas.map(c => celula(c[1](l))))].map(l => l.join(';')).join('\r\n'));
};

const nomeSeguro = (s: string) => s.normalize('NFC').replace(/[^\p{L}\p{N} ._-]+/gu, '').trim().slice(0, 80) || 'documento';
const caminhoDe = (url: string) => decodeURIComponent(url.split('?')[0].split('/').slice(-2).join('/'));

export function BackupPanel() {
  const [status, setStatus] = useState<Status | null>(null);
  const [erro, setErro] = useState('');
  const [etapa, setEtapa] = useState('');
  const [resultado, setResultado] = useState('');

  const carregar = async () => {
    const { data, error } = await supabase.rpc('status_backup');
    if (error) setErro('Não foi possível consultar a situação do backup.');
    else setStatus(data as Status);
  };
  useEffect(() => { carregar(); }, []);

  const baixar = async () => {
    setErro('');
    setResultado('');
    setEtapa('Reunindo os dados...');
    try {
      const { data, error } = await supabase.rpc('exportar_backup');
      if (error) throw error;
      const t = (data as any).tabelas as Record<string, Linha[]>;
      const clientes = new Map(t.clients.map(c => [c.id, c]));
      const nomesDoProcesso = (p: Linha) => [...new Set(
        [p.client_id, ...t.process_clients.filter(v => v.process_id === p.id).map(v => v.client_id)].map(id => clientes.get(id)?.name).filter(Boolean)
      )].join(', ');

      const arquivos = [
        { nome: 'dados-completos.json', dados: texto(JSON.stringify(data, null, 1)) },
        { nome: 'clientes.csv', dados: csv([['Nome', c => c.name], ['CPF/CNPJ', c => c.cpf_cnpj], ['Telefone', c => c.phone], ['E-mail', c => c.email], ['Situação', c => c.status], ['Cadastro', c => dataHora(c.created_at)]], t.clients) },
        { nome: 'processos.csv', dados: csv([['Número', p => p.number], ['Clientes', nomesDoProcesso], ['Área', p => p.area], ['Situação', p => p.status], ['Tribunal', p => p.court], ['Comarca', p => p.comarca], ['Vara', p => p.vara], ['Autor', p => p.autor], ['Réu', p => p.reu], ['Responsável', p => p.responsible]], t.processes) },
      ];

      const docs = [
        ...t.process_documents.map(d => ({ balde: 'process_documents', pasta: 'documentos-de-processos', titulo: d.title, caminho: d.object_path || caminhoDe(d.file_url || '') })),
        ...t.document_templates.map(d => ({ balde: 'document_templates', pasta: 'modelos', titulo: d.title, caminho: caminhoDe(d.file_url || '') })),
      ];
      const falhas: string[] = [];
      for (const [i, d] of docs.entries()) {
        setEtapa(`Baixando documentos: ${i + 1} de ${docs.length}...`);
        const { data: arquivo, error: falha } = await supabase.storage.from(d.balde).download(d.caminho);
        if (falha || !arquivo) { falhas.push(`${d.pasta}: ${d.titulo}`); continue; }
        const extensao = d.caminho.match(/\.[a-z0-9]{1,5}$/i)?.[0] ?? '';
        const base = nomeSeguro(String(d.titulo || '')).replace(/\.[a-z0-9]{1,5}$/i, '');
        arquivos.push({ nome: `${d.pasta}/${String(i + 1).padStart(3, '0')} ${base}${extensao}`, dados: new Uint8Array(await arquivo.arrayBuffer()) });
      }
      arquivos.push({ nome: 'LEIA-ME.txt', dados: texto([
        `Backup do CRM gerado em ${dataHora((data as any).gerado_em)}`,
        `Clientes: ${t.clients.length}. Processos: ${t.processes.length}. Documentos: ${docs.length - falhas.length} de ${docs.length}.`,
        ...(falhas.length ? ['', 'Documentos que não puderam ser baixados:', ...falhas] : []),
        '', 'Contém dados sigilosos e não tem senha. Guarde em local protegido.',
        'clientes.csv e processos.csv abrem no Excel. dados-completos.json serve para restaurar o sistema.',
      ].join('\r\n')) });

      const url = URL.createObjectURL(criarZip(arquivos));
      const link = document.createElement('a');
      const hoje = new Date();
      link.href = url;
      link.download = `backup-crm-${hoje.getFullYear()}-${String(hoje.getMonth() + 1).padStart(2, '0')}-${String(hoje.getDate()).padStart(2, '0')}.zip`;
      document.body.appendChild(link);
      link.click();
      link.remove();
      setTimeout(() => URL.revokeObjectURL(url), 60_000);
      setResultado(`Arquivo gerado com ${t.clients.length} clientes, ${t.processes.length} processos e ${docs.length - falhas.length} de ${docs.length} documentos.${falhas.length ? ' Os que faltaram estão listados no LEIA-ME.' : ''}`);
      carregar();
    } catch (e: any) {
      console.error('Falha no backup:', e?.code ?? 'erro');
      setErro('O backup não foi gerado. Tente novamente.');
    } finally {
      setEtapa('');
    }
  };

  const automaticoOk = !!status?.ultimo_automatico && Date.now() - new Date(status.ultimo_automatico).getTime() < 2 * DIA;
  const downloadOk = !!status?.ultimo_download && Date.now() - new Date(status.ultimo_download).getTime() < 7 * DIA;
  const Icone = ({ ok }: { ok: boolean }) => ok ? <CheckCircle className="w-5 h-5 text-emerald-400 shrink-0" /> : <AlertCircle className="w-5 h-5 text-amber-400 shrink-0" />;

  return (
    <div className="bg-surface-container-low rounded-3xl p-6 border border-outline-variant/10 space-y-6">
      <div>
        <h3 className="text-xl font-headline font-bold text-on-surface">Backup</h3>
        <p className="text-sm text-on-surface-variant mt-1">Clientes, processos, tarefas, audiências, atendimentos, financeiro e documentos.</p>
      </div>

      {status && (
        <ul className="space-y-4">
          <li className="flex gap-3">
            <Icone ok={automaticoOk} />
            <div>
              <p className="text-sm font-semibold text-on-surface">Cópia automática: {dataHora(status.ultimo_automatico)}</p>
              <p className="text-sm text-on-surface-variant">{status.copias} {status.copias === 1 ? 'cópia guardada' : 'cópias guardadas'}{status.clientes !== null && `. A última tem ${status.clientes} clientes e ${status.processos} processos`}. Serve para recuperar algo apagado por engano.</p>
            </div>
          </li>
          <li className="flex gap-3">
            <Icone ok={downloadOk} />
            <div>
              <p className="text-sm font-semibold text-on-surface">Cópia fora do sistema: {dataHora(status.ultimo_download)}</p>
              <p className="text-sm text-on-surface-variant">Baixe uma vez por semana. É ela que protege o escritório se o sistema inteiro for perdido.</p>
            </div>
          </li>
        </ul>
      )}

      <div className="pt-5 border-t border-outline-variant/10 space-y-4">
        <button type="button" onClick={baixar} disabled={!!etapa} className="flex items-center gap-2 px-6 py-3 bg-secondary text-on-secondary font-headline font-bold text-sm rounded-xl hover:opacity-90 disabled:opacity-60">
          {etapa ? <Loader2 className="w-4 h-4 animate-spin" /> : <Download className="w-4 h-4" />} {etapa || 'Baixar backup completo'}
        </button>
        <p className="text-sm text-on-surface-variant">O arquivo contém dados sigilosos e não tem senha. Guarde em um local protegido, não em e-mail ou WhatsApp.</p>
        {resultado && <p role="status" className="text-sm text-emerald-300">{resultado}</p>}
        {erro && <p role="alert" className="text-sm text-error">{erro}</p>}
      </div>
    </div>
  );
}
