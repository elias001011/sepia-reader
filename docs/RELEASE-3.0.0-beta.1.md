## Sépia 3.0.0-beta.1 — PRE-RELEASE (beta)

Esta é uma **versão beta, de teste**: ela não é oferecida pela atualização automática do aplicativo nem pelo atualizador do servidor. Instale só se quiser testar a 3.0 antes da versão final — e, se algo quebrar, a 2.11.0 continua sendo a versão estável.

O que muda nesta beta:

- **Visual unificado**: a barra de cima vira um cartão flutuante igual em todo o aplicativo — biblioteca, leitura, editor e folhas (menus e ajustes) falam a mesma língua visual, com os mesmos botões, espaçamentos e cantos.
- **Animações discretas**: transições curtas e funcionais entre estados (barra normal/seleção/busca, player entrando e saindo, folhas abrindo), respeitando a configuração de **reduzir movimento** do sistema — com ela ligada, nada anima.
- **Resumos em lote**: dá para selecionar vários documentos e gerar os resumos de uma vez. Um cartãozinho flutuante mostra o lote gerando em segundo plano, com progresso, cancelamento e detalhe de cada item, sem prender você numa tela.
- **Editor mais integrado**: o editor usa a mesma barra e os mesmos componentes do resto do aplicativo, sem parecer uma tela de outro programa.
- **Correções**: exportar documento no Android não sai mais com 0 B (por favor, **teste a exportação no seu aparelho** e avise se ainda falhar); importar faz rollback se algo der errado no meio, sem deixar a biblioteca pela metade; e os gerenciadores de download e de geração de resumo ficaram mais confiáveis (cancelamento, retomada e estado em segundo plano).

A atualização inclui Sépia e Sépia Lite para Android, além dos pacotes web, Linux e servidor. O arquivo `SHA256SUMS.txt` permite conferir a integridade dos downloads.
