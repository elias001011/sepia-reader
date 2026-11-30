## Sépia 2.6.1

Ajustes de estabilidade, de interface e da abertura na web, com o Sépia e o Sépia Lite na mesma versão.

- **Biblioteca:** a apresentação de boas-vindas aparece no primeiro uso e pode ser reativada em **Configurações**, em qualquer layout. A busca fica na mesma posição em todos os layouts, e os botões de criar e importar abrem o mesmo painel do restante do app.
- **Web:** as famílias de leitura que não são o padrão passam a ser carregadas sob demanda, reduzindo o tempo até a biblioteca aparecer. A tela de abertura mostra o progresso, avisa quando o Sépia não inicia e oferece tentar de novo.
- **Editor:** um toque duplo não abre mais o mesmo documento duas vezes; mover o cursor não agenda gravação; se a gravação falhar, o texto continua aberto, com aviso e botão para salvar de novo; e sair do editor só é adiado enquanto há alterações não salvas.
- **Interface:** margens internas menores nos painéis, cartões da biblioteca e player compactos no desktop, bordas discretas no lugar de sombras pesadas e textos de apoio rolando junto com o painel. Os nomes dos temas de leitura mantêm o contraste, e o aviso de privacidade da voz remota rola em janelas baixas.
- **Voz:** os controles de reprodução deixam de interromper a preparação dos modelos; cancelar interrompe o pedido de voz; uma falha ao parar o áudio não impede mais a liberação dos recursos.
- **Sincronização:** a configuração migrada de versões antigas mantém o token, e uma falha de gravação local é detectada em vez de ignorada.
- **Sépia Lite:** mesma versão, mesma interface e mesmas fontes; só a pilha de voz neural no aparelho continua fora.

Validação: análise estática e testes Flutter e Python, build web release e builds Android, Sépia Lite, web e Linux pelo workflow da release.
