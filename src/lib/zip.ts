// Gerador mínimo de ZIP (sem compressão), para juntar o backup em um só arquivo
const TABELA = Array.from({ length: 256 }, (_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
const crc32 = (d: Uint8Array) => {
  let c = 0xffffffff;
  for (let i = 0; i < d.length; i++) c = TABELA[(c ^ d[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
};

export function criarZip(arquivos: { nome: string; dados: Uint8Array }[]): Blob {
  const partes: BlobPart[] = [];
  const central: BlobPart[] = [];
  let posicao = 0;
  let tamanhoCentral = 0;
  const agora = new Date();
  const hora = (agora.getHours() << 11) | (agora.getMinutes() << 5) | (agora.getSeconds() >> 1);
  const dia = ((agora.getFullYear() - 1980) << 9) | ((agora.getMonth() + 1) << 5) | agora.getDate();

  for (const { nome, dados } of arquivos) {
    const nomeBytes = new TextEncoder().encode(nome);
    const comum = new DataView(new ArrayBuffer(26));
    comum.setUint16(0, 20, true);
    comum.setUint16(2, 0x0800, true); // nomes em UTF-8
    comum.setUint16(6, hora, true);
    comum.setUint16(8, dia, true);
    comum.setUint32(10, crc32(dados), true);
    comum.setUint32(14, dados.length, true);
    comum.setUint32(18, dados.length, true);
    comum.setUint16(22, nomeBytes.length, true);

    partes.push(new Uint8Array([0x50, 0x4b, 3, 4]), comum.buffer as ArrayBuffer, nomeBytes as BlobPart, dados as BlobPart);

    const fim = new DataView(new ArrayBuffer(14));
    fim.setUint32(10, posicao, true);
    central.push(new Uint8Array([0x50, 0x4b, 1, 2, 20, 0]), comum.buffer as ArrayBuffer, fim.buffer as ArrayBuffer, nomeBytes as BlobPart);
    tamanhoCentral += 46 + nomeBytes.length;
    posicao += 30 + nomeBytes.length + dados.length;
  }

  const final = new DataView(new ArrayBuffer(22));
  final.setUint32(0, 0x06054b50, true);
  final.setUint16(8, arquivos.length, true);
  final.setUint16(10, arquivos.length, true);
  final.setUint32(12, tamanhoCentral, true);
  final.setUint32(16, posicao, true);
  return new Blob([...partes, ...central, final.buffer as ArrayBuffer], { type: 'application/zip' });
}
