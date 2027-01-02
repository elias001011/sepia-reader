# Histórico

## 3.0.1 — 2027-01-02

- **Folhas e menus sem travar**: folhas com muitas opções (fontes, vozes, downloads) agora virtualizam os itens sob demanda em vez de montar tudo no primeiro quadro; o seletor de fontes aplica prévia após a abertura da folha, e animações do teclado não reconstroem o corpo inteiro. Cache de temas, igualdade estrutural nas configurações e destaque de código com cache e cores corrigidas no tema Solarized Dark.
- **Vozes offline neurais mais estáveis**: recuperação automática de worker parado, contexto de áudio configurado apenas no Android/iOS com tratamento de perda de foco, timeout por fala, retomada de downloads grandes via HTTP `Range` com verificação SHA-256 fora da thread da UI e pausas naturais mais curtas entre frases.
- **Vozes na nuvem sem trocar de personagem entre falas**: parágrafos curtos e diálogos são agrupados em blocos maiores até 1400 caracteres (com pausa explícita no SSML do Azure); no ElevenLabs, as requisições agora encadeiam `previous_request_ids`, `previous_text`, `next_text`, `seed` fixo e `voice_settings` estáveis para manter a mesma voz ao longo da cena.
- **Servidor e sincronização**: JSON corrompido em disco agora retorna erro 500 em vez de sobrescrever a biblioteca, `PUT` vazio ou sem `Content-Length` é recusado, tombstones antigos são limpos no servidor sem loop de reenvio, o token de sync migra para o armazenamento seguro do aparelho, o push de rede não bloqueia mais o salvamento automático, e o gerenciamento de modelos TTS não trava a sincronização.
- **Desktop Linux e polimento visual**: TTS do sistema desabilitado no Linux (evitando fallback quebrado), preferências não secretas de IA fora do keyring para a IA local funcionar mesmo com `libsecret` bloqueado, CSS GTK isolado na barra de título com título dinâmico e tamanho mínimo de janela, bordas sutis em folhas/diálogos/menus no tema AMOLED, folgas seguras no modo leitura e menu de contexto com botão direito na biblioteca.
- **Correções da 3.0**: seleção na leitura com destaque contra o papel e menu em tamanho normal, "Copiar documento" exibindo confirmação corretamente, controlador seguro no campo de trecho do chat de IA e busca tolerante a Markdown no entorno do trecho.

## 3.0.0 — 2026-12-27

- **3.0 estável**, substituindo a 2.11.0 e encerrando as betas. Visual unificado (barra flutuante na biblioteca e nas folhas), animações padrão do Android no aplicativo inteiro com gesto de voltar preditivo, e editor no layout de sempre com as cores atuais, sem bordas datadas e sem abrir o teclado ao selecionar texto.
- **Resumos em lote** com cartãozinho flutuante de progresso, cancelamento por item ou do lote e detalhe por documento; atualizado e vazio são pulados.
- **Chat de IA lê o documento inteiro** no Gemini, trecho referenciado vai com o entorno e a resposta pode acionar o botão **Enviar documento completo**; marcador interno de contexto não vaza mais. **Cache do Gemini** reusa o documento por até uma hora com retorno ao envio normal se recusado — o consentimento atualizado (v3) precisa ser aceito de novo nas configurações, e revogar para o próximo envio.
- **Capítulos**: `###` como subcapítulo indentado na lista e no Ouvir.
- **Biblioteca**: ordenação por recentes, nome, criação, última edição, última abertura, tamanho e tipo; abrir pasta não pisca a lista; `...` dos cartões alinhados.
- **Exportar no Android** espera o registro do sistema atualizar (o 0 B era tamanho desatualizado dele) e sanitiza o nome; **importação** com tetos, arquivo ilegível pulado e contado, Latin-1 reconhecido e rollback sem duplicar.
- Correções da revisão completa desde a 2.11: sync parcial não tombstona resumos/chats órfãos, corrida sync × geração não apaga resumo novo, attach planeja antes de gerar e não duplica chamada, healthz do servidor não importa o bundle de voz opcional.

## 3.0.0-beta.2 — 2026-12-26 (pre-release)

- **Beta da 3.0, só para teste**: não é oferecida pela atualização automática do aplicativo nem pelo atualizador do servidor; a 2.11.0 segue sendo a versão estável. Inclui tudo da beta.1 (visual unificado, animações, resumos em lote).
- **Chat de IA entende o documento**: pergunta geral manda o documento inteiro ao Gemini (orçamento de 600 mil caracteres; antes um episódio longo caía para o resumo salvo e a IA respondia sem ter lido). Pergunta com trecho referenciado manda o trecho com o entorno. Se mesmo assim não bastar, a resposta ganha o botão **Enviar documento completo**. O marcador interno de contexto não vaza mais para a tela nem para o histórico.
- **Cache do Gemini**: o documento sobe uma vez e as perguntas seguintes reusam por até uma hora, com retorno automático ao envio normal se o cache for recusado. Como o cache guarda o documento no Google por esse tempo, o consentimento foi atualizado (v3) e precisa ser aceito de novo nas configurações antes do Gemini voltar.
- **Capítulos**: `###` entra como subcapítulo indentado na lista de Capítulos e no Ouvir; `####` para baixo continua fora.
- **Editor seco e compacto**: sem cartão flutuante empilhado, cabeçalho enxuto no espírito de antes com acabamento moderno. Selecionar texto não abre mais o teclado — só o toque explícito para escrever.
- **Biblioteca**: os `...` dos cartões alinhados entre documentos e pastas.
- **Exportar no Android**: o arquivo sempre saiu com conteúdo; o gerenciador do sistema às vezes mostra 0 B por tamanho desatualizado no registro dele. O aplicativo agora espera esse registro atualizar e pede a reindexação — confira no seu aparelho.
- Correções da revisão desde a 2.11.0: lote de resumos, sincronização (tombstone vence relógio adiantado), atualizador do servidor a partir de versão beta e robustez geral.

## 3.0.0-beta.1 — 2026-12-19 (pre-release)

- **Beta da 3.0, só para teste**: não é oferecida pela atualização automática do aplicativo nem pelo atualizador do servidor; a 2.11.0 segue sendo a versão estável.
- **Visual unificado**: barra de cima em cartão flutuante igual na biblioteca, na leitura, no editor e nas folhas, com os mesmos componentes em todo o aplicativo.
- **Animações discretas** entre estados da interface, respeitando a configuração de reduzir movimento do sistema.
- **Resumos em lote**: selecionar vários documentos e gerar os resumos de uma vez, com cartãozinho flutuante mostrando o progresso em segundo plano, cancelar e detalhe por item.
- **Editor mais integrado** ao visual do restante do aplicativo.
- Correções: exportar no Android não sai mais com 0 B (testar no aparelho); importar faz rollback se falhar no meio; gerenciadores de download e de geração de resumo mais confiáveis.

## 2.11.0 — 2026-12-18

- **Barra de leitura inteligente**: os botões ficam no mesmo tamanho dos botões do editor e só agrupam no menu de transbordo se a tela for pequena demais para todos, medindo a largura real. A ordem de prioridade é Marcadores, Capítulos, Ouvir em voz alta, IA e Ajustes por último: agrupando, o Ajustes sai primeiro e os Marcadores nunca somem. Botão não encolhe mais para caber.
- Correções de uma revisão completa do aplicativo e do diff da 2.10: o atualizador remoto do servidor aguenta timeout de proxy sem desistir nem duplicar o pedido, recupera o pacote web se a troca falhar no meio e o watchdog só confirma com a versão nova saudável; chat, contexto adicional e cancelamento de geração mais confiáveis (sem pergunta duplicada nem resposta perdida); a sincronização não sobrescreve alterações locais recentes com cópia mais antiga do servidor.

## 2.10.0 — 2026-12-14

- **Atualização remota do servidor**: nas configurações de sincronização, o aplicativo mostra a versão do servidor conectado e, havendo versão mais nova, oferece o botão **Atualizar servidor**. O servidor baixa a release oficial do GitHub, confere o SHA-256, guarda backup da versão atual, troca o script (e o pacote web, se servido junto), reinicia sozinho e volta para a versão anterior se a nova não responder saudável. Por segurança, a atualização exige o `SEPIA_TOKEN` configurado no servidor e informado no aplicativo — sem token, ela fica desligada. Servidores anteriores a esta versão precisam de uma última atualização manual para ganhar o atualizador.
- No modo leitura, criar marcador e ver marcadores ficam sempre visíveis na barra, mesmo em tela compacta; o restante continua no menu de transbordo. E a barra não some mais enquanto uma folha (menu, marcadores, ajustes, IA) está aberta sobre o leitor.
- O consentimento de envio ao Gemini foi reescrito para cobrir o chat da 2.9 e precisa ser aceito de novo: o texto antigo só falava do resumo.
- Correções de uma re-revisão completa desde a 2.8: excluir documento cancela a geração de resumo/chat em andamento e nada revive conversa apagada; o chat não responde mais de resumo desatualizado em silêncio; mensagens apagadas não voltam pelo merge entre aparelhos; o modelo local nunca carrega duas vezes ao mesmo tempo; download do modelo com timeout, cancelamento confiável e retomada que não emenda arquivo mudado; e robustez do atualizador (lock sem roubo, watchdog que não reverte atualização mais nova nem mata processo não confirmado).

## 2.9.0 — 2026-12-13

- Botão **IA** no modo leitura, abrindo a tela de resumo do documento aberto. Da tela de resumo, um **chat salvo por documento** para perguntar sobre o documento à IA configurada (Gemini ou modelo local); a conversa fica salva, sincroniza com o servidor (novo endpoint `/api/ai-chats`; servidor antigo mantém o chat só no aparelho) e pode ser apagada. Marcando um trecho na leitura, o menu da seleção ganha **Perguntar à IA**, que abre o chat com o trecho anexado à pergunta.
- A IA do chat responde só com base no documento e no contexto anexado; quando não sabe, ela avisa e a resposta ganha o botão de **contexto adicional**: dá para anexar os resumos de outros documentos (gerando antes os que faltarem ou estiverem desatualizados) para ela entender a história progressivamente. O contexto adicional é sempre o resumo, nunca o documento inteiro.
- Download do modelo local e geração de resumo/resposta agora rodam em segundo plano, como os modelos de voz: fechar a janela não cancela, só o botão de cancelar. O download do modelo retoma de onde parou se for interrompido.
- Correções da revisão desta versão: chat apagado pode ser recriado; o prompt do chat respeita o orçamento de contexto do provedor atual ao trocar entre Gemini e modelo local; mensagens do chat conversadas em dois aparelhos se unem na sincronização em vez de uma conversa descartar a outra.

## 2.8.0 — 2026-12-12

- IA opcional de resumo: pelo menu `...` de um documento, gera um resumo no idioma do sistema operacional, com o Gemini (chave própria, desligada por padrão, autorização explícita) ou com um modelo local baixado no aparelho (Liquid LFM3-1.7B como principal, Qwen3.5-0.8B e Liquid LFM2.5-350M como opções leves; download sob demanda, com tamanho à vista e remoção nas configurações). O resumo fica salvo, sincroniza com o servidor e reabrir a janela não envia nada de novo; documento editado depois mostra aviso. Na Lite só o Gemini, sem dependência nova. O servidor ganha o endpoint `/api/summaries`; servidor antigo sem ele mantém os resumos só no aparelho, sem marcar a sincronização como parcial.

- No modo leitura, o botão de ajustes da fala volta a abrir só velocidade e tom, como na 2.6.

## 2.7.0 — 2026-12-05

- Mantém a barra da biblioteca com o livro na cor de destaque e a busca integrada. A lupa e Configurações ficam no mesmo grupo, sem o vão entre os botões.
- Conserva a busca no documento, os atalhos de teclado e o cartão de boas-vindas. No desktop, Ctrl+, abre as configurações; na leitura, Ctrl+L começa a ouvir e Ctrl+, abre a voz.
- O botão de voz no leitor abre as configurações reais do aplicativo, na seção de voz, em vez de um painel separado.
- A fala seguinte só começa quando a reprodução atual terminou. A pausa longa entre trechos sai; no servidor fica só uma margem curta para o áudio não ser cortado.
- A voz fora do aparelho fica em linguagem comum, com instalação direta das vozes em português no servidor Sépia.
- Os ícones do modo leitura voltam ao tamanho da 2.6.0. A marca de seleção volta para o ícone do item, sem deslocar o título.

## 2.6.5 — 2026-12-05

- Restaura a interpretação Markdown de um asterisco isolado como item de lista vazio.
- Quando a API do GitHub bloqueia a verificação de atualizações no aplicativo instalado, consulta a página da última release como alternativa.

## 2.6.4 — 2026-12-05

- A lupa da biblioteca abre e fecha a busca no mesmo lugar. O teclado perde o foco ao sair do campo, e a busca em andamento pode continuar filtrando a biblioteca.
- Alinha o cabeçalho da biblioteca à lista e elimina o espaço duplicado abaixo da barra.
- Destaca apenas os caracteres da ocorrência atual no Markdown, na prévia HTML e no código.
- Mostra asteriscos isolados como linhas de separação, mantém as linhas na largura da leitura e amplia os controles do leitor em telas compactas.
- Mantém o alinhamento dos cartões na multisseleção e anuncia o estado de seleção aos leitores de tela.
- Corrige a importação de pastas na web, sinaliza sincronização parcial e espera os envios pendentes antes de apagar a cópia no servidor.
- Mantém o idioma ao trocar o modelo de voz, revela ocorrências em blocos de código longos e reduz o carregamento inicial da web.

## 2.6.3 — 2026-12-03

- Reúne Sépia, busca da biblioteca e configurações na mesma barra. O livro segue a cor de destaque e as barras principal e de seleção têm a mesma altura.
- Durante a multisseleção, as ações ficam na barra e valem para os itens selecionados. O seletor de destino apresenta pastas e subpastas em uma árvore expansível.
- Restaura os botões separados do modo leitura, mantendo a busca no documento e seus atalhos.
- Permite escolher voz, velocidade e tom por documento no painel de voz do leitor, com prévia e opção de seguir o padrão global.
- Adiciona quatro vozes locais do Supertonic 3 INT8 e duas vozes brasileiras do tiny-voca no servidor.
- Permite baixar modelos e dependências de voz no próprio servidor e lista as vozes atualizadas da conta ElevenLabs.
- Preserva os quadros finais do Supertonic no servidor e espaça a passagem entre falas.

## 2.6.2 — 2026-12-02

- Adiciona busca com navegação entre ocorrências no editor, na prévia e no modo leitura. O editor busca em todos os capítulos, e o visualizador de código vai à linha encontrada.
- Reúne a lupa e os controles na mesma barra flutuante do leitor. A barra demora mais um segundo para desaparecer e fica visível durante a busca.
- Atualiza o painel de marcadores após exclusões, compacta o espaço entre a seção de cores e a fonte e adapta a barra do leitor a janelas estreitas.
- Adiciona atalhos de teclado à biblioteca, à edição e à leitura, reaproveita a divisão de arquivos de código e impede que o desfazer misture capítulos.
- Garante que a compilação web preserve a página de entrada ao reutilizar o diretório de build.
- Documenta modelos leves de TTS para português brasileiro.

## 2.6.1 — 2026-11-30

- Remove o recuo vazio nas opções sem ícone ou amostra de cor, tanto no campo quanto na lista de seleção.
- Mantém o contraste dos nomes dos temas de leitura e permite rolar o aviso de privacidade da voz remota em janelas baixas.
- Mostra a apresentação da biblioteca no primeiro uso e permite reativá-la em qualquer layout. A busca fica disponível na mesma posição e os menus de criar e importar usam o painel padrão.
- Reduz o carregamento inicial da web com fontes de leitura sob demanda, mostra o progresso de abertura e prepara a prévia Markdown depois da transição do editor.
- Evita abrir o mesmo editor duas vezes, dispensa gravações ao mover o cursor, preserva o rascunho se a gravação falhar e mantém a configuração de sincronização ao migrar de versões antigas.
- Reduz as margens internas dos painéis e compacta os cartões da biblioteca e o player no desktop. Substitui sombras pesadas por bordas discretas e mantém os textos de apoio na área rolável dos painéis.
- Evita que os controles de reprodução interrompam a inicialização dos modelos. Cancelar a preparação interrompe o pedido de voz, e uma falha ao parar o áudio já não impede a liberação dos recursos.

## 2.6.0 — 2026-11-16

- Padroniza todas as janelas em um único componente, o mesmo painel dos marcadores: criação e renomeação de pastas e documentos, exclusão, mover para, seleção de cor, tema, idioma, fonte, paleta de leitura, voz, provedor remoto, formato, layout e capítulos de edição. Não sobram `AlertDialog`, `showDialog`, `PopupMenuButton` nem `DropdownButton` no app.
- Painéis em largura total na base da janela, com cantos arredondados e barra de arrastar maior, como no Musify; só o conteúdo tem limite (880 px), então em telas largas e em paisagem não sobra uma coluna estreita no meio. Passa a crescer acima do teclado em vez de esconder os campos atrás dele.
- Fecha painéis com Esc no desktop e mantém as ações alcançáveis em janelas baixas e com texto ampliado.
- Corrige o seletor de cor: um valor hexadecimal inválido agora bloqueia o botão de aplicar em vez de aplicar a cor anterior sem avisar.
- Formulários de nome passam a ser donos do próprio controller, liberado junto com a janela.
- Tema, idioma, fonte, paleta, voz, provedor, formato, layout e menus de ações passam a abrir o painel em vez de listas suspensas e menus flutuantes.
- Liga as regras de análise exigidas na revisão (`unused_import` e `dead_code` como erro, `always_declare_return_types`, `avoid_print`, `cancel_subscriptions`, `prefer_const_constructors`), formata os arquivos fora do padrão e passa a verificar formatação, cobertura e dependências desatualizadas no CI.
- Guarda uma cópia e avisa quando a biblioteca salva no aparelho não pode ser lida, em vez de recriá-la em silêncio por cima do conteúdo.
- Editor: não falha mais ao salvar um documento apagado pela sincronização, e mostra um aviso (mantendo o texto aberto) quando a escrita falha.
- Configurações: o botão Salvar ignora um segundo toque enquanto o primeiro termina.
- Adiciona `CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md` e modelo de pull request.

## 2.5.9 — 2026-10-27

- Pinta a barra superior do Sépia para Linux com as cores do app, em vez do tema GTK claro, e com o papel do modo leitura enquanto um documento é lido, para que a barra e o fundo do texto fiquem iguais.

## 2.5.8 — 2026-10-24

- Adiciona o Sépia para desktop Linux (x86_64), com biblioteca, leitura, edição, sincronização com o servidor e voz remota (vozes locais não validadas no Linux).
- Publica `sepia-2.5.8-linux-x64.tar.gz`, com script de instalação sem root e atalho no menu.
- Evita erro ao parar a voz do sistema em plataformas sem esse recurso, como o Linux.

## 2.5.7 — 2026-10-21

- Adiciona TTS remoto por Azure Speech, ElevenLabs e servidor Sépia, no app completo, na Lite e na web.
- Mantém chave e autorização de envio somente no aparelho; na web, somente na sessão atual.
- Oferece seleção de voz, prévia, velocidade e preparação antecipada opcional, desligada inicialmente por poder consumir cota.
- Adiciona backend opcional Supertonic 3 M1/M2 ao servidor, sem dependências adicionais no servidor básico.
- Limita requisições e áudio em memória, cancela resultados antigos e mantém a biblioteca disponível durante a síntese.
- Publica pacote separado do backend, manifesto dos pesos e guia de instalação.

## 2.5.6 — 2026-10-20

- Adiciona Supertonic 2 e 3, vozes M1/M2 e escolha de idioma; recomenda Supertonic 3 M2 sem alterar escolhas existentes.
- Mantém os modelos originais FP32 em downloads opcionais, com revisão fixa, SHA-256 e licença preservada.
- Corrige a preparação de Markdown para fala e preserva pontuação expressiva no Supertonic.
- Prepara a próxima fala em segundo plano com fila limitada e cancelamento consistente após pausa, salto ou mudança de velocidade.
- Carrega e libera modelos sob demanda, preserva amostras de áudio e trata falhas do worker e do player.
- Adiciona ajustes de ritmo no leitor e corrige configuração e erros da voz nativa, incluindo a Lite.


As notas de cada Release publicada no GitHub descrevem as mudanças e a validação.
Este arquivo resume o que muda para quem usa o app, e mantém uma seção para o
que já está em `main` mas ainda não foi lançado.


## 2.5.5 — 2026-10-18

- Reutiliza a biblioteca ordenada e indexa pastas e contadores apenas quando os documentos mudam.
- Evita codificar o conteúdo inteiro para comparar revisões e deixa de regravar coleções inalteradas na sincronização.
- Processa JSON grande em segundo plano nas plataformas nativas; a gravação mantém a ordem dos autosaves. Na web, a codificação de textos grandes cede tempo à interface entre blocos.
- Fontes importadas são carregadas sob demanda e podem ser removidas nas configurações de leitura.
- Unifica menus de arquivos e pastas e controles deslizantes, com espaçamento consistente e rótulos que se adaptam à largura.
- Libera os blocos mantidos durante uma seleção após copiar, preservando a virtualização da leitura.
- Mantém endereço e token da mesma configuração em cada requisição, recusa redirecionamentos da API e evita consultas automáticas enquanto o endereço é digitado.
- Corrige o merge de datas locais de clientes antigos com datas UTC; o fuso legado é configurável no servidor.
- Avança o relógio de alterações após revisões futuras, protegendo edições, movimentos e exclusões contra cópias antigas.
- Aceita arquivos `.text` pela CLI e identifica servidor e cliente como 2.5.5.
- Substitui endereços de infraestrutura privada por exemplos genéricos na documentação e nos testes.

## 2.5.4 — 2026-10-17

- Criar, renomear, favoritar ou mover um documento envia ao servidor só esse documento, e não a biblioteca inteira.

## 2.5.3 — 2026-10-17

- Entrar numa pasta não leva mais a lista de volta ao topo; a posição da rolagem é mantida.
- O interruptor de acesso pela CLI some para quem não usa servidor, em vez de mostrar erro nas configurações.
- Ao tocar em "arquivos", a lista rola até a primeira linha de arquivos também nos layouts de várias colunas.

## 2.5.2 — 2026-10-17

- Mostra o ícone das pastas nos layouts de grade e lista compactos na cor de destaque, como no layout padrão.
- Ao entrar numa pasta, a lista começa no topo; ao voltar para a pasta de cima, a posição em que você estava é mantida.
- A seleção de tema mostra "Personalizado" uma vez só; o bloco de cores passa a se chamar "Editar minhas cores".
- O interruptor de acesso pela CLI foi para a seção de sincronização do servidor, sem o texto explicativo e sem o IP de exemplo.
- Os contadores "arquivos" e "pastas" no topo da biblioteca levam à lista correspondente.
- Os dois contadores ficam lado a lado, na mesma linha, com rolagem horizontal quando não cabem.

## 2.5.1 — 2026-10-17

- Corrige a tela "Não foi possível abrir os dados locais" na abertura do app, que afetava a 2.5.0. O plugin de preferências volta à versão usada na 2.2.8.
- Registra no log o erro real quando a inicialização falha, para diagnóstico.

## 2.5.0 — 2026-10-17

- Corrige o gesto de voltar em pastas e subpastas; seleção e busca são canceladas antes da navegação.
- Adiciona layouts de biblioteca padrão, grade e lista compactas, com preferência persistente e sem prévias nos modos compactos.
- Preserva blocos de leitura durante seleções longas e adiciona cópia integral sem expandir o documento virtualizado.
- Compacta temas em uma lista com filtro claro/escuro; acrescenta Carvão, Rosa suave, Oliva e uma paleta personalizada salva.
- Inclui Charis e Alegreya offline, suas licenças e importação local de fontes TTF/OTF.
- Adiciona a opção de manter a tela ligada apenas durante a leitura e enquanto o app está ativo.
- Entrega CLI Python independente, com conexão direta/SSH, pastas, upload, download, edição com proteção contra conflitos, movimentação e exclusão sincronizada.
- Adiciona configuração opcional da CLI no servidor e token de autenticação para os clientes.
- Corrige a corrida entre consultas de busca e grava timestamps de documentos, pastas e marcadores em UTC.
- Atualiza dependências compatíveis, migra para File Picker 13 e valida com Flutter 3.47.4.

## 2.2.8 — 2026-08-31

Acabamento da otimização da 2.2.7, que tinha resolvido o travamento ao abrir
pastas mas introduzido engasgos na busca e dois defeitos de exibição.

- **Busca:** digitar na busca não reprocessa mais a biblioteca inteira a cada
  evento de fundo (favoritar um resultado, um sync terminando) — só quando algum
  documento que a busca poderia casar realmente mudou. Os resultados param de
  piscar e a varredura pesada sai do caminho da digitação.
- **Biblioteca:** a contagem de documentos por pasta deixa de ser recalculada
  durante a busca, quando nenhum cartão de pasta está na tela.
- **Editor:** abrir o mesmo documento com um toque duplo rápido não deixa mais um
  ouvinte preso, que multiplicava o custo dos itens acima.
- **Sincronização:** uma falha momentânea ao sondar o servidor (aparelho sem
  rede na abertura, servidor ainda subindo) não prende mais o autosave no envio
  da coleção inteira pelo resto da sessão — a sonda é refeita no próximo
  salvamento.
- **Editor:** o preview escondido volta a acompanhar o texto, então girar a tela
  ou entrar em tela dividida mostra o preview atualizado, não o texto de quando o
  editor abriu.

## 2.2.7 — 2026-08-31 (retirada)

Publicada e retirada no mesmo dia: os APKs traziam engasgos de FPS na busca e ao
abrir pastas. O conteúdo abaixo foi corrigido e relançado na 2.2.8.

- **Desempenho:** bibliotecas grandes agora virtualizam os cartões e deixam de
  reprocessar o corpo de todos os documentos a cada clique ou salvamento.
- **Editor e leitor:** preview oculto deixa de renderizar durante a digitação;
  contagem de palavras e navegação reutilizam os dados já calculados.
- **Sincronização:** o autosave reaproveita o JSON dos documentos inalterados e
  servidores novos recebem apenas o registro editado. Servidores antigos são
  detectados e continuam recebendo a coleção completa com segurança.
- **Proteção de dados:** gravações locais são ordenadas, o app salva ao ser
  suspenso e um registro malformado não descarta os demais documentos válidos.
- **Markdown:** o botão de linha horizontal agora insere o espaço necessário,
  evitando transformar acidentalmente o diálogo anterior em título Setext.
  Títulos Setext escritos de propósito continuam funcionando como na v1.
- **Voz:** uma falha no meio de um capítulo (o aparelho perde a saída de áudio,
  a voz do sistema morre) agora encerra a leitura e mostra o motivo, em vez de
  deixar a barra do player parada com um botão de pausa que não faz nada. Uma
  interrupção normal — pausar, pular, trocar de capítulo — não é mais registrada
  como erro.
- **Editor:** uma tecla digitada no exato instante em que o salvamento
  automático estava gravando não é mais descartada ao sair da tela.

## 2.2.6 — 2026-08-29

- Configuração vinda de um servidor de sincronização com um campo de tipo
  errado não derruba mais a sincronização inteira.
- Bloco de código cercado por quatro ou mais crases deixa de ser fechado por
  uma cerca interna de três no renderizador.
- Importar uma pasta em que todo arquivo é binário não deixa mais uma pasta
  vazia criada e sincronizada.
- Primeira correção do player de voz preso em falha (ver "Não lançado" para o
  acabamento).

## 2.2.5 — 2026-08-29

- Inicialização não fica mais bloqueada esperando a rede; o sync foi endurecido
  contra respostas malformadas e travas de `Future`.
- Servidor de sincronização passa a comprimir as respostas (gzip), o que reduz
  muito o tempo de sincronizar bibliotecas grandes em redes lentas.
- Correções em decodificação de sync, cercas de código, falha de TTS e
  importação de pasta vazia.

## 2.2.4 — 2026-08-29

Consolida e substitui as retiradas 2.2.0–2.2.3.

- Pacote de fontes de leitura (treze famílias), incluindo a Merriweather como
  sempre foi (padrão), a Merriweather (2017) clássica como opção separada e a
  Newsreader; mais paletas de leitura claras e escuras.
- **Sépia Lite:** segunda build Android, sem a pilha de voz neural on-device,
  bem menor, publicada na mesma Release.
- Cabeçalho da biblioteca fixado na tela e flutuando sobre o conteúdo, com
  fundo realmente transparente.
- Exportação para a pasta Downloads pela caixa de diálogo do sistema volta a
  funcionar.
- Permissão de `INTERNET` restaurada no APK de release (sync e verificação de
  atualização voltaram a funcionar).
- Espaçamento estranho acima dos cartões da biblioteca corrigido.
- Notas de atualização no cartão passam a renderizar Markdown em vez de texto
  cru.
- Servidor de sincronização ganha modo headless (só sync, sem interface web) e
  endpoint `/healthz`.
- Branches de entrega `app` e `web` aposentadas.
