## Sépia 2.9.0

A 2.9 transforma o resumo por IA numa conversa com o documento.

- No modo leitura, o novo botão **IA** abre a tela de resumo do documento aberto. De lá, **Perguntar à IA** abre um chat salvo daquele documento: pergunte sobre o texto e a IA configurada (Gemini com a sua chave, ou o modelo local) responde. A conversa fica salva, sincroniza com o servidor e pode ser apagada quando quiser.
- Marcando um trecho na leitura, o menu da seleção ganha **Perguntar à IA**: o chat abre com o trecho anexado à sua pergunta.
- A IA responde só com base no documento. Quando não sabe, ela avisa — e a resposta ganha o botão de **contexto adicional**: anexe os resumos de documentos anteriores (o Sépia gera antes os que faltarem) para ela entender a história progressivamente. O contexto adicional é sempre o resumo, nunca o documento inteiro.
- O download do modelo local e a geração de resumos e respostas rodam em segundo plano, como os modelos de voz: fechar a janela não cancela nada, só o botão de cancelar. Se o download do modelo for interrompido, ele retoma de onde parou.
- Na **Lite**, o chat usa o Gemini, sem dependência nova. O servidor ganha o endpoint `/api/ai-chats`; um servidor antigo mantém os chats só no aparelho, sem marcar a sincronização como parcial.

A atualização inclui Sépia e Sépia Lite para Android, além dos pacotes web, Linux e servidor. O arquivo `SHA256SUMS.txt` permite conferir a integridade dos downloads.
