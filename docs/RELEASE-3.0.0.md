## Sépia 3.0.0

A 3.0 sai da beta e vira a versão estável, substituindo a 2.11.0. É a maior leva desde o resumo por IA: visual renovado, resumos em lote, chat que finalmente lê o documento inteiro e uma revisão completa de tudo que entrou desde a 2.11 antes de fechar.

O que muda:

- **Visual unificado**: barra de cima em cartão flutuante igual na biblioteca e nas folhas, com os mesmos componentes em todo o aplicativo. O editor mantém o layout de sempre, só com as cores do restante do app e sem bordas datadas — e selecionar texto não abre mais o teclado, só tocar para escrever.
- **Animações do Android**: abrir e fechar documento, folhas, menus e trocas de layout usam a animação padrão do sistema, incluindo o gesto de voltar preditivo. Nada de fade próprio.
- **Resumos em lote**: selecionar vários documentos (pasta entra com a subárvore) e gerar os resumos de uma vez, com cartãozinho flutuante mostrando o progresso em segundo plano, cancelar um ou o lote e detalhe por item. Resumo atualizado e documento vazio são pulados sem gastar chamada.
- **Chat de IA entende o documento**: pergunta geral manda o documento inteiro ao Gemini — antes, um documento longo caía para o resumo salvo e a IA respondia sem ter lido o texto. Pergunta com trecho referenciado manda o trecho com o entorno. Se ainda não bastar, a resposta ganha o botão **Enviar documento completo**, além do contexto adicional com resumos de outros documentos. O marcador interno de contexto não aparece mais na conversa.
- **Cache do Gemini**: o documento sobe uma vez e as perguntas seguintes reusam por até uma hora, custando menos; se o Google recusar o cache, o envio normal assume sem quebrar a pergunta. Como o documento fica guardado no Google por esse tempo, o consentimento foi atualizado e **precisa ser aceito de novo nas configurações** antes do Gemini voltar a funcionar. Revogar o consentimento para o próximo envio na hora.
- **Capítulos**: títulos `###` aparecem como subcapítulos indentados na lista de Capítulos e no Ouvir, tocáveis para pular direto. Ouvir uma parte atravessa os subcapítulos dela.
- **Biblioteca**: ordenação por recentes, nome, criação, última edição, última abertura, tamanho e tipo, crescente ou decrescente, com a escolha salva e sincronizada. Abrir pasta não pisca mais a lista, e os `...` dos cartões estão alinhados.
- **Exportar no Android**: o arquivo sempre teve conteúdo; quem mostrava 0 B era o gerenciador do sistema, com o tamanho desatualizado no registro dele. O aplicativo agora espera esse registro atualizar e pede a reindexação. Nome exportado é sanitizado.
- **Importação mais segura**: tetos de quantidade e tamanho por lote, arquivo ilegível é pulado e contado em vez de abortar tudo, texto antigo em Latin-1 é reconhecido e falha ao salvar desfaz a importação sem duplicar.
- **Correções da revisão final desde a 2.11**: sincronização parcial não apaga mais resumos e chats do servidor, resumo recém-gerado não some numa corrida com a sincronização, anexar contexto não gera resumo que não cabe nem duplica chamada, e a sonda de saúde do servidor não depende mais do pacote de voz opcional.

Servidores em versão beta precisam de uma atualização manual para sair dela; da 3.0 em diante o atualizador remoto volta a cuidar disso. A atualização inclui Sépia e Sépia Lite para Android, além dos pacotes web, Linux e servidor. O arquivo `SHA256SUMS.txt` permite conferir a integridade dos downloads.
