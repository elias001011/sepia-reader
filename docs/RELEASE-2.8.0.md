## Sépia 2.8.0

A 2.8 traz o resumo por IA, opcional e desligado por padrão.

- Pelo menu `...` de um documento, a ação **Resumo** gera um resumo no idioma do sistema operacional. A mesma janela mostra o resumo salvo depois, sem enviar nada de novo; se o documento mudar, ela avisa. Dá para copiar, gerar de novo e apagar.
- Dois caminhos, à escolha nas configurações: o **Gemini**, com a sua própria chave e autorização explícita de envio ao Google, ou um **modelo local** baixado no aparelho — Liquid LFM3-1.7B como principal, Qwen3.5-0.8B e Liquid LFM2.5-350M como opções leves. No modo local o documento não sai do aparelho; o download mostra o tamanho antes e o modelo pode ser apagado quando quiser.
- O resumo fica salvo junto da biblioteca e sincroniza com o servidor, que ganha o endpoint `/api/summaries`. Um servidor antigo, sem esse endpoint, mantém os resumos só no aparelho sem marcar a sincronização como parcial.
- Na **Lite**, só o Gemini: nenhuma dependência nova e nenhum aumento de tamanho. O modelo local é exclusivo da versão completa.
- No modo leitura, o botão de ajustes da fala volta a abrir só velocidade e tom, como na 2.6.

A atualização inclui Sépia e Sépia Lite para Android, além dos pacotes web, Linux e servidor. O arquivo `SHA256SUMS.txt` permite conferir a integridade dos downloads.
