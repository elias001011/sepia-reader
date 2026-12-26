## Sépia 3.0.0-beta.2 — PRE-RELEASE (beta)

Esta é uma **versão beta, de teste**: ela não é oferecida pela atualização automática do aplicativo nem pelo atualizador do servidor. Instale só se quiser testar a 3.0 antes da versão final — e, se algo quebrar, a 2.11.0 continua sendo a versão estável. Ela inclui tudo da beta.1 e o que foi corrigido depois dela.

O que muda nesta beta:

- **Visual unificado e animações discretas** (da beta.1): barra de cima em cartão flutuante igual em todo o aplicativo, transições curtas respeitando a configuração de **reduzir movimento** do sistema.
- **Resumos em lote** (da beta.1): selecionar vários documentos e gerar os resumos de uma vez, com cartãozinho flutuante de progresso em segundo plano, cancelamento e detalhe por item.
- **Chat de IA entende o documento**: pergunta geral agora manda o documento inteiro ao Gemini — antes, um documento longo caía para o resumo salvo e a IA respondia sem ter lido o texto. Pergunta com trecho referenciado manda o trecho com o entorno. Se ainda não bastar, a resposta ganha o botão **Enviar documento completo**. O marcador interno de contexto não aparece mais na conversa.
- **Cache do Gemini**: o documento sobe uma vez e as perguntas seguintes reusam por até uma hora, custando menos; se o Google recusar o cache, o envio normal assume sem quebrar a pergunta. Como o documento fica guardado no Google por esse tempo, o consentimento foi atualizado e **precisa ser aceito de novo nas configurações** antes do Gemini voltar a funcionar.
- **Capítulos**: títulos `###` aparecem como subcapítulos indentados na lista de Capítulos e no Ouvir, tocáveis para pular direto.
- **Editor seco e compacto**: sem o cartão flutuante ocupando metade da tela; cabeçalho enxuto e moderno. Selecionar texto não abre mais o teclado — só tocar para escrever.
- **Biblioteca**: os `...` dos cartões alinhados entre documentos e pastas.
- **Exportar no Android**: o arquivo sempre teve conteúdo; quem mostrava 0 B era o gerenciador do sistema, com o tamanho desatualizado no registro dele. O aplicativo agora espera esse registro atualizar e pede a reindexação. **Teste a exportação no seu aparelho** e avise se o gerenciador ainda mostrar 0 B.

A atualização inclui Sépia e Sépia Lite para Android, além dos pacotes web, Linux e servidor. O arquivo `SHA256SUMS.txt` permite conferir a integridade dos downloads.
