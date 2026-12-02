## Sépia 2.6.2

A busca no documento chega à edição, à prévia e ao modo leitura. Esta versão estável inclui o Sépia e o Sépia Lite.

- A lupa e as ações do leitor ficam na mesma barra flutuante. A busca abre nessa barra, mostra a contagem de ocorrências e permite avançar ou voltar. A barra fica mais um segundo na tela antes de sumir e permanece visível enquanto a busca está aberta.
- A busca na edição alcança todos os capítulos, inclusive mudanças ainda no rascunho. Na prévia e na leitura, ela encontra o texto renderizado de Markdown e HTML. No visualizador de código, vai à linha da ocorrência.
- Remover um marcador atualiza o painel aberto. O espaço entre **Editar minhas cores** e **Fonte** ficou menor. Em janelas muito estreitas, o leitor agrupa ações secundárias num menu.
- Os atalhos incluem **Ctrl+F** para buscar, **Enter** e **Shift+Enter** para navegar nas ocorrências, **Esc** para fechar a busca, **Ctrl+S** para salvar e **Ctrl+Enter** para alternar entre edição e leitura. No macOS, use **⌘** nos atalhos com **Ctrl**.
- O visualizador de código reutiliza os blocos já calculados, e trocar de capítulo reinicia o histórico de desfazer da parte em edição.
- A compilação web preserva a página inicial quando o diretório de build é reutilizado.
- A pesquisa de vozes leves para português brasileiro inclui Supertonic 3 INT8, Kokoro quantizado, tiny-voca e Pocket TTS. [Comparação dos modelos](https://github.com/elias001011/sepia-reader/blob/v2.6.2/docs/TTS-MODELOS-LEVES.md)

Os pacotes incluem Android completo e Lite por arquitetura, Linux x86-64, web e servidor. Use o arquivo SHA256SUMS.txt para conferir os downloads.
