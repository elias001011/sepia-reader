## Sépia 2.11.0

A 2.11 é a versão redonda antes da 3.0: barra de leitura refeita e uma revisão completa do aplicativo, com as correções que ela encontrou.

- **Barra de leitura inteligente**: os botões ficam no mesmo tamanho dos botões do editor e só agrupam no menu se a tela for pequena demais para todos. A ordem de prioridade é Marcadores, Capítulos, Ouvir em voz alta, IA e Ajustes por último — agrupando, o Ajustes é o primeiro a sair da barra, e os Marcadores nunca somem. Nada de botão encolhendo para caber.
- **Atualizador do servidor mais robusto**: ele aguenta timeout de proxy durante a atualização sem desistir nem duplicar o pedido, recupera o pacote web se algo falhar no meio da troca e o watchdog só confirma a atualização quando a versão nova responde saudável de verdade.
- **Chat e resumo**: anexar contexto adicional, cancelar geração e re-perguntar ficaram mais confiáveis; nada de pergunta duplicada, resposta perdida ou resumo desatualizado usado em silêncio.
- **Sincronização**: o sync não sobrescreve mais alterações locais recentes com uma cópia mais antiga do servidor, e exclusões continuam valendo entre aparelhos.

A atualização inclui Sépia e Sépia Lite para Android, além dos pacotes web, Linux e servidor. O arquivo `SHA256SUMS.txt` permite conferir a integridade dos downloads.
