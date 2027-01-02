## Sépia 3.0.1

Revisão geral de estabilidade, desempenho, vozes (offline e nuvem), servidor de sincronização e suporte ao desktop Linux logo após o lançamento da 3.0.0.

O que muda:

- **Folhas rápidas mesmo com muitas opções**: listas longas em folhas (seletor de fontes, vozes e downloads de modelos) agora são virtualizadas de verdade em vez de construir todos os itens no primeiro quadro. O teclado também não reconstrói mais o corpo inteiro da folha ao abrir ou fechar.
- **Vozes offline neurais mais confiáveis**: o motor neural se recupera automaticamente se o worker cair, trata perda de foco de áudio sem travar o player, limita sínteses presas por timeout, reduz a pausa artificial entre frases e retoma downloads interrompidos de modelos grandes via HTTP `Range` (com verificação de integridade em segundo plano).
- **Continuidade de voz em APIs na nuvem**: parágrafos curtos e diálogos agora são enviados agrupados em blocos maiores (até 1400 caracteres, com pausa natural no Azure SSML) e, no ElevenLabs, cada trecho encadeia contexto e histórico (`previous_request_ids`, `previous_text`, `next_text`, `seed` fixo e parâmetros estáveis), evitando que o modelo troque de voz ou timbre a cada fala curta.
- **Servidor e sincronização mais seguros**: arquivo JSON corrompido em disco não zera mais a biblioteca (retorna erro 500 preservando o arquivo), `PUT` vazio ou sem `Content-Length` é recusado, tombstones vencidos são limpos no servidor sem loop de reenvio, o salvamento local não fica bloqueado esperando o envio em rede, o token de sync passa a usar o armazenamento seguro do sistema e o carregamento/descarregamento de TTS no servidor não trava a sincronização nem o reinício automático.
- **Desktop Linux mais polido**: TTS do sistema desabilitado no Linux onde não há suporte nativo, IA local independente do `libsecret` bloqueado, barra de título GTK isolada com título dinâmico do documento e tamanho mínimo de janela, limpeza de arquivos temporários de áudio remoto, atalhos de teclado consistentes e menu de contexto com botão direito na biblioteca.
- **Ajustes visuais e estabilidade da 3.0**: seleção na leitura com melhor contraste contra o papel e menu em tamanho normal, bordas sutis em folhas, diálogos e menus no tema AMOLED (mantendo o preto puro nas superfícies), cores corrigidas no destaque de código para o tema Solarized Dark, folgas seguras no leitor com player ativo e correções no chat de IA com trechos em Markdown.

A atualização inclui Sépia e Sépia Lite para Android, além dos pacotes web, Linux e servidor. O arquivo `SHA256SUMS.txt` permite conferir a integridade dos downloads.
